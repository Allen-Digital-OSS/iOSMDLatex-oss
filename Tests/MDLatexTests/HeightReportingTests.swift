import XCTest
import WebKit
import UIKit
@testable import MDLatex

/// One settled height report per render, nothing from the empty skeleton,
/// later changes coalesced (M1); and the Swift-side gate.
final class HeightReportingTests: XCTestCase {

    // MARK: - Page side

    private var windows: [UIWindow] = []

    override func tearDown() {
        windows.forEach { $0.isHidden = true }
        windows.removeAll()
        super.tearDown()
    }

    @MainActor
    private func makePage() -> (WKWebView, HeightRecorder) {
        let recorder = HeightRecorder()
        let webView = WebViewPool.makeWebView()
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

    @MainActor
    private func run(_ js: String, in webView: WKWebView) {
        _ = callAsync(js, in: webView)
    }

    @MainActor
    func testOneSettledReportPerRenderAndNoneFromTheSkeleton() {
        let (webView, recorder) = makePage()
        pause(0.6)
        XCTAssertTrue(recorder.reports.isEmpty, "the empty skeleton reports nothing: \(recorder.reports)")

        run(#"renderAllContent(String.raw`<p>Hello \(x^2 + y^2\)</p><p>\[ \frac{a}{b} \]</p><p>World</p>`);"#, in: webView)
        XCTAssertTrue(spin(timeout: 5) { !recorder.reports.isEmpty })
        pause(1.0)
        XCTAssertEqual(recorder.reports.count, 1, "exactly one report for the render: \(recorder.reports)")
        XCTAssertEqual(recorder.reports.first?.settled, true)
        XCTAssertEqual(recorder.reports.first?.generation, 1)
        XCTAssertGreaterThan(recorder.reports.first?.height ?? 0, 0)

        run("renderAllContent('<p>Second render</p>');", in: webView)
        XCTAssertTrue(spin(timeout: 5) { recorder.reports.count >= 2 })
        pause(1.0)
        XCTAssertEqual(recorder.reports.count, 2, "\(recorder.reports)")
        XCTAssertEqual(recorder.reports.last?.settled, true)
        XCTAssertEqual(recorder.reports.last?.generation, 2)
    }

    /// Back-to-back renders: only the newest one settles.
    @MainActor
    func testSupersededRenderDoesNotReport() {
        let (webView, recorder) = makePage()
        run("renderAllContent('<p>a</p>'); renderAllContent('<p>b</p>'); renderAllContent('<p>c</p>');", in: webView)
        XCTAssertTrue(spin(timeout: 5) { !recorder.reports.isEmpty })
        pause(1.0)
        XCTAssertEqual(recorder.reports.map(\.generation), [3], "\(recorder.reports)")
    }

    /// After the settled report, a real change posts once (coalesced), and
    /// a no-op change posts nothing.
    @MainActor
    func testLaterChangesAreCoalesced() throws {
        let (webView, recorder) = makePage()
        run("renderAllContent('<p>Short</p>');", in: webView)
        XCTAssertTrue(spin(timeout: 5) { recorder.reports.count == 1 })
        let settled = try XCTUnwrap(recorder.reports.first).height

        run("""
        const block = document.createElement('div');
        block.style.height = '200px';
        document.getElementById('content').appendChild(block);
        for (let i = 0; i < 5; i++) updateHeight();
        """, in: webView)
        XCTAssertTrue(spin(timeout: 5) { recorder.reports.count >= 2 })
        pause(0.8)
        XCTAssertEqual(recorder.reports.count, 2, "one coalesced post: \(recorder.reports)")
        let change = try XCTUnwrap(recorder.reports.dropFirst().first)
        XCTAssertEqual(change.settled, false)
        XCTAssertGreaterThanOrEqual(change.height, settled + 199)

        run("updateHeight(); updateHeight();", in: webView)
        pause(0.6)
        XCTAssertEqual(recorder.reports.count, 2, "an unchanged height is not re-posted")
    }

    /// `.words` reveal still grows its height progressively, then settles once.
    @MainActor
    func testWordRevealGrowsThenSettlesOnce() {
        let (webView, recorder) = makePage()
        let words = (1...60).map { "word\($0)" }.joined(separator: " ")
        run("renderWithWordReveal('<p>\(words)</p><p>\(words)</p>', 5);", in: webView)
        XCTAssertTrue(spin(timeout: 10) { recorder.reports.contains { $0.settled } })
        pause(1.0)
        let settled = recorder.reports.filter(\.settled)
        XCTAssertEqual(settled.count, 1, "\(recorder.reports)")
        XCTAssertEqual(recorder.reports.last?.settled, true, "the settled report is the last")
        let heights = recorder.reports.map(\.height)
        XCTAssertEqual(heights, heights.sorted(), "reveal heights only grow: \(heights)")
    }

    /// A row scrolled away mid-reveal comes back as a static render on the
    /// same page. That render reports its height and shows its content.
    @MainActor
    func testStaticRenderAfterAnUnfinishedRevealReportsItsHeight() {
        let (webView, recorder) = makePage()
        let words = (1...200).map { "word\($0)" }.joined(separator: " ")
        run("renderWithWordReveal('<p>\(words)</p>', 1000);", in: webView)
        pause(1.5)
        XCTAssertFalse(recorder.reports.contains { $0.settled }, "the reveal is still running: \(recorder.reports)")

        run("renderAllContent('<p>The whole reply</p>');", in: webView)
        XCTAssertTrue(spin(timeout: 5) { recorder.reports.contains { $0.settled && $0.generation == 2 } },
                      "\(recorder.reports)")
        XCTAssertEqual(callAsync("return document.getElementById('content').style.opacity;", in: webView) as? String, "1")
    }

    /// Replaced before its words were wrapped (the content still hidden),
    /// the static render is visible.
    @MainActor
    func testStaticRenderRightAfterARevealStartsIsVisible() {
        let (webView, recorder) = makePage()
        run("renderWithWordReveal('<p>one two three</p>', 1000); renderAllContent('<p>The whole reply</p>');",
            in: webView)
        XCTAssertTrue(spin(timeout: 5) { recorder.reports.contains { $0.settled && $0.generation == 2 } },
                      "\(recorder.reports)")
        XCTAssertEqual(callAsync("return document.getElementById('content').style.opacity;", in: webView) as? String, "1")
    }

    /// Streamed tokens are content too: their growth is reported.
    @MainActor
    func testStreamedTokensReportGrowth() {
        let (webView, recorder) = makePage()
        run("appendStreamToken('first line');", in: webView)
        XCTAssertTrue(spin(timeout: 5) { !recorder.reports.isEmpty })
        let before = recorder.reports.last?.height ?? 0
        run("appendStreamToken('\\n\\nmore\\n\\nand more\\n\\nand more');", in: webView)
        XCTAssertTrue(spin(timeout: 5) { (recorder.reports.last?.height ?? 0) > before }, "\(recorder.reports)")
    }

    // MARK: - Swift side

    private func report(_ height: CGFloat, _ generation: Int, settled: Bool = false) -> HeightReport {
        HeightReport(height: height, generation: generation, settled: settled)
    }

    func testGateIgnoresPostsWhileClosed() {
        var gate = HeightGate()
        XCTAssertNil(gate.filter(report(100, 1, settled: true), current: 0, floor: 0), "skeleton phase")
        gate.open()
        XCTAssertEqual(gate.filter(report(100, 1, settled: true), current: 0, floor: 0), 100)
        gate.close()
        XCTAssertNil(gate.filter(report(120, 2, settled: true), current: 100, floor: 0), "reloading")
    }

    func testGateDropsStaleGenerations() {
        var gate = HeightGate()
        gate.open()
        XCTAssertEqual(gate.filter(report(100, 3, settled: true), current: 0, floor: 0), 100)
        XCTAssertNil(gate.filter(report(80, 2, settled: true), current: 100, floor: 0))
        XCTAssertEqual(gate.filter(report(90, 3), current: 100, floor: 0), 90)
    }

    func testGateKeepsTheSeededHeightUntilContentIsConfirmed() {
        var gate = HeightGate()
        gate.open()
        XCTAssertNil(gate.filter(report(40, 1), current: 300, floor: 300), "no early shrink below the seed")
        XCTAssertEqual(gate.filter(report(320, 1), current: 300, floor: 300), 320, "growth passes")
        XCTAssertEqual(gate.filter(report(250, 1, settled: true), current: 320, floor: 300), 250, "a settled report confirms")
        XCTAssertEqual(gate.filter(report(200, 1), current: 250, floor: 300), 200, "after confirmation, shrink is real")
    }

    func testGateDropsNoOpChanges() {
        var gate = HeightGate()
        gate.open()
        XCTAssertNil(gate.filter(report(100.3, 1, settled: true), current: 100, floor: 0))
    }

    func testReportParsesTheMessageBody() {
        XCTAssertEqual(HeightReport(messageBody: ["height": 42, "generation": 3, "settled": true]),
                       report(42, 3, settled: true))
        XCTAssertNil(HeightReport(messageBody: 42), "the old bare-number form is not accepted")
    }

    // MARK: - Height cache (M2)

    func testHeightCacheIsKeyedByWidthAndTemplateAndBounded() {
        let store = MarkdownLatexViewModelStore(
            pool: WebViewPool(maxPoolSize: 1, observesMemoryWarnings: false), observesMemoryWarnings: false)
        store.recordHeight(100, forKey: "m", width: 300.2, templateSignature: "a")
        XCTAssertEqual(store.height(forKey: "m", width: 300, templateSignature: "a"), 100, "width is rounded")
        XCTAssertNil(store.height(forKey: "m", width: 280, templateSignature: "a"), "other width")
        XCTAssertNil(store.height(forKey: "m", width: 300, templateSignature: "b"), "other theme")

        var cache = HeightCache(capacity: 3)
        for i in 0..<5 { cache.set(CGFloat(i), for: HeightKey("k\(i)", 1, "")) }
        XCTAssertEqual(cache.count, 3)
        XCTAssertNil(cache.value(for: HeightKey("k0", 1, "")))
        XCTAssertEqual(cache.value(for: HeightKey("k4", 1, "")), 4)
    }

    @MainActor
    func testEstimatedHeightSeedsTheViewWhenNothingIsCached() {
        let store = MarkdownLatexViewModelStore(
            pool: WebViewPool(maxPoolSize: 1, observesMemoryWarnings: false), observesMemoryWarnings: false)
        let theme = ThemeConfiguration()
        let fresh = MarkdownLatexView(markdownContent: "x", width: 300, cellKey: "m", themeConfig: theme,
                                      estimatedHeight: 180, store: store)
        XCTAssertEqual(fresh.seededHeight, 180)

        store.recordHeight(210, forKey: "m", width: 300, templateSignature: theme.templateSignature)
        let measured = MarkdownLatexView(markdownContent: "x", width: 300, cellKey: "m", themeConfig: theme,
                                         estimatedHeight: 180, store: store)
        XCTAssertEqual(measured.seededHeight, 210, "a measurement wins over the estimate")
    }
}
