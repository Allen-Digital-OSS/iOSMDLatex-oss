//
//  AnimationConfiguration.swift
//  MDLatex
//
//  Created by Kumar Shubham on 23/12/24.
//

import SwiftUI

/// Selects how the renderer animates incremental content arrivals.
///
/// - `.chunk` (legacy): the full markdown is split on `\n\n` and each
///   block is rendered into `#content` after a fixed delay. Block-level
///   appearance — paragraphs pop in one at a time. Backward-compatible
///   default.
/// - `.token`: each prop-change delivers a delta string; the
///   delta is appended into a separate `#stream-tail` element as
///   plaintext (fast visual typing). When a syntactic boundary is
///   reached (paragraph close, fenced-code close, LaTeX closure), the
///   tail's buffer is promoted to a fully-parsed markdown block in
///   `#content` and the tail is cleared. Pending unclosed fences /
///   LaTeX render as monospace until closure.
/// - `.words` (typewriter): the *complete* markdown is
///   rendered to HTML once and injected invisibly, KaTeX runs once over
///   the whole thing (so `\(…\)` / `\[…\]` are never fragmented), then
///   each non-math word is faded in sequentially via a CSS
///   `animation-delay` ladder. LaTeX/code/tables always render correctly
///   because parsing happens once on the full text. `msPerWord` controls
///   the per-word cadence.
public enum AnimationMode: Sendable {
    case chunk
    case token
    case words
}

/// A configuration structure for handling animation settings.
public struct AnimationConfiguration {
    /// Determines if animations are enabled.
    public let isEnabled: Bool

    /// The duration for chunk rendering animations, in seconds.
    /// Must be a non-negative value.
    public let chunkRenderingDuration: TimeInterval

    /// Animation strategy. See `AnimationMode`. Defaults to `.chunk` for
    /// backward compatibility with legacy callers that pre-date the
    /// token-streaming path.
    public let mode: AnimationMode

    /// Per-word reveal cadence for `.words` mode, in milliseconds. Each
    /// successive word's CSS `animation-delay` is `wordIndex * msPerWord`.
    /// Ignored by `.chunk` / `.token`. Default 40 ms (≈ 25 words/s), a
    /// comfortable typewriter cadence.
    public let msPerWord: Int

    /// Streaming opt-in: `.token` is always active (an explicit caller
    /// opt-in the default `isEnabled = false` shouldn't silently disable).
    /// `.words` / `.chunk` still honor the caller's `isEnabled`.
    public var effectiveIsEnabled: Bool {
        isEnabled || mode == .token
    }

    /// Creates a new `AnimationConfiguration`.
    /// - Parameters:
    ///   - isEnabled: A Boolean indicating whether animations are enabled. Defaults to `false`.
    ///   - chunkRenderingDuration: The duration for chunk rendering animations, in seconds. Defaults to `0`.
    ///                             Must be a non-negative value.
    ///   - mode: Animation strategy — `.chunk` (legacy block-level),
    ///     `.token` (per-token streaming), or `.words`
    ///     (word-by-word typewriter reveal). Defaults to `.chunk`.
    ///   - msPerWord: Per-word reveal cadence for `.words` mode, in
    ///     milliseconds. Must be non-negative. Defaults to `40`.
    public init(isEnabled: Bool = false,
                chunkRenderingDuration: TimeInterval = 0,
                mode: AnimationMode = .chunk,
                msPerWord: Int = 40) {
        // Clamp (not `precondition`) so a misconfigured negative timing
        // can't crash the host app; negative values are floored to 0.
        if chunkRenderingDuration < 0 || msPerWord < 0 {
            debugPrint("MDLatex: negative animation timing clamped to 0 (chunkRenderingDuration=\(chunkRenderingDuration), msPerWord=\(msPerWord))")
        }
        self.isEnabled = isEnabled
        self.chunkRenderingDuration = max(0, chunkRenderingDuration)
        self.mode = mode
        self.msPerWord = max(0, msPerWord)
    }
}
