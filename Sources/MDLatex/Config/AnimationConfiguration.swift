//
//  AnimationConfiguration.swift
//  MDLatex
//
//  Created by Kumar Shubham on 23/12/24.
//

import SwiftUI

/// How content appears when animation is on.
public enum AnimationMode: Sendable, Hashable {
    /// The complete markdown is split on blank lines and the blocks are
    /// added one at a time, `chunkRenderingDuration` seconds apart. The
    /// default mode; it honours `isEnabled`.
    case chunk

    /// Streaming: pass the growing text on every update. New text shows
    /// at once as plain text and becomes parsed Markdown at each paragraph,
    /// code-fence or math boundary; unfinished fences and math show as
    /// monospace until they close. Set `isStreamComplete` on the last
    /// update. Always active, even when `isEnabled` is `false`.
    case token

    /// Typewriter: the complete markdown is parsed and its math rendered
    /// once, then the words fade in one by one, `msPerWord` apart. Math,
    /// code and tables are never split. Honours `isEnabled`.
    case words
}

/// Animation settings for `MDLatex.render(...)`. The default,
/// `AnimationConfiguration()`, renders the content in one pass.
public struct AnimationConfiguration: Hashable, Sendable {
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
    /// Ignored by `.chunk` / `.token`. Default 40 ms (≈ 25 words/s).
    public let msPerWord: Int

    /// Whether the content is animated: `isEnabled`, or always for
    /// `.token` (choosing streaming is itself the opt-in).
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
            MDLatexLog.debug("negative animation timing clamped to 0 (chunkRenderingDuration=\(chunkRenderingDuration), msPerWord=\(msPerWord))")
        }
        self.isEnabled = isEnabled
        self.chunkRenderingDuration = max(0, chunkRenderingDuration)
        self.mode = mode
        self.msPerWord = max(0, msPerWord)
    }
}
