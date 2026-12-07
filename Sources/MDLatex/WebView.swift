//
//  WebView.swift
//  MDLatex
//
//  Created by Kumar shubham on 23/12/24.
//

import SwiftUI
import WebKit

/// A simple, injection-based WKWebView for KaTeX/Markdown rendering.
///
/// The representable's view is a `WebViewContainer` that hosts the view
/// model's pooled `WKWebView` as a child. When the row is handed a different
/// view model (and so a different WebView), `updateUIView` swaps the child,
/// so the visible view is always the one the next render talks to.
struct WebView: UIViewRepresentable {

    /// Names of every `WKScriptMessageHandler` the renderer registers, i.e.
    /// every `window.webkit.messageHandlers.<name>` the KaTeX skeleton posts
    /// to. Single source of truth for the attach and detach passes — a name
    /// in one list but not the other leaks a Coordinator or drops a message.
    static let scriptMessageHandlerNames = ["contentHeight", "imageTapped", "animationComplete"]

    /// Ties a mounted row to its store entry so the store never evicts the
    /// view model a visible row shows.
    struct StoreMount {
        let store: MarkdownLatexViewModelStore
        let key: String
        let viewModel: MarkdownLatexView.ViewModel

        func isSame(as other: StoreMount?) -> Bool {
            guard let other else { return false }
            return other.store === store && other.key == key && other.viewModel === viewModel
        }
    }

    /// The initial HTML (typically the KaTeX skeleton).
    let htmlContent: String

    /// Whether `webViewRef` already has the skeleton + content loaded (a
    /// scroll-in reuse, not a fresh mount). When true, attaching reuses the
    /// DOM but skips the skeleton reload that would blank the retained
    /// DOM and spawn a new WebContent process (the scroll flicker + RBS churn).
    let isWebViewLoaded: Bool

    /// Identity of the skeleton in `htmlContent` (`ThemeConfiguration.templateSignature`).
    /// Compared against `loadedTemplateSignature` so a re-assembled skeleton
    /// (theme changed while mounted, or across a remount) is actually loaded
    /// into the retained WebView instead of only living in a Swift string.
    let templateSignature: String

    /// Signature of the skeleton currently in the WebView's DOM. Lives on the
    /// ViewModel so it survives remounts; `WebView` owns writing it.
    @Binding var loadedTemplateSignature: String

    /// Whether chunk-based animation is enabled (affects how contentHeight changes).
    let isAnimationEnabled: Bool

    /// The theme configuration (if needed for userInteraction).
    let themeConfig: ThemeConfiguration

    /// The view model's WebView: the one this row shows and renders into.
    let webViewRef: WKWebView

    /// The pool `webViewRef` belongs to; ownership is tracked there.
    let pool: WebViewPool

    /// The store entry to keep alive while mounted (`nil` in tests).
    let mount: StoreMount?

    /// A binding to store the content height, updated via JavaScript message handler.
    @Binding var contentHeight: CGFloat

    /// Height the row was seeded with; not shrunk below until the page
    /// confirms its content height (see `HeightGate`).
    let seededHeight: CGFloat

    /// Called when an image is tapped, providing the image URL.
    var onImageTapped: ((String) -> Void)?

    /// Called when the `.words` word-reveal animation has fully finished
    /// (JS posts `animationComplete` after the last word's fade ends).
    var onAnimationComplete: (() -> Void)?

    /// Called whenever the skeleton is (re)loaded into a WebView that had
    /// content — WebKit killed the WebContent process (memory pressure), or
    /// the theme changed and a new skeleton must replace the old DOM. The
    /// owner must drop its "already painted" markers so the post-reload
    /// ready pass re-injects.
    var onSkeletonReset: (() -> Void)?

    /// Called once the WebView finishes loading the initial skeleton.
    var onWebViewReady: (() -> Void)?

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    // MARK: - Create

    func makeUIView(context: Context) -> WebViewContainer {
        let container = WebViewContainer()
        let coordinator = context.coordinator
        coordinator.container = container
        coordinator.syncMount()
        // Reuse the VM-owned WebView (pooled + retained across scroll via the
        // VM store) instead of allocating a fresh one each mount.
        coordinator.attach(webViewRef)
        return container
    }

