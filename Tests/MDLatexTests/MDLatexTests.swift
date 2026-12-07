import XCTest
import WebKit
@testable import MDLatex

final class MDLatexTests: XCTestCase {
    func testLatexInTables() throws {
        // Test that LaTeX expressions in markdown tables are properly extracted and restored
        let markdownWithLatexTable = """
        | \\( 2x \\) | \\( x^2 \\) |
        | --- | --- |
        | \\( 3y \\) | \\( y^3 \\) |
        """
        
        // Step 1: Extract LaTeX segments
        let (strippedMarkdown, latexSegments, token) = MarkdownLatexParser.extractLatexSegments(from: markdownWithLatexTable)
        
        // Verify LaTeX was extracted
        XCTAssertEqual(latexSegments.count, 4)
        XCTAssertEqual(latexSegments[0], "\\( 2x \\)")
        XCTAssertEqual(latexSegments[1], "\\( x^2 \\)")
        XCTAssertEqual(latexSegments[2], "\\( 3y \\)")
        XCTAssertEqual(latexSegments[3], "\\( y^3 \\)")
        
        // Verify placeholders were inserted
        XCTAssertTrue(strippedMarkdown.contains(MarkdownLatexParser.placeholder(0, token: token)))
        XCTAssertTrue(strippedMarkdown.contains(MarkdownLatexParser.placeholder(1, token: token)))
        XCTAssertTrue(strippedMarkdown.contains(MarkdownLatexParser.placeholder(2, token: token)))
        XCTAssertTrue(strippedMarkdown.contains(MarkdownLatexParser.placeholder(3, token: token)))
        
        // Step 2: Simulate HTML processing that would escape the placeholders
        let htmlWithEscapedPlaceholders = strippedMarkdown
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
        
        // Step 3: Restore LaTeX segments (placeholders survive HTML escaping)
        let finalResult = MarkdownLatexParser.restoreLatexSegments(into: htmlWithEscapedPlaceholders, latexSegments: latexSegments, token: token)
        
        // Verify all LaTeX expressions were restored
        XCTAssertTrue(finalResult.contains("\\( 2x \\)"))
        XCTAssertTrue(finalResult.contains("\\( x^2 \\)"))
        XCTAssertTrue(finalResult.contains("\\( 3y \\)"))
        XCTAssertTrue(finalResult.contains("\\( y^3 \\)"))
        
        // Verify no placeholders remain
        XCTAssertFalse(finalResult.contains(token))
    }
    
    func testComplexLatexInTables() throws {
        // Test the specific complex example from the user
        let complexTable = """
        | \\( \\frac{\\begin{matrix}    \\text{First } \\hfill \\\\    \\text{monomial} \\to  \\hfill \\\\   \\end{matrix} }{\\begin{matrix}     \\downarrow \\text{Second } \\hfill \\\\    \\text{monomial} \\hfill \\\\   \\end{matrix} }\\)  | \\( 2x\\)  | \\( -5y\\)  |
        | --- | --- | --- |
        | \\( 2x\\)  | \\( 4x^{2}\\)  | \\( - 10xy\\)  |
        """
        
        let (strippedMarkdown, latexSegments, token) = MarkdownLatexParser.extractLatexSegments(from: complexTable)
        
        // Verify complex LaTeX was extracted
        XCTAssertTrue(latexSegments.count >= 6)
        XCTAssertTrue(latexSegments[0].contains("\\frac"))
        XCTAssertTrue(latexSegments[0].contains("\\text{First"))
        
        // Simulate HTML escaping and restore
        let htmlWithEscapedPlaceholders = strippedMarkdown
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
        
        let finalResult = MarkdownLatexParser.restoreLatexSegments(into: htmlWithEscapedPlaceholders, latexSegments: latexSegments, token: token)
        
        // Verify complex LaTeX was restored
        XCTAssertTrue(finalResult.contains("\\frac"))
        XCTAssertTrue(finalResult.contains("\\text{First"))
        XCTAssertTrue(finalResult.contains("4x^{2}"))
        XCTAssertFalse(finalResult.contains(token))
    }
    
