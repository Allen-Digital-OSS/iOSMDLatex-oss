//
//  FontFaceTests.swift
//  MDLatexTests
//
//  Unit tests for the theme font's `@font-face` block: picking a family's
//  bold counterpart (`boldCounterpart` / `boldCounterpartURL` /
//  `fontFaceInfo` in `Sources/MDLatex/MarkdownLatexView+Font+CSS.swift`),
//  `cachedFontFace` keeping a single-face font to one rule, serving the
//  faces over `mdl-resource:`, and the page waiting for them.
//  `Fixtures/PlusJakartaSans-*.ttf` are the family's Medium and Bold (SIL
//  OFL 1.1, `Fixtures/PlusJakartaSans-OFL.txt`), in a folder of their own
//  like an app's; `Body.ttf` is Medium under a name that follows no
//  convention.
//

import XCTest
// Scoped: the full WebKit import brings its own `WebView` (iOS 26 SDK).
import class WebKit.WKWebView
import class WebKit.WKNavigation
import class WebKit.WKContentWorld
import protocol WebKit.WKNavigationDelegate
@testable import MDLatex

final class FontFaceTests: XCTestCase {

    private func face(_ name: String, family: String = "MyFont", weight: CGFloat, italic: Bool = false)
        -> MarkdownLatexView.FontFaceInfo {
        .init(url: URL(fileURLWithPath: "/fonts/\(name).ttf"), family: family, weight: weight, isItalic: italic)
    }

    // kCTFontWeightTrait values CoreText reports for a typical static family.
    private lazy var family = [
        face("Regular", weight: 0),
        face("Medium", weight: 0.2),
        face("SemiBold", weight: 0.3),
        face("Bold", weight: 0.4),
        face("ExtraBold", weight: 0.6),
        face("Italic", weight: 0, italic: true),
        face("BoldItalic", weight: 0.4, italic: true),
    ]

    // MARK: - Picking the counterpart

    func testSingleWeightNamePicksTheFamilysBoldFace() {
        // A host passing one PostScript name ("…-Medium") must get the real
        // Bold for headings, not SemiBold or ExtraBold.
        let pick = MarkdownLatexView.boldCounterpart(of: face("Medium", weight: 0.2), among: family)
        XCTAssertEqual(pick?.url.lastPathComponent, "Bold.ttf")
        let fromRegular = MarkdownLatexView.boldCounterpart(of: face("Regular", weight: 0), among: family)
        XCTAssertEqual(fromRegular?.url.lastPathComponent, "Bold.ttf")
    }

    func testItalicBasePicksTheBoldItalicFace() {
        let pick = MarkdownLatexView.boldCounterpart(of: face("Italic", weight: 0, italic: true), among: family)
        XCTAssertEqual(pick?.url.lastPathComponent, "BoldItalic.ttf")
    }

    func testOnlyHeavierFacesOfTheSameFamilyQualify() {
        let others = [face("OtherBold", family: "Other", weight: 0.4), face("Light", weight: -0.2)]
        XCTAssertNil(MarkdownLatexView.boldCounterpart(of: face("Medium", weight: 0.2), among: others),
                     "another family's bold or a lighter face must not be declared as bold")
        XCTAssertNil(MarkdownLatexView.boldCounterpart(of: face("ExtraBold", weight: 0.6), among: family),
                     "the heaviest face has no counterpart")
        XCTAssertEqual(MarkdownLatexView.boldCounterpart(of: face("SemiBold", weight: 0.3), among: family)?
                        .url.lastPathComponent, "Bold.ttf")
    }

    func testNamedCandidatesFollowTheBaseFileName() {
        let medium = URL(fileURLWithPath: "/fonts/MyFont-Medium.ttf")
        XCTAssertEqual(MarkdownLatexView.namedBoldCandidates(for: medium, italic: false).first?.path,
                       "/fonts/MyFont-Bold.ttf")
        XCTAssertEqual(MarkdownLatexView.namedBoldCandidates(for: medium, italic: true).first?.path,
                       "/fonts/MyFont-BoldItalic.ttf")
        XCTAssertEqual(MarkdownLatexView.namedBoldCandidates(for: URL(fileURLWithPath: "/fonts/MyFont.ttf"),
                                                             italic: false).first?.path,
                       "/fonts/MyFont-Bold.ttf")
    }