    // MARK: - Update
    //
    // Content updates go through JavaScript injection, not SwiftUI's update
    // cycle. Reconciled here: the coordinator's snapshot of this value, the
    // WebView itself (a new view model brings a new one — swap the child),
    // and the skeleton (a theme change carries a new signature and the
    // retained DOM must be replaced, not just re-classed).
    func updateUIView(_ container: WebViewContainer, context: Context) {
        let coordinator = context.coordinator
        coordinator.parent = self
        coordinator.syncMount()
        guard coordinator.webView === webViewRef else {
            coordinator.detach()
            coordinator.attach(webViewRef)
            return
        }
        webViewRef.isUserInteractionEnabled = themeConfig.userInteractionEnabled
        if loadedTemplateSignature != templateSignature {
            loadSkeleton(into: webViewRef, coordinator: coordinator, hadContent: true)
        }
    }

    /// Loads `htmlContent` and records its signature. `didFinish` then
    /// fires `onWebViewReady` so the owner re-injects for the current mode.
    ///
    /// Runs inside `makeUIView` / `updateUIView`, so only the plain
    /// signature is written synchronously (it also stops the next update
    /// from scheduling a second load). The owner's reset publishes state,
    /// so it and the load run after this view update.
    fileprivate func loadSkeleton(into webView: WKWebView, coordinator: Coordinator, hadContent: Bool) {
        coordinator.isWebViewReady = false
        coordinator.heightGate.close()
        // Until the new load is issued, no finish counts as ready — not
        // even one from a skeleton load this replaces.
        coordinator.skeletonNavigation = nil
        loadedTemplateSignature = templateSignature
        let html = htmlContent
        let reset = hadContent ? onSkeletonReset : nil
        DispatchQueue.main.async {
            reset?()
            coordinator.loadSkeleton(html, into: webView)
        }
    }

    // MARK: - Teardown
    //
    // `WKUserContentController.add(_:name:)` retains its handler STRONGLY. Here
    // the handler is the Coordinator, which holds `parent` (this WebView value),
    // whose `@Binding`s point back at the owning ViewModel — and the ViewModel
    // holds the WKWebView. That forms a retain cycle:
    //   WKWebView → configuration → userContentController → Coordinator
    //            → parent(WebView) → $binding → ViewModel → WKWebView
    // so neither the WKWebView (a scarce WebContent process) nor the VM ever
    // deallocates. Detaching removes the handlers — but only when this row is
    // the WebView's current owner (see `Coordinator.detach`).
    static func dismantleUIView(_ container: WebViewContainer, coordinator: Coordinator) {
        coordinator.detach()
        coordinator.endMount()
    }

    // MARK: - Coordinator
    final class Coordinator: NSObject, WKNavigationDelegate, WKScriptMessageHandler, WebViewOwner {

        var parent: WebView
        var isWebViewReady = false

        /// Filters `contentHeight` posts (skeleton phase, stale renders,
        /// shrinking below the seeded height before content is confirmed).
        var heightGate = HeightGate()

        /// The load of this coordinator's skeleton. Only its `didFinish`
        /// makes the page ready. A pooled WebView can still be finishing
        /// its previous owner's cleanup load (an empty page) when it is
        /// attached here; taking that finish as the skeleton injected the
        /// content into a blank page (`ReferenceError: renderAllContent`)
        /// and then ignored the real skeleton's finish, so the reply
        /// stayed empty.
        var skeletonNavigation: WKNavigation?

        /// The container this row's representable returned.
        weak var container: WebViewContainer?

        /// The WebView this coordinator currently owns (`attach` → `detach`).
        private(set) var webView: WKWebView?

        /// The store entry this row keeps mounted.
        private var activeMount: StoreMount?

        init(_ parent: WebView) {
            self.parent = parent
        }

        // MARK: Ownership

