//
//  InlineMathBaselineTests.swift
//  MDLatexTests
//
//  Inline math in chat replies sat above the text: `.katex` was an
//  `inline-block` with `overflow-x: auto`, and such a box takes its bottom
//  edge as its baseline. The standard template now lays it out inline.
//

import XCTest
import WebKit
@testable import MDLatex

final class InlineMathBaselineTests: XCTestCase {

    // MARK: - Inline math baseline (real WKWebView, standard style)

    private final class NavigationSpy: NSObject, WKNavigationDelegate {
        var onFinish: (() -> Void)?
        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            onFinish?()
            onFinish = nil
        }
    }

    @MainActor
    private func loadStandardTemplate() -> WKWebView {
        let html = MarkdownLatexView.assembleTemplate(
            raw: MarkdownLatexView.rawKatexTemplate,
            styles: "body { font-size: 16px; }",
            nonce: MarkdownLatexView.makeCSPNonce(),
            style: .standard
        )
        let webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 360, height: 640))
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

    /// A zero-height inline-block marker in the text sits on the line's
    /// baseline (its top edge is the baseline). A fraction's denominator
    /// must hang below that baseline; with the old CSS the whole formula's
    /// bottom edge was pinned to it.
    private let baselineProbe = #"""
    renderAllContent(String.raw`<p data-t="line">Ratio \(\frac{k_{35}}{k_{34}} > 1\) holds.</p>`);
    const line = document.querySelector("[data-t=line]");
    const katexEl = line.querySelector('.katex');
    const marker = document.createElement('span');
    marker.style.cssText = 'display:inline-block;width:0;height:0;';
    katexEl.parentNode.insertBefore(marker, katexEl);
    const baseline = marker.getBoundingClientRect().top;
    const bases = Array.from(katexEl.querySelectorAll('.katex-html > .base'));
    const mathBottom = Math.max(...bases.map(b => b.getBoundingClientRect().bottom));
    return {
      display: getComputedStyle(katexEl).display,
      overflowX: getComputedStyle(katexEl).overflowX,
      depthBelowBaseline: mathBottom - baseline
    };
    """#

    @MainActor
    func testStandard_inlineMathSitsOnTheTextBaseline() {
        let r = run(baselineProbe, in: loadStandardTemplate())

        XCTAssertEqual(r["display"] as? String, "inline", "\(r)")
        XCTAssertEqual(r["overflowX"] as? String, "visible", "\(r)")
        let depth = (r["depthBelowBaseline"] as? Double) ?? 0
        XCTAssertGreaterThan(depth, 3, "the denominator must hang below the text baseline: \(r)")
    }
}