    // MARK: - Real files

    /// The default theme's face, shipped in the library's `Fonts/`.
    private func libraryFace() throws -> URL {
        let url = try XCTUnwrap(MarkdownLatexView.resourceBaseURL)
            .appendingPathComponent("Fonts/PlusJakartaSans-Medium.ttf")
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path), "library font missing at \(url.path)")
        return url
    }

    private func fixturesFolder() throws -> URL {
        try XCTUnwrap(Bundle.module.url(forResource: "PlusJakartaSans-Bold", withExtension: "ttf"))
            .deletingLastPathComponent()
    }

    /// Plus Jakarta Sans Medium and Bold (OFL), as a host ships them in its
    /// bundle, plus a copy of Medium under a name that follows no convention.
    private func fixture(_ name: String) -> URL? {
        Bundle.module.url(forResource: name, withExtension: "ttf")
    }

    func testSingleWeightFileFindsItsFamilysBoldByName() throws {
        let medium = try XCTUnwrap(fixture("PlusJakartaSans-Medium"))
        let bold = try XCTUnwrap(MarkdownLatexView.boldCounterpartURL(for: medium))
        XCTAssertEqual(bold.lastPathComponent, "PlusJakartaSans-Bold.ttf")
        let info = try XCTUnwrap(MarkdownLatexView.fontFaceInfo(at: bold))
        XCTAssertEqual(info.family, "Plus Jakarta Sans")
        XCTAssertEqual(info.weight, MarkdownLatexView.boldWeightTrait, accuracy: 0.05)
    }

    func testFileNamedOtherwiseFindsItsBoldByReadingTheFolder() throws {
        // `Body.ttf` has no `Body-Bold.ttf`: every TTF next to it is read,
        // and the family's Bold still wins (Medium is not heavier).
        let body = try XCTUnwrap(fixture("Body"))
        XCTAssertEqual(MarkdownLatexView.boldCounterpartURL(for: body)?.lastPathComponent, "PlusJakartaSans-Bold.ttf")
    }

    func testFontFaceInfoReadsFamilyWeightAndSlantFromTheFile() throws {
        let info = try XCTUnwrap(MarkdownLatexView.fontFaceInfo(at: try libraryFace()))
        XCTAssertEqual(info.family, "Plus Jakarta Sans")
        XCTAssertGreaterThan(info.weight, 0, "Medium is heavier than regular")
        XCTAssertLessThan(info.weight, MarkdownLatexView.boldWeightTrait)
        XCTAssertFalse(info.isItalic)
    }

    func testSingleFaceFolderKeepsOneRule() throws {
        // The library ships only Medium and the test host's bundle has no
        // Plus Jakarta Sans: no counterpart, so the block is the one
        // `normal` rule, served over `mdl-resource:`.
        XCTAssertNil(MarkdownLatexView.boldCounterpartURL(for: try libraryFace()))
        let block = MarkdownLatexView.cachedFontFace(forFamily: "PlusJakartaSans-Medium")
        XCTAssertEqual(block.components(separatedBy: "@font-face").count - 1, 1, block)
        XCTAssertTrue(block.contains("font-weight: normal;"))
        XCTAssertFalse(block.contains("font-weight: bold;"))
        XCTAssertTrue(block.contains("src: url(\"\(ResourceRegistry.scheme)://"), block)
    }

    func testBoldCounterpartIsFoundInALaterFolder() throws {
        // A face from the library's `Fonts/` finds the family's Bold where
        // the host keeps it (the app bundle), not only next to itself.
        let face = try libraryFace()
        let folders = [face.deletingLastPathComponent(), try fixturesFolder()]
        let bold = try XCTUnwrap(MarkdownLatexView.boldCounterpartURL(for: face, in: folders))
        XCTAssertEqual(bold.lastPathComponent, "PlusJakartaSans-Bold.ttf")
        XCTAssertEqual(MarkdownLatexView.fontFaceInfo(at: bold)?.family, "Plus Jakarta Sans")
    }

    func testFontFaceRuleServesTheGivenSourceUnderTheGivenWeight() {
        let rule = MarkdownLatexView.fontFaceRule(family: "Theme", src: "mdl-resource://root/Face-Bold.ttf", weight: "bold")
        XCTAssertTrue(rule.contains("font-family: 'Theme';"))
        XCTAssertTrue(rule.contains("font-weight: bold;"))
        XCTAssertTrue(rule.contains("src: url(\"mdl-resource://root/Face-Bold.ttf\") format('truetype');"))
        XCTAssertFalse(rule.contains("base64"), "faces are served, not inlined")
    }

    func testFontSourceServesAFileInsideItsRootAndInlinesOtherwise() throws {
        let medium = try XCTUnwrap(fixture("PlusJakartaSans-Medium"))
        let root = try XCTUnwrap(Bundle.module.resourceURL)
        let served = try XCTUnwrap(MarkdownLatexView.fontSource(for: medium, root: root))
        XCTAssertTrue(served.hasPrefix("mdl-resource://"), served)
        XCTAssertEqual(ResourceRegistry.shared.file(for: try XCTUnwrap(URL(string: served)))?.path, medium.path)

        // Outside the root (or no root): inlined, as before 2.5.3.
        let elsewhere = try XCTUnwrap(MarkdownLatexView.fontSource(for: medium, root: URL(fileURLWithPath: "/nowhere")))
        XCTAssertTrue(elsewhere.hasPrefix("data:font/truetype;charset=utf-8;base64,"))
        XCTAssertTrue(try XCTUnwrap(MarkdownLatexView.fontSource(for: medium, root: nil)).hasPrefix("data:"))
        XCTAssertNil(MarkdownLatexView.fontSource(for: URL(fileURLWithPath: "/missing.ttf"), root: nil))
    }

    // MARK: - In the page

    /// The served faces load through the pool's `mdl-resource:` handler
    /// (CSP `font-src`, cross-origin headers), and a height report waits
    /// for them: `whenThemeFontsReady` runs its callback only once both
    /// faces have loaded.
    @MainActor
    func testThemeFacesLoadBeforeHeightIsMeasured() throws {
        let medium = try XCTUnwrap(fixture("PlusJakartaSans-Medium"))
        let bold = try XCTUnwrap(MarkdownLatexView.boldCounterpartURL(for: medium))
        let root = try XCTUnwrap(Bundle.module.resourceURL)
        let faces = try [(medium, "normal"), (bold, "bold")].map { file, weight in
            MarkdownLatexView.fontFaceRule(
                family: "Theme", src: try XCTUnwrap(MarkdownLatexView.fontSource(for: file, root: root)), weight: weight
            )
        }
        let html = MarkdownLatexView.assembleTemplate(
            raw: MarkdownLatexView.rawKatexTemplate,
            styles: faces.joined(separator: "\n") + "\nbody { font-family: 'Theme'; font-size: 16px; }",
            nonce: MarkdownLatexView.makeCSPNonce()
        )

        let webView = WebViewPool.shared.getWebView()
        let spy = FinishSpy()
        webView.navigationDelegate = spy
        let finished = expectation(description: "skeleton didFinish")
        spy.onFinish = { finished.fulfill() }
        webView.loadHTMLString(html, baseURL: MarkdownLatexView.resourceBaseURL)
        wait(for: [finished], timeout: 30)

        let measured = expectation(description: "fonts ready")
        var statuses: String?
        let js = """
        return await new Promise(resolve => whenThemeFontsReady(() => resolve(
            Array.from(document.fonts)
                .filter(face => face.family.replace(/["']/g, '') === 'Theme')
                .map(face => face.status).join(','))));
        """
        webView.callAsyncJavaScript(js, arguments: [:], in: nil, in: .page) { result in
            statuses = try? result.get() as? String
            measured.fulfill()
        }
        wait(for: [measured], timeout: 10)
        XCTAssertEqual(statuses, "loaded,loaded", "both faces load over mdl-resource: before a height is measured")
        webView.navigationDelegate = nil
    }

    private final class FinishSpy: NSObject, WKNavigationDelegate {
        var onFinish: (() -> Void)?
        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            onFinish?()
            onFinish = nil
        }
    }
}
