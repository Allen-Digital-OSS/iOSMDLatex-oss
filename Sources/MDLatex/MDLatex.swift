import SwiftUI

/// `MDLatex` provides a SwiftUI interface for rendering Markdown and LaTeX content with customizable themes and animations.
public struct MDLatex {

    /// Renders Markdown and LaTeX content within a SwiftUI view.
    /// - Parameters:
    ///   - markdown: The Markdown content to render.
    ///   - theme: The theme configuration for customizing the appearance. Defaults to `ThemeConfiguration()`.
    ///   - animation: The animation configuration for controlling chunk rendering. Defaults to `AnimationConfiguration()`.
    ///   - width: The width of the rendered view. Defaults to the full screen width.
    ///   - cellKey: Stable per-cell id (e.g. `"\(message.id)"`) so the same
    ///     WebView + pre-loaded KaTeX skeleton is reused across scroll-off/on.
    ///     When `nil`, streaming modes synthesize a stable per-view identity
    ///     and static modes use a content-hash key.
    ///   - isStreamComplete: `.token` only — set `true` on the final render to
    ///     flush the residual tail and fire `onComplete`.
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
            onComplete: onComplete,
            onChunkRendered: onChunkRendered,
            onImageTapped: onImageTapped
        )
    }

    /// Drains the process-wide renderer cache, returning every retained
    /// `WKWebView` to the pool. Use on screen dismiss / memory pressure (the
    /// cache also auto-drains on a system memory warning). Thread-safe;
    /// renderers rebuild lazily on the next `render(...)`.
    public static func releaseCachedRenderers() {
        MarkdownLatexViewModelStore.shared.reset()
    }
}

/// Thin host owning a stable `@State` fallback identity for the underlying
/// `MarkdownLatexView`. Streaming callers hand fresh `markdown` per token, so a
/// `nil` cellKey would hash to a new key each token and rebuild the pooled
/// WebView; `@State fallbackKey` survives the re-inits and keeps it constant.
private struct MarkdownLatexHost: View {
    let markdown: String
    let theme: ThemeConfiguration
    let animation: AnimationConfiguration
    let width: CGFloat
    let cellKey: String?
    let isStreamComplete: Bool
    let onComplete: ((String) -> Void)?
    let onChunkRendered: ((String, Int) -> Void)?
    let onImageTapped: ((String) -> Void)?

    @State private var fallbackKey = UUID().uuidString

    var body: some View {
        MarkdownLatexView(
            markdownContent: markdown,
            width: width,
            cellKey: resolvedCellKey
        )
        .themeConfiguration(
            backgroundColor: theme.backgroundColor,
            fontColor: theme.fontColor,
            fontSize: theme.fontSize,
            fontFamily: theme.fontFamily,
            userInteractionEnabled: theme.userInteractionEnabled
        )
        .animation(animation)
        .streamingComplete(isStreamComplete)
        .onComplete(onComplete ?? { _ in })
        .onChunkRendered(onChunkRendered ?? { _, _ in })
        .onImageTapped(onImageTapped ?? { _ in })
    }

    /// Caller key wins; else streaming modes use the stable per-view key and
    /// static modes a content-hash (so identical re-renders hit the cache).
    private var resolvedCellKey: String {
        if let cellKey { return cellKey }
        if animation.mode != .chunk {
            return fallbackKey
        }
        return "md-hash:\(markdown.hashValue)"
    }
}
