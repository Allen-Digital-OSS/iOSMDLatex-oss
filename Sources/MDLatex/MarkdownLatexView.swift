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
        /// The pooled WebView this VM renders into, for its whole life.
        let webViewRef: WKWebView
        @Published var isWebViewReady: Bool = false  // Set true once the skeleton is loaded

        /// Cache for storing final HTML keyed by original Markdown
        var renderedHTMLCache: [String: String] = [:]

        /// Assembled KaTeX skeleton (theme CSS + nonce), built by the view's
        /// `init` so a scroll-in remount reuses it.
        var katexTemplate: String = ""

        /// `ThemeConfiguration.templateSignature` the cached `katexTemplate`
        /// was assembled for. A mismatch re-assembles.
        var templateSignature: String = ""

        /// Signature of the skeleton actually loaded into `webViewRef`'s DOM
        /// (written by `WebView`). Differs from `templateSignature` between a
        /// re-assembly and the reload that follows; "" on a fresh WebView.
        /// Plain (not `@Published`): `WebView` writes it during a view
        /// update, and nothing renders from it.
        var loadedTemplateSignature: String = ""

        /// Markdown currently painted into `webViewRef`'s DOM (static path).
        /// Lets a remount of this retained WebView skip re-injecting identical
        /// content. `nil` on a fresh pooled WebView, which must inject.
        var displayedContent: String?

        // ─── Token streaming state ─────────────────────────────────
        //
        // Lives on the ViewModel (not the View's @State) so it
        // survives cell scroll-off via the LRU `MarkdownLatexViewModelStore`.
        // Without that, scrolling away from a half-streamed bot reply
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

        /// Markdown whose `onComplete` this renderer has already delivered.
        /// A scroll-back remount or a skeleton reload of the same content
        /// doesn't deliver it again; a new word reveal clears it, since the
        /// reveal owes its own completion.
        var completedContent: String?

        /// Markdown the `.chunk` animation has started painting into
        /// `webViewRef`'s DOM. A remount with the same content leaves the
        /// run alone instead of appending every block again; `nil` once the
        /// DOM is replaced.
        var chunkedContent: String?

        /// Identifies the current `.chunk` run; a newer run (changed
        /// content) makes the older one stop at its next block.
        var chunkRunID = 0

        /// The pool `webViewRef` came from and goes back to.
        let pool: WebViewPool

        init(pool: WebViewPool = .shared) {
            self.pool = pool
            self.webViewRef = pool.getWebView()
        }

        deinit {
            // `deinit` can land on any thread (LRU eviction, or a background
            // `releaseCachedRenderers()`), and the pool is main-thread only —
            // so hop here.
            let webView = self.webViewRef
            let pool = self.pool
            DispatchQueue.main.async {
                pool.returnWebView(webView)
            }
        }
    }

    // MARK: - Public Props
    let markdownContent: String
    var width: CGFloat = UIScreen.main.bounds.width
    var animationConfig: AnimationConfiguration = AnimationConfiguration(isEnabled: false, chunkRenderingDuration: 0)
    var themeConfig: ThemeConfiguration

    /// `.token` only — producer sets this when streaming ends so
    /// `finalizeStreaming()` force-commits the residual tail (which rarely
    /// ends in `\n\n`) instead of leaving it as raw source.
    var isStreamingComplete: Bool = false

    /// Sourced from `store.viewModel(for: cellKey)` at init time.
    /// `@ObservedObject` is correct here (NOT `@StateObject`) because the
    /// store owns the VM's lifetime — the SwiftUI struct can be
    /// re-instantiated freely; every fresh struct just looks up the same VM
    /// by key.
    @ObservedObject var viewModel: ViewModel

    // MARK: - Internal State
    @State private var webContentHeight: CGFloat // Height from the WebView
    @State var currentChunkIndex: Int = 0    // For chunk-based animation
    @State var markdownChunks: [String] = []

    /// Stable per-cell store key resolved at init — the VM's key, and part
    /// of the height-cache key.
    let resolvedKey: String

    /// The store `viewModel` lives in; also told when the row mounts.
    let store: MarkdownLatexViewModelStore

    /// Height this view was seeded with at init (cached measurement, else
    /// the host's estimate, else 0). The WebView won't shrink below it
    /// until the page confirms its content height.
    let seededHeight: CGFloat

    // MARK: - Callbacks
    var onLoadingComplete: ((String) -> Void)?
    var onChunkRendered: ((String, Int) -> Void)?
    var onImageTapped: ((String) -> Void)?
    var onHeightChange: ((CGFloat) -> Void)?

    // MARK: - Init
    /// - Parameters:
    ///   - markdownContent: the markdown / LaTeX source.
    ///   - width: rendering width.
    ///   - cellKey: opaque key identifying which logical cell this view
    ///     represents. Callers that render the same content across cell
    ///     mounts (e.g., a chat `ForEach` whose row passes
    ///     `"\(message.id)"`) get the SAME `ViewModel` back from the
    ///     store, which means the same `WKWebView` with its KaTeX
    ///     skeleton already loaded and HTML cached on it. Must be unique
    ///     per visible instance. `MDLatex.render` always passes one; `nil`
    ///     (tests) falls back to a content-hash key.
    ///   - themeConfig: the theme the skeleton is assembled for.
    ///   - estimatedHeight: initial frame height when no measurement is
    ///     cached for this cell, width and theme.
    ///   - store: where the view model lives.
    init(markdownContent: String,
         width: CGFloat = UIScreen.main.bounds.width,
         cellKey: String? = nil,
         themeConfig: ThemeConfiguration = MarkdownLatexView.defaultTheme,
         estimatedHeight: CGFloat? = nil,
         store: MarkdownLatexViewModelStore = .shared) {
        let key = cellKey ?? "md-hash:\(markdownContent.hashValue)"
        self.init(markdownContent: markdownContent, width: width, key: key,
                  viewModel: store.viewModel(for: key), themeConfig: themeConfig,
                  estimatedHeight: estimatedHeight, store: store)
    }

    /// Designated init with an explicit view model (tests swap it).
    init(markdownContent: String,
         width: CGFloat,
         key: String,
         viewModel: ViewModel,
         themeConfig: ThemeConfiguration = MarkdownLatexView.defaultTheme,
         estimatedHeight: CGFloat? = nil,
         store: MarkdownLatexViewModelStore = .shared) {
        self.markdownContent = markdownContent
        self.width = width
        self.themeConfig = themeConfig
        self.resolvedKey = key
        self.store = store
        self._viewModel = ObservedObject(wrappedValue: viewModel)
        // Assemble the skeleton now (a cached string compare when nothing
        // changed), so the first body already has it — no spinner, and a
        // swapped-in view model gets its own template.
        Self.assembleTemplateIfNeeded(into: viewModel, theme: themeConfig)
        // Seed the height SwiftUI would otherwise reset to 0 on a scroll-in
        // remount, so the cell paints at its size instead of collapsing.
        let seeded = store.height(forKey: key, width: width, templateSignature: themeConfig.templateSignature)
            ?? estimatedHeight ?? 0
        self.seededHeight = seeded
        self._webContentHeight = State(initialValue: seeded)
    }

    /// Theme of a bare `MarkdownLatexView` (tests); `MDLatex.render` passes its own.
    static let defaultTheme = ThemeConfiguration(backgroundColor: .black, fontSize: 16, userInteractionEnabled: true)

    // MARK: - Body
    var body: some View {
        Group {
            if viewModel.katexTemplate.isEmpty {
                // The bundled skeleton couldn't be read (logged once).
                ProgressView("Loading Template...")
                    .frame(width: width, height: webContentHeight)
            } else {
                WebView(
                    htmlContent: viewModel.katexTemplate,
                    isWebViewLoaded: viewModel.isWebViewReady,
                    templateSignature: viewModel.templateSignature,
                    loadedTemplateSignature: $viewModel.loadedTemplateSignature,
                    isAnimationEnabled: animationConfig.isEnabled,
                    themeConfig: themeConfig,
                    webViewRef: viewModel.webViewRef,
                    pool: viewModel.pool,
                    mount: WebView.StoreMount(store: store, key: resolvedKey, viewModel: viewModel),
                    contentHeight: $webContentHeight,
                    seededHeight: seededHeight,
                    onImageTapped: onImageTapped,
                    onAnimationComplete: {
                        // `.words` reveal finished — same signal the other
                        // paths route through `onLoadingComplete`.
                        deliverCompletion("", for: viewModel.lastRenderedContent)
                    },
                    onSkeletonReset: {
                        // Process termination or theme-driven reload: the DOM
                        // is about to be replaced, so forget what was painted.
                        viewModel.isWebViewReady = false
                        viewModel.displayedContent = nil
                        viewModel.lastRenderedContent = ""
                        viewModel.streamingBuffer = ""
                        viewModel.pendingFence = nil
                        viewModel.chunkedContent = nil
                        viewModel.chunkRunID += 1
                    }
                ) {
                    // onWebViewReady callback: skeleton loaded -> render
                    viewModel.isWebViewReady = true
                    MDLatexLog.debug("onWebViewReady enabled=\(animationConfig.isEnabled) mode=\(animationConfig.mode) len=\(markdownContent.count)")
                    bootstrapForCurrentMode()
                }
                .frame(width: width, height: webContentHeight)
                // New markdown for the same row (an edited or regenerated
                // message, or a growing text without `.token`): `.id(key)`
                // keeps the view, so every mode must take the change here.
                // SwiftUI runs the action of the previous body, so `self` is
                // the old view here: the new text and view model come in
                // through the value. A row handed another view model renders
                // through that one's ready pass instead.
                .onChange(of: ForViewModel(markdownContent, viewModel)) { change in
                    guard change.viewModelID == ObjectIdentifier(viewModel) else { return }
                    let newContent = change.value
                    guard viewModel.isWebViewReady else { return } // the ready pass renders it
                    guard animationConfig.effectiveIsEnabled else {
                        renderAllContentAtOnceCached(newContent)
                        return
                    }
                    switch animationConfig.mode {
                    case .token:
                        handleStreamingContentChange(newContent)
                    case .words:
                        handleWordRevealContentChange(newContent)
                    case .chunk:
                        startChunkAnimation(newContent)
                    }
                }
                // End-of-stream → flush the residual tail + fire completion (`.token`).
                // Keyed on the content too, so the action gets the text the
                // stream ended with even when the last token and the flag
                // arrive in one update (see the note on the reactor above).
                .onChange(of: ForViewModel(StreamState(content: markdownContent, isComplete: isStreamingComplete), viewModel)) { change in
                    let state = change.value
                    guard change.viewModelID == ObjectIdentifier(viewModel),
                          state.isComplete,
                          animationConfig.effectiveIsEnabled,
                          animationConfig.mode == .token else { return }
                    finalizeStreaming(state.content)
                }
                // Theme changed while mounted (e.g. the host switching the skin
                // after first paint, a font-size or colour flip):
                // `init` already re-assembled the skeleton for `MDLatex.render`
                // callers; this covers a theme set by modifier.
                // `WebView.updateUIView` sees the new signature and reloads the
                // DOM, then the ready pass re-injects.
                .onChange(of: ForViewModel(themeConfig, viewModel)) { change in
                    // `themeConfig` is the old theme here; a new view model was
                    // assembled for the new one in `init`.
                    guard change.viewModelID == ObjectIdentifier(viewModel) else { return }
                    loadKatexTemplateIfNeeded(theme: change.value)
                }
                // Persist measured height per cell, width and template
                // (survives LRU eviction) so the next remount seeds its
                // frame and doesn't flicker; hosts may persist it too.
                .onChange(of: webContentHeight) { newHeight in
                    guard newHeight > 0 else { return }
                    store.recordHeight(newHeight, forKey: resolvedKey, width: width,
                                       templateSignature: themeConfig.templateSignature)
                    onHeightChange?(newHeight)
                }
            }
        }
        .onAppear {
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
                    finalizeStreaming(markdownContent)
                }
            case .words:
                // A remount of a retained WebView whose DOM already shows (or
                // is still revealing) this content: don't play it again.
                guard viewModel.lastRenderedContent != markdownContent else { return }
                // Word-by-word reveal; completion via WebView `onAnimationComplete`.
                MDLatexLog.debug("word-reveal start msPerWord=\(animationConfig.msPerWord) len=\(markdownContent.count)")
                startWordReveal(markdownContent)
            case .chunk:
                startChunkAnimation(markdownContent)
            }
        } else {
            // Single-shot flow, possibly with caching
            renderAllContentAtOnceCached(markdownContent)
        }
    }

    /// Starts the `.chunk` animation for `content`, unless this DOM already
    /// shows (or is still painting) it. Different content clears the page
    /// and supersedes any run still in flight.
    private func startChunkAnimation(_ content: String) {
        guard viewModel.chunkedContent != content else { return }
        if viewModel.chunkedContent != nil {
            viewModel.webViewRef.evaluateJavaScript("resetAllContent();", completionHandler: nil)
        }
        viewModel.chunkedContent = content
        viewModel.chunkRunID += 1
        let chunks = splitMarkdownIntoChunks(content)
        markdownChunks = chunks
        MDLatexLog.debug("chunk animation start chunks=\(chunks.count)")
        initializeForAnimation(
            chunks: chunks,
            chunkCompletion: { chunk, idx in
                onChunkRendered?(chunk, idx)
            },
            completion: {
                deliverCompletion("", for: content) // all chunks done
            }
        )
    }

    /// Delivers `onLoadingComplete` at most once per `content` on this
    /// renderer. Every completion path goes through here, naming the
    /// content it finished (not `markdownContent`, which is stale in an
    /// `onChange` action).
    func deliverCompletion(_ payload: String, for content: String) {
        guard viewModel.completedContent != content else { return }
        viewModel.completedContent = content
        onLoadingComplete?(payload)
    }

    /// What the end-of-stream reactor watches: the text and the flag together.
    struct StreamState: Equatable {
        let content: String
        let isComplete: Bool
    }

    /// A watched value together with the view model it belongs to, so an
    /// `onChange` action (which runs with the previous body's `self`) can
    /// tell whether its `viewModel` is still the row's.
    struct ForViewModel<Value: Equatable>: Equatable {
        let value: Value
        let viewModelID: ObjectIdentifier
        init(_ value: Value, _ viewModel: ViewModel) {
            self.value = value
            self.viewModelID = ObjectIdentifier(viewModel)
        }
    }
}
