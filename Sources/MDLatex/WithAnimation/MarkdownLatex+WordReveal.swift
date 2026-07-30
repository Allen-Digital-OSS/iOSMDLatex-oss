//
//  MarkdownLatex+WordReveal.swift
//  MDLatex
//
//  Created by Kumar Shubham on 15/06/26.
//
//  `.words` mode — word-by-word typewriter reveal. Unlike the
//  `.token` streaming path, this renders the COMPLETE markdown to HTML
//  once and animates only the reveal: KaTeX runs a single time over the
//  full content (so math/code/tables are always correct), then the
//  template's `renderWithWordReveal` fades each non-math word in on a
//  per-word `animation-delay` ladder.
//

import SwiftUI
import Down
import WebKit

// MARK: - Word-reveal (typewriter)
extension MarkdownLatexView {

    /// Render `markdown` in full and reveal it word-by-word. Reuses the
    /// same full-content HTML pipeline as the non-animated path (proper
    /// GFM-table preprocessing + LaTeX extract/restore), then hands the
    /// HTML to the WebView's `renderWithWordReveal(html, msPerWord)`.
    func startWordReveal(_ markdown: String) {
        guard viewModel.isWebViewReady else { return }
        guard !markdown.isEmpty else {
            onLoadingComplete?("")
            return
        }

        // Cache the final HTML keyed by markdown — re-reveals (e.g. cell
        // scroll-off/on) skip the Down + LaTeX work.
        let html: String
        if let cached = viewModel.renderedHTMLCache[markdown] {
            html = cached
        } else {
            html = convertMarkdownToHTML(markdown)
            viewModel.renderedHTMLCache[markdown] = html
        }
        guard !html.isEmpty else { return }

        viewModel.lastRenderedContent = markdown
        let escaped = escapeForJavaScript(html)
        let ms = animationConfig.msPerWord
        let js = """
        (function() {
            try {
                renderWithWordReveal(`\(escaped)`, \(ms));
            } catch (e) {
                console.error('renderWithWordReveal failed:', e);
            }
        })();
        """
        viewModel.webViewRef.evaluateJavaScript(js, completionHandler: nil)
    }

    /// Content changed while in `.words` mode. Word-reveal needs the
    /// complete text, so any change re-renders from scratch (clears both
    /// zones, then reveals the new full content). For a completed message
    /// this fires once; mid-stream growth would restart the reveal, which
    /// is why `.words` is intended for already-complete content.
    func handleWordRevealContentChange(_ newContent: String) {
        guard viewModel.isWebViewReady else { return }
        guard newContent != viewModel.lastRenderedContent else { return }
        viewModel.webViewRef.evaluateJavaScript("resetAllContent();", completionHandler: nil)
        startWordReveal(newContent)
    }
}