    func testMarkdownAndLatexInTables() throws {
        // Test the user's specific example with both markdown and LaTeX
        let combinedTable = """
        | **Mass of the planet** | **Radius of the planet** | **Acceleration due to gravity** |
        | --- | --- | --- |
        | \\( 2M\\)  | \\( 2R\\)  | \\( \\frac{GM}{2R^2}\\)  |
        | \\( 4M\\)  | \\( \\frac{R}{2}\\)  | \\( \\frac{16GM}{R^2}\\)  |
        """
        
        // Step 1: Extract LaTeX segments
        let (strippedMarkdown, latexSegments, token) = MarkdownLatexParser.extractLatexSegments(from: combinedTable)
        
        // Verify LaTeX extraction
        XCTAssertTrue(latexSegments.count >= 6)
        XCTAssertTrue(latexSegments.contains { $0.contains("\\frac{GM}{2R^2}") })
        XCTAssertTrue(latexSegments.contains { $0.contains("2M") })
        
        // The table processing would happen here in the real implementation
        // For testing, we simulate that markdown **bold** would be processed to <strong>bold</strong>
        let processedMarkdown = strippedMarkdown.replacingOccurrences(of: "**", with: "")
        
        // Simulate HTML context where placeholders get escaped
        let htmlWithEscapedPlaceholders = processedMarkdown
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
        
        // Step 2: Restore LaTeX segments
        let finalResult = MarkdownLatexParser.restoreLatexSegments(into: htmlWithEscapedPlaceholders, latexSegments: latexSegments, token: token)
        
        // Verify both markdown structure and LaTeX were preserved
        XCTAssertTrue(finalResult.contains("Mass of the planet")) // Markdown text preserved
        XCTAssertTrue(finalResult.contains("\\( 2M\\)")) // Basic LaTeX restored
        XCTAssertTrue(finalResult.contains("\\frac{GM}{2R^2}")) // Complex LaTeX restored
        XCTAssertFalse(finalResult.contains(token)) // No placeholders remain
    }
    
    // MARK: - DOM-XSS hardening (CSP + sanitizer wiring)

    func testRawTemplateHasSecurityWiring() throws {
        let raw = MarkdownLatexView.rawKatexTemplate

        // CSP meta present and locked down.
        XCTAssertTrue(raw.contains("http-equiv=\"Content-Security-Policy\""),
                      "Template must ship a CSP <meta>")
        XCTAssertTrue(raw.contains("script-src 'nonce-__CSP_NONCE__'"),
                      "script-src must be nonce-based")

        // Nonce placeholder appears in the meta policy, the three bundled
        // KaTeX <script src> tags, and the inline renderer <script> (all get
        // the same per-load value — script-src is nonce-only, so an
        // un-nonced tag would be refused by the engine).
        let nonceOccurrences = raw.components(separatedBy: "__CSP_NONCE__").count - 1
        XCTAssertEqual(nonceOccurrences, 5,
                       "Expected __CSP_NONCE__ in the CSP meta, 3 KaTeX script tags, and the inline <script>")
        XCTAssertTrue(raw.contains("<script nonce=\"__CSP_NONCE__\">"),
                      "Inline renderer script must carry the nonce")

        // RenderStyle wiring: body class placeholder + generic hooks.
        XCTAssertTrue(raw.contains("<body class=\"__BODY_CLASS__\">"),
                      "Template must carry the skin body-class placeholder")
        XCTAssertTrue(raw.contains("function afterRender("),
                      "Template must expose the generic post-render hook")
        // Skin + theme are spliced in at one marker each; neither marker
        // (nor `</head>`) may appear anywhere else, e.g. in a comment.
        for marker in [MarkdownLatexView.skinSentinel, MarkdownLatexView.themeSentinel, "</head>"] {
            XCTAssertEqual(raw.components(separatedBy: marker).count - 1, 1, "\(marker) must appear exactly once")
        }
        XCTAssertFalse(raw.contains("__STYLE_ASSETS__"), "the old replace-all placeholder is gone")
        XCTAssertFalse(raw.lowercased().contains("notebook"),
                       "Template must stay skin-agnostic — no skin-specific code")

        // Sanitizer defined and wired into every innerHTML sink.
        XCTAssertTrue(raw.contains("function sanitizeHTML("),
                      "sanitizeHTML must be defined in the template")
        XCTAssertTrue(raw.contains("content.innerHTML = sanitizeHTML(html)"))
        XCTAssertTrue(raw.contains("div.innerHTML = sanitizeHTML(parsedHTML)"))
        // No raw innerHTML assignment of untrusted markdown remains.
        XCTAssertFalse(raw.contains("innerHTML = html;"),
                       "All content sinks must route through sanitizeHTML")
        XCTAssertFalse(raw.contains("innerHTML = parsedHTML;"),
                       "All content sinks must route through sanitizeHTML")

        // KaTeX is BUNDLED (KatexAssets/) — no CDN host may creep back in.
        // Supply-chain integrity now comes from the app bundle's code
        // signature; testBundledKatexExecutesFromLocalAssets proves the
        // local files actually load and execute.
        XCTAssertFalse(raw.contains("cdn.jsdelivr.net"),
                       "KaTeX must load from the bundled KatexAssets, not a CDN")
        XCTAssertTrue(raw.contains("src=\"KatexAssets/katex.min.js\""),
                      "KaTeX core must be referenced relative to the bundle base URL")
        XCTAssertTrue(raw.contains("href=\"KatexAssets/katex.min.css\""),
                      "KaTeX CSS must be referenced relative to the bundle base URL")
    }

