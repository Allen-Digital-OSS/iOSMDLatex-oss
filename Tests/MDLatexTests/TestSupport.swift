import SwiftUI
import XCTest
import WebKit
@testable import MDLatex

/// Whether a page has loaded in this test process yet (see `load(_:into:)`).
@MainActor private var webKitIsWarm = false

extension WKWebView {
    /// `callAsyncJavaScript` through its Objective-C entry point. The Swift
    /// `Result` form lives in the WebKit Swift overlay (`libswiftWebKit`),
    /// which iOS 17 and 18 simulator runtimes don't ship: a test bundle that
    /// uses it doesn't even load there.
    func callAsyncJS(_ body: String, arguments: [String: Any] = [:],
                     completion: @escaping (Result<Any?, Error>) -> Void) {
        __callAsyncJavaScript(body, arguments: arguments, inFrame: nil, in: .page) { value, error in
            if let error { completion(.failure(error)) } else { completion(.success(value)) }
        }
    }
}

extension RenderStyle {
    /// A skin built in code for a test; a throw fails the test.
    static func make(_ name: String, css: String, script: String? = nil, resourceBundle: Bundle? = nil,
                     file: StaticString = #filePath, line: UInt = #line) -> RenderStyle {
        do {
            return try RenderStyle(name: name, css: css, script: script, resourceBundle: resourceBundle)
        } catch {
            XCTFail("RenderStyle(name: \(name)) threw \(error)", file: file, line: line)
            return .standard
        }
    }

    /// The sample skin in `Fixtures/` (testskin.css + testskin.js + dot.png + testskin-face.ttf).
    static func testSkin(file: StaticString = #filePath, line: UInt = #line) -> RenderStyle {
        do {
            return try RenderStyle.skin(named: "testskin", in: .module)
        } catch {
            XCTFail("Fixtures/testskin.css must load: \(error)", file: file, line: line)
            return .standard
        }
    }
}

/// A store and pool of their own, so a test never drains or fills the
/// shared ones (and never observes memory warnings meant for others).
func makeIsolatedStore(capacity: Int = 12, poolSize: Int = 3) -> MarkdownLatexViewModelStore {
    let store = MarkdownLatexViewModelStore(
        pool: WebViewPool(maxPoolSize: poolSize, observesMemoryWarnings: false),
        observesMemoryWarnings: false
    )
    store.capacity = capacity
    return store
}

/// Fake pool owner that records hand-overs.
final class FakeOwner: WebViewOwner {
    private(set) var adopted: [WKWebView] = []
    func adoptWebView(_ webView: WKWebView) { adopted.append(webView) }
}

extension XCTestCase {

    /// Spins the main run loop until `condition` holds or `timeout` passes.
    @MainActor
    @discardableResult
    func spin(timeout: TimeInterval = 30, until condition: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() {
            if Date() > deadline { return false }
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        }
        return true
    }

    /// Spins the main run loop for `seconds`.
    @MainActor
    func pause(_ seconds: TimeInterval) {
        RunLoop.main.run(until: Date().addingTimeInterval(seconds))
    }

    /// Loads `html` (against MDLatex's bundle, like the renderer) into
    /// `webView` and waits for `didFinish`.
    @MainActor
    func load(_ html: String, into webView: WKWebView) {
        let spy = FinishSpy()
        webView.navigationDelegate = spy
        let finished = expectation(description: "didFinish")
        spy.onFinish = { finished.fulfill() }
        webView.loadHTMLString(html, baseURL: MarkdownLatexView.resourceBaseURL)
        // The first page in a test run also starts WebKit's processes, which
        // can take over 30 s on a cold CI simulator.
        wait(for: [finished], timeout: webKitIsWarm ? 30 : 120)
        webKitIsWarm = true
        webView.navigationDelegate = nil
    }

    /// Runs an async JS function body (may `await`) and returns its value.
    @MainActor
    func callAsync(_ js: String, in webView: WKWebView,
                   file: StaticString = #filePath, line: UInt = #line) -> Any? {
        let done = expectation(description: "js")
        var result: Any?
        webView.callAsyncJS(js, arguments: [:]) { outcome in
            switch outcome {
            case .success(let value): result = value
            case .failure(let error): XCTFail("JS failed: \(error)", file: file, line: line)
            }
            done.fulfill()
        }
        wait(for: [done], timeout: 20)
        return result
    }

    /// Every view of type `T` under `view`.
    func descendants<T: UIView>(of view: UIView, as type: T.Type) -> [T] {
        view.subviews.flatMap { sub -> [T] in
            (sub as? T).map { [$0] + descendants(of: sub, as: type) } ?? descendants(of: sub, as: type)
        }
    }
}

final class FinishSpy: NSObject, WKNavigationDelegate {
    var onFinish: (() -> Void)?
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        onFinish?()
        onFinish = nil
    }
}

/// Records `contentHeight` posts.
final class HeightRecorder: NSObject, WKScriptMessageHandler {
    private(set) var reports: [HeightReport] = []
    func userContentController(_ userContentController: WKUserContentController,
                               didReceive message: WKScriptMessage) {
        if message.name == "contentHeight", let report = HeightReport(messageBody: message.body) {
            reports.append(report)
        }
    }
}
