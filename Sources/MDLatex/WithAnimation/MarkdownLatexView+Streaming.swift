//
//  MarkdownLatexView+Streaming.swift
//  MDLatex
//
//  Created by Kumar Shubham on 19/05/26.
//
//  Per-token streaming with boundary-commit. See
//  `AnimationMode.token`. A streaming reply has three zones: stable
//  (committed blocks rendered as markdown in `#content`), streaming
//  (the plain-text tail in `#stream-tail`) and pending-syntax (an
//  unclosed code fence or LaTeX block, shown raw as `.md-pending`
//  until it closes).
//

import SwiftUI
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

        // Monotonic-append fast path (the streaming case).
        if let delta = streamingDelta(from: viewModel.lastRenderedContent, to: newContent) {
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
        case .blockClose:
            // Promote the buffered text into #content as a parsed
            // block. Clears the tail.
            viewModel.pendingFence = nil
            promoteStreamingBufferToStable()

        case .fenceClose:
            let closed = viewModel.pendingFence
            viewModel.pendingFence = nil
            guard closed != .code else {
                // A finished code block is a block: commit it.
                promoteStreamingBufferToStable()
                return
            }
            // Closed math is inline content: committing here would end the
            // paragraph after every formula. Carry on as for any buffer
            // with no pending fence (it may also have opened another one,
            // or ended its paragraph).
            switch detectBoundary(buffer: viewModel.streamingBuffer, pending: nil) {
            case .blockClose?:
                promoteStreamingBufferToStable()
            case .fenceOpen(let kind)?:
                viewModel.pendingFence = kind
                emitJS_setStreamPending(viewModel.streamingBuffer)
            case .fenceClose?, nil:
                break
            }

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
    func finalizeStreaming(_ content: String) {
        guard viewModel.isWebViewReady else {
            // Skeleton still loading — `bootstrapForCurrentMode` re-checks on ready.
            return
        }

        // Catch any delta the reactor hasn't applied (same-tick state change,
        // unordered `.onChange`); no-op when the delta is empty.
        handleStreamingContentChange(content)

        // Promote the tail without a boundary — "complete" means any fence closed.
        if !viewModel.streamingBuffer.isEmpty {
            viewModel.pendingFence = nil
            promoteStreamingBufferToStable()
        }

        if !viewModel.hasSignaledCompletion {
            viewModel.hasSignaledCompletion = true
            deliverCompletion(content, for: content)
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
        // A streamed table commits in one boundary block, so the whole
        // table is buffered by promote time.
        convertMarkdownToHTML(markdown)
    }
}

// MARK: - Deltas (pure)

/// The text `new` adds to `last`, or `nil` when `new` doesn't start with
/// `last` (an edit, not an extension).
///
/// Compared as UTF-8, not as `Character`s: a token may end before a
/// combining mark, a vowel sign or the second half of a flag or ZWJ
/// emoji, and `String.hasPrefix` (grapheme-aware) then reports `false`
/// for what is still an append — which used to force a full reset and
/// re-render. Also O(delta) per token instead of O(text).
func streamingDelta(from last: String, to new: String) -> String? {
    let lastBytes = last.utf8
    let newBytes = new.utf8
    guard newBytes.count >= lastBytes.count, newBytes.starts(with: lastBytes) else { return nil }
    let start = newBytes.index(newBytes.startIndex, offsetBy: lastBytes.count)
    // `start` is on a scalar boundary: `last` is a whole string.
    return String(new[start...])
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
    // The same predicate that opened the fence decides whether it is still
    // open: "a closer exists after the first opener" disagreed with it when
    // one delta held a closed fence and a new open one (`\(a\) and \(b`),
    // and the buffer was then committed with the second fence unclosed.
    if let pending = pending {
        let stillOpen: Bool
        switch pending {
        case .code:
            stillOpen = hasUnclosedCodeFence(buffer)
        case .latexInline:
            stillOpen = hasUnclosedLatex(buffer, opener: #"\("#, closer: #"\)"#)
        case .latexBlock:
            stillOpen = hasUnclosedLatex(buffer, opener: #"\["#, closer: #"\]"#)
        }
        return stillOpen ? nil : .fenceClose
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

/// A code fence is a line that starts (after at most three spaces) with
/// three backticks — GFM never treats a mid-line ``` as a fence, so the
/// same text inside an inline code span (`` ``` ``) must not count.
private func isFenceLine(_ line: Substring) -> Bool {
    var idx = line.startIndex
    var spaces = 0
    while idx < line.endIndex, line[idx] == " ", spaces < 3 {
        idx = line.index(after: idx)
        spaces += 1
    }
    return line[idx...].hasPrefix("```")
}

/// True iff there's an odd number of fence LINES in `buffer` — i.e., an
/// opener with no corresponding closer.
private func hasUnclosedCodeFence(_ buffer: String) -> Bool {
    let fences = buffer.split(separator: "\n", omittingEmptySubsequences: false)
        .filter(isFenceLine).count
    return fences % 2 == 1
}

/// `buffer` with completed code regions blanked out — fenced blocks (a
/// balanced pair of fence lines) and inline code spans (a backtick run
/// closed by a run of the same length) — so markup that merely *mentions*
/// `\[` or `\(` inside code can't be mistaken for a LaTeX opener. Call
/// only after `hasUnclosedCodeFence` returned false.
private func maskingCodeRegions(_ buffer: String) -> String {
    // Fenced blocks: drop every line between a fence line and its closer.
    var kept: [Substring] = []
    var insideFence = false
    for line in buffer.split(separator: "\n", omittingEmptySubsequences: false) {
        if isFenceLine(line) {
            insideFence.toggle()
            kept.append("")
            continue
        }
        kept.append(insideFence ? "" : line)
    }
    let withoutFences = kept.joined(separator: "\n")

    // Inline spans: `code`, ``code with ` inside``, …
    var out = ""
    out.reserveCapacity(withoutFences.count)
    var idx = withoutFences.startIndex
    while idx < withoutFences.endIndex {
        guard withoutFences[idx] == "`" else {
            out.append(withoutFences[idx])
            idx = withoutFences.index(after: idx)
            continue
        }
        var runEnd = idx
        while runEnd < withoutFences.endIndex, withoutFences[runEnd] == "`" {
            runEnd = withoutFences.index(after: runEnd)
        }
        let run = withoutFences[idx..<runEnd]
        // Closing run of exactly the same length (GFM code span rule).
        var search = runEnd
        var closed = false
        while let close = withoutFences.range(of: String(run), range: search..<withoutFences.endIndex) {
            let after = close.upperBound
            let before = close.lowerBound
            let longer = (after < withoutFences.endIndex && withoutFences[after] == "`")
                || (before > withoutFences.startIndex && withoutFences[withoutFences.index(before: before)] == "`")
            if !longer {
                idx = after
                closed = true
                break
            }
            search = after
        }
        if !closed {
            out.append(contentsOf: run)
            idx = runEnd
        }
    }
    return out
}

/// True iff the last `opener` occurs after the last `closer` (i.e.,
/// the opener is unmatched), ignoring anything inside code.
private func hasUnclosedLatex(_ buffer: String, opener: String, closer: String) -> Bool {
    let text = maskingCodeRegions(buffer)
    guard let lastOpener = text.range(of: opener, options: .backwards) else { return false }
    if let lastCloser = text.range(of: closer, options: .backwards) {
        return lastOpener.lowerBound > lastCloser.lowerBound
    }
    return true
}