    func testAssembleTemplateSubstitutesNonceAndStyles() throws {
        let raw = MarkdownLatexView.rawKatexTemplate
        let nonce = "TESTNONCE_abc123=="
        let styles = "body { color: #ff0000; }"
        let out = MarkdownLatexView.assembleTemplate(raw: raw, styles: styles, nonce: nonce)

        // Placeholder fully consumed; nonce wired into meta + script tag.
        XCTAssertFalse(out.contains("__CSP_NONCE__"),
                       "No nonce placeholder may survive assembly")
        XCTAssertTrue(out.contains("script-src 'nonce-\(nonce)'"))
        XCTAssertTrue(out.contains("<script nonce=\"\(nonce)\">"))

        // Per-instance styles injected once, inside <head>.
        XCTAssertEqual(out.components(separatedBy: "<style>\(styles)</style>").count - 1, 1)
        if let styleRange = out.range(of: "<style>\(styles)</style>"), let head = out.range(of: "</head>") {
            XCTAssertLessThan(styleRange.upperBound, head.lowerBound)
        } else {
            XCTFail("theme style or </head> missing")
        }

        // Default (standard) style: placeholder consumed, empty class.
        XCTAssertFalse(out.contains("__BODY_CLASS__"),
                       "No body-class placeholder may survive assembly")
        XCTAssertTrue(out.contains("<body class=\"\">"))

        // Standard links no skin at all; both markers consumed.
        XCTAssertFalse(out.contains(MarkdownLatexView.skinSentinel))
        XCTAssertFalse(out.contains(MarkdownLatexView.themeSentinel))

        // The script-src directive must NOT permit 'unsafe-inline' — that is
        // what makes the nonce meaningful (it would re-enable inline on*
        // handlers). Isolate the real CSP content attribute first (so we
        // don't match the explanatory comment), then its script-src.
        guard let cspStart = out.range(of: "Content-Security-Policy\" content=\""),
              let cspEnd = out.range(of: "\"", range: cspStart.upperBound..<out.endIndex) else {
            return XCTFail("Could not locate CSP meta content attribute")
        }
        let policy = String(out[cspStart.upperBound..<cspEnd.lowerBound])
        guard let r = policy.range(of: "script-src ") else {
            return XCTFail("Could not locate script-src directive")
        }
        let end = policy.range(of: ";", range: r.upperBound..<policy.endIndex)?.lowerBound ?? policy.endIndex
        let scriptSrc = String(policy[r.upperBound..<end])
        XCTAssertFalse(scriptSrc.contains("unsafe-inline"),
                       "script-src must not contain 'unsafe-inline'")
        XCTAssertTrue(scriptSrc.contains("'nonce-\(nonce)'"),
                      "script-src must carry the substituted nonce")
    }

