//
//  MarkdownLatex+Streaming.swift
//  MDLatex
//
//  Created by Kumar Shubham on 19/05/26.
//
//  Per-token streaming with boundary-commit. See `AnimationMode.token`
//  for the three-zone model (stable / streaming / pending-syntax).
//

import SwiftUI
import Down
import WebKit

// MARK: - Fence kinds

/// Syntactic-fence kinds that the boundary detector treats as
/// "pending until close" — while one of these is open in the
/// `streamingBuffer`, the tail is rendered as monospace and we do NOT
/// commit on `\n\n`.
enum MDStreamFence: Equatable {
    case code          // ``` ... ```
    case latexInline   // \( ... \)
    case latexBlock    // \[ ... \]
}

// MARK: - Boundary outcomes

/// Result of running the boundary detector against a streaming buffer.
enum MDStreamBoundary: Equatable {
    /// Top-level paragraph close (a `\n\n` outside any fence). Promote
    /// the buffer to a parsed block in `#content`.
    case blockClose
    /// A pending fence's close marker was found. Promote (which will
    /// run KaTeX / cmark over the now-complete fence content).
    case fenceClose
    /// A fence open marker was found and there's no close yet. Switch
    /// the tail to monospace `.md-pending` rendering and keep
    /// accumulating.
    case fenceOpen(MDStreamFence)
}

// MARK: - Streaming engine

extension MarkdownLatexView {

    /// Entry point: called from the View's `.onChange(of: markdownContent)`
    /// (and once on `onWebViewReady` to handle whatever content was
    /// already accumulated when the cell mounted). Routes the diff
    /// through the streaming path when the new content is a strict
    /// extension of `lastRenderedContent`; falls back to a full reset
    /// otherwise.
    func handleStreamingContentChange(_ newContent: String) {
        guard viewModel.isWebViewReady else {
            // Skeleton not loaded yet — body's `onWebViewReady`
            // callback will invoke this again with the latest content
            // once the WebView is ready.
            return
        }

        let last = viewModel.lastRenderedContent

        // Monotonic-append fast path (the streaming case).
        if newContent.hasPrefix(last) {
            let delta = String(newContent.dropFirst(last.count))
            guard !delta.isEmpty else { return }
            appendStreamingDelta(delta)
            viewModel.lastRenderedContent = newContent
            return
        }

        // Non-monotonic change (text was edited, not extended). Reset
        // the WebView and re-render from scratch via the existing
        // single-shot path.
        resetStreamingAndFullRender(newContent)
    }

    /// Append a delta to `streamingBuffer`, push it into `#stream-tail`,
    /// then check the boundary detector. Commits the buffer to
    /// `#content` if a `.blockClose` or `.fenceClose` fires; flips
    /// the tail to monospace `.md-pending` rendering on `.fenceOpen`.
    func appendStreamingDelta(_ delta: String) {
        viewModel.streamingBuffer += delta

        // Visual fast-path: token shows up in the tail immediately.
        // (Even if a boundary fires below, the tail will be cleared
        // and replaced — but the per-token visibility is what creates
        // the typewriter illusion.)
        emitJS_appendStreamToken(delta)

        // Re-evaluate boundary state on the (now-grown) buffer.
        guard let boundary = detectBoundary(
            buffer: viewModel.streamingBuffer,
            pending: viewModel.pendingFence
        ) else { return }

        switch boundary {
        case .blockClose, .fenceClose:
            // Promote the buffered text into #content as a parsed
            // block. Clears the tail. Pending fence (if any) is now
            // closed by definition.
            viewModel.pendingFence = nil
            promoteStreamingBufferToStable()

        case .fenceOpen(let kind):
            // Switch the tail to monospace pending-rendering. Don't
            // commit on `\n\n` until we see the matching closer.
            viewModel.pendingFence = kind
            emitJS_setStreamPending(viewModel.streamingBuffer)
        }
    }

