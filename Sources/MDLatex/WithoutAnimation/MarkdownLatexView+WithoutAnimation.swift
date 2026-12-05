//
//  MarkdownLatexView+WithoutAnimation.swift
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
    // backgroundColor / fontSize / fontFamily / style), so it can't be a
    // global `static let`. Two of its inputs ARE per-process invariants:
    //
    //   1. The raw `katex_template.html` bundle read — pure disk IO,
    //      identical bytes every time.
    //   2. The `@font-face` block for a family (the font file lookup and
    //      its `mdl-resource:` registration).
    //
    // Hoisting these keeps a skeleton assembly to string building.

    /// Base URL every skeleton is loaded against: MDLatex's resource
    /// directory, so the template's relative `KatexAssets/…` references
    /// resolve to the vendored files (no network).
    static let resourceBaseURL = Bundle.module.resourceURL

    /// The raw skeleton, or `""` when the bundled resource can't be read.
    /// An empty template is a survivable state — `MarkdownLatexView.body`
    /// keeps showing its "Loading Template..." placeholder — so a missing
    /// or unreadable resource logs and degrades instead of trapping the
    /// host app.
    static let rawKatexTemplate: String = {
        guard let path = Bundle.module.url(forResource: "katex_template", withExtension: "html"),
              let html = try? String(contentsOf: path, encoding: .utf8) else {
            MDLatexLog.error("Unable to load KaTeX template")
            return ""
        }
        return html
    }()

    /// Marker in the skeleton's `<head>` replaced by the skin's tags.
    static let skinSentinel = "<!--MDL:SKIN-->"
    /// Marker in the skeleton's `<head>` replaced by the theme `<style>`.
    static let themeSentinel = "<!--MDL:THEME-->"

    /// Cache of @font-face CSS blocks keyed by font family. Guarded by a
    /// lock because SwiftUI may construct `MarkdownLatexView` from off-main
    /// during preview rendering on some Xcode versions.
    private static var fontFaceCache: [String: String] = [:]
    private static let fontFaceCacheLock = NSLock()

    /// Returns a cached `@font-face { ... }` CSS block for the given
    /// family. Fonts shipped with the library (`Fonts/`, the default
    /// theme's face) win over the host app bundle, so a host can select one
    /// by name without shipping the TTF itself. The face, plus its family's
    /// bold face when one is found, is served to the page over
    /// `mdl-resource:` (`ResourceSchemeHandler`) rather than inlined, so a
    /// page doesn't carry the font's bytes. Falls back to a `local(...)`
    /// declaration if no TTF is found.
    static func cachedFontFace(forFamily family: String) -> String {
        fontFaceCacheLock.lock()
        defer { fontFaceCacheLock.unlock() }

        if let cached = fontFaceCache[family] {
            return cached
        }

        let block: String
        let candidates: [(URL?, URL?)] = [
            (Bundle.module.url(forResource: family, withExtension: "ttf", subdirectory: "Fonts"), Bundle.module.resourceURL),
            (Bundle.main.url(forResource: family, withExtension: "ttf"), Bundle.main.resourceURL)
        ]
        // Served over `mdl-resource:` from its bundle; a face that can't be
        // (outside the bundle's resource directory) is inlined instead.
        let served = candidates.lazy.compactMap { file, root -> (file: URL, src: String)? in
            guard let file, let src = Self.fontSource(for: file, root: root) else { return nil }
            return (file, src)
        }.first
        let quotedFamily = cssStringContent(family)
        if let served {
            // Real bold for headings / <strong> when the family has one;
            // see "Bold counterpart" in MarkdownLatexView+Font+CSS.swift.
            // Next to the face first, then the app bundle (the library ships
            // only the default theme's Medium face).
            let folders = [served.file.deletingLastPathComponent(), Bundle.main.resourceURL].compactMap { $0 }
            let boldSrc = Self.boldCounterpartURL(for: served.file, in: folders).flatMap { bold in
                candidates.lazy.compactMap { _, root -> String? in
                    root.flatMap { ResourceRegistry.shared.register(bold, root: $0) }
                }.first ?? Self.inlineFontSource(for: bold)
            }
            if boldSrc != nil { MDLatexLog.debug("Serving bold face for \(family)") }
            block = [
                Self.fontFaceRule(family: quotedFamily, src: served.src, weight: "normal"),
                boldSrc.map { Self.fontFaceRule(family: quotedFamily, src: $0, weight: "bold") }
            ].compactMap { $0 }.joined(separator: "\n")
        } else {
            MDLatexLog.error("Unable to load font \(family); using system fonts")
            block = """
            @font-face {
                font-family: '\(quotedFamily)';
                src: local('-apple-system'), local('BlinkMacSystemFont'), local('Arial');
            }
            """
        }
        fontFaceCache[family] = block
        return block
    }

    /// Assembles the skeleton for `theme` into `viewModel` unless it already
    /// holds one with the same `templateSignature`. Returns whether it
    /// assembled. Called from `init` (so the first body already has the
    /// template) and on theme changes.
    @discardableResult
    static func assembleTemplateIfNeeded(into viewModel: ViewModel, theme: ThemeConfiguration) -> Bool {
        let signature = theme.templateSignature
        guard viewModel.katexTemplate.isEmpty || viewModel.templateSignature != signature else { return false }
        let fontFace = cachedFontFace(forFamily: theme.fontFamily)
        viewModel.katexTemplate = assembleTemplate(
            raw: rawKatexTemplate,
            styles: generateStyles(theme: theme, fontFace: fontFace),
            nonce: makeCSPNonce(),
            style: theme.style,
            allowsRemoteImages: theme.allowsRemoteImages
        )
        viewModel.templateSignature = signature
        return true
    }

    /// Re-assembles the skeleton when the theme inputs changed for this
    /// cell (e.g. the same cellKey now asks for a different skin) —
    /// otherwise the first theme a cell was rendered with would be served
    /// forever from the VM cache — and re-renders the view.
    func loadKatexTemplateIfNeeded(theme: ThemeConfiguration? = nil) {
        if Self.assembleTemplateIfNeeded(into: viewModel, theme: theme ?? themeConfig) {
            viewModel.objectWillChange.send()
        }
    }

    /// A fresh, unguessable Content-Security-Policy nonce for a single
    /// template load. The skeleton ships with a `__CSP_NONCE__`
    /// placeholder in both the CSP `<meta>` and the inline renderer
    /// `<script>` tag; substituting a per-load random value means the
    /// renderer block is the ONLY inline script the engine will run.
    /// Inline event handlers / `javascript:` URLs smuggled in via chat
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
    /// without constructing a `View`.
    ///
    /// The trusted placeholders (`__CSP_NONCE__` in the CSP `<meta>` and
    /// every `<script>` tag, `__BODY_CLASS__` on `<body>`,
    /// `__IMG_SRC_REMOTE__` in the CSP's `img-src`) are substituted
    /// in the raw skeleton first. Then the skin's tags (`RenderStyle`,
    /// script carrying the same nonce) and the theme `<style>` are spliced
    /// in at the `<!--MDL:SKIN-->` / `<!--MDL:THEME-->` markers — each
    /// exactly once, and after every other substitution, so nothing in a
    /// skin's or theme's text is ever rescanned or substituted.
    static func assembleTemplate(raw: String, styles: String, nonce: String,
                                 style: RenderStyle = .standard,
                                 allowsRemoteImages: Bool = true) -> String {
        let base = raw
            .replacingOccurrences(of: "__CSP_NONCE__", with: nonce)
            .replacingOccurrences(of: "__BODY_CLASS__", with: style.name)
            .replacingOccurrences(of: "__IMG_SRC_REMOTE__", with: allowsRemoteImages ? "https: " : "")
        guard let skin = base.range(of: skinSentinel),
              let theme = base.range(of: themeSentinel, range: skin.upperBound..<base.endIndex) else {
            if !raw.isEmpty { MDLatexLog.error("KaTeX template is missing its skin/theme markers") }
            return base
        }
        let themeStyle = "<style>\(RenderStyle.escapeClosingTag("style", in: styles))</style>"
        return String(base[..<skin.lowerBound])
            + style.headTags(nonce: nonce)
            + String(base[skin.upperBound..<theme.lowerBound])
            + themeStyle
            + String(base[theme.upperBound...])
    }
    
    /// One-go rendering with caching
    func renderAllContentAtOnceCached(_ content: String) {
        // Already painted into this retained WebView's DOM — skip the re-inject
        // on a scroll-in remount (it would repaint + re-post height: the
        // flicker). A fresh/pooled WebView has `displayedContent == nil`.
        guard viewModel.displayedContent != content else {
            deliverCompletion(viewModel.renderedHTMLCache[content] ?? "", for: content)
            return
        }

        if let cachedHTML = viewModel.renderedHTMLCache[content] {
            // If we already generated final HTML for this Markdown, reuse it
            MDLatexLog.debug("Using cached HTML")
            injectAllContentIntoWebView(cachedHTML, for: content)
        } else {
            // Convert from Markdown -> final HTML, store in cache, then inject
            let finalHTML = convertMarkdownToHTML(content)
            viewModel.renderedHTMLCache[content] = finalHTML
            injectAllContentIntoWebView(finalHTML, for: content)
        }
    }
    
    /// Convert from Markdown & LaTeX -> final HTML.
    /// Internal (not private) so the `.words` word-reveal path can reuse
    /// the exact same full-content pipeline (LaTeX extract → table
    /// preprocess → Down → LaTeX restore).
    func convertMarkdownToHTML(_ markdown: String) -> String {
        convertMarkdownToHTMLIfPossible(markdown) ?? ""
    }

    /// The one Markdown + LaTeX → HTML pipeline every render path uses
    /// (one-shot, `.chunk`, `.token` promote, `.words`): extract LaTeX to
    /// placeholders → convert pipe tables → Down → restore the LaTeX,
    /// HTML-escaped. `nil` when Down fails.
    func convertMarkdownToHTMLIfPossible(_ markdown: String) -> String? {
        let (strippedMarkdown, latexSegments, token) = MarkdownLatexParser.extractLatexSegments(from: markdown)
        // cmark has no table extension, so pipe tables become HTML first.
        let processedMarkdown = preprocessTablesInMarkdown(strippedMarkdown)
        let markdownHTML: String
        do {
            markdownHTML = try Down(markdownString: processedMarkdown).toHTML(MarkdownLatexParser.downOptions)
        } catch {
            MDLatexLog.error("Markdown render failed (\(markdown.utf8.count) bytes): \(error)")
            return nil
        }
        return MarkdownLatexParser.restoreLatexSegments(into: markdownHTML, latexSegments: latexSegments, token: token)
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
                        // Always advance: a degenerate row (e.g. `|  |  |`) that
                        // yields no cells must not stall the cursor forever.
                        i += max(consumedLines, 1)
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
            let cellHTML = try down.toHTML(MarkdownLatexParser.downOptions)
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
    
    /// Splits a pipe row into cells. Only the OUTER empties produced by a
    /// leading / trailing `|` are dropped; genuinely empty cells in the
    /// middle (`| a || c |`) are kept so columns stay aligned. A row whose
    /// cells are all empty yields `[]`.
    func tableCells(in line: String) -> [String] {
        var cells = line.components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) }
        if cells.first?.isEmpty == true { cells.removeFirst() }
        if cells.last?.isEmpty == true { cells.removeLast() }
        return cells.allSatisfy(\.isEmpty) ? [] : cells
    }

    /// Converts the pipe table starting at `startIndex` to an HTML table.
    func convertMarkdownTableToHTML(startingAt startIndex: Int, in lines: [String]) -> (html: String, consumedLines: Int) {
        var tableRows: [String] = []
        var i = startIndex
        
        // Process header
        if i < lines.count {
            let headerLine = lines[i]
            let headerCells = tableCells(in: headerLine)
            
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
                let dataCells = tableCells(in: line)
                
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
    private func injectAllContentIntoWebView(_ html: String, for content: String) {
        guard !html.isEmpty else {
            // Nothing to show: done.
            deliverCompletion("", for: content)
            return
        }
        let escapedHTML = escapeForJavaScript(html)
        // The page posts one settled height for this render itself.
        let js = """
        (function() {
            renderAllContent(`\(escapedHTML)`);
        })();
        """
        viewModel.webViewRef.evaluateJavaScript(js) { _, error in
            if let error = error {
                // The host still hears that rendering is over.
                MDLatexLog.error("HTML injection failed: \(error)")
                self.deliverCompletion("", for: content)
            } else {
                self.viewModel.displayedContent = content
                self.deliverCompletion(html, for: content)
            }
        }
    }
}
