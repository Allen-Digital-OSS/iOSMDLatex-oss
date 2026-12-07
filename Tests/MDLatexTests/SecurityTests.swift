//
//  SecurityTests.swift
//  MDLatexTests
//
//  Rendered content is untrusted (chat or model output). These tests run
//  hostile input through the real template in a real WKWebView and check
//  each layer on its own: the sanitizer, the CSP behind it, the navigation
//  policy, KaTeX's limits, and the values that reach the host
//  (image-tap URLs, heights, CSS strings).
//

import XCTest
import WebKit
@testable import MDLatex

@MainActor
final class SecurityTests: XCTestCase {

    // MARK: - Helpers

    private var windows: [UIWindow] = []

    override func tearDown() {
        windows.forEach { $0.isHidden = true }
        windows.removeAll()
        super.tearDown()
    }

    private func loadSkeleton(allowsRemoteImages: Bool = true) -> WKWebView {
        let html = MarkdownLatexView.assembleTemplate(
            raw: MarkdownLatexView.rawKatexTemplate,
            styles: "body { font-size: 16px; }",
            nonce: MarkdownLatexView.makeCSPNonce(),
            allowsRemoteImages: allowsRemoteImages
        )
        let webView = WebViewPool.makeWebView()
        webView.frame = CGRect(x: 0, y: 0, width: 360, height: 640)
        // On screen, as a rendered reply is. WebKit throttles timers in a
        // web view outside any window (to about once a second on iOS 26).
        let window = UIWindow(frame: webView.frame)
        window.addSubview(webView)
        window.isHidden = false
        windows.append(window)
        load(html, into: webView)
        return webView
    }

    /// Runs an async JS body with `arguments` bound as locals.
    private func run(_ js: String, arguments: [String: Any] = [:], in webView: WKWebView,
                     file: StaticString = #filePath, line: UInt = #line) -> Any? {
        let done = expectation(description: "js")
        var result: Any?
        webView.callAsyncJS(js, arguments: arguments) { outcome in
            switch outcome {
            case .success(let value): result = value
            case .failure(let error): XCTFail("JS failed: \(error)", file: file, line: line)
            }
            done.fulfill()
        }
        wait(for: [done], timeout: webKitTimeout)
        return result
    }

    // MARK: - Sanitizer

    /// Markup that tries to run script, navigate, fake UI or clobber the
    /// page's own globals. None of it may survive into `#content`.
    private let hostileCorpus: [String] = [
        #"<img src=x onerror="window.__pwn='onerror'">"#,
        #"<a href="javascript:window.__pwn='href'">x</a>"#,
        #"<a href="jav&#x61;script:window.__pwn='entity'">x</a>"#,
        #"<a href="&#x01;javascript:window.__pwn='ctrl'">x</a>"#,
        #"<script>window.__pwn='script'</script>"#,
        #"<iframe srcdoc="<script>parent.__pwn='srcdoc'</script>"></iframe>"#,
        #"<meta http-equiv="refresh" content="0;url=about:blank#navigated">"#,
        #"<base href="https://example.com/">"#,
        #"<svg><a><set attributeName="href" to="javascript:window.__pwn='set'"/><text y="20">x</text></a></svg>"#,
        #"<svg><animate attributeName="href" values="javascript:window.__pwn='animate'"/></svg>"#,
        #"<math><a href="javascript:window.__pwn='mathml'">x</a></math>"#,
        #"<form><button formaction="javascript:window.__pwn='button'">go</button><input type="password"></form>"#,
        #"<img name="getElementById" src="data:,">"#,
        #"<img name="createTreeWalker" src="data:,">"#,
        #"<img name="body" src="data:,">"#,
        // Named controls shadow their form's own properties.
        #"<form><input name="tagName"><input name="attributes"><input name="parentNode"></form>"#,
        #"<div id="stream-tail">hijacked</div><div id="content">nested</div>"#,
        #"<div style="position:fixed;inset:0;background:red">overlay</div>"#,
        #"<details open ontoggle="window.__pwn='toggle'">x</details>"#
    ]

