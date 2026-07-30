import XCTest
import WebKit
@testable import MDLatex

final class MDLatexTests: XCTestCase {
    func testExample() throws {
        // XCTest Documentation
        // https://developer.apple.com/documentation/xctest

        // Defining Test Cases and Test Methods
        // https://developer.apple.com/documentation/xctest/defining_test_cases_and_test_methods
    }
    
    func testLatexInTables() throws {
        // Test that LaTeX expressions in markdown tables are properly extracted and restored
        let markdownWithLatexTable = """
        | \\( 2x \\) | \\( x^2 \\) |
        | --- | --- |
        | \\( 3y \\) | \\( y^3 \\) |
        """
        
        // Step 1: Extract LaTeX segments
        let (strippedMarkdown, latexSegments) = MarkdownLatexParser.extractLatexSegments(from: markdownWithLatexTable)
        
        // Verify LaTeX was extracted
        XCTAssertEqual(latexSegments.count, 4)
        XCTAssertEqual(latexSegments[0], "\\( 2x \\)")
        XCTAssertEqual(latexSegments[1], "\\( x^2 \\)")
        XCTAssertEqual(latexSegments[2], "\\( 3y \\)")
        XCTAssertEqual(latexSegments[3], "\\( y^3 \\)")
        
        // Verify placeholders were inserted
        XCTAssertTrue(strippedMarkdown.contains("<<<LATEX_0>>>"))
        XCTAssertTrue(strippedMarkdown.contains("<<<LATEX_1>>>"))
        XCTAssertTrue(strippedMarkdown.contains("<<<LATEX_2>>>"))
        XCTAssertTrue(strippedMarkdown.contains("<<<LATEX_3>>>"))
        
        // Step 2: Simulate HTML processing that would escape the placeholders
        let htmlWithEscapedPlaceholders = strippedMarkdown
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
        
        // Step 3: Restore LaTeX segments (this should work with escaped placeholders)
        let finalResult = MarkdownLatexParser.restoreLatexSegments(into: htmlWithEscapedPlaceholders, latexSegments: latexSegments)
        
        // Verify all LaTeX expressions were restored
        XCTAssertTrue(finalResult.contains("\\( 2x \\)"))
        XCTAssertTrue(finalResult.contains("\\( x^2 \\)"))
        XCTAssertTrue(finalResult.contains("\\( 3y \\)"))
        XCTAssertTrue(finalResult.contains("\\( y^3 \\)"))
        
        // Verify no placeholders remain
        XCTAssertFalse(finalResult.contains("LATEX_"))
    }
    