    /// Promote `streamingBuffer` → a parsed block appended to
    /// `#content`. Clears `streamingBuffer` and the WebView's
    /// `#stream-tail`. Uses the same Down + LaTeX + table pipeline as
    /// the legacy `appendChunkToWebView` path so the output matches
    /// exactly what would have been produced by the chunk animator.
    func promoteStreamingBufferToStable() {
        let buffer = viewModel.streamingBuffer
        guard !buffer.isEmpty else { return }

        let parsedHTML = convertMarkdownChunkToHTML(buffer)
        viewModel.streamingBuffer = ""

        let escaped = escapeForJavaScript(parsedHTML)
        let js = """
        (function() {
            try {
                promoteStreamTail(`\(escaped)`);
            } catch (e) {
                console.error('promoteStreamTail failed:', e);
            }
        })();
        """
        viewModel.webViewRef.evaluateJavaScript(js, completionHandler: nil)
    }

    /// Force-commit the residual `#stream-tail` on end-of-stream (the final
    /// block rarely ends in `\n\n`). Idempotent; completion fires once per VM.
    func finalizeStreaming() {
        guard viewModel.isWebViewReady else {
            // Skeleton still loading — `bootstrapForCurrentMode` re-checks on ready.
            return
        }

        // Catch any delta the reactor hasn't applied (same-tick state change,
        // unordered `.onChange`); no-op when the delta is empty.
        handleStreamingContentChange(markdownContent)

        // Promote the tail without a boundary — "complete" means any fence closed.
        if !viewModel.streamingBuffer.isEmpty {
            viewModel.pendingFence = nil
            promoteStreamingBufferToStable()
        }

        if !viewModel.hasSignaledCompletion {
            viewModel.hasSignaledCompletion = true
            onLoadingComplete?(markdownContent)
        }
    }

    /// Non-monotonic change: clear both zones and re-render the new content
    /// as a single committed block (no animation).
    func resetStreamingAndFullRender(_ newContent: String) {
        viewModel.streamingBuffer = ""
        viewModel.pendingFence = nil
        // New logical stream — allow completion to fire again.
        viewModel.hasSignaledCompletion = false
        viewModel.lastRenderedContent = newContent

        // Clear both zones in the WebView.
        viewModel.webViewRef.evaluateJavaScript("resetAllContent();", completionHandler: nil)

        // Render the new content as one committed block. Reuse the
        // single-shot path which has the cache + LaTeX restoration
        // wiring.
        let parsedHTML = convertMarkdownChunkToHTML(newContent)
        let escaped = escapeForJavaScript(parsedHTML)
        let js = """
        (function() {
            try {
                promoteStreamTail(`\(escaped)`);
            } catch (e) {
                console.error('reset+promote failed:', e);
            }
        })();
        """
        viewModel.webViewRef.evaluateJavaScript(js, completionHandler: nil)
    }

    // MARK: - JS-emit helpers

    private func emitJS_appendStreamToken(_ token: String) {
        let escaped = escapeForJavaScript(token)
        let js = """
        (function() {
            try { appendStreamToken(`\(escaped)`); } catch (e) {
                console.error('appendStreamToken failed:', e);
            }
        })();
        """
        viewModel.webViewRef.evaluateJavaScript(js, completionHandler: nil)
    }

    private func emitJS_setStreamPending(_ buffer: String) {
        let escaped = escapeForJavaScript(buffer)
        let js = """
        (function() {
            try { setStreamPending(`\(escaped)`); } catch (e) {
                console.error('setStreamPending failed:', e);
            }
        })();
        """
        viewModel.webViewRef.evaluateJavaScript(js, completionHandler: nil)
    }

    // MARK: - Markdown → HTML for a single buffer

