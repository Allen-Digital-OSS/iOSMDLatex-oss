//
//  MarkdownLatexView.swift
//  MDLatex
//
//  Created by Kumar Shubham on 23/12/24.
//

import SwiftUI
import Down
import WebKit

/// A SwiftUI view that renders Markdown+LaTeX content using a WKWebView.
/// - If `animationConfig.isEnabled` is true, it renders the content in chunks,
///   otherwise, it does a one-go injection.
/// - Caches final HTML for repeated usage in non-animated mode.
/// - Injects a custom font and style into the base KaTeX skeleton.
struct MarkdownLatexView: View {

    // MARK: - ViewModel
    /// Holds only the stateful pieces that must survive parent re-renders —
    /// the pooled `WKWebView`, the ready flag, and the HTML cache.
    ///
    /// Lifetime hoisted: previously this was a `@StateObject` owned by the
    /// View struct, which meant SwiftUI destroyed it whenever the host
    /// `LazyVStack` row scrolled off-screen (cell deinit → `@StateObject`
    /// deinit → WebView back to pool → on re-mount, fresh VM → fresh
    /// WebView → re-load KaTeX skeleton — the "still slow even with pool"
    /// symptom). Now owned by `MarkdownLatexViewModelStore` keyed by an
    /// opaque cellKey, so the same VM (and therefore the same loaded
    /// WebView) is reused across cell remounts.
    class ViewModel: ObservableObject {
        @Published var webViewRef: WKWebView
        @Published var isWebViewReady: Bool = false  // Set true once the skeleton is loaded

        /// Cache for storing final HTML keyed by original Markdown
        var renderedHTMLCache: [String: String] = [:]

        /// Assembled KaTeX skeleton (theme CSS + nonce). Hoisted off the
        /// View's `@State` so a scroll-in remount reuses it instead of
        /// flashing the "Loading Template" spinner while it re-assembles.
        var katexTemplate: String = ""

        /// Markdown currently painted into `webViewRef`'s DOM (static path).
        /// Lets a remount of this retained WebView skip re-injecting identical
        /// content. `nil` on a fresh pooled WebView, which must inject.
        var displayedContent: String?

        // ─── Streaming state ───────────────────────────────────────
        //
        // Lives on the ViewModel (not the View's @State) so it
        // survives cell scroll-off via the LRU `MarkdownLatexViewModelStore`.
        // Without that, scrolling away from a half-streamed message
        // and back would reset `lastRenderedContent = ""`, the next
        // delta computation would treat the whole accumulated text as
        // a delta, and the WebView would get duplicate content. With
        // it, the streaming state is preserved across the cell's
        // SwiftUI lifecycle and the delta path stays correct.

        /// What's already been pushed into the WebView (sum of #content's
        /// committed blocks + #stream-tail's current buffer). The
        /// `streaming` engine computes deltas as
        /// `newMarkdown.dropFirst(lastRenderedContent.count)`.
        var lastRenderedContent: String = ""

        /// Active tail buffer — characters that have been appended to
        /// `#stream-tail` but not yet promoted to a parsed block in
        /// `#content`. Boundary detection runs on this.
        var streamingBuffer: String = ""

        /// Set when the boundary detector sees an unclosed code-fence
        /// or LaTeX delimiter in `streamingBuffer`. While non-nil, the
        /// tail is rendered as a `.md-pending` monospace `<pre>` and
        /// boundary detection only looks for the matching closer.
        var pendingFence: MDStreamFence?

        /// Fires `.token` completion at most once per VM (reset on stream restart).
        var hasSignaledCompletion: Bool = false

        init() {
            self.webViewRef = WebViewPool.shared.getWebView()
        }

        deinit {
            WebViewPool.shared.returnWebView(self.webViewRef)
        }
    }

    // MARK: - Public Props
    let markdownContent: String
    var width: CGFloat = UIScreen.main.bounds.width
    var animationConfig: AnimationConfiguration = AnimationConfiguration(isEnabled: false, chunkRenderingDuration: 0)
    var themeConfig: ThemeConfiguration = ThemeConfiguration(
        backgroundColor: .black,
        fontSize: 16,
        userInteractionEnabled: true)

    /// `.token` only — producer sets this when streaming ends so
    /// `finalizeStreaming()` force-commits the residual tail (which rarely
    /// ends in `\n\n`) instead of leaving it as raw source.
    var isStreamingComplete: Bool = false

    /// Sourced from `MarkdownLatexViewModelStore.shared.viewModel(for: cellKey)`
    /// at init time. `@ObservedObject` is correct here (NOT `@StateObject`)
    /// because the store owns the VM's lifetime — the SwiftUI struct can
    /// be re-instantiated freely; every fresh struct just looks up the
    /// same VM by key.
    @ObservedObject var viewModel: ViewModel

    // MARK: - Internal State
    @State var katexTemplate: String = ""    // Base KaTeX skeleton, injected with custom CSS
    @State private var webContentHeight: CGFloat = 0 // Height from the WebView
    @State var currentChunkIndex: Int = 0    // For chunk-based animation
    @State var markdownChunks: [String] = []

    /// Stable per-cell store key resolved at init — used to seed/persist the
    /// content height across remounts (and LRU eviction).
    private let resolvedKey: String

    // MARK: - Callbacks
    var onLoadingComplete: ((String) -> Void)?
    var onChunkRendered: ((String, Int) -> Void)?
    var onImageTapped: ((String) -> Void)?