    func testCSPNonceIsRandomAndWellFormed() throws {
        let a = MarkdownLatexView.makeCSPNonce()
        let b = MarkdownLatexView.makeCSPNonce()
        XCTAssertNotEqual(a, b, "Each load must get a fresh nonce")
        XCTAssertFalse(a.isEmpty)
        // 16 random bytes → 24 base64 chars (with padding).
        XCTAssertEqual(a.count, 24)
        // base64 alphabet only (no quotes/spaces that would break the attr).
        let allowed = CharacterSet(charactersIn:
            "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/=")
        XCTAssertTrue(a.unicodeScalars.allSatisfy { allowed.contains($0) },
                      "Nonce must be plain base64")
    }

    // MARK: - ViewModel store / memory-pressure handling

    @MainActor
    func testStoreReturnsSameViewModelForKey() {
        let store = makeIsolatedStore()
        let first = store.viewModel(for: "msg-1")
        let second = store.viewModel(for: "msg-1")
        XCTAssertTrue(first === second, "Same key must return the cached ViewModel")
    }

    @MainActor
    func testResetDrainsCachedViewModels() {
        let store = makeIsolatedStore()
        let before = store.viewModel(for: "msg-1")
        store.reset()
        let after = store.viewModel(for: "msg-1")
        XCTAssertFalse(before === after, "After reset the ViewModel must be rebuilt fresh")
    }

    @MainActor
    func testReleaseCachedRenderersDrainsStore() {
        let store = MarkdownLatexViewModelStore.shared
        store.reset()
        defer { store.reset() }

        let before = store.viewModel(for: "msg-1")
        MDLatex.releaseCachedRenderers()
        let after = store.viewModel(for: "msg-1")
        XCTAssertFalse(before === after, "releaseCachedRenderers() must drain the cache")
    }

    @MainActor
    func testLRUEvictionRespectsCapacity() {
        let store = makeIsolatedStore(capacity: 2)

        let oldest = store.viewModel(for: "a")   // LRU position
        _ = store.viewModel(for: "b")
        _ = store.viewModel(for: "c")             // exceeds cap of 2 → evicts "a"

        let reborn = store.viewModel(for: "a")
        XCTAssertFalse(oldest === reborn, "Least-recently-used entry should have been evicted at capacity")

        // Re-creating "a" evicted "b" (then the oldest); "c" stays cached.
        let cFirst = store.viewModel(for: "c")
        let cAgain = store.viewModel(for: "c")
        XCTAssertTrue(cFirst === cAgain, "Recently-used entry should remain cached")
    }

    @MainActor
    func testLRUHitRefreshesRecency() {
        let store = makeIsolatedStore(capacity: 2)

        let a = store.viewModel(for: "a")
        _ = store.viewModel(for: "b")
        _ = store.viewModel(for: "a")   // touch "a" → now most-recently-used
        _ = store.viewModel(for: "c")   // evicts "b" (now the oldest), not "a"

        let aAgain = store.viewModel(for: "a")
        XCTAssertTrue(a === aAgain, "Touching a key must protect it from the next eviction")
    }

    @MainActor
    func testRecordedHeightSurvivesEvictionAndResetClears() {
        let store = makeIsolatedStore(capacity: 1)

        // Record a height for "a", then evict its VM by exceeding the cap.
        _ = store.viewModel(for: "a")
        store.recordHeight(123.0, forKey: "a", width: 300, templateSignature: "t")
        _ = store.viewModel(for: "b")   // cap 1 → evicts "a"'s ViewModel

        // The height outlives the VM so a rebuilt cell can seed its frame.
        XCTAssertEqual(store.height(forKey: "a", width: 300, templateSignature: "t"), 123.0,
                       "Recorded height must survive LRU eviction of its ViewModel")

        // Unmeasured keys report nil.
        XCTAssertNil(store.height(forKey: "never-measured", width: 300, templateSignature: "t"))

        // reset() drops the height cache too.
        store.reset()
        XCTAssertNil(store.height(forKey: "a", width: 300, templateSignature: "t"),
                     "reset() must clear the recorded heights")
    }

    // MARK: - Bundled KaTeX (no-CDN) loading

