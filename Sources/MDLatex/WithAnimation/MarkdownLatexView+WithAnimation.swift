//
//  MarkdownLatexView+WithAnimation.swift
//  MDLatex
//
//  Created by Kumar Shubham on 23/12/24.
//

import SwiftUI
import Down
import WebKit

// MARK: - Animated (Chunk) Rendering
extension MarkdownLatexView {
    /// Splits the Markdown on "\n\n" to produce chunk-based sections
    func splitMarkdownIntoChunks(_ markdown: String) -> [String] {
        markdown.components(separatedBy: "\n\n")
    }
    
    /// Initialize chunk-based flow
    func initializeForAnimation(
        chunkCompletion: @escaping (String, Int) -> Void,
        completion: @escaping () -> Void
    ) {
        startChunkRendering(
            chunkCompletion: chunkCompletion,
            completion: completion
        )
    }
    
    /// Start chunk-based rendering from the first chunk
    func startChunkRendering(
        chunkCompletion: @escaping (String, Int) -> Void,
        completion: @escaping () -> Void
    ) {
        guard !markdownChunks.isEmpty else {
            completion()
            return
        }
        currentChunkIndex = 0
        processChunk(
            at: currentChunkIndex,
            chunkCompletion: chunkCompletion,
            completion: completion
        )
    }
    
    /// Maximum injection attempts for a single chunk. A chunk whose JS
    /// injection keeps failing (e.g. a transient WebView error) is skipped
    /// after this many tries so the animation always makes forward progress
    /// instead of re-scheduling the same chunk forever.
    static let maxChunkAttempts = 3

    /// Process a single chunk, inject it, then schedule the next
    private func processChunk(
        at index: Int,
        attempt: Int = 1,
        chunkCompletion: @escaping (String, Int) -> Void,
        completion: @escaping () -> Void
    ) {
        guard index < markdownChunks.count else {
            MDLatexLog.debug("All chunks rendered")
            completion()
            return
        }

        let chunk = markdownChunks[index]
        MDLatexLog.debug("Rendering chunk \(index) len=\(chunk.count) attempt=\(attempt)")

        // Convert chunk to final HTML, then inject
        DispatchQueue.main.async {
            self.appendChunkToWebView(self.viewModel.webViewRef, chunk) { success in
                if success {
                    chunkCompletion(chunk, index)
                    self.scheduleChunk(
                        at: index + 1,
                        chunkCompletion: chunkCompletion,
                        completion: completion
                    )
                } else if attempt < Self.maxChunkAttempts {
                    MDLatexLog.debug("Retrying chunk \(index) attempt=\(attempt + 1)")
                    self.scheduleChunk(
                        at: index,
                        attempt: attempt + 1,
                        chunkCompletion: chunkCompletion,
                        completion: completion
                    )
                } else {
                    // Give up on this chunk and keep the stream moving.
                    MDLatexLog.error("Chunk \(index) failed after \(Self.maxChunkAttempts) attempts; skipping")
                    self.scheduleChunk(
                        at: index + 1,
                        chunkCompletion: chunkCompletion,
                        completion: completion
                    )
                }
            }
        }
    }

    /// Wait `chunkRenderingDuration`, then process `index` (retry or advance —
    /// both paths share this one scheduler).
    private func scheduleChunk(
        at index: Int,
        attempt: Int = 1,
        chunkCompletion: @escaping (String, Int) -> Void,
        completion: @escaping () -> Void
    ) {
        DispatchQueue.main.asyncAfter(
            deadline: .now() + animationConfig.chunkRenderingDuration
        ) {
            self.processChunk(
                at: index,
                attempt: attempt,
                chunkCompletion: chunkCompletion,
                completion: completion
            )
        }
    }
    
    /// Convert a chunk -> final HTML, then append it to #content in the skeleton
    func appendChunkToWebView(_ webView: WKWebView, _ chunk: String, completion: @escaping (Bool) -> Void) {
        // 1) Extract LaTeX from chunk
        let (strippedMarkdown, latexSegments) = MarkdownLatexParser.extractLatexSegments(from: chunk)
        // 2) Pre-process tables (convert markdown tables to HTML since basic cmark doesn't support them)
        let processedMarkdown = preprocessTablesInMarkdown(strippedMarkdown)
        // 3) Convert to HTML
        let down = Down(markdownString: processedMarkdown)
        let htmlChunk: String
        do {
            // Enable available Down options (basic cmark, no GFM tables yet)
            htmlChunk = try down.toHTML(MarkdownLatexParser.downOptions)
        } catch {
            MDLatexLog.error("Chunk markdown render failed: \(error)")
            completion(false)
            return
        }
        // 4) Re-inject LaTeX
        let restoredHTML = MarkdownLatexParser.restoreLatexSegments(into: htmlChunk, latexSegments: latexSegments)
        // 4) Escape for JavaScript
        let escapedHTML = escapeForJavaScript(restoredHTML)
        
        // 5) Append chunk in #content and re-render
        let js = """
        (function() {
            try {
                const content = document.getElementById('content');
                if (!content) throw new Error('Content element not found');
                
                const div = document.createElement('div');
                // Same XSS scrub as the template's other innerHTML sinks —
                // chunk HTML is built from chat/LLM markdown via Down's
                // raw-HTML passthrough, so strip handlers/dangerous tags
                // before it touches the live DOM. `sanitizeHTML` is defined
                // in the KaTeX skeleton; falls back to raw only if absent.
                div.innerHTML = (typeof sanitizeHTML === 'function')
                    ? sanitizeHTML(`\(escapedHTML)`)
                    : `\(escapedHTML)`;
                content.appendChild(div);
                
                renderMathInElement(div, {
                    delimiters: [
                        { left: "\\\\(", right: "\\\\)", display: false },
                        { left: "\\\\[", right: "\\\\]", display: true }
                    ],
                    throwOnError: false
                });
                // Same post-render hooks as every other content sink:
                // skin grid snapping + image load/tap handlers.
                if (typeof afterRender === 'function') afterRender(div);
                if (typeof setupImageLoadHandlers === 'function') setupImageLoadHandlers();
                // Each chunk is a render generation with one settled height.
                scheduleSettledHeight(beginRender());
                return true;
            } catch (error) {
                console.error("Error appending chunk:", error);
                return false;
            }
        })();
        """
        
        webView.evaluateJavaScript(js) { result, error in
            if let error = error {
                MDLatexLog.error("JS execution failed: \(error)")
                completion(false)
            } else {
                completion(true)
            }
        }
    }

    // Table preprocessing (`preprocessTablesInMarkdown` and helpers) lives
    // on the one-shot extension in `MarkdownLatexView+WithoutAnimation.swift`
    // as `internal`, shared by every render path — this chunk path, the
    // one-shot path, and `.token` streaming promote. The previously
    // duplicated private copies here were removed to keep a single source
    // of truth.
}
