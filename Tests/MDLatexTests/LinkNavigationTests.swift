import XCTest
import WebKit
@testable import MDLatex

/// Links in a rendered reply don't navigate: the reply stays on its own page.
@MainActor
final class LinkNavigationTests: XCTestCase {

    private let theme = ThemeConfiguration()

    func testOnlyTheRenderersOwnLoadsAreAllowed() {
        XCTAssertEqual(RendererWebView.Coordinator.policy(for: .other), .allow)
        XCTAssertEqual(RendererWebView.Coordinator.policy(for: .reload), .allow)
        XCTAssertEqual(RendererWebView.Coordinator.policy(for: .linkActivated), .cancel)
        XCTAssertEqual(RendererWebView.Coordinator.policy(for: .formSubmitted), .cancel)
        XCTAssertEqual(RendererWebView.Coordinator.policy(for: .formResubmitted), .cancel)
        XCTAssertEqual(RendererWebView.Coordinator.policy(for: .backForward), .cancel)
    }

    func testTappingALinkKeepsTheReplyOnItsPage() {
        let pool = WebViewPool(maxPoolSize: 3, observesMemoryWarnings: false)
        let webView = pool.getWebView()
        var ready = false
        let html = MarkdownLatexView.assembleTemplate(
            raw: MarkdownLatexView.rawKatexTemplate, styles: "", nonce: MarkdownLatexView.makeCSPNonce())
        let representable = RendererWebView(
            htmlContent: html, isWebViewLoaded: false, templateSignature: "sig",
            loadedTemplateSignature: .constant(""), isAnimationEnabled: false, themeConfig: theme,
            webViewRef: webView, pool: pool, mount: nil, contentHeight: .constant(0), seededHeight: 0,
            onWebViewReady: { ready = true })
        let coordinator = RendererWebView.Coordinator(representable)
        let container = WebViewContainer()
        coordinator.container = container
        coordinator.attach(webView)
        XCTAssertTrue(spin { ready }, "skeleton must load")
        let pageURL = webView.url

        _ = callAsync("""
        renderAllContent('<p><a id="link" href="https://example.com/elsewhere">a link</a></p>');
        document.getElementById('link').click();
        """, in: webView)
        pause(1.0)

        XCTAssertEqual(webView.url, pageURL, "the reply stays on its own page")
        XCTAssertEqual(callAsync("return typeof renderAllContent;", in: webView) as? String, "function")
        coordinator.detach()
    }
}