    func testHostileMarkupIsNeutralisedAndTheNextRenderStillWorks() {
        let webView = loadSkeleton()
        let result = run("""
        const failures = [];
        for (const payload of payloads) {
            renderAllContent(payload + '<p>after</p>');
            await new Promise(r => setTimeout(r, 30));
            const content = document.querySelector('#content');
            if (typeof document.getElementById !== 'function') failures.push('clobbered getElementById: ' + payload);
            if (typeof document.createTreeWalker !== 'function') failures.push('clobbered createTreeWalker: ' + payload);
            if (!content.textContent.includes('after')) failures.push('content lost: ' + payload);
            for (const el of content.querySelectorAll('*')) {
                for (const attr of el.attributes) {
                    const name = attr.name.toLowerCase();
                    if (name.startsWith('on') || name === 'id' || name === 'name' || name === 'formaction')
                        failures.push(name + ' kept: ' + payload);
                    if (/^\\s*javascript:/i.test(attr.value)) failures.push('javascript: URL kept: ' + payload);
                }
                const tag = el.tagName.toUpperCase();
                if (['SCRIPT', 'IFRAME', 'META', 'BASE', 'FORM', 'BUTTON', 'INPUT', 'SET', 'ANIMATE'].includes(tag))
                    failures.push(tag + ' kept: ' + payload);
                if (/position\\s*:\\s*fixed/i.test(el.getAttribute('style') || '')) failures.push('fixed overlay kept: ' + payload);
            }
            // SVG and MathML anchors have no click(); dispatch the event instead.
            for (const a of content.querySelectorAll('a')) a.dispatchEvent(new MouseEvent('click', { bubbles: true, cancelable: true }));
        }
        await new Promise(r => setTimeout(r, 300));
        if (window.__pwn) failures.push('script ran: ' + window.__pwn);
        if (document.querySelectorAll('#stream-tail').length !== 1) failures.push('duplicate #stream-tail');
        renderAllContent('<p>second render</p>');
        if (!document.querySelector('#content').textContent.includes('second render')) failures.push('second render failed');
        return failures;
        """, arguments: ["payloads": hostileCorpus], in: webView) as? [String]
        XCTAssertEqual(result, [], "\(result ?? [])")
    }

    /// The CSP is the backstop: with the sanitizer bypassed entirely, injected
    /// handlers and `javascript:` URLs still don't run.
    func testCSPBlocksScriptEvenWhenTheSanitizerIsBypassed() {
        let webView = loadSkeleton()
        let ran = run("""
        const content = document.querySelector('#content');
        content.insertAdjacentHTML('beforeend', '<img src="x" onerror="window.__pwn=1">');
        content.insertAdjacentHTML('beforeend', '<a href="javascript:window.__pwn=2">x</a>');
        content.querySelector('a[href^=javascript]').click();
        const s = document.createElement('script');
        s.textContent = 'window.__pwn = 3';
        document.body.appendChild(s);
        await new Promise(r => setTimeout(r, 300));
        return window.__pwn === undefined;
        """, in: webView) as? Bool
        XCTAssertEqual(ran, true, "CSP must refuse every script that doesn't carry the nonce")
    }

    // MARK: - Remote images

