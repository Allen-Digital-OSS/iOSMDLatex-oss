import SwiftUI
import XCTest
import WebKit
@testable import MDLatex

/// The store never drops a view model a row shows (H2), each `MDLatex.render`
/// without a cellKey gets its own WebView (H3), and a row letting go of a
/// WebView never breaks another row that shows it.
@MainActor
final class OwnershipTests: XCTestCase {

    private let theme = ThemeConfiguration(backgroundColor: .clear, fontColor: .black)

    // MARK: - Store (H2)

    func testStoreNeverEvictsMountedKeys() {
        let store = makeIsolatedStore(capacity: 1)
        let shown = store.viewModel(for: "shown")
        store.mount("shown", viewModel: shown)

        _ = store.viewModel(for: "b")
        _ = store.viewModel(for: "c")
        XCTAssertTrue(store.viewModel(for: "shown") === shown, "a mounted row's view model is never evicted")
        XCTAssertFalse(store.containsViewModel(for: "b"), "unmounted entries are evicted instead")

        store.unmount("shown")
        _ = store.viewModel(for: "d")
        XCTAssertFalse(store.containsViewModel(for: "shown"), "evictable again once unmounted")
    }

    func testResetKeepsMountedViewModelsUntilTheirRowLetsGo() {
        let store = makeIsolatedStore()
        let shown = store.viewModel(for: "shown")
        _ = store.viewModel(for: "idle")
        store.mount("shown", viewModel: shown)

        store.reset()
        XCTAssertTrue(store.viewModel(for: "shown") === shown, "reset() must not swap the WebView under a visible row")
        XCTAssertFalse(store.containsViewModel(for: "idle"))

        store.unmount("shown")
        XCTAssertFalse(store.containsViewModel(for: "shown"), "dropped when its row lets go")
    }

    func testMountReadoptsAViewModelEvictedBeforeItsRowMounted() {
        let store = makeIsolatedStore(capacity: 1)
        let early = store.viewModel(for: "early")
        _ = store.viewModel(for: "late")          // evicts "early" before it mounts
        XCTAssertFalse(store.containsViewModel(for: "early"))

        store.mount("early", viewModel: early)
        XCTAssertTrue(store.viewModel(for: "early") === early, "the next render must get the WebView the row shows")
    }

    func testOverlappingMountsAreCounted() {
        let store = makeIsolatedStore(capacity: 1)
        let vm = store.viewModel(for: "row")
        store.mount("row", viewModel: vm)
        store.mount("row", viewModel: vm)
        store.unmount("row")
        XCTAssertTrue(store.isMounted("row"))
        _ = store.viewModel(for: "other")
        XCTAssertTrue(store.viewModel(for: "row") === vm)
        store.unmount("row")
        XCTAssertFalse(store.isMounted("row"))
    }

    // MARK: - Representable ownership (H3)

    private final class Probe {
        var ready = 0
    }

    private func makeRepresentable(for webView: WKWebView, pool: WebViewPool, probe: Probe) -> RendererWebView {
        let html = MarkdownLatexView.assembleTemplate(
            raw: MarkdownLatexView.rawKatexTemplate, styles: "", nonce: MarkdownLatexView.makeCSPNonce())
        return RendererWebView(
            htmlContent: html, isWebViewLoaded: false, templateSignature: "sig",
            loadedTemplateSignature: .constant(""), isAnimationEnabled: false, themeConfig: theme,
            webViewRef: webView, pool: pool, mount: nil, contentHeight: .constant(0), seededHeight: 0,
            onWebViewReady: { probe.ready += 1 })
    }