        /// Takes `webView` as this row's: becomes its current owner in the
        /// pool, installs handlers, shows it in the container, then reuses
        /// its live DOM or loads the skeleton.
        func attach(_ webView: WKWebView) {
            self.webView = webView
            parent.pool.claim(webView, by: self)
            install(on: webView)
            container?.host(webView)
            heightGate.close()

            if parent.isWebViewLoaded && parent.loadedTemplateSignature == parent.templateSignature {
                // Skeleton + content should already be in the DOM — don't
                // reload (would blank it + churn a process). But WebKit may
                // have killed this off-screen WebView's content process, and
                // a dismantled view has no delegate to hear it: then the
                // skeleton is gone and must be reloaded. Otherwise signal
                // ready so `.token` reconciles any off-screen delta; the
                // static path skips the redundant re-inject (see
                // `displayedContent`), so ask the page to re-confirm its height.
                webView.evaluateJavaScript("document.getElementById('content') !== null") { [weak self] alive, _ in
                    guard let self, self.webView === webView else { return }
                    if alive as? Bool == true {
                        self.isWebViewReady = true
                        self.heightGate.open()
                        webView.evaluateJavaScript("reportSettledHeight();", completionHandler: nil)
                        self.parent.onWebViewReady?()
                    } else {
                        self.parent.loadSkeleton(into: webView, coordinator: self, hadContent: true)
                    }
                }
            } else {
                // Fresh WebView, or a retained one whose DOM was built for a
                // different theme — load the current skeleton; `didFinish`
                // fires onWebViewReady.
                parent.loadSkeleton(into: webView, coordinator: self, hadContent: parent.isWebViewLoaded)
            }
        }

        /// Lets go of the current WebView. Handlers are stripped only when
        /// this row is its current owner; if another row still holds it, that
        /// row adopts it. Loading stops only when no row holds it.
        func detach() {
            guard let webView else { return }
            self.webView = nil
            let pool = parent.pool
            let wasCurrent = pool.isCurrentOwner(self, of: webView)
            let isLast = pool.ownerCount(of: webView) <= 1
            if wasCurrent {
                strip(webView)
            }
            if isLast {
                webView.stopLoading()
                container?.unhost(webView)
            }
            if let successor = pool.release(webView, by: self), wasCurrent {
                // The page may still be loading this row's skeleton; its
                // finish now makes the successor ready.
                if !isWebViewReady, let next = successor as? Coordinator {
                    next.skeletonNavigation = skeletonNavigation
                }
                successor.adoptWebView(webView)
            }
        }

        /// The previous current owner of `webView` let go while this row
        /// still holds it: take it back.
        func adoptWebView(_ webView: WKWebView) {
            guard self.webView === webView else { return }
            parent.pool.claim(webView, by: self)
            install(on: webView)
            container?.host(webView)
        }

        /// Mounts `parent.mount` in its store (unmounting a previous entry).
        func syncMount() {
            guard !(parent.mount?.isSame(as: activeMount) ?? (activeMount == nil)) else { return }
            let previous = activeMount
            activeMount = parent.mount
            if let next = activeMount {
                next.store.mount(next.key, viewModel: next.viewModel)
            }
            if let previous {
                previous.store.unmount(previous.key)
            }
        }

        func endMount() {
            if let activeMount {
                activeMount.store.unmount(activeMount.key)
            }
            activeMount = nil
        }

        /// (Re)attaches handlers + delegate. Remove-first keeps it idempotent.
        private func install(on webView: WKWebView) {
            let controller = webView.configuration.userContentController
            for name in WebView.scriptMessageHandlerNames {
                controller.removeScriptMessageHandler(forName: name)
                controller.add(self, name: name)
            }
            webView.navigationDelegate = self
            webView.isUserInteractionEnabled = parent.themeConfig.userInteractionEnabled
            webView.scrollView.isScrollEnabled = false
            webView.isOpaque = false
            // Clip the unrevealed tail during `.words` reveal: the DOM stays
            // full-height while the reported height grows per line.
            webView.clipsToBounds = true
            webView.scrollView.clipsToBounds = true
        }

        private func strip(_ webView: WKWebView) {
            let controller = webView.configuration.userContentController
            for name in WebView.scriptMessageHandlerNames {
                controller.removeScriptMessageHandler(forName: name)
            }
            if webView.navigationDelegate === self {
                webView.navigationDelegate = nil
            }
        }

        // MARK: Navigation