    func testRemoteImagesAreRefusedWhenDisabled() throws {
        let html = MarkdownLatexView.assembleTemplate(
            raw: MarkdownLatexView.rawKatexTemplate, styles: "", nonce: "n", allowsRemoteImages: false)
        let csp = try XCTUnwrap(html.range(of: #"img-src [^;\n]*;"#, options: .regularExpression).map { String(html[$0]) })
        XCTAssertFalse(csp.contains("https:"), csp)
        XCTAssertTrue(csp.contains("data:"), csp)
        XCTAssertFalse(html.contains("__IMG_SRC_REMOTE__"))

        let allowed = MarkdownLatexView.assembleTemplate(
            raw: MarkdownLatexView.rawKatexTemplate, styles: "", nonce: "n")
        XCTAssertTrue(allowed.contains("img-src https: data:"), "remote images stay on by default")
    }

    func testRemoteImagesFlagChangesTheTemplateSignature() {
        XCTAssertNotEqual(ThemeConfiguration().templateSignature,
                          ThemeConfiguration(allowsRemoteImages: false).templateSignature)
        XCTAssertFalse(ThemeConfiguration().with(style: .standard).allowsRemoteImages == false)
        XCTAssertFalse(ThemeConfiguration(allowsRemoteImages: false).with(style: .standard).allowsRemoteImages)
    }

    // MARK: - Values that reach the host

    func testOnlyHTTPSAndDataImagesReachOnImageTapped() {
        let tappable = RendererWebView.Coordinator.isTappableImageURL
        XCTAssertTrue(tappable("https://example.com/a.png"))
        XCTAssertTrue(tappable("data:image/png;base64,AA=="))
        for url in ["tel:123", "file:///etc/hosts", "myapp://pay?x=1", "javascript:alert(1)",
                    "http://example.com/a.png", "data:text/html,<b>x</b>", "", "not a url"] {
            XCTAssertFalse(tappable(url), url)
        }
    }

    func testReportedHeightIsCapped() {
        var gate = HeightGate()
        gate.open()
        let huge = gate.filter(HeightReport(height: 5_000_000, generation: 1, settled: true), current: 0, floor: 0)
        XCTAssertEqual(huge, HeightGate.maxHeight)
        XCTAssertNil(gate.filter(HeightReport(height: .nan, generation: 2, settled: true), current: 0, floor: 0))
        XCTAssertNil(gate.filter(HeightReport(height: .infinity, generation: 3, settled: true), current: 0, floor: 0))
    }

    func testKaTeXCapsUserSpecifiedSizes() {
        let webView = loadSkeleton()
        let height = run(#"""
        renderAllContent(String.raw`<p>\(\rule{1em}{40000em}\)</p>`);
        await new Promise(r => setTimeout(r, 50));
        return document.querySelector('#content').scrollHeight;
        """#, in: webView) as? Double
        XCTAssertNotNil(height)
        XCTAssertLessThan(height ?? .infinity, 5_000, "maxSize must cap \\rule at 100em")
    }

    func testFontFamilyCannotBreakOutOfItsCSSString() {
        let hostile = "X\\'; } body { display:none } p { a:'\n</style>"
        let escaped = MarkdownLatexView.cssStringContent(hostile)
        XCTAssertFalse(escaped.contains("\n"))
        XCTAssertFalse(escaped.contains("</"))
        // Every quote is escaped by exactly one (odd count of) backslash.
        var backslashes = 0
        for ch in escaped {
            if ch == "'" { XCTAssertEqual(backslashes % 2, 1, escaped) }
            backslashes = ch == "\\" ? backslashes + 1 : 0
        }
    }

    // MARK: - Math round trip in the page

    func testMathWithAngleBracketsRendersAsOneFormula() {
        let webView = loadSkeleton()
        defer { MarkdownLatexViewModelStore.shared.reset() }
        let html = MarkdownLatexView(markdownContent: "x", cellKey: "security-math")
            .convertMarkdownToHTML("Solve \\(0<x<1\\) and \\(a > b \\& c\\) then stop.")
        let result = run("""
        renderAllContent(html);
        await new Promise(r => setTimeout(r, 50));
        const content = document.querySelector('#content');
        return { katex: content.querySelectorAll('.katex').length, text: content.textContent.trim() };
        """, arguments: ["html": html], in: webView) as? [String: Any]
        XCTAssertEqual(result?["katex"] as? Int, 2, "\(String(describing: result))")
        XCTAssertTrue((result?["text"] as? String)?.hasSuffix("then stop.") == true, "\(String(describing: result))")
    }
}