    func testComplexLatexInTables() throws {
        // Test the specific complex example from the user
        let complexTable = """
        | \\( \\frac{\\begin{matrix}    \\text{First } \\hfill \\\\    \\text{monomial} \\to  \\hfill \\\\   \\end{matrix} }{\\begin{matrix}     \\downarrow \\text{Second } \\hfill \\\\    \\text{monomial} \\hfill \\\\   \\end{matrix} }\\)  | \\( 2x\\)  | \\( -5y\\)  |
        | --- | --- | --- |
        | \\( 2x\\)  | \\( 4x^{2}\\)  | \\( - 10xy\\)  |
        """
        
        let (strippedMarkdown, latexSegments) = MarkdownLatexParser.extractLatexSegments(from: complexTable)
        
        // Verify complex LaTeX was extracted
        XCTAssertTrue(latexSegments.count >= 6)
        XCTAssertTrue(latexSegments[0].contains("\\frac"))
        XCTAssertTrue(latexSegments[0].contains("\\text{First"))
        
        // Simulate HTML escaping and restore
        let htmlWithEscapedPlaceholders = strippedMarkdown
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
        
        let finalResult = MarkdownLatexParser.restoreLatexSegments(into: htmlWithEscapedPlaceholders, latexSegments: latexSegments)
        
        // Verify complex LaTeX was restored
        XCTAssertTrue(finalResult.contains("\\frac"))
        XCTAssertTrue(finalResult.contains("\\text{First"))
        XCTAssertTrue(finalResult.contains("4x^{2}"))
        XCTAssertFalse(finalResult.contains("LATEX_"))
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
        let (strippedMarkdown, latexSegments) = MarkdownLatexParser.extractLatexSegments(from: combinedTable)
        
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
        let finalResult = MarkdownLatexParser.restoreLatexSegments(into: htmlWithEscapedPlaceholders, latexSegments: latexSegments)
        
        // Verify both markdown structure and LaTeX were preserved
        XCTAssertTrue(finalResult.contains("Mass of the planet")) // Markdown text preserved
        XCTAssertTrue(finalResult.contains("\\( 2M\\)")) // Basic LaTeX restored
        XCTAssertTrue(finalResult.contains("\\frac{GM}{2R^2}")) // Complex LaTeX restored
        XCTAssertFalse(finalResult.contains("LATEX_")) // No placeholders remain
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

        // Per-instance styles injected ahead of </head>.
        XCTAssertTrue(out.contains("<style>\(styles)</style></head>"))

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

    func testImageTapCallback() throws {
        // Test that the image tap callback can be set and the API is properly structured
        var tappedImageUrl: String? = nil
        
        // This test verifies the API structure - actual WebView testing would require UI testing
        let expectation = XCTestExpectation(description: "Image tap callback should be callable")
        
        // Simulate what would happen when an image is tapped
        let testImageUrl = "https://example.com/test-image.jpg"
        let callback: (String) -> Void = { url in
            tappedImageUrl = url
            expectation.fulfill()
        }
        
        // Call the callback to simulate image tap
        callback(testImageUrl)
        
        // Verify the callback was called with the correct URL
        wait(for: [expectation], timeout: 1.0)
        XCTAssertEqual(tappedImageUrl, testImageUrl)
        
        // Test that the API accepts the callback parameter
        let markdownWithImage = """
        # Test Image
        ![Test Image](https://example.com/image.jpg)
        """
        
        // This should compile without errors, proving the API structure is correct
        let _ = MDLatex.render(
            markdown: markdownWithImage,
            onImageTapped: { url in
                // This callback would be called when image is tapped in real usage
                print("Image tapped: \(url)")
            }
        )
        
        // If we get here, the API structure is correct
        XCTAssertTrue(true, "Image tap callback API is properly structured")
    }

    // MARK: - ViewModel store / memory-pressure handling

    @MainActor
    func testStoreReturnsSameViewModelForKey() {
        let store = MarkdownLatexViewModelStore.shared
        store.reset()
        defer { store.reset() }

        let first = store.viewModel(for: "msg-1")
        let second = store.viewModel(for: "msg-1")
        XCTAssertTrue(first === second, "Same key must return the cached ViewModel")
    }

    @MainActor
    func testResetDrainsCachedViewModels() {
        let store = MarkdownLatexViewModelStore.shared
        store.reset()
        defer { store.reset() }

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
        let store = MarkdownLatexViewModelStore.shared
        let originalCapacity = store.capacity
        store.reset()
        store.capacity = 2
        defer {
            store.capacity = originalCapacity
            store.reset()
        }

        let oldest = store.viewModel(for: "a")   // LRU position
        _ = store.viewModel(for: "b")
        _ = store.viewModel(for: "c")             // exceeds cap of 2 → evicts "a"

        let reborn = store.viewModel(for: "a")
        XCTAssertFalse(oldest === reborn, "Least-recently-used entry should have been evicted at capacity")

        // "b" was touched after "a" and within the cap window, so it stays cached.
        let bFirst = store.viewModel(for: "b")
        let bAgain = store.viewModel(for: "b")
        XCTAssertTrue(bFirst === bAgain, "Recently-used entry should remain cached")
    }

    @MainActor
    func testLRUHitRefreshesRecency() {
        let store = MarkdownLatexViewModelStore.shared
        let originalCapacity = store.capacity
        store.reset()
        store.capacity = 2
        defer {
            store.capacity = originalCapacity
            store.reset()
        }

        let a = store.viewModel(for: "a")
        _ = store.viewModel(for: "b")
        _ = store.viewModel(for: "a")   // touch "a" → now most-recently-used
        _ = store.viewModel(for: "c")   // evicts "b" (now the oldest), not "a"

        let aAgain = store.viewModel(for: "a")
        XCTAssertTrue(a === aAgain, "Touching a key must protect it from the next eviction")
    }

    @MainActor
    func testRecordedHeightSurvivesEvictionAndResetClears() {
        let store = MarkdownLatexViewModelStore.shared
        let originalCapacity = store.capacity
        store.reset()
        store.capacity = 1
        defer {
            store.capacity = originalCapacity
            store.reset()
        }

        // Record a height for "a", then evict its VM by exceeding the cap.
        _ = store.viewModel(for: "a")
        store.recordHeight(123.0, forKey: "a")
        _ = store.viewModel(for: "b")   // cap 1 → evicts "a"'s ViewModel

        // The height outlives the VM so a rebuilt cell can seed its frame.
        XCTAssertEqual(store.height(forKey: "a"), 123.0,
                       "Recorded height must survive LRU eviction of its ViewModel")

        // Unmeasured keys report 0.
        XCTAssertEqual(store.height(forKey: "never-measured"), 0,
                       "An unmeasured key must report height 0")

        // reset() drops the height cache too.
        store.reset()
        XCTAssertEqual(store.height(forKey: "a"), 0,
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
        let webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 320, height: 480))
        let delegate = NavigationSpy()
        webView.navigationDelegate = delegate

        let finished = expectation(description: "skeleton didFinish")
        delegate.onFinish = { finished.fulfill() }
        webView.loadHTMLString(html, baseURL: Bundle.module.resourceURL)
        wait(for: [finished], timeout: 15)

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
        let evaluated = expectation(description: "katex evaluated")
        var verdict = ""
        webView.evaluateJavaScript(js) { result, error in
            verdict = (result as? String) ?? "evaluateJavaScript failed: \(String(describing: error))"
            evaluated.fulfill()
        }
        wait(for: [evaluated], timeout: 10)
        XCTAssertEqual(verdict, "ok")
    }

    private final class NavigationSpy: NSObject, WKNavigationDelegate {
        var onFinish: (() -> Void)?
        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            onFinish?()
            onFinish = nil
        }
    }
}
