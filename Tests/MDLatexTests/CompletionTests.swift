import XCTest
import WebKit
import UIKit
@testable import MDLatex

/// `onComplete` is delivered exactly once per content on a renderer, and
/// always: an empty reply and a reveal that fails complete too.
@MainActor
final class CompletionTests: XCTestCase {

    // MARK: - Page side

    private var windows: [UIWindow] = []

    override func tearDown() {
        windows.forEach { $0.isHidden = true }
        windows.removeAll()
        super.tearDown()
    }

    private final class MessageRecorder: NSObject, WKScriptMessageHandler {
        private(set) var completions = 0
        private(set) var settledHeights = 0
        func userContentController(_ userContentController: WKUserContentController,
                                   didReceive message: WKScriptMessage) {
            if message.name == "animationComplete" { completions += 1 }
            if message.name == "contentHeight", HeightReport(messageBody: message.body)?.settled == true {
                settledHeights += 1
            }
        }
    }

    private func makePage() -> (WKWebView, MessageRecorder) {
        let recorder = MessageRecorder()
        let webView = WebViewPool.makeWebView()
        webView.configuration.userContentController.add(recorder, name: "animationComplete")
        webView.configuration.userContentController.add(recorder, name: "contentHeight")
        webView.frame = CGRect(x: 0, y: 0, width: 320, height: 480)
        // On screen, as in a chat: frames and CSS animations run.
        let window = UIWindow(frame: webView.frame)
        window.addSubview(webView)
        window.isHidden = false
        windows.append(window)
        let html = MarkdownLatexView.assembleTemplate(
            raw: MarkdownLatexView.rawKatexTemplate,
            styles: MarkdownLatexView.generateStyles(
                theme: ThemeConfiguration(), fontFace: MarkdownLatexView.cachedFontFace(forFamily: "PlusJakartaSans-Medium")),
            nonce: MarkdownLatexView.makeCSPNonce())
        load(html, into: webView)
        return (webView, recorder)
    }

    func testARevealCompletesExactlyOnce() {
        let (webView, recorder) = makePage()
        _ = callAsync("renderWithWordReveal('<p>one two three four</p>', 5);", in: webView)
        XCTAssertTrue(spin(timeout: 10) { recorder.completions > 0 })
        // Past the fallback timer too (4 words × 5 ms + 600 ms).
        pause(1.5)
        XCTAssertEqual(recorder.completions, 1)
    }

    func testARevealThatThrowsStillShowsReportsAndCompletes() {
        let (webView, recorder) = makePage()
        _ = callAsync("""
        wrapAndRevealWords = function() { throw new Error('boom'); };
        renderWithWordReveal('<p>one two three</p>', 5);
        """, in: webView)
        XCTAssertTrue(spin(timeout: 10) { recorder.completions == 1 && recorder.settledHeights == 1 },
                      "completions=\(recorder.completions) settled=\(recorder.settledHeights)")
        XCTAssertEqual(callAsync("return document.getElementById('content').style.opacity;", in: webView) as? String, "1")
        pause(1.0)
        XCTAssertEqual(recorder.completions, 1)
    }

    // MARK: - Swift side

    private func makeView(_ markdown: String, viewModel: MarkdownLatexView.ViewModel,
                          onComplete: @escaping (String) -> Void) -> MarkdownLatexView {
        MarkdownLatexView(markdownContent: markdown, width: 320, key: "row", viewModel: viewModel,
                          store: makeIsolatedStore())
            .onComplete(onComplete)
    }

    func testARemountOfCompletedContentDoesNotCompleteAgain() {
        let viewModel = MarkdownLatexView.ViewModel(pool: WebViewPool(maxPoolSize: 1, observesMemoryWarnings: false))
        var completions = 0
        makeView("Hello", viewModel: viewModel) { _ in completions += 1 }.deliverCompletion("", for: "Hello")
        // The row scrolls away and back: a fresh view on the same renderer.
        makeView("Hello", viewModel: viewModel) { _ in completions += 1 }.deliverCompletion("", for: "Hello")
        XCTAssertEqual(completions, 1)

        makeView("Edited", viewModel: viewModel) { _ in completions += 1 }.deliverCompletion("", for: "Edited")
        XCTAssertEqual(completions, 2, "new content completes")
    }

    func testANewRevealOwesItsOwnCompletion() {
        let viewModel = MarkdownLatexView.ViewModel(pool: WebViewPool(maxPoolSize: 1, observesMemoryWarnings: false))
        viewModel.isWebViewReady = true
        var completions = 0
        let view = makeView("", viewModel: viewModel) { _ in completions += 1 }
        view.deliverCompletion("", for: "")
        XCTAssertEqual(completions, 1)

        // An empty reply has nothing to reveal: it completes right away,
        // even though this content completed before.
        view.startWordReveal("")
        XCTAssertEqual(completions, 2)
    }
}