    private func handlerInstalled(in webView: WKWebView) -> Bool {
        evaluateString("typeof window.webkit.messageHandlers.contentHeight", in: webView) == "object"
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

    /// Two rows share one WebView (UIKit can only show it in one). When the
    /// row that doesn't currently show it goes away, the other keeps its
    /// handlers, delegate and view; when the showing row goes away, the
    /// other adopts it.
    func testDismantlingOneOwnerDoesNotBreakTheOther() {
        let pool = WebViewPool(maxPoolSize: 3, observesMemoryWarnings: false)
        let webView = pool.getWebView()
        let probe = Probe()
        let first = RendererWebView.Coordinator(makeRepresentable(for: webView, pool: pool, probe: probe))
        let second = RendererWebView.Coordinator(makeRepresentable(for: webView, pool: pool, probe: probe))
        let firstContainer = WebViewContainer(), secondContainer = WebViewContainer()
        first.container = firstContainer
        second.container = secondContainer

        first.attach(webView)
        second.attach(webView)
        XCTAssertTrue(spin { probe.ready >= 1 }, "skeleton must load")
        XCTAssertTrue(secondContainer.hostedWebView === webView)

        // The non-current row goes away: nothing changes for the other.
        first.detach()
        XCTAssertTrue(webView.navigationDelegate === second)
        XCTAssertTrue(secondContainer.hostedWebView === webView)
        XCTAssertTrue(handlerInstalled(in: webView), "the remaining row's handlers survive")
        XCTAssertEqual(pool.ownerCount(of: webView), 1)

        // Re-attach the first, then let the current (first) row go: the
        // second row adopts the WebView back.
        first.attach(webView)
        XCTAssertTrue(firstContainer.hostedWebView === webView)
        first.detach()
        XCTAssertTrue(secondContainer.hostedWebView === webView, "the remaining row shows it again")
        XCTAssertTrue(webView.navigationDelegate === second)
        XCTAssertTrue(handlerInstalled(in: webView))

        second.detach()
        XCTAssertNil(webView.navigationDelegate)
        XCTAssertNil(webView.superview)
        XCTAssertFalse(handlerInstalled(in: webView), "the last row strips its handlers")
    }

    // MARK: - Hosted SwiftUI

    private func makeWindow<V: View>(_ view: V) -> UIWindow {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 320, height: 640))
        window.rootViewController = UIHostingController(rootView: view)
        window.isHidden = false
        window.layoutIfNeeded()
        return window
    }

    private func contentText(of webView: WKWebView) -> String? {
        evaluateString("((document.getElementById('content') || {}).textContent || '').trim()", in: webView)
    }

    /// Two replies with identical text and no cellKey used to resolve to the
    /// same content-hash key, i.e. one view model and one WebView that UIKit
    /// could show in only one row. Each instance now has its own.
    func testTwoIdenticalRepliesWithoutCellKeyBothRender() {
        let view = VStack(spacing: 0) {
            MDLatex.render(markdown: "Same reply", theme: theme, width: 300)
            MDLatex.render(markdown: "Same reply", theme: theme, width: 300)
        }
        let window = makeWindow(view)
        defer { window.isHidden = true }

        var webViews: [WKWebView] = []
        let rendered = spin {
            window.layoutIfNeeded()
            webViews = descendants(of: window, as: WKWebView.self)
            return webViews.count == 2 && webViews.allSatisfy { contentText(of: $0) == "Same reply" }
        }
        XCTAssertTrue(rendered, "both rows must show the reply; found \(webViews.count) WebViews")
        XCTAssertEqual(Set(webViews.map(ObjectIdentifier.init)).count, 2, "each row has its own WebView")
    }

    private final class Box: ObservableObject {
        @Published var viewModel: MarkdownLatexView.ViewModel
        @Published var text: String
        init(viewModel: MarkdownLatexView.ViewModel, text: String) {
            self.viewModel = viewModel
            self.text = text
        }
    }

    private struct SwapHarness: View {
        @ObservedObject var box: Box
        let store: MarkdownLatexViewModelStore
        let theme: ThemeConfiguration
        var body: some View {
            MarkdownLatexView(markdownContent: box.text, width: 300, key: "swap",
                              viewModel: box.viewModel, themeConfig: theme, store: store)
        }
    }

    /// A mounted row handed a different view model (as happened when the
    /// store evicted or reset it) now shows the new WebView, and the new
    /// content renders into the WebView on screen.
    func testViewModelSwapUnderAMountedRowShowsTheNewWebView() {
        let store = makeIsolatedStore()
        let first = MarkdownLatexView.ViewModel(pool: store.pool)
        let second = MarkdownLatexView.ViewModel(pool: store.pool)
        let box = Box(viewModel: first, text: "Alpha")
        let window = makeWindow(SwapHarness(box: box, store: store, theme: theme))
        defer { window.isHidden = true }

        func container() -> WebViewContainer? { descendants(of: window, as: WebViewContainer.self).first }
        XCTAssertTrue(spin {
            window.layoutIfNeeded()
            return container()?.hostedWebView === first.webViewRef && contentText(of: first.webViewRef) == "Alpha"
        }, "first view model renders")

        box.viewModel = second
        box.text = "Beta"
        XCTAssertTrue(spin {
            window.layoutIfNeeded()
            return container()?.hostedWebView === second.webViewRef && contentText(of: second.webViewRef) == "Beta"
        }, "the row must show the new WebView with the new content")
        XCTAssertEqual(descendants(of: window, as: WKWebView.self).count, 1, "the old WebView left the row")
        XCTAssertNil(first.webViewRef.navigationDelegate, "the old WebView's handlers were stripped")
        XCTAssertEqual(contentText(of: first.webViewRef), "Alpha", "nothing was rendered into the old WebView")
    }
}
