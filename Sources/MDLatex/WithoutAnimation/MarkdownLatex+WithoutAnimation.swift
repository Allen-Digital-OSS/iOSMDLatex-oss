//
//  MarkdownLatex+WithoutAnimation.swift
//  MDLatex
//
//  Created by Kumar shubham on 23/12/24.
//

import SwiftUI
import Down

// MARK: - One-Go Rendering
extension MarkdownLatexView {

    // MARK: - Per-process template caches
    //
    // The assembled `katexTemplate` depends on `themeConfig` (fontColor /
    // backgroundColor / fontSize / fontFamily), so we can't hoist the
    // whole template as a global `static let`. But two of its inputs ARE
    // per-process invariants and were being recomputed on every fresh
    // `ViewModel` (which used to happen on every cell scroll-off + back-in
    // before Fix 1):
    //
    //   1. The raw `katex_template.html` bundle read — pure disk IO,
    //      identical bytes every time.
    //   2. The base64-encoded `@font-face` block — TTF base64 encoding
    //      of a 50–200KB font file is the dominant cost in
    //      `loadCustomFont()`. The encoded result only depends on the
    //      font family name.
    //
    // Hoisting these alone shaves the steady-state cost of
    // `loadKatexTemplateIfNeeded()` down to pure string interpolation +
    // a single `replacingOccurrences` of `</head>`, even on a brand-new
    // ViewModel (cache miss in the LRU store).
    static let rawKatexTemplate: String = {
        guard let path = Bundle.module.url(forResource: "katex_template", withExtension: "html"),
              let html = try? String(contentsOf: path) else {
            fatalError("Unable to load KaTeX template.")
        }
        return html
    }()

    /// Cache of @font-face CSS blocks keyed by font family. The base64
    /// encoding of the TTF data was the expensive line in
    /// `loadCustomFont()` — hoisted here so it runs at most once per
    /// distinct font family per process. Guarded by a lock because
    /// SwiftUI may construct `MarkdownLatexView` from off-main during
    /// preview rendering on some Xcode versions.
    private static var fontFaceCache: [String: String] = [:]
    private static let fontFaceCacheLock = NSLock()

    /// Returns a cached `@font-face { ... }` CSS block for the given
    /// family. First call for a family encodes the TTF; subsequent calls
    /// return the cached string. Falls back to a `local(...)` declaration
    /// if the TTF can't be loaded from the main bundle (mirrors the
    /// original `loadCustomFont()` fallback path).
    static func cachedFontFace(forFamily family: String) -> String {
        fontFaceCacheLock.lock()
        defer { fontFaceCacheLock.unlock() }

        if let cached = fontFaceCache[family] {
            return cached
        }

        let block: String
        if let fontURL = Bundle.main.url(forResource: family, withExtension: "ttf"),
           let fontData = try? Data(contentsOf: fontURL) {
            let base64Font = fontData.base64EncodedString()
            block = """
            @font-face {
                font-family: '\(family)';
                src: url(data:font/truetype;charset=utf-8;base64,\(base64Font)) format('truetype');
                font-weight: normal;
                font-style: normal;
            }
            """
        } else {
            debugPrint("Warning: Unable to load font \(family). Using system fonts.")
            block = """
            @font-face {
                font-family: '\(family)';
                src: local('-apple-system'), local('BlinkMacSystemFont'), local('Arial');
            }
            """
        }
        fontFaceCache[family] = block
        return block
    }

    /// Loads the KaTeX skeleton from bundle if not already loaded,
    /// injecting the custom font & style. Uses per-process caches for
    /// the raw template + the base64-encoded @font-face block; only the
    /// per-instance `<style>` CSS interpolation and the `</head>`
    /// substitution run per call. Was ~300–500ms of disk-IO + base64 +
    /// regex per fresh ViewModel; now ~sub-millisecond after first call.
    func loadKatexTemplateIfNeeded() {
        guard katexTemplate.isEmpty else { return }

        let fontFace = Self.cachedFontFace(forFamily: themeConfig.fontFamily)
        let styles = generateStyles(fontFace: fontFace)

        katexTemplate = Self.assembleTemplate(
            raw: Self.rawKatexTemplate,
            styles: styles,
            nonce: Self.makeCSPNonce()
        )
        // Hoist onto the VM so a scroll-in remount seeds `@State` from it
        // (no spinner flash while it re-assembles).
        viewModel.katexTemplate = katexTemplate
    }

