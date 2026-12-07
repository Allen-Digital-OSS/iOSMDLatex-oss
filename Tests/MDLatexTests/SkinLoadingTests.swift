import XCTest
import WebKit
@testable import MDLatex

/// Skin assembly (H1), failable skin API (M4/L2), path containment (L1) and
/// skin/theme resources served over `mdl-resource:` (M5).
final class SkinLoadingTests: XCTestCase {

    // MARK: - Assembly (H1)

    private func occurrences(of needle: String, in haystack: String) -> Int {
        haystack.components(separatedBy: needle).count - 1
    }

    func testSkinAndThemeStyleAreInjectedExactlyOnce() {
        let skin = RenderStyle.make("paper", css: "body.paper .mark-css { color: red; }", script: "var markJS = 1;")
        let styles = "body { font-size: 17px; } /* mark-theme */"
        let page = MarkdownLatexView.assembleTemplate(
            raw: MarkdownLatexView.rawKatexTemplate, styles: styles, nonce: "NONCE", style: skin)

        XCTAssertEqual(occurrences(of: "mark-css", in: page), 1)
        XCTAssertEqual(occurrences(of: "var markJS = 1;", in: page), 1)
        XCTAssertEqual(occurrences(of: "mark-theme", in: page), 1)
        XCTAssertEqual(occurrences(of: "</head>", in: page), 1)
        XCTAssertEqual(occurrences(of: "<script nonce=\"NONCE\">var markJS", in: page), 1)
        // Order: skin before theme, both in <head>.
        let skinAt = page.range(of: "mark-css")!.lowerBound
        let themeAt = page.range(of: "mark-theme")!.lowerBound
        XCTAssertLessThan(skinAt, themeAt)
        XCTAssertLessThan(themeAt, page.range(of: "</head>")!.lowerBound)
    }

    func testMarkersInsideSkinTextAreNotSubstituted() {
        let skin = RenderStyle.make("paper", css: "/* <!--MDL:THEME--> __CSP_NONCE__ __BODY_CLASS__ */")
        let page = MarkdownLatexView.assembleTemplate(
            raw: MarkdownLatexView.rawKatexTemplate, styles: "/* theme */", nonce: "N", style: skin)
        XCTAssertEqual(occurrences(of: "/* theme */", in: page), 1)
        XCTAssertTrue(page.contains("/* <!--MDL:THEME--> __CSP_NONCE__ __BODY_CLASS__ */"),
                      "a skin's text is spliced in verbatim, never rescanned")
    }

    /// A `-->` in a skin used to close the HTML comment the old placeholder
    /// sat in, spilling the rest of the skin onto the page as text.
    @MainActor
    func testCommentCloserInSkinRendersNoStrayText() {
        let skin = RenderStyle.make(
            "paper",
            css: "/* --> <p id=\"leak\">LEAK</p> */ body.paper { color: rgb(9, 9, 9); }",
            script: "// --> <p>LEAK</p>\nwindow.leakScriptRan = true;")
        let html = MarkdownLatexView.assembleTemplate(
            raw: MarkdownLatexView.rawKatexTemplate, styles: "body { font-size: 16px; }",
            nonce: MarkdownLatexView.makeCSPNonce(), style: skin)
        let webView = WebViewPool.makeWebView()
        webView.frame = CGRect(x: 0, y: 0, width: 320, height: 480)
        load(html, into: webView)

        let result = callAsync("""
        return [document.body.innerText.trim(), String(document.getElementById('leak')),
                getComputedStyle(document.body).color, String(window.leakScriptRan)].join('|');
        """, in: webView) as? String
        XCTAssertEqual(result, "|null|rgb(9, 9, 9)|true")
    }

    // MARK: - Hooks under the nonce

    @MainActor
    func testSkinScriptHooksRunUnderTheNonce() {
        let html = MarkdownLatexView.assembleTemplate(
            raw: MarkdownLatexView.rawKatexTemplate, styles: "body { font-size: 16px; }",
            nonce: MarkdownLatexView.makeCSPNonce(), style: RenderStyle.testSkin())
        let webView = WebViewPool.makeWebView()
        webView.frame = CGRect(x: 0, y: 0, width: 320, height: 480)
        load(html, into: webView)

        let result = callAsync("""
        renderAllContent('<p>One</p>');
        renderAllContent('<p>Two</p>');
        return [document.body.dataset.skinApplied, document.getElementById('content').dataset.afterRenders].join('|');
        """, in: webView) as? String
        XCTAssertEqual(result, "yes|2", "apply ran once on load and afterRender once per render")
    }

