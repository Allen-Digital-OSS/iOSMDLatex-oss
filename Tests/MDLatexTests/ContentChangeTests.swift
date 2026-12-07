//
//  ContentChangeTests.swift
//  MDLatexTests
//
//  A row keeps its view (`.id(cellKey)`) when its markdown changes, e.g. an
//  edited or regenerated message, so every mode must re-render the new text;
//  and a row scrolled away and back must not paint its content twice.
//  Hosted in a real window, like RowOwnershipTests.
//

import SwiftUI
import XCTest
// Scoped: the full WebKit import brings its own `WebView` (iOS 26 SDK).
import class WebKit.WKWebView
@testable import MDLatex

final class ContentChangeTests: XCTestCase {

    // MARK: - Harness

    private final class Row: ObservableObject {
        @Published var text: String
        @Published var isVisible = true
        @Published var isComplete = false
        var completions: [String] = []
        let key: String
        let animation: AnimationConfiguration
        init(key: String, text: String, animation: AnimationConfiguration) {
            self.key = key
            self.text = text
            self.animation = animation
        }
    }

    private struct Harness: View {
        @ObservedObject var row: Row
        var body: some View {
            VStack(spacing: 0) {
                if row.isVisible {
                    MDLatex.render(markdown: row.text, animation: row.animation, width: 300, cellKey: row.key,
                                   isStreamComplete: row.isComplete,
                                   onComplete: { row.completions.append($0) })
                }
            }
        }
    }

    override func setUp() {
        super.setUp()
        MarkdownLatexViewModelStore.shared.reset()
    }

    override func tearDown() {
        MarkdownLatexViewModelStore.shared.reset()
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

    @MainActor
    @discardableResult
    private func spin(_ window: UIWindow, timeout: TimeInterval = 30, until condition: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while true {
            window.layoutIfNeeded()
            if condition() { return true }
            if Date() > deadline { return false }
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        }
    }

    @MainActor
    private func webView(in view: UIView) -> WKWebView? {
        for sub in view.subviews {
            if let webView = sub as? WKWebView { return webView }
            if let found = webView(in: sub) { return found }
        }
        return nil
    }

    /// All text on the page, including an unpromoted stream tail.
    @MainActor
    private func pageText(in window: UIWindow) -> String? {
        guard let webView = webView(in: window) else { return nil }
        let done = expectation(description: "text")
        var result: String?
        webView.evaluateJavaScript(
            "['content', 'stream-tail'].map(id => document.getElementById(id).textContent).join(' ').replace(/\\s+/g, ' ').trim()"
        ) { value, _ in
            result = value as? String
            done.fulfill()
        }
        wait(for: [done], timeout: 10)
        return result
    }

    /// `#content`'s paragraphs, in order.
    @MainActor
    private func paragraphs(in window: UIWindow) -> [String]? {
        guard let webView = webView(in: window) else { return nil }
        let done = expectation(description: "paragraphs")
        var result: [String]?
        webView.evaluateJavaScript(
            "Array.from(document.querySelectorAll('#content p')).map(p => p.textContent.trim())"
        ) { value, _ in
            result = value as? [String]
            done.fulfill()
        }
        wait(for: [done], timeout: 10)
        return result
    }

    // MARK: - New markdown for the same row

    @MainActor
    func testOnePassModeRendersNewMarkdownForTheSameRow() {
        let row = Row(key: "change-static", text: "Alpha", animation: AnimationConfiguration())
        let window = makeWindow(Harness(row: row))
        defer { window.isHidden = true }
        XCTAssertTrue(spin(window) { paragraphs(in: window) == ["Alpha"] }, "first render")

        XCTAssertTrue(spin(window, timeout: 5) { row.completions.count == 1 })

        row.text = "Beta"
        XCTAssertTrue(spin(window, timeout: 10) { paragraphs(in: window) == ["Beta"] },
                      "got \(String(describing: paragraphs(in: window)))")
        XCTAssertTrue(spin(window, timeout: 5) { row.completions.count == 2 }, "the edit completes too")
        XCTAssertTrue(row.completions.last?.contains("Beta") == true, "\(row.completions)")
    }

    @MainActor
    func testChunkModeRendersNewMarkdownForTheSameRow() {
        let row = Row(key: "change-chunk", text: "One\n\nTwo",
                      animation: AnimationConfiguration(isEnabled: true, chunkRenderingDuration: 0.05, mode: .chunk))
        let window = makeWindow(Harness(row: row))
        defer { window.isHidden = true }
        XCTAssertTrue(spin(window) { paragraphs(in: window) == ["One", "Two"] }, "first render")

        row.text = "Three\n\nFour\n\nFive"
        XCTAssertTrue(spin(window, timeout: 10) { paragraphs(in: window) == ["Three", "Four", "Five"] },
                      "got \(String(describing: paragraphs(in: window)))")
    }

    /// The last token and the end of the stream often arrive in one update.
    @MainActor
    func testStreamEndInTheSameUpdateAsTheLastTokenKeepsThatToken() {
        let row = Row(key: "stream-end", text: "Hello",
                      animation: AnimationConfiguration(isEnabled: true, mode: .token))
        let window = makeWindow(Harness(row: row))
        defer { window.isHidden = true }
        XCTAssertTrue(spin(window) { pageText(in: window) == "Hello" }, "first token")

        row.text = "Hello world, done."
        row.isComplete = true
        XCTAssertTrue(spin(window, timeout: 10) { row.completions == ["Hello world, done."] }, "\(row.completions)")
        XCTAssertTrue(spin(window, timeout: 5) { paragraphs(in: window) == ["Hello world, done."] },
                      "got \(String(describing: paragraphs(in: window)))")
    }

    // MARK: - Scroll away and back

    @MainActor
    func testChunkReplyScrolledBackInIsNotPaintedTwice() {
        let row = Row(key: "remount-chunk", text: "One\n\nTwo",
                      animation: AnimationConfiguration(isEnabled: true, chunkRenderingDuration: 0.05, mode: .chunk))
        let window = makeWindow(Harness(row: row))
        defer { window.isHidden = true }
        XCTAssertTrue(spin(window) { paragraphs(in: window) == ["One", "Two"] }, "first render")

        row.isVisible = false
        XCTAssertTrue(spin(window, timeout: 10) { webView(in: window) == nil }, "the row goes away")
        row.isVisible = true
        XCTAssertTrue(spin(window, timeout: 10) { webView(in: window) != nil }, "the row comes back")
        spin(window, timeout: 1.0) { false } // a replay would append within a few ticks

        XCTAssertEqual(paragraphs(in: window), ["One", "Two"])
    }
}