    /// End-to-end guard for the vendored KaTeX dist: loads the production
    /// skeleton into a real WKWebView with the bundle resource dir as base
    /// URL (exactly what `WebView.makeUIView` does) and asserts KaTeX core,
    /// auto-render AND the mhchem plugin all executed — from local files,
    /// under the nonce-only CSP (the jsdelivr host is no longer allowed, so
    /// a regression to CDN URLs or a missing/misplaced KatexAssets resource
    /// fails this test rather than a device smoke test).
    @MainActor
    func testBundledKatexExecutesFromLocalAssets() {
        let html = MarkdownLatexView.assembleTemplate(
            raw: MarkdownLatexView.rawKatexTemplate,
            styles: "",
            nonce: MarkdownLatexView.makeCSPNonce()
        )
        let webView = loadSkeleton(html)

        // didFinish implies the parse-blocking <script src> tags ran; verify
        // each library is live and mhchem's \ce macro actually renders.
        let js = #"""
        (function() {
            try {
                if (typeof katex === 'undefined') { return 'katex.min.js did not load'; }
                if (typeof renderMathInElement === 'undefined') { return 'auto-render.min.js did not load'; }
                var out = katex.renderToString('\\ce{H2O}');
                if (out.indexOf('katex') < 0) { return 'renderToString produced no KaTeX markup'; }
                return 'ok';
            } catch (e) { return 'threw: ' + e.message; }
        })()
        """#
        XCTAssertEqual(evaluate(js, in: webView), "ok")
    }

    // MARK: - Skins

    /// The sample skin in `Fixtures/`.
    private var testSkin: RenderStyle { RenderStyle.testSkin() }

    func testStandardStyleAddsNothingToThePage() {
        XCTAssertEqual(RenderStyle.standard.name, "")
        XCTAssertEqual(RenderStyle.standard.headTags, "")
    }

    func testInvalidSkinNameThrows() {
        for name in ["", "Paper", "1paper", "paper card", "paper\"><script>", "paper_card"] {
            XCTAssertThrowsError(try RenderStyle(name: name, css: "body { color: red; }"), name) { error in
                XCTAssertEqual(error as? RenderStyleError, .invalidName(name))
            }
        }
        XCTAssertThrowsError(try RenderStyle.skin(named: "Bad Name", in: .module)) { error in
            XCTAssertEqual(error as? RenderStyleError, .invalidName("Bad Name"))
        }
    }

    func testHeadTagsInlineTheSkinAndNonceItsScript() {
        let skin = RenderStyle.make("paper", css: "body.paper { color: red; }", script: "window.MDLatexSkin = {};")
        XCTAssertEqual(skin.headTags, """
        <style>body.paper { color: red; }</style>
        <script nonce="__CSP_NONCE__">window.MDLatexSkin = {};</script>
        """)
        XCTAssertFalse(RenderStyle.make("paper", css: "x").headTags.contains("<script"),
                       "a skin without a script adds no script tag")
    }

    func testClosingTagsInsideSkinSourceAreEscaped() {
        let skin = RenderStyle.make("paper", css: "/* </style> */", script: "var s = '</SCRIPT>';")
        XCTAssertTrue(skin.headTags.contains("/* <\\/style> */"), skin.headTags)
        XCTAssertTrue(skin.headTags.contains("var s = '<\\/SCRIPT>';"), skin.headTags)
        XCTAssertEqual(skin.headTags.components(separatedBy: "</style>").count, 2)
        XCTAssertEqual(skin.headTags.components(separatedBy: "</script>").count, 2)
    }

    func testAssembleTemplateStampsTheSkinNameAndInlinesIt() {
        let skin = RenderStyle.make("paper", css: "body.paper { color: red; }", script: "1;")
        let page = MarkdownLatexView.assembleTemplate(
            raw: MarkdownLatexView.rawKatexTemplate, styles: "", nonce: "n", style: skin)
        XCTAssertTrue(page.contains("<body class=\"paper\">"))
        XCTAssertTrue(page.contains("<style>body.paper { color: red; }</style>"))
        XCTAssertTrue(page.contains("<script nonce=\"n\">1;</script>"), "skin script must carry the per-load nonce")
        XCTAssertFalse(page.contains(MarkdownLatexView.skinSentinel))
        XCTAssertFalse(page.contains("__BODY_CLASS__"))
    }

    func testSkinSignatureTracksItsContent() {
        let a = RenderStyle.make("paper", css: "body.paper { color: red; }")
        XCTAssertEqual(a, RenderStyle.make("paper", css: "body.paper { color: red; }"))
        XCTAssertNotEqual(a, RenderStyle.make("paper", css: "body.paper { color: blue; }"))
        XCTAssertNotEqual(a, RenderStyle.make("paper", css: "body.paper { color: red; }", script: "1;"))
        XCTAssertNotEqual(a, RenderStyle.make("card", css: "body.paper { color: red; }"))

        let theme = ThemeConfiguration(fontSize: 14)
        XCTAssertNotEqual(theme.with(style: a).templateSignature,
                          theme.with(style: RenderStyle.make("paper", css: "body.paper { color: blue; }")).templateSignature,
                          "editing a skin must reload the page that shows it")
    }

    func testSkinNamedLoadsFilesAndServesBundleURLs() throws {
        let skin = testSkin
        XCTAssertEqual(skin.name, "testskin")
        XCTAssertTrue(skin.css.contains("url(\"mdl-resource://"), "dot.png and the font are served over mdl-resource:")
        XCTAssertFalse(skin.css.contains("url('dot.png')"))
        XCTAssertFalse(skin.css.contains("base64,"), "nothing is inlined any more")
        XCTAssertTrue(skin.script?.contains("window.MDLatexSkin") == true)
        XCTAssertEqual(try RenderStyle.skin(named: "testskin", in: .module), skin, "cached per bundle and name")
        XCTAssertThrowsError(try RenderStyle.skin(named: "no-such-skin", in: .module)) { error in
            XCTAssertEqual(error as? RenderStyleError, .stylesheetNotFound("no-such-skin.css"))
        }
    }

    func testSourceInitResolvesURLsOnlyWithAResourceBundle() throws {
        let css = ".x { background: url(dot.png); }"
        XCTAssertTrue(try RenderStyle(name: "x", css: css, resourceBundle: .module).css.contains("mdl-resource://"))
        XCTAssertThrowsError(try RenderStyle(name: "x", css: css)) { error in
            XCTAssertEqual(error as? RenderStyleError, .resourceNotFound("dot.png"))
        }
    }

    @MainActor
    func testTemplateReassemblesWhenTheSkinChanges() {
        let store = makeIsolatedStore()
        let key = "skin-reassemble"

        let standard = MarkdownLatexView(markdownContent: "x", cellKey: key, store: store)
            .themeConfiguration(ThemeConfiguration(fontSize: 16))
        standard.loadKatexTemplateIfNeeded()
        let vm = store.viewModel(for: key)
        XCTAssertTrue(vm.katexTemplate.contains("<body class=\"\">"))
        let firstSignature = vm.templateSignature

        // Same cell, same theme → cached, nothing re-assembled.
        let again = MarkdownLatexView(markdownContent: "x", cellKey: key, store: store)
            .themeConfiguration(ThemeConfiguration(fontSize: 16))
        let before = vm.katexTemplate
        again.loadKatexTemplateIfNeeded()
        XCTAssertEqual(vm.katexTemplate, before, "Unchanged theme must reuse the cached skeleton")

        // Same cell, now skinned → re-assembled with the class and the skin.
        let skinned = MarkdownLatexView(markdownContent: "x", cellKey: key, store: store)
            .themeConfiguration(ThemeConfiguration(fontSize: 16, style: testSkin))
        skinned.loadKatexTemplateIfNeeded()
        XCTAssertTrue(vm.katexTemplate.contains("<body class=\"testskin\">"))
        XCTAssertNotEqual(vm.templateSignature, firstSignature)
    }

    /// Loads a skinned skeleton into a real WKWebView: the skin CSS applies
    /// (its image points at `mdl-resource:`), and the skin script runs
    /// under the nonce with both hooks called.
    @MainActor
    func testSkinStylesAndHooksRunInTheWebView() {
        let html = MarkdownLatexView.assembleTemplate(
            raw: MarkdownLatexView.rawKatexTemplate,
            styles: "body { font-size: 16px; }",
            nonce: MarkdownLatexView.makeCSPNonce(),
            style: testSkin
        )
        let webView = loadSkeleton(html)

        let js = #"""
        (function() {
            renderAllContent('<p>Hello</p>');
            var page = document.getElementById('page');
            var content = document.getElementById('content');
            return [
                document.body.className,
                getComputedStyle(page).backgroundColor,
                getComputedStyle(content).backgroundImage.indexOf('mdl-resource://') >= 0 ? 'image' : 'no-image',
                document.body.dataset.skinApplied,
                Number(content.dataset.afterRenders) >= 1 ? 'after-render' : 'no-after-render'
            ].join('|');
        })()
        """#
        XCTAssertEqual(evaluate(js, in: webView), "testskin|rgb(1, 2, 3)|image|yes|after-render")
    }

    /// Regression guard: the STANDARD skeleton carries no skin class and
    /// keeps the theme colour on the page.
    @MainActor
    func testStandardTemplateHasNoSkinClass() {
        let html = MarkdownLatexView.assembleTemplate(
            raw: MarkdownLatexView.rawKatexTemplate,
            styles: "body { color: #ff0000; background-color: transparent; font-size: 16px; }",
            nonce: MarkdownLatexView.makeCSPNonce()
        )
        let webView = loadSkeleton(html)

        let js = #"""
        (function() {
            var page = document.getElementById('page');
            return [
                document.body.className === '' ? 'no-class' : 'has-class',
                window.MDLatexSkin ? 'skin' : 'no-skin',
                getComputedStyle(page).color,
                getComputedStyle(page).backgroundColor
            ].join('|');
        })()
        """#
        XCTAssertEqual(evaluate(js, in: webView),
                       "no-class|no-skin|rgb(255, 0, 0)|rgba(0, 0, 0, 0)")
    }

    // MARK: - WKWebView harness

    /// Loads an assembled skeleton into a real 320x480 `WKWebView` with the
    /// package bundle's resource dir as the base URL — exactly what
    /// `WebView.makeUIView` does — and returns once `didFinish` has fired
    /// (i.e. every parse-blocking `<script src>` has run).
    @MainActor
    func loadSkeleton(_ html: String,
                      file: StaticString = #filePath,
                      line: UInt = #line) -> WKWebView {
        let webView = WebViewPool.makeWebView()
        webView.frame = CGRect(x: 0, y: 0, width: 320, height: 480)
        let delegate = NavigationSpy()
        // `navigationDelegate` is weak — hold the spy for the whole test so ARC
        // can't release it at its last use and swallow `didFinish`.
        navigationSpies.append(delegate)
        webView.navigationDelegate = delegate
        let finished = expectation(description: "skeleton didFinish")
        delegate.onFinish = { finished.fulfill() }
        webView.loadHTMLString(html, baseURL: MarkdownLatexView.resourceBaseURL)
        // The first web view in a run pays WebKit's cold process launch,
        // which can pass 15s on a loaded simulator.
        wait(for: [finished], timeout: webKitTimeout)
        return webView
    }

    /// Strong storage for the `loadSkeleton` navigation delegates.
    private var navigationSpies: [NavigationSpy] = []

    /// Runs a synchronous JS expression that returns a verdict string, and
    /// reports an `evaluateJavaScript` failure as the verdict itself so an
    /// assertion mismatch names the cause.
    @MainActor
    func evaluate(_ js: String, in webView: WKWebView) -> String {
        let evaluated = expectation(description: "evaluated")
        var verdict = ""
        webView.evaluateJavaScript(js) { result, error in
            verdict = (result as? String) ?? "evaluateJavaScript failed: \(String(describing: error))"
            evaluated.fulfill()
        }
        wait(for: [evaluated], timeout: webKitTimeout)
        return verdict
    }

    private final class NavigationSpy: NSObject, WKNavigationDelegate {
        var onFinish: (() -> Void)?
        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            onFinish?()
            onFinish = nil
        }
    }
}
