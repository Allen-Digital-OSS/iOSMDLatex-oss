import XCTest
import WebKit
@testable import MDLatex

/// Wide content in the standard template: a display equation wider than the
/// view must scroll inside its own block, and a table must not break words
/// in the middle (`Discriminan|t`). Measured in a real WKWebView at phone width.
final class WideContentTests: XCTestCase {

    // MARK: - Harness

    private final class NavigationSpy: NSObject, WKNavigationDelegate {
        var onFinish: (() -> Void)?
        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            onFinish?()
            onFinish = nil
        }
    }

    @MainActor
    private func load() -> WKWebView {
        let html = MarkdownLatexView.assembleTemplate(
            raw: MarkdownLatexView.rawKatexTemplate,
            styles: "body { font-size: 14px; }",
            nonce: MarkdownLatexView.makeCSPNonce()
        )
        let webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 320, height: 640))
        let spy = NavigationSpy()
        webView.navigationDelegate = spy
        let finished = expectation(description: "skeleton didFinish")
        spy.onFinish = { finished.fulfill() }
        webView.loadHTMLString(html, baseURL: MarkdownLatexView.resourceBaseURL)
        wait(for: [finished], timeout: 30)
        objc_setAssociatedObject(webView, "spy", spy, .OBJC_ASSOCIATION_RETAIN)
        return webView
    }

    @MainActor
    private func run(_ js: String, in webView: WKWebView) -> [String: Any] {
        let done = expectation(description: "js")
        var result: [String: Any] = [:]
        webView.callAsyncJavaScript(js, arguments: [:], in: nil, in: .page) { outcome in
            if case .success(let value) = outcome { result = value as? [String: Any] ?? [:] }
            if case .failure(let error) = outcome { XCTFail("JS failed: \(error)") }
            done.fulfill()
        }
        wait(for: [done], timeout: 15)
        return result
    }

    /// Renders a wide display equation and a 3-column table, then reports
    /// whether the equation scrolls and how the long header word lays out.
    private let probe = #"""
    renderAllContent(String.raw`<p>Lead.</p>
    <p>\[ \int_0^{\pi} \left( \sin^2 x + \cos^2 x + \frac{\tan x}{1 + \tan^2 x} + e^{-x^2} \right) dx \approx \pi + 0.886 \]</p>
    <table><thead><tr><th>Case</th><th data-t="word">Discriminant</th><th>Roots</th></tr></thead>
    <tbody><tr><td>\(D > 0\)</td><td>positive</td><td>two real, distinct</td></tr></tbody></table>`);
    // The inline-block `.katex` inside `.katex-display` is the scroller.
    const d = document.querySelector('.katex-display > .katex');
    d.scrollLeft = 80;
    const rows = document.querySelector('table').querySelectorAll('tr');
    const headCells = rows[0].children, bodyCells = rows[1].children;
    const aligned = Array.from(headCells).every((c, i) =>
      Math.abs(c.getBoundingClientRect().left - bodyCells[i].getBoundingClientRect().left) < 1);
    const range = document.createRange();
    range.selectNodeContents(document.querySelector("[data-t=word]"));
    const lines = new Set(Array.from(range.getClientRects()).map(r => Math.round(r.top))).size;
    return { scrolled: d.scrollLeft, headerLines: lines, columnsAligned: aligned };
    """#

    // MARK: - Tests

    /// The template's fixed-layout table keeps columns aligned and words whole.
    @MainActor
    func testTableKeepsColumnsAlignedAndWordsWhole() {
        let r = run(probe, in: load())

        XCTAssertEqual(r["columnsAligned"] as? Bool, true, "\(r)")
        XCTAssertEqual(r["headerLines"] as? Int, 1, "\(r)")
    }

    @MainActor
    func testWideDisplayMathScrollsInsideItsBlock() {
        let r = run(probe, in: load())

        XCTAssertGreaterThan(r["scrolled"] as? Int ?? 0, 0, "equation block must scroll sideways: \(r)")
    }
}