    /// A fresh, unguessable Content-Security-Policy nonce for a single
    /// template load. The skeleton ships with a `__CSP_NONCE__`
    /// placeholder in both the CSP `<meta>` and the inline renderer
    /// `<script>` tag; substituting a per-load random value means the
    /// renderer block is the ONLY inline script the engine will run.
    /// Inline event handlers / `javascript:` URLs smuggled in via caller
    /// content can't carry the nonce, so the engine refuses to execute
    /// them — the engine-level half of the defense-in-depth pair with
    /// the `sanitizeHTML` DOM scrub. 16 bytes from the system CSPRNG
    /// (`SystemRandomNumberGenerator`), base64-encoded.
    static func makeCSPNonce() -> String {
        var rng = SystemRandomNumberGenerator()
        var bytes = [UInt8](repeating: 0, count: 16)
        for i in bytes.indices { bytes[i] = UInt8.random(in: .min ... .max, using: &rng) }
        return Data(bytes).base64EncodedString()
    }

    /// Pure, side-effect-free template assembly so it can be unit-tested
    /// without constructing a `View`. Injects the per-instance `<style>`
    /// block ahead of `</head>` and substitutes the CSP nonce placeholder
    /// in both the `<meta>` policy and the inline `<script nonce=…>` tag.
    static func assembleTemplate(raw: String, styles: String, nonce: String) -> String {
        raw
            .replacingOccurrences(of: "</head>", with: "<style>\(styles)</style></head>")
            .replacingOccurrences(of: "__CSP_NONCE__", with: nonce)
    }
    
    /// One-go rendering with caching
    func renderAllContentAtOnceCached() {
        // Already painted into this retained WebView's DOM — skip the re-inject
        // on a scroll-in remount (it would repaint + re-post height: the
        // flicker). A fresh/pooled WebView has `displayedContent == nil`.
        guard viewModel.displayedContent != markdownContent else {
            onLoadingComplete?(viewModel.renderedHTMLCache[markdownContent] ?? "")
            return
        }

        if let cachedHTML = viewModel.renderedHTMLCache[markdownContent] {
            // If we already generated final HTML for this Markdown, reuse it
            debugPrint("Using cached HTML for non-animated flow")
            injectAllContentIntoWebView(cachedHTML)
        } else {
            // Convert from Markdown -> final HTML, store in cache, then inject
            let finalHTML = convertMarkdownToHTML(markdownContent)
            viewModel.renderedHTMLCache[markdownContent] = finalHTML
            injectAllContentIntoWebView(finalHTML)
        }
    }
    
    /// Convert from Markdown & LaTeX -> final HTML.
    /// Internal (not private) so the `.words` word-reveal path can reuse
    /// the exact same full-content pipeline (LaTeX extract → table
    /// preprocess → Down → LaTeX restore).
    func convertMarkdownToHTML(_ markdown: String) -> String {
        // 1) Extract LaTeX
        let (strippedMarkdown, latexSegments) = MarkdownLatexParser.extractLatexSegments(from: markdown)
        // 2) Pre-process tables (convert markdown tables to HTML since basic cmark doesn't support them)
        let processedMarkdown = preprocessTablesInMarkdown(strippedMarkdown)
        // 3) Convert processed Markdown -> HTML
        let down = Down(markdownString: processedMarkdown)
        let markdownHTML: String
        do {
            // Enable available Down options (basic cmark, no GFM tables yet)
            markdownHTML = try down.toHTML([
                .validateUTF8,
                .smart,
                .unsafe  // Allow raw HTML for custom table handling
            ])
        } catch {
            debugPrint("Failed to render Markdown:", error)
            return ""
        }
        // 4) Re-inject LaTeX into the HTML
        let final = MarkdownLatexParser.restoreLatexSegments(into: markdownHTML, latexSegments: latexSegments)
        return final
    }
    