    // MARK: - Resources over mdl-resource: (M5)

    /// The skin's font and image and the bundled theme face load through the
    /// scheme handler under the page's CSP; an unregistered path doesn't.
    @MainActor
    func testSkinFontImageAndThemeFaceLoadThroughTheSchemeHandler() {
        let theme = ThemeConfiguration(style: RenderStyle.testSkin())
        let styles = MarkdownLatexView.generateStyles(
            theme: theme, fontFace: MarkdownLatexView.cachedFontFace(forFamily: theme.fontFamily))
        let html = MarkdownLatexView.assembleTemplate(
            raw: MarkdownLatexView.rawKatexTemplate, styles: styles,
            nonce: MarkdownLatexView.makeCSPNonce(), style: theme.style)
        XCTAssertFalse(html.contains("base64,"), "no font or image is inlined into the page")
        let webView = WebViewPool.makeWebView()
        webView.frame = CGRect(x: 0, y: 0, width: 320, height: 480)
        load(html, into: webView)

        let result = callAsync("""
        renderAllContent('<p>Hello</p>');
        const skinFaces = await document.fonts.load("16px 'TestSkinFace'");
        const themeFaces = await document.fonts.load("16px 'PlusJakartaSans-Medium'");
        const bg = getComputedStyle(document.getElementById('content')).backgroundImage;
        const src = bg.replace(/^url\\(["']?/, '').replace(/["']?\\)$/, '');
        const width = s => new Promise(resolve => {
            const img = new Image();
            img.onload = () => resolve(img.naturalWidth);
            img.onerror = () => resolve(-1);
            img.src = s;
        });
        return {
            skinFace: skinFaces.map(f => f.status).join(','),
            themeFace: themeFaces.map(f => f.status).join(','),
            imageSrc: src,
            imageWidth: await width(src),
            unregistered: await width(src.replace(/[^/]+$/, 'not-registered.png'))
        };
        """, in: webView) as? [String: Any] ?? [:]

        XCTAssertEqual(result["skinFace"] as? String, "loaded", "\(result)")
        XCTAssertEqual(result["themeFace"] as? String, "loaded", "\(result)")
        XCTAssertTrue((result["imageSrc"] as? String)?.hasPrefix("mdl-resource://") == true, "\(result)")
        XCTAssertEqual(result["imageWidth"] as? Int, 1, "dot.png is 1x1: \(result)")
        XCTAssertEqual(result["unregistered"] as? Int, -1, "only registered files are served: \(result)")
    }

    func testRegistryServesOnlyRegisteredFilesInsideTheirRoot() throws {
        let root = try makeTempBundleDirectory()
        let file = root.appendingPathComponent("a b'(1).png")
        try Data([1]).write(to: file)
        let registry = ResourceRegistry()

        let url = try XCTUnwrap(registry.register(file, root: root))
        XCTAssertFalse(url.contains(" ") || url.contains("'") || url.contains("("), "URL must be safe inside url(...): \(url)")
        XCTAssertEqual(registry.file(for: try XCTUnwrap(URL(string: url)))?.lastPathComponent, file.lastPathComponent)
        XCTAssertNil(registry.file(for: try XCTUnwrap(URL(string: url.replacingOccurrences(of: "png", with: "jpg")))))
        XCTAssertNil(registry.register(root.deletingLastPathComponent().appendingPathComponent("x.png"), root: root),
                     "a file outside the root is never registered")
    }

    // MARK: - Errors (M4) and caching (L2)

