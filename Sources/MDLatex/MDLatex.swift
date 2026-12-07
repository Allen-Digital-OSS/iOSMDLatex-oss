import SwiftUI

/// Renders Markdown with LaTeX math in SwiftUI.
///
/// ```swift
/// MDLatex.render(markdown: "Euler: \\(e^{i\\pi} + 1 = 0\\)", cellKey: "\(message.id)")
/// ```
///
/// Math is written `\(inline\)` or `\[display\]`; `$` is not a delimiter.
public enum MDLatex {

    /// Renders Markdown and LaTeX content within a SwiftUI view.
    /// - Parameters:
    ///   - markdown: The Markdown content to render.
    ///   - theme: The theme configuration for customizing the appearance. Defaults to `ThemeConfiguration()`.
    ///     Pass `theme.with(style: mySkin)` to draw the reply with a skin your app supplies — see `RenderStyle`.
    ///   - animation: How the content appears: in one pass (the default,
    ///     `AnimationConfiguration()`), block by block (`.chunk`), streamed
    ///     (`.token`) or word by word (`.words`). See `AnimationMode`.
    ///   - width: The width to lay the content out at, in points. `nil`
    ///     (the default) uses the screen width; pass your container's width
    ///     in split view, Stage Manager or a padded row. A non-finite or
    ///     non-positive width is treated as `nil`.
    ///   - cellKey: Stable id of the logical cell (e.g. `"\(message.id)"`) so
    ///     the same WebView + pre-loaded KaTeX skeleton is reused across
    ///     scroll-off/on. **Must be unique per visible instance**: two views
    ///     on screen with the same key share one WebView, and only one of
    ///     them can show it. When `nil` (or empty), each view instance gets
    ///     its own key, kept for that view's lifetime.
    ///   - isStreamComplete: `.token` only — set `true` on the final render to
    ///     flush the residual tail and fire `onComplete`.
    ///   - estimatedHeight: Initial height of the view when MDLatex has no
    ///     measurement cached for this `cellKey`, width and theme — e.g. a
    ///     height your app persisted from `onHeightChange`. The view does not
    ///     shrink below it until the content has been measured.
    ///   - onHeightChange: Called on the main thread whenever the measured
    ///     content height changes. Persist it with the message to pass back
    ///     as `estimatedHeight` next time.
    ///   - onComplete: Called on the main thread once the content is shown.
    ///     Treat it as a signal: the argument is the rendered HTML **before**
    ///     sanitizing in the one-pass mode (never insert it into another web
    ///     view as is), empty in `.chunk` and `.words`, and the complete
    ///     markdown in `.token`.
    ///   - onChunkRendered: `.chunk` mode only: called with each block's
    ///     markdown and its index after the block is shown.
    ///   - onImageTapped: Called with the URL of a tapped image. Only
    ///     `https:` and `data:image/` URLs are delivered.
    /// - Returns: A SwiftUI `View` displaying the rendered content.
    public static func render(
        markdown: String,
        theme: ThemeConfiguration = ThemeConfiguration(),
        animation: AnimationConfiguration = AnimationConfiguration(),
        width: CGFloat? = nil,
        cellKey: String? = nil,
        isStreamComplete: Bool = false,
        estimatedHeight: CGFloat? = nil,
        onHeightChange: ((CGFloat) -> Void)? = nil,
        onComplete: ((String) -> Void)? = nil,
        onChunkRendered: ((String, Int) -> Void)? = nil,
        onImageTapped: ((String) -> Void)? = nil
    ) -> some View {
        MarkdownLatexHost(
            markdown: markdown,
            theme: theme,
            animation: animation,
            width: width,
            cellKey: cellKey,
            isStreamComplete: isStreamComplete,
            estimatedHeight: estimatedHeight,
            onHeightChange: onHeightChange,
            onComplete: onComplete,
            onChunkRendered: onChunkRendered,
            onImageTapped: onImageTapped
        )
    }

    /// Drains the process-wide renderer cache, returning every retained
    /// `WKWebView` that no visible row shows to the pool; rows still on
    /// screen let theirs go when they disappear. Use on chat dismiss (the
    /// cache also auto-drains on a system memory warning, together with the
    /// pool). Thread-safe; renderers rebuild lazily on the next `render(...)`.
    public static func releaseCachedRenderers() {
        MarkdownLatexViewModelStore.shared.reset()
    }
}

/// Thin host owning a stable `@State` per-instance identity for the
/// underlying `MarkdownLatexView`, used when the caller gives no `cellKey`.
/// Streaming callers hand fresh `markdown` per token, and two rows can show
/// identical text, so neither content nor a hash of it can identify a view:
/// `@State instanceKey` survives re-inits and is unique per view instance.
private struct MarkdownLatexHost: View {
    let markdown: String
    let theme: ThemeConfiguration
    let animation: AnimationConfiguration
    let width: CGFloat?
    let cellKey: String?
    let isStreamComplete: Bool
    let estimatedHeight: CGFloat?
    let onHeightChange: ((CGFloat) -> Void)?
    let onComplete: ((String) -> Void)?
    let onChunkRendered: ((String, Int) -> Void)?
    let onImageTapped: ((String) -> Void)?

    @State private var instanceKey = "mdl-instance:" + UUID().uuidString

    var body: some View {
        let key = resolvedCellKey
        MarkdownLatexView(
            markdownContent: markdown,
            width: Self.layoutWidth(width),
            cellKey: key,
            themeConfig: theme,
            estimatedHeight: estimatedHeight
        )
        .animation(animation)
        .streamingComplete(isStreamComplete)
        .onComplete(onComplete ?? { _ in })
        .onChunkRendered(onChunkRendered ?? { _, _ in })
        .onImageTapped(onImageTapped ?? { _ in })
        .onHeightChange(onHeightChange)
        .onAppear(perform: warnAboutMissingCellKey)
        // A new key is a new row: SwiftUI rebuilds the view, so its own
        // state (measured height, chunk progress) starts fresh with that
        // key's view model instead of carrying over the previous reply's.
        .id(key)
    }

    /// The caller's width when it is usable, else the screen's.
    @MainActor
    static func layoutWidth(_ width: CGFloat?) -> CGFloat {
        if let width, width.isFinite, width > 0 { return width }
        return UIScreen.main.bounds.width
    }

    /// Caller key wins; else this view instance's own key.
    private var resolvedCellKey: String {
        if let cellKey, !cellKey.isEmpty { return cellKey }
        return instanceKey
    }

    /// Streaming and word reveal keep per-message state on the view model;
    /// without a `cellKey` it is lost whenever SwiftUI recreates the view.
    private func warnAboutMissingCellKey() {
        #if DEBUG
        if cellKey?.isEmpty ?? true, animation.effectiveIsEnabled, animation.mode != .chunk {
            MDLatexLog.warning("MDLatex.render without a cellKey in \(animation.mode) mode: pass a stable, unique id (e.g. the message id) so a row keeps its WebView and stream state across scrolls")
        }
        #endif
    }
}