    /// Pre-process GFM tables to HTML (basic cmark doesn't support them).
    /// Internal so all render paths share one implementation.
    func preprocessTablesInMarkdown(_ markdown: String) -> String {
        let lines = markdown.components(separatedBy: .newlines)
        var processedLines: [String] = []
        var i = 0
        
        while i < lines.count {
            let line = lines[i]
            
            // Check if this line looks like a table header (contains |)
            if line.contains("|") && !line.trimmingCharacters(in: .whitespaces).isEmpty {
                // Look ahead to see if next line is a separator (contains | and -)
                if i + 1 < lines.count {
                    let nextLine = lines[i + 1]
                    if nextLine.contains("|") && nextLine.contains("-") {
                        // This looks like a markdown table, process it
                        let (tableHTML, consumedLines) = convertMarkdownTableToHTML(startingAt: i, in: lines)
                        processedLines.append(tableHTML)
                        i += consumedLines
                        continue
                    }
                }
            }
            
            // Regular line, just add it
            processedLines.append(line)
            i += 1
        }
        
        return processedLines.joined(separator: "\n")
    }
    
    /// Process markdown content in a table cell
    func processTableCellMarkdown(_ cellContent: String) -> String {
        // Skip processing if cell is empty or only contains whitespace
        let trimmedContent = cellContent.trimmingCharacters(in: .whitespaces)
        guard !trimmedContent.isEmpty else { return cellContent }
        
        // Use Down to process markdown in the cell content
        let down = Down(markdownString: trimmedContent)
        do {
            let cellHTML = try down.toHTML([
                .validateUTF8,
                .smart,
                .unsafe
            ])
            // Remove the wrapping <p> tags that Down adds for inline content
            let cleanHTML = cellHTML
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .replacingOccurrences(of: "^<p>", with: "", options: .regularExpression)
                .replacingOccurrences(of: "</p>$", with: "", options: .regularExpression)
            return cleanHTML
        } catch {
            // If markdown processing fails, return original content
            return cellContent
        }
    }
    
    /// Convert a markdown table to HTML table
    func convertMarkdownTableToHTML(startingAt startIndex: Int, in lines: [String]) -> (html: String, consumedLines: Int) {
        var tableRows: [String] = []
        var i = startIndex
        
        // Process header
        if i < lines.count {
            let headerLine = lines[i]
            let headerCells = headerLine.components(separatedBy: "|")
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
            
            if !headerCells.isEmpty {
                let headerHTML = headerCells.map { "<th>\(processTableCellMarkdown($0))</th>" }.joined()
                tableRows.append("<tr>\(headerHTML)</tr>")
                i += 1
            }
        }
        
        // Skip separator line (if exists)
        if i < lines.count && lines[i].contains("-") && lines[i].contains("|") {
            i += 1
        }
        
        // Process data rows
        while i < lines.count {
            let line = lines[i]
            if line.contains("|") && !line.trimmingCharacters(in: .whitespaces).isEmpty {
                let dataCells = line.components(separatedBy: "|")
                    .map { $0.trimmingCharacters(in: .whitespaces) }
                    .filter { !$0.isEmpty }
                
                if !dataCells.isEmpty {
                    let dataHTML = dataCells.map { "<td>\(processTableCellMarkdown($0))</td>" }.joined()
                    tableRows.append("<tr>\(dataHTML)</tr>")
                    i += 1
                } else {
                    break
                }
            } else {
                break
            }
        }
        
        let tableHTML = """
        <table>
        <thead>
        \(tableRows.first ?? "")
        </thead>
        <tbody>
        \(tableRows.dropFirst().joined(separator: "\n"))
        </tbody>
        </table>
        """
        
        return (tableHTML, i - startIndex)
    }
    
    /// Calls `renderAllContent(html)` in the KaTeX skeleton to replace <div id="content"> with final HTML
    private func injectAllContentIntoWebView(_ html: String) {
        guard !html.isEmpty else { return }
        let escapedHTML = escapeForJavaScript(html)
        let js = """
        (function() {
            renderAllContent(`\(escapedHTML)`, function() {
                // Additional safety check after KaTeX renders
                setTimeout(updateHeight, 100);
            });
        })();
        """
        viewModel.webViewRef.evaluateJavaScript(js) { _, error in
            if let error = error {
                debugPrint("Error injecting HTML:", error)
            } else {
                self.viewModel.displayedContent = self.markdownContent
                self.onLoadingComplete?(html)
            }
        }
    }
}
