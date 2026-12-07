//
//  RowOwnershipTests.swift
//  MDLatexTests
//
//  A mounted reply keeps the renderer (ViewModel + WKWebView) it was built
//  with: draining the renderer cache must not blank it, and a new cellKey
//  must mount that key's renderer. Hosted in a real window, so SwiftUI owns
//  the rows' `@StateObject`s as it does in an app.
//

import SwiftUI
import XCTest
// Scoped: the full WebKit import brings its own `WebView` (iOS 26 SDK).
import class WebKit.WKWebView
@testable import MDLatex

final class RowOwnershipTests: XCTestCase {

    // MARK: - Harness

    private final class Row: ObservableObject {
        @Published var key: String
        @Published var text: String
        @Published var tick = 0
        init(key: String, text: String) {
            self.key = key
            self.text = text
        }
    }

    /// A parent that re-renders on `tick`, re-initialising the reply's view
    /// struct the way a chat's parent update does.
    private struct Harness: View {
        @ObservedObject var row: Row
        var body: some View {
            VStack(spacing: 0) {
                Text("\(row.tick)")
                MDLatex.render(markdown: row.text, width: 300, cellKey: row.key)
            }
        }
    }

    private var store: MarkdownLatexViewModelStore { .shared }

    override func setUp() {
        super.setUp()
        store.reset()
    }

    override func tearDown() {
        store.reset()
        super.tearDown()
    }

    @MainActor
    private func makeWindow<V: View>(_ view: V) -> UIWindow {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 320, height: 640))
        window.rootViewController = UIHostingController(rootView: view)
        window.isHidden = false
        window.layoutIfNeeded()
        return window
    }

    /// Spins the main run loop, laying the window out, until `condition`
    /// holds or `timeout` passes.
    @MainActor
    @discardableResult
    private func spin(_ window: UIWindow, timeout: TimeInterval = webKitTimeout, until condition: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while true {
            window.layoutIfNeeded()
            if condition() { return true }
            if Date() > deadline { return false }
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        }
    }

    @MainActor
    private func webViews(in view: UIView) -> [WKWebView] {
        view.subviews.flatMap { sub -> [WKWebView] in
            (sub as? WKWebView).map { [$0] } ?? webViews(in: sub)
        }
    }

    @MainActor
    private func contentText(of webView: WKWebView) -> String? {
        let done = expectation(description: "content text")
        var text: String?
        webView.evaluateJavaScript("((document.getElementById('content') || {}).textContent || '').trim()") { value, _ in
            text = value as? String
            done.fulfill()
        }
        wait(for: [done], timeout: webKitTimeout)
        return text
    }

    // MARK: - Tests

    /// 2.5.1's regression: a closing chat's `releaseCachedRenderers()` lands
    /// while the next chat's replies are on screen. Their next parent update
    /// must not swap in a fresh renderer (which reloaded the skeleton into
    /// the on-screen WebView: an empty bubble); the store keeps a mounted
    /// row's view model through the drain and hands it back.
    @MainActor
    func testMountedReplyKeepsItsRendererWhenTheCacheIsDrained() throws {
        let row = Row(key: "drain-row", text: "Alpha")
        let window = makeWindow(Harness(row: row))
        defer { window.isHidden = true }

        var shown: WKWebView?
        XCTAssertTrue(spin(window) {
            shown = webViews(in: window).first
            return shown.map { contentText(of: $0) == "Alpha" } ?? false
        }, "the reply renders")
        let webView = try XCTUnwrap(shown)

        MDLatex.releaseCachedRenderers()
        row.tick += 1
        spin(window, timeout: 1.5) { false }

        XCTAssertEqual(webViews(in: window).count, 1)
        XCTAssertTrue(webViews(in: window).first === webView, "the row keeps its WebView")
        XCTAssertEqual(contentText(of: webView), "Alpha", "the reply is not blanked")
        XCTAssertTrue(store.isMounted("drain-row"), "the on-screen row stays mounted through the drain")
        XCTAssertTrue(store.viewModel(for: "drain-row").webViewRef === webView,
                      "re-initialising the row gets its own renderer back, not a replacement")
    }

    /// A row whose cellKey changes is a new row: it mounts the new key's
    /// renderer and shows the new content, rather than keeping the old
    /// key's renderer (and its old content).
    @MainActor
    func testChangingTheCellKeyMountsThatKeysRenderer() {
        let row = Row(key: "key-a", text: "Alpha")
        let window = makeWindow(Harness(row: row))
        defer { window.isHidden = true }

        XCTAssertTrue(spin(window) {
            webViews(in: window).first.map { contentText(of: $0) == "Alpha" } ?? false
        }, "the first key renders")

        row.key = "key-b"
        row.text = "Beta"
        var shown: [WKWebView] = []
        let rendered = spin(window) {
            shown = webViews(in: window)
            return shown.count == 1 && contentText(of: shown[0]) == "Beta"
        }
        XCTAssertTrue(rendered, "the new key's content renders; found \(shown.count) WebViews")
        XCTAssertTrue(shown.first === store.viewModel(for: "key-b").webViewRef,
                      "the row shows the new key's WebView")
    }
}