    func testRenderStyleErrorCases() throws {
        XCTAssertThrowsError(try RenderStyle(name: "Bad", css: "")) {
            XCTAssertEqual($0 as? RenderStyleError, .invalidName("Bad"))
        }
        XCTAssertThrowsError(try RenderStyle.skin(named: "absent", in: .module)) {
            XCTAssertEqual($0 as? RenderStyleError, .stylesheetNotFound("absent.css"))
        }
        XCTAssertThrowsError(try RenderStyle(name: "x", css: ".x { background: url('missing.png'); }", resourceBundle: .module)) {
            XCTAssertEqual($0 as? RenderStyleError, .resourceNotFound("missing.png"))
        }
        XCTAssertThrowsError(try RenderStyle(name: "x", css: ".x { background: url(dot.png); }")) {
            XCTAssertEqual($0 as? RenderStyleError, .resourceNotFound("dot.png"), "no bundle to resolve against")
        }
        // Absolute URLs and fragment references are left alone.
        let css = ".x { background: url(https://example.com/a.png), url(data:image/png;base64,AA==); fill: url(#g); }"
        XCTAssertEqual(try RenderStyle(name: "x", css: css).css, css)
    }

    func testSkinNamedCachesMisses() throws {
        let root = try makeTempBundleDirectory()
        try ".late { background: url('late.png'); }".write(to: root.appendingPathComponent("late.css"), atomically: true, encoding: .utf8)
        let bundle = try XCTUnwrap(Bundle(path: root.path))

        XCTAssertThrowsError(try RenderStyle.skin(named: "late", in: bundle)) {
            XCTAssertEqual($0 as? RenderStyleError, .resourceNotFound("late.png"))
        }
        try Data([1]).write(to: root.appendingPathComponent("late.png"))
        XCTAssertThrowsError(try RenderStyle.skin(named: "late", in: bundle), "a miss is cached, not retried per call") {
            XCTAssertEqual($0 as? RenderStyleError, .resourceNotFound("late.png"))
        }
        XCTAssertNoThrow(try RenderStyle(name: "late", css: ".late { background: url('late.png'); }", resourceBundle: bundle),
                         "the file is there now; only the cached result still fails")
    }

    // MARK: - Path containment (L1)

    func testRelativeURLsMustStayInsideTheResourceDirectory() throws {
        let outer = try makeTempBundleDirectory()
        let root = outer.appendingPathComponent("Skin.bundle")
        let skins = root.appendingPathComponent("skins")
        try FileManager.default.createDirectory(at: skins, withIntermediateDirectories: true)
        try Data([1]).write(to: outer.appendingPathComponent("secret.png"))       // outside the bundle
        try Data([1]).write(to: root.appendingPathComponent("inside.png"))
        try Data([1]).write(to: skins.appendingPathComponent("near.png"))
        let bundle = try XCTUnwrap(Bundle(path: root.path))

        func rewrite(_ url: String) throws -> String {
            try RenderStyle(name: "x", css: ".x { background: url('\(url)'); }", resourceBundle: bundle).css
        }
        for escaping in ["../secret.png", "skins/../../secret.png", "%2E%2E/secret.png", "//evil.example/x.png", "/../secret.png"] {
            XCTAssertThrowsError(try rewrite(escaping), escaping) {
                XCTAssertEqual($0 as? RenderStyleError, .resourceNotFound(escaping))
            }
        }
        XCTAssertTrue(try rewrite("inside.png?v=2#frag").contains("/inside.png\""), "query and fragment are dropped")
        XCTAssertTrue(try rewrite("skins/../inside.png").contains("/inside.png\""), "a .. that stays inside is fine")
        XCTAssertTrue(try rewrite("skins/near.png").contains("/skins/near.png\""))
    }

    func testStylesheetRelativeURLsResolveNextToTheStylesheetFirst() throws {
        let root = try makeTempBundleDirectory()
        let skins = root.appendingPathComponent("skins")
        try FileManager.default.createDirectory(at: skins, withIntermediateDirectories: true)
        try ".x { background: url('../shared.png'); } .y { background: url('own.png'); }"
            .write(to: skins.appendingPathComponent("nested.css"), atomically: true, encoding: .utf8)
        try Data([1]).write(to: root.appendingPathComponent("shared.png"))
        try Data([1]).write(to: skins.appendingPathComponent("own.png"))
        let bundle = try XCTUnwrap(Bundle(path: root.path))

        let css = try RenderStyle.skin(named: "nested", in: bundle, subdirectory: "skins").css
        XCTAssertTrue(css.contains("/shared.png\""), css)
        XCTAssertTrue(css.contains("/skins/own.png\""), css)
    }

    // MARK: - Helpers

    private func makeTempBundleDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("mdl-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }
}