    /// Same pipeline as `appendChunkToWebView` (LaTeX extract → Down →
    /// LaTeX restore + table preprocess), refactored out so both the
    /// streaming promote path and the legacy chunk path share one
    /// implementation. Returns the HTML string ready for direct
    /// `innerHTML` injection.
    func convertMarkdownChunkToHTML(_ markdown: String) -> String {
        let (stripped, latexSegs) = MarkdownLatexParser.extractLatexSegments(from: markdown)
        // Shared GFM-table preprocessor — a streamed table commits in one
        // boundary block, so the whole table is buffered by promote time.
        let processed = preprocessTablesInMarkdown(stripped)
        let down = Down(markdownString: processed)
        let html: String
        do {
            html = try down.toHTML([.validateUTF8, .smart, .unsafe])
        } catch {
            debugPrint("Streaming: Down failed on buffer of length \(markdown.count):", error)
            return ""
        }
        return MarkdownLatexParser.restoreLatexSegments(into: html, latexSegments: latexSegs)
    }
}

// MARK: - Boundary detection (pure)

/// Walks the streaming buffer and returns the first relevant boundary
/// or fence-state change found.
///
/// Detection rules (in order):
///   1. If a fence is `pending`, look only for its matching closer
///      (`` ``` ``, `\)`, or `\]`). Returns `.fenceClose` on match.
///   2. Otherwise, look for a fence open marker. Returns
///      `.fenceOpen(.code | .latexInline | .latexBlock)` if one is
///      present without a corresponding close after it.
///   3. Otherwise, returns `.blockClose` if the buffer ends with the
///      paragraph-close marker `\n\n`.
///   4. Returns `nil` if nothing relevant — the streaming engine
///      should keep accumulating.
///
/// Free function (not a method) so it can be unit-tested without a
/// WKWebView. Pure of any side effects.
func detectBoundary(buffer: String, pending: MDStreamFence?) -> MDStreamBoundary? {
    // Rule 1: pending fence — look for its closer.
    if let pending = pending {
        switch pending {
        case .code:
            // Need a closing ``` after the opener. Cheap check: any
            // ``` past the first opener.
            if let openerRange = buffer.range(of: "```"),
               buffer[openerRange.upperBound...].contains("```") {
                return .fenceClose
            }
            return nil
        case .latexInline:
            // \( ... \)
            if let openerRange = buffer.range(of: #"\("#),
               buffer[openerRange.upperBound...].contains(#"\)"#) {
                return .fenceClose
            }
            return nil
        case .latexBlock:
            // \[ ... \]
            if let openerRange = buffer.range(of: #"\["#),
               buffer[openerRange.upperBound...].contains(#"\]"#) {
                return .fenceClose
            }
            return nil
        }
    }

    // Rule 2: fence open without close — switch tail to pending.
    if hasUnclosedCodeFence(buffer) {
        return .fenceOpen(.code)
    }
    if hasUnclosedLatex(buffer, opener: #"\["#, closer: #"\]"#) {
        return .fenceOpen(.latexBlock)
    }
    if hasUnclosedLatex(buffer, opener: #"\("#, closer: #"\)"#) {
        return .fenceOpen(.latexInline)
    }

    // Rule 3: paragraph close at the tail of the buffer.
    if buffer.hasSuffix("\n\n") {
        return .blockClose
    }

    return nil
}

// MARK: - Fence open/close helpers

/// True iff there's an odd number of ``` markers in `buffer` — i.e.,
/// an opener with no corresponding closer.
private func hasUnclosedCodeFence(_ buffer: String) -> Bool {
    let count = buffer.components(separatedBy: "```").count - 1
    return count % 2 == 1
}

/// True iff the last `opener` occurs after the last `closer` (i.e.,
/// the opener is unmatched).
private func hasUnclosedLatex(_ buffer: String, opener: String, closer: String) -> Bool {
    guard let lastOpener = buffer.range(of: opener, options: .backwards) else { return false }
    if let lastCloser = buffer.range(of: closer, options: .backwards) {
        return lastOpener.lowerBound > lastCloser.lowerBound
    }
    return true
}
