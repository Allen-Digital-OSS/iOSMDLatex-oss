import XCTest
import WebKit
@testable import MDLatex

/// Links in a rendered reply don't navigate: the reply stays on its own page.
@MainActor
final class LinkNavigationTests: XCTestCase {

    private let theme = ThemeConfiguration()

    private typealias Coordinator = RendererWebView.Coordinator

    func testOnlyTheRenderersOwnLoadsAreAllowed() throws {
        let skeleton = try XCTUnwrap(MarkdownLatexView.resourceBaseURL)
        let blank = URL(string: "about:blank")
        XCTAssertEqual(Coordinator.policy(for: .other, url: skeleton, isMainFrame: true), .allow)
        XCTAssertEqual(Coordinator.policy(for: .reload, url: skeleton, isMainFrame: true), .allow)
        XCTAssertEqual(Coordinator.policy(for: .other, url: blank, isMainFrame: true), .allow, "the pool's cleanup load")
    }

    func testEveryOtherNavigationIsCancelled() throws {
        let skeleton = try XCTUnwrap(MarkdownLatexView.resourceBaseURL)
        let remote = URL(string: "https://example.com/elsewhere")
        for type in [WKNavigationType.linkActivated, .formSubmitted, .formResubmitted, .backForward] {
            XCTAssertEqual(Coordinator.policy(for: type, url: skeleton, isMainFrame: true), .cancel, "\(type.rawValue)")
        }
        // `.other` is also what a meta refresh or a script-set location is.
        XCTAssertEqual(Coordinator.policy(for: .other, url: remote, isMainFrame: true), .cancel)
        XCTAssertEqual(Coordinator.policy(for: .other, url: URL(string: "about:blank#navigated"), isMainFrame: true), .cancel)
        XCTAssertEqual(Coordinator.policy(for: .other, url: URL(fileURLWithPath: "/etc/hosts"), isMainFrame: true), .cancel)
        XCTAssertEqual(Coordinator.policy(for: .other, url: skeleton.appendingPathComponent("KatexAssets"), isMainFrame: true), .cancel)
        XCTAssertEqual(Coordinator.policy(for: .other, url: nil, isMainFrame: true), .cancel)
        // Sub-frames and new windows never load.
        XCTAssertEqual(Coordinator.policy(for: .other, url: skeleton, isMainFrame: false), .cancel)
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
        renderAllContent('<p><a href="https://example.com/elsewhere">a link</a></p>');
        document.querySelector('#content a').click();
        """, in: webView)
        pause(1.0)

        XCTAssertEqual(webView.url, pageURL, "the reply stays on its own page")
        XCTAssertEqual(callAsync("return typeof renderAllContent;", in: webView) as? String, "function")
        coordinator.detach()
    }
}