        /// Loads `html` as the skeleton and remembers its navigation. The
        /// bundle resource dir as base URL resolves the template's relative
        /// `KatexAssets/…` to the vendored files — no network, no CDN stall
        /// on fresh loads.
        func loadSkeleton(_ html: String, into webView: WKWebView) {
            skeletonNavigation = webView.loadHTMLString(html, baseURL: MarkdownLatexView.resourceBaseURL)
        }

        // Called when WebView finishes loading the initial skeleton
        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            guard webView === self.webView, !isWebViewReady else { return }
            guard let navigation, navigation === skeletonNavigation else {
                MDLatexLog.debug("Ignoring a load this renderer did not start")
                return
            }
            isWebViewReady = true
            heightGate.open()
            parent.onWebViewReady?()  // Let the parent start injecting content
        }

        /// A rendered reply is content, not a browser. A tapped link, a
        /// `<meta http-equiv=refresh>` or a script-set `location` would load
        /// another page inside the reply, where it could post to the reply's
        /// message handlers. Only the renderer's own loads go through: the
        /// skeleton and its reloads (main frame, at `skeletonURL`) and the
        /// pool's cleanup load (`about:blank`, exactly).
        static func policy(for navigationType: WKNavigationType, url: URL?, isMainFrame: Bool,
                           skeletonURL: URL? = MarkdownLatexView.resourceBaseURL) -> WKNavigationActionPolicy {
            guard isMainFrame, navigationType == .other || navigationType == .reload, let url else { return .cancel }
            if url.absoluteString == "about:blank" { return .allow }
            if let skeletonURL, url.isFileURL, skeletonURL.isFileURL,
               url.standardizedFileURL.path == skeletonURL.standardizedFileURL.path,
               url.fragment == nil, url.query == nil {
                return .allow
            }
            return .cancel
        }

        // The handler type matches the SDK's exactly (`@MainActor @Sendable`):
        // under strict concurrency a looser one no longer satisfies the
        // requirement. The selector is spelled out so that, if the signature
        // ever drifts again, the build fails on a selector clash instead of a
        // "nearly matching" method silently never being called (which would
        // allow every navigation).
        @MainActor
        @objc(webView:decidePolicyForNavigationAction:decisionHandler:)
        func webView(_ webView: WKWebView,
                     decidePolicyFor navigationAction: WKNavigationAction,
                     decisionHandler: @escaping @MainActor @Sendable (WKNavigationActionPolicy) -> Void) {
            let policy = Self.policy(for: navigationAction.navigationType,
                                     url: navigationAction.request.url,
                                     isMainFrame: navigationAction.targetFrame?.isMainFrame ?? false)
            if policy == .cancel {
                MDLatexLog.debug("Blocked a navigation from rendered content")
            }
            decisionHandler(policy)
        }

        func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
            guard webView === self.webView else { return }
            isWebViewReady = false
            heightGate.close()
            parent.onSkeletonReset?()
            parent.loadedTemplateSignature = parent.templateSignature
            loadSkeleton(parent.htmlContent, into: webView)
        }

        // MARK: Messages

        /// Only `https:` and `data:image/` URLs reach `onImageTapped`. The
        /// page is untrusted content: an `<img src="tel:…">`, `file:` or
        /// `myapp://` URL loads nothing (CSP), but a host that opens the
        /// tapped URL would still follow it.
        static func isTappableImageURL(_ string: String) -> Bool {
            guard let scheme = URL(string: string)?.scheme?.lowercased() else { return false }
            if scheme == "https" { return true }
            return scheme == "data" && string.lowercased().hasPrefix("data:image/")
        }

        func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
            if message.name == "contentHeight", let report = HeightReport(messageBody: message.body) {
                DispatchQueue.main.async {
                    // Every accepted post is a SwiftUI relayout of the host
                    // row (and a scroll re-anchor), so the gate drops the
                    // skeleton phase, stale renders, no-op values and early
                    // shrinks below the seeded height.
                    guard let height = self.heightGate.filter(report, current: self.parent.contentHeight,
                                                              floor: self.parent.seededHeight) else { return }
                    MDLatexLog.debug("WebView height: \(height) gen=\(report.generation) settled=\(report.settled)")
                    self.parent.contentHeight = height
                    if !self.parent.isAnimationEnabled {
                        self.webView?.setNeedsLayout()
                    }
                }
            } else if message.name == "imageTapped", let imageUrl = message.body as? String,
                      Self.isTappableImageURL(imageUrl) {
                MDLatexLog.debug("Image tapped")
                DispatchQueue.main.async {
                    self.parent.onImageTapped?(imageUrl)
                }
            } else if message.name == "animationComplete" {
                DispatchQueue.main.async {
                    self.parent.onAnimationComplete?()
                }
            }
        }
    }
}

