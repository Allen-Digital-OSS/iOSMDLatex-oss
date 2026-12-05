//
//  WebViewReadinessTests.swift
//  MDLatexTests
//
//  `WebView.Coordinator` may only report ready (`onWebViewReady`, which
//  injects the reply) once its own skeleton has loaded. A pooled WebView
//  is cleaned with an empty-page load when it is recycled and handed out
//  again last-in-first-out, so its next owner can receive that cleanup's
//  `didFinish`. Treating it as the skeleton injected into a blank page
//  (`ReferenceError: renderAllContent`) and left the reply empty.
//

import XCTest
import WebKit
import struct SwiftUI.Binding
@testable import MDLatex

@MainActor
final class WebViewReadinessTests: XCTestCase {

    // MARK: - Harness

    private final class Probe {
        var ready = 0
    }

    private var pool: WebViewPool!

    override func setUp() async throws {
        pool = WebViewPool(maxPoolSize: 3, observesMemoryWarnings: false)
    }

    private func makeCoordinator(for webView: WKWebView, probe: Probe) -> RendererWebView.Coordinator {
        let html = MarkdownLatexView.assembleTemplate(
            raw: MarkdownLatexView.rawKatexTemplate, styles: "body { font-size: 16px; }",
            nonce: MarkdownLatexView.makeCSPNonce())
        let coordinator = RendererWebView.Coordinator(RendererWebView(
            htmlContent: html, isWebViewLoaded: false, templateSignature: "sig",
            loadedTemplateSignature: .constant(""), isAnimationEnabled: false, themeConfig: ThemeConfiguration(),
            webViewRef: webView, pool: pool, mount: nil, contentHeight: .constant(0), seededHeight: 0,
            onWebViewReady: { probe.ready += 1 }))
        coordinator.container = WebViewContainer()
        return coordinator
    }

    private func evaluateString(_ js: String, in webView: WKWebView) -> String? {
        var value: String?
        var done = false
        webView.evaluateJavaScript(js) { result, _ in
            value = result as? String
            done = true
        }
        spin(timeout: 10) { done }
        return value
    }

    // MARK: - Tests

    func testAFinishForALoadItDidNotStartDoesNotMarkReady() throws {
        let webView = pool.getWebView()
        let probe = Probe()
        let coordinator = makeCoordinator(for: webView, probe: probe)
        coordinator.attach(webView) // issues the skeleton load on the next main-queue turn

        // e.g. the pool's cleanup of the WebView's previous owner.
        let foreign = try XCTUnwrap(WKWebView().loadHTMLString("", baseURL: nil))
        coordinator.webView(webView, didFinish: foreign)
        coordinator.webView(webView, didFinish: nil)
        XCTAssertFalse(coordinator.isWebViewReady, "a load this renderer did not start must not count as the skeleton")
        XCTAssertEqual(probe.ready, 0)

        XCTAssertTrue(spin { probe.ready == 1 }, "the skeleton's own finish makes the page ready")
        XCTAssertEqual(evaluateString("typeof renderAllContent", in: webView), "function")
    }

    func testRecycledWebViewIsReadyOnlyOnItsOwnSkeleton() {
        // A previous owner used the WebView, then gave it back to the pool,
        // which starts the cleanup load.
        let used = pool.getWebView()
        load("<html><body>previous reply</body></html>", into: used)
        pool.returnWebView(used)

        let webView = pool.getWebView()
        XCTAssertTrue(webView === used, "the pool hands back the most recently returned WebView")
        let probe = Probe()
        let coordinator = makeCoordinator(for: webView, probe: probe)
        coordinator.attach(webView)

        XCTAssertTrue(spin { probe.ready >= 1 }, "skeleton must load")
        pause(0.3) // any late finish has arrived by now
        XCTAssertEqual(probe.ready, 1)
        XCTAssertEqual(evaluateString("typeof renderAllContent", in: webView), "function",
                       "ready fires on the page that defines the renderer")
    }

    func testReloadAfterContentProcessTerminationMarksReady() {
        let webView = pool.getWebView()
        let probe = Probe()
        let coordinator = makeCoordinator(for: webView, probe: probe)
        coordinator.attach(webView)
        XCTAssertTrue(spin { probe.ready == 1 }, "skeleton must load")

        // WebKit killed the content process: the coordinator reloads its
        // skeleton itself, and that load must still count.
        var resets = 0
        coordinator.parent.onSkeletonReset = { resets += 1 }
        coordinator.webViewWebContentProcessDidTerminate(webView)
        XCTAssertFalse(coordinator.isWebViewReady)
        XCTAssertTrue(spin { probe.ready == 2 }, "the reload makes the page ready again")
        XCTAssertEqual(resets, 1, "the owner drops its painted-content markers before the reload")
        XCTAssertEqual(evaluateString("typeof renderAllContent", in: webView), "function")
    }

    /// The row showing a WebView lets go while its skeleton is still
    /// loading: the row that adopts the WebView becomes ready on that load.
    func testAdoptingRowBecomesReadyOnTheHandedOverSkeletonLoad() throws {
        let webView = pool.getWebView()
        let firstProbe = Probe(), secondProbe = Probe()
        let first = makeCoordinator(for: webView, probe: firstProbe)
        let second = makeCoordinator(for: webView, probe: secondProbe)
        first.attach(webView)
        second.attach(webView) // current owner; its load replaces the first's

        XCTAssertTrue(spin { second.skeletonNavigation != nil }, "the second row's skeleton load must start")
        try XCTSkipIf(second.isWebViewReady, "the skeleton finished before the hand-over")
        second.detach()

        XCTAssertTrue(spin { firstProbe.ready == 1 }, "the adopting row must become ready")
        XCTAssertEqual(secondProbe.ready, 0)
        XCTAssertEqual(evaluateString("typeof renderAllContent", in: webView), "function")
    }
}
