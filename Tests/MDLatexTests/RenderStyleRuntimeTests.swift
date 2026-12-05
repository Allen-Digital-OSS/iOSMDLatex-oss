import XCTest
import WebKit
@testable import MDLatex

/// End-to-end guards for the template in a real WKWebView: the sanitizer
/// keeping skin classes out of reply HTML, image handler binding,
/// and the cascade order that lets a theme's font-family win over the
/// template's base rule.
final class RenderStyleRuntimeTests: XCTestCase {

    // MARK: - Harness

    private final class NavigationSpy: NSObject, WKNavigationDelegate {
        var onFinish: (() -> Void)?
        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            onFinish?()
            onFinish = nil
        }
    }

    /// Counts `imageTapped` bridge messages so listener duplication is observable.
    private final class TapCounter: NSObject, WKScriptMessageHandler {
        var count = 0
        func userContentController(_ userContentController: WKUserContentController,
                                   didReceive message: WKScriptMessage) {
            if message.name == "imageTapped" { count += 1 }
        }
    }

    @MainActor
    private func loadSkeleton(style: RenderStyle = .standard, styles: String,
                              handler: WKScriptMessageHandler? = nil) -> WKWebView {
        let html = MarkdownLatexView.assembleTemplate(
            raw: MarkdownLatexView.rawKatexTemplate,
            styles: styles,
            nonce: MarkdownLatexView.makeCSPNonce(),
            style: style
        )
        let config = WKWebViewConfiguration()
        if let handler {
            config.userContentController.add(handler, name: "imageTapped")
        }
        let webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 320, height: 480), configuration: config)
        let delegate = NavigationSpy()
        webView.navigationDelegate = delegate
        let finished = expectation(description: "skeleton didFinish")
        delegate.onFinish = { finished.fulfill() }
        webView.loadHTMLString(html, baseURL: MarkdownLatexView.resourceBaseURL)
        wait(for: [finished], timeout: 30)
        objc_setAssociatedObject(webView, "spy", delegate, .OBJC_ASSOCIATION_RETAIN)
        return webView
    }

    @MainActor
    private func run(_ js: String, in webView: WKWebView) -> Any? {
        let done = expectation(description: "js")
        var result: Any?
        var failure: Error?
        webView.callAsyncJavaScript(js, arguments: [:], in: nil, in: .page) { outcome in
            switch outcome {
            case .success(let value): result = value
            case .failure(let error): failure = error
            }
            done.fulfill()
        }
        wait(for: [done], timeout: 15)
        XCTAssertNil(failure, "JS failed: \(String(describing: failure))")
        return result
    }

    // MARK: - Sanitizer

    @MainActor
    func testReplyHTMLKeepsOnlyCodeLanguageClasses() {
        let paper = RenderStyle.make("paper", css: "body.paper .mdl-page { color: red; }")
        let webView = loadSkeleton(style: paper, styles: "body { font-size: 16px; }")
        let classes = run("""
        renderAllContent(`<div class="paper mdl-page lead">fake card</div><code class="language-swift">x</code>`);
        return [document.querySelector('#content > div').className,
                document.querySelector('#content code').className].join('|');
        """, in: webView) as? String
        XCTAssertEqual(classes, "|language-swift",
                       "reply HTML keeps only Down's language-* class, so it can't borrow skin classes")
    }

    // MARK: - Image handlers bind once

    @MainActor
    func testImageHandlersAreBoundOncePerElement() {
        let counter = TapCounter()
        let webView = loadSkeleton(styles: "body { font-size: 16px; }", handler: counter)
        let svg = "data:image/svg+xml;utf8,%3Csvg xmlns='http://www.w3.org/2000/svg' width='20' height='20'%3E%3C/svg%3E"
        _ = run("""
        renderAllContent(`<p><img src="\(svg)" alt="x"></p>`);
        // Streaming re-scans the whole document after every committed block.
        for (let i = 0; i < 5; i++) setupImageLoadHandlers();
        const img = document.querySelector('img');
        img.dispatchEvent(new MouseEvent('click', { bubbles: true }));
        await new Promise(r => setTimeout(r, 50));
        return img.dataset.mdlBound;
        """, in: webView)
        XCTAssertEqual(counter.count, 1, "one tap must post exactly one imageTapped message despite repeated handler setup")
    }

    // MARK: - Cascade order

    @MainActor
    func testThemeFontFamilyWinsOverTemplateBaseRuleInStandardStyle() {
        // The base stylesheet declares its own `body { font-family }`; the
        // theme rule is injected later in <head> and must win.
        let webView = loadSkeleton(styles: "body { font-family: 'ThemeFace'; font-size: 16px; }")
        let family = run("return getComputedStyle(document.body).fontFamily;", in: webView) as? String
        XCTAssertTrue(family?.contains("ThemeFace") == true, "computed body font was \(family ?? "nil")")
    }

    // MARK: - Chunk path

    func testChunkPathCallsPostRenderHooks() {
        // The legacy `.chunk` sink builds its JS in Swift; it must run the
        // same skin + image hooks as the template's own sinks.
        let source = try? String(contentsOf: URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/MDLatex/WithAnimation/MarkdownLatexView+WithAnimation.swift"),
            encoding: .utf8)
        XCTAssertNotNil(source)
        XCTAssertTrue(source?.contains("afterRender(div)") == true)
        XCTAssertTrue(source?.contains("setupImageLoadHandlers()") == true)
    }
}