// MARK: - Container

/// The representable's view: hosts the current pooled `WKWebView` as a
/// child filling its bounds, so the child can be swapped without SwiftUI
/// knowing.
final class WebViewContainer: UIView {

    /// The WebView currently shown, if it is still this container's child.
    var hostedWebView: WKWebView? {
        subviews.lazy.compactMap { $0 as? WKWebView }.first
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        clipsToBounds = true
        backgroundColor = .clear
        isOpaque = false
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    /// Shows `webView`, replacing any other WebView child. Moving it here
    /// takes it out of whatever container showed it before.
    func host(_ webView: WKWebView) {
        for case let other as WKWebView in subviews where other !== webView {
            other.removeFromSuperview()
        }
        guard webView.superview !== self else { return }
        webView.removeFromSuperview()
        webView.frame = bounds
        webView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        addSubview(webView)
    }

    func unhost(_ webView: WKWebView) {
        if webView.superview === self {
            webView.removeFromSuperview()
        }
    }
}

// MARK: - Height reporting

/// One `contentHeight` post from the page: `{ height, generation, settled }`.
/// `generation` counts render passes in the current page; `settled` marks
/// the one report a render makes once fonts and layout have settled.
struct HeightReport: Equatable {
    let height: CGFloat
    let generation: Int
    let settled: Bool

    init(height: CGFloat, generation: Int, settled: Bool) {
        self.height = height
        self.generation = generation
        self.settled = settled
    }

    init?(messageBody: Any) {
        guard let body = messageBody as? [String: Any],
              let height = (body["height"] as? NSNumber)?.doubleValue else { return nil }
        self.height = CGFloat(height)
        self.generation = (body["generation"] as? NSNumber)?.intValue ?? 0
        self.settled = (body["settled"] as? NSNumber)?.boolValue ?? false
    }
}

/// Decides which height posts reach SwiftUI.
///
/// - Closed while a skeleton loads (no content to size yet); opened when
///   the page is ready.
/// - Drops posts from an older render generation than one already seen.
/// - Until a settled report confirms the content, never shrinks below the
///   seeded height (a cached or host-estimated height), so a remounted row
///   doesn't collapse and re-expand. Growth (streaming, word reveal) passes.
/// - Drops no-op changes (≤ 0.5 pt).
struct HeightGate {
    private(set) var isOpen = false
    private(set) var isConfirmed = false
    private var lastGeneration = 0

    /// Skeleton (re)loading: ignore everything until `open()`.
    mutating func close() {
        isOpen = false
        isConfirmed = false
        lastGeneration = 0
    }

    mutating func open() {
        isOpen = true
    }

    /// The tallest height a reply reports. Content can ask for any height
    /// (`<div style="height:5000000px">`, a huge `\\rule`), and the value
    /// becomes a SwiftUI frame and a WebView that tall; 100,000 pt is
    /// about a hundred screens.
    static let maxHeight: CGFloat = 100_000

    /// The height to apply, or `nil` to ignore `report`.
    mutating func filter(_ report: HeightReport, current: CGFloat, floor: CGFloat) -> CGFloat? {
        guard isOpen, report.generation >= lastGeneration, report.height.isFinite else { return nil }
        let report = HeightReport(height: min(max(report.height, 0), Self.maxHeight),
                                  generation: report.generation, settled: report.settled)
        lastGeneration = report.generation
        if report.settled {
            isConfirmed = true
        } else if !isConfirmed && report.height < floor {
            return nil
        }
        guard abs(report.height - current) > 0.5 else { return nil }
        return report.height
    }
}