    // MARK: - Init
    /// - Parameters:
    ///   - markdownContent: the markdown / LaTeX source.
    ///   - width: rendering width.
    ///   - cellKey: opaque key identifying which logical cell this view
    ///     represents. Callers that render the same content across cell
    ///     mounts (e.g., a `ForEach` over messages where each cell
    ///     passes `"\(message.id)"`) get the SAME `ViewModel` back from the
    ///     store, which means the same `WKWebView` with its KaTeX
    ///     skeleton already loaded and HTML cached on it. When `nil`
    ///     (legacy callers), falls back to a content-hash key so
    ///     repeated renders of identical content still hit the cache,
    ///     at the cost of cross-content cache invalidation on text
    ///     changes.
    init(markdownContent: String,
         width: CGFloat = UIScreen.main.bounds.width,
         cellKey: String? = nil) {
        self.markdownContent = markdownContent
        self.width = width
        let resolvedKey = cellKey ?? "md-hash:\(markdownContent.hashValue)"
        self.resolvedKey = resolvedKey
        let store = MarkdownLatexViewModelStore.shared
        let vm = store.viewModel(for: resolvedKey)
        self._viewModel = ObservedObject(wrappedValue: vm)
        // Seed per-cell state that SwiftUI would otherwise reset to its
        // default on a scroll-in remount — last measured height + assembled
        // skeleton — so the cell paints at the right size with its retained
        // DOM instead of collapsing to 0 / flashing the template spinner.
        self._webContentHeight = State(initialValue: store.height(forKey: resolvedKey))
        self._katexTemplate = State(initialValue: vm.katexTemplate)
    }

    // MARK: - Body
    var body: some View {
        Group {
            if katexTemplate.isEmpty {
                // Show progress if KaTeX skeleton not yet loaded
                ProgressView("Loading Template...")
                    .frame(width: width, height: webContentHeight)
            } else {
                // If skeleton is loaded, use WebView
                WebView(
                    htmlContent: katexTemplate, // The base skeleton initially
                    isWebViewLoaded: viewModel.isWebViewReady,
                    isAnimationEnabled: animationConfig.isEnabled,
                    themeConfig: themeConfig,
                    webViewRef: $viewModel.webViewRef,
                    contentHeight: $webContentHeight,
                    onImageTapped: onImageTapped,
                    onAnimationComplete: {
                        // `.words` reveal finished — same signal the other
                        // paths route through `onLoadingComplete`.
                        onLoadingComplete?("")
                    }
                ) {
                    // onWebViewReady callback: skeleton loaded -> render
                    viewModel.isWebViewReady = true
                    debugPrint("🎬 MDLatex onWebViewReady — isEnabled=\(animationConfig.isEnabled) mode=\(animationConfig.mode) chunkDuration=\(animationConfig.chunkRenderingDuration) markdownLen=\(markdownContent.count)")
                    bootstrapForCurrentMode()
                }
                .frame(width: width, height: webContentHeight)
                // Route content deltas to the active streaming/reveal engine
                // (no-op for `.chunk` / disabled).
                .onChange(of: markdownContent) { newContent in
                    guard animationConfig.effectiveIsEnabled else { return }
                    switch animationConfig.mode {
                    case .token:
                        handleStreamingContentChange(newContent)
                    case .words:
                        handleWordRevealContentChange(newContent)
                    case .chunk:
                        break // legacy: View is re-created on text change
                    }
                }
                // End-of-stream → flush the residual tail + fire completion (`.token`).
                .onChange(of: isStreamingComplete) { complete in
                    guard complete,
                          animationConfig.effectiveIsEnabled,
                          animationConfig.mode == .token else { return }
                    finalizeStreaming()
                }
                // Persist measured height per cell (survives LRU eviction) so
                // the next remount seeds its frame and doesn't flicker.
                .onChange(of: webContentHeight) { newHeight in
                    guard newHeight > 0 else { return }
                    MarkdownLatexViewModelStore.shared.recordHeight(newHeight, forKey: resolvedKey)
                }
            }
        }
        .onAppear {
            // Load the KaTeX skeleton if not already loaded
            loadKatexTemplateIfNeeded()
        }
    }

    // MARK: - Mode-dispatched bootstrap
    // First paint from `onWebViewReady`. `.token` reconciles via the
    // markdownContent reactor; `.chunk` re-runs on View re-create;
    // disabled → single-shot cached render.
    private func bootstrapForCurrentMode() {
        if animationConfig.effectiveIsEnabled {
            switch animationConfig.mode {
            case .token:
                // Reconcile content vs lastRenderedContent — handles fresh
                // mount and scroll-back remount (retained VM) uniformly.
                handleStreamingContentChange(markdownContent)
                // Stream already finished before this mount → the reactor
                // won't fire, so flush here.
                if isStreamingComplete {
                    finalizeStreaming()
                }
            case .words:
                // Word-by-word reveal; completion via WebView `onAnimationComplete`.
                debugPrint("🎬 MDLatex starting word-reveal — msPerWord=\(animationConfig.msPerWord) markdownLen=\(markdownContent.count)")
                startWordReveal(markdownContent)
            case .chunk:
                // Animated chunk-based flow (legacy)
                markdownChunks = splitMarkdownIntoChunks(markdownContent)
                debugPrint("🎬 MDLatex starting chunk animation with \(markdownChunks.count) chunks")
                initializeForAnimation(
                    chunkCompletion: { chunk, idx in
                        onChunkRendered?(chunk, idx)
                    },
                    completion: {
                        onLoadingComplete?("") // all chunks done
                    }
                )
            }
        } else {
            // Single-shot flow, possibly with caching
            renderAllContentAtOnceCached()
        }
    }
}
