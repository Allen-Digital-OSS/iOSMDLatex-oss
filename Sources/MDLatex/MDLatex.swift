import SwiftUI

/// `MDLatex` provides a SwiftUI interface for rendering Markdown and LaTeX content with customizable themes and animations.
public enum MDLatex {

    /// Renders Markdown and LaTeX content within a SwiftUI view.
    /// - Parameters:
    ///   - markdown: The Markdown content to render.
    ///   - theme: The theme configuration for customizing the appearance. Defaults to `ThemeConfiguration()`.
    ///     Pass `theme.with(style: mySkin)` to draw the reply with a skin your app supplies — see `RenderStyle`.
    ///   - animation: The animation configuration for controlling chunk rendering. Defaults to `AnimationConfiguration()`.
    ///   - width: The width of the rendered view. Defaults to the full screen width.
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
    ///   - onComplete: A callback executed when the rendering completes.
    ///   - onChunkRendered: A callback executed after each chunk of Markdown content is rendered.
    ///   - onImageTapped: A callback executed when an image in the content is tapped, providing the image URL.
    /// - Returns: A SwiftUI `View` displaying the rendered content.
    public static func render(
        markdown: String,
        theme: ThemeConfiguration = ThemeConfiguration(),
        animation: AnimationConfiguration = AnimationConfiguration(),
        width: CGFloat = UIScreen.main.bounds.width,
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
    let width: CGFloat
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
            width: width,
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
