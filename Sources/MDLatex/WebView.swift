//
//  WebView.swift
//  MDLatex
//
//  Created by Kumar shubham on 23/12/24.
//

import SwiftUI
import WebKit

/// A simple, injection-based WKWebView for KaTeX/Markdown rendering.
struct WebView: UIViewRepresentable {
    
    /// The initial HTML (typically the KaTeX skeleton).
    let htmlContent: String

    /// Whether `webViewRef` already has the skeleton + content loaded (a
    /// scroll-in reuse, not a fresh mount). When true, `makeUIView` reattaches
    /// handlers but skips the skeleton reload that would blank the retained
    /// DOM and spawn a new WebContent process (the scroll flicker + RBS churn).
    let isWebViewLoaded: Bool
    
    /// Whether chunk-based animation is enabled (affects how contentHeight changes).
    let isAnimationEnabled: Bool
    
    /// The theme configuration (if needed for userInteraction).
    let themeConfig: ThemeConfiguration
    
    /// A binding to the WKWebView, so the parent can refer to the same instance.
    @Binding var webViewRef: WKWebView
    
    /// A binding to store the content height, updated via JavaScript message handler.
    @Binding var contentHeight: CGFloat
    
    /// Called when an image is tapped, providing the image URL.
    var onImageTapped: ((String) -> Void)?

    /// Called when the `.words` word-reveal animation has fully finished
    /// (JS posts `animationComplete` after the last word's fade ends).
    var onAnimationComplete: (() -> Void)?

    /// Called once the WebView finishes loading the initial skeleton.
    var onWebViewReady: (() -> Void)?
    
    // This remains empty because we use JavaScript injection to update content,
    // not SwiftUI's update cycle.
    func updateUIView(_ webView: WKWebView, context: Context) {
        
        
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }
    
    // MARK: - Create and configure WKWebView
    func makeUIView(context: Context) -> WKWebView {
        // Reuse the VM-owned WebView (pooled + retained across scroll via the
        // VM store) instead of allocating a fresh one each mount. The old path
        // discarded `webViewRef`, built a new WKWebView, reloaded KaTeX, and
        // overwrote the binding on EVERY scroll-in — a new WebContent process
        // + skeleton reload + re-inject per cell (the flicker + RBS churn).
        let webView = webViewRef

        // (Re)attach handlers + delegate. `dismantleUIView` strips them on
        // scroll-off to break the retain cycle, and a fresh pooled WebView has
        // none; remove-first keeps it idempotent.
        let controller = webView.configuration.userContentController
        for name in ["contentHeight", "imageTapped", "animationComplete"] {
            controller.removeScriptMessageHandler(forName: name)
            controller.add(context.coordinator, name: name)
        }
        webView.navigationDelegate = context.coordinator
        webView.isUserInteractionEnabled = themeConfig.userInteractionEnabled
        webView.scrollView.isScrollEnabled = false
        webView.isOpaque = false
        // Clip the unrevealed tail during `.words` reveal: the DOM stays
        // full-height while the reported height grows per line.
        webView.clipsToBounds = true
        webView.scrollView.clipsToBounds = true

        if isWebViewLoaded {
            // Skeleton + content already in the DOM — don't reload (would blank
            // it + churn a process). Signal ready so `.token` reconciles any
            // off-screen delta; the static path skips the redundant re-inject
            // (see `displayedContent`).
            DispatchQueue.main.async { onWebViewReady?() }
        } else {
            // Fresh WebView — load the skeleton; `didFinish` fires onWebViewReady.
            // The bundle resource dir as base URL resolves the template's
            // relative `KatexAssets/…` script/css/font references to the
            // vendored KaTeX dist — no network, no CDN stall on fresh loads.
            webView.loadHTMLString(htmlContent, baseURL: Bundle.module.resourceURL)
        }
        return webView
    }

    // MARK: - Teardown
    //
    // `WKUserContentController.add(_:name:)` retains its handler STRONGLY. Here
    // the handler is the Coordinator, which holds `parent` (this WebView value),
    // whose `@Binding`s point back at the owning ViewModel — and the ViewModel
    // holds the WKWebView. That forms a retain cycle:
    //   WKWebView → configuration → userContentController → Coordinator
    //            → parent(WebView) → $webViewRef → ViewModel → WKWebView
    // so neither the WKWebView (a scarce WebContent process) nor the VM ever
    // deallocates. A long-lived list then accumulates content processes until renders
    // start blanking out / the app is jetsammed. SwiftUI calls this when it tears
    // the representable down; removing the handlers breaks the cycle.
    static func dismantleUIView(_ uiView: WKWebView, coordinator: Coordinator) {
        let controller = uiView.configuration.userContentController
        controller.removeScriptMessageHandler(forName: "contentHeight")
        controller.removeScriptMessageHandler(forName: "imageTapped")
        controller.removeScriptMessageHandler(forName: "animationComplete")
        uiView.navigationDelegate = nil
        uiView.stopLoading()
    }

    // MARK: - Coordinator
    class Coordinator: NSObject, WKNavigationDelegate, WKScriptMessageHandler {
        
        var parent: WebView
        var isWebViewReady = false
        
        init(_ parent: WebView) {
            self.parent = parent
        }
        
        // Called when WebView finishes loading the initial skeleton
        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            if !isWebViewReady {
                isWebViewReady = true
                parent.onWebViewReady?()  // Let the parent start injecting content
            }
            // Update height once skeleton is loaded (in case it's not empty)
            webView.evaluateJavaScript("updateHeight();")
        }
        
        // This handles messages from JS like {name: "contentHeight", body: <some CGFloat>}
        func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
            if message.name == "contentHeight", let height = message.body as? CGFloat {
                DispatchQueue.main.async {
                    // Ignore no-op height posts. KaTeX calls `updateHeight()`
                    // repeatedly (on didFinish, once per streamed chunk, and on
                    // relayout), and each post mutates `contentHeight` — a
                    // SwiftUI state change that relayouts the cell and makes the
                    // host list re-measure + re-anchor its scroll position. When
                    // the value hasn't actually changed this is pure churn (the
                    // "renders multiple times on scroll" + re-anchor-ladder
                    // thrash). Only react to a real height delta. Genuine growth
                    // during chunk animation (49 → 105 → 455…) still passes.
                    guard abs(self.parent.contentHeight - height) > 0.5 else { return }
                    debugPrint("Received WebView height:", height)
                    self.parent.contentHeight = height
                    if !self.parent.isAnimationEnabled {
                        self.parent.webViewRef.setNeedsLayout()
                    }
                }
            } else if message.name == "imageTapped", let imageUrl = message.body as? String {
                debugPrint("Image tapped with URL:", imageUrl)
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
