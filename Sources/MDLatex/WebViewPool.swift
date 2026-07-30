//
//  WebViewPool.swift
//  MDLatex
//
//  Created by Kumar Shubham on 19/01/25.
//

import SwiftUI
import WebKit

/// A singleton class that manages a pool of reusable `WKWebView` instances.
///
/// `WebViewPool` is designed to optimize the creation and reuse of `WKWebView` objects,
/// reducing memory overhead and initialization costs by maintaining a pool of pre-configured WebViews.
/// The pool has a configurable maximum size to control the number of cached WebViews.
///
/// ## Features
/// - Thread-safe access to the WebView pool using a concurrent queue with barrier writes.
/// - Limits the maximum number of cached WebViews to conserve memory.
/// - Cleans up `WKWebView` instances before returning them to the pool.
/// - Optional pre-warming: callers can request the pool fill ahead of
///   first use so the initial screen open doesn't pay the WKWebView
///   allocation + KaTeX skeleton-load tax on the visible cells.
public class WebViewPool {

    /// The shared singleton instance of `WebViewPool`.
    public static let shared = WebViewPool()

    /// True on RAM-constrained hardware (≤4 GB — e.g. base iPads, older
    /// iPhones). Each retained WKWebView keeps a WebContent process worth
    /// of memory alive, and these devices are the ones that jetsam /
    /// process-churn under pressure, so the pool runs smaller there.
    /// Internal so `MarkdownLatexViewModelStore` tiers its LRU off the
    /// same predicate — the two caps must move together (pool + VM cache
    /// jointly bound the live WebContent-process count).
    static let isConstrainedMemoryDevice =
        ProcessInfo.processInfo.physicalMemory <= 4_294_967_296  // 4 GiB

    /// The maximum number of `WKWebView` instances that can be retained in
    /// the pool. Halved on constrained-memory devices — a scrolling list only
    /// keeps a handful of cells on screen, and idle pooled WebViews are pure
    /// memory pressure on a 3–4 GB iPad.
    private let maxPoolSize = WebViewPool.isConstrainedMemoryDevice ? 5 : 10

    /// Tracks whether `prewarm(count:)` has already filled the pool.
    /// Multiple entry points may call `prewarm` without
    /// coordination — this guard makes it idempotent for the same
    /// process lifetime.
    private var didPrewarm: Bool = false
    
    /// Internal array holding the pool of reusable `WKWebView` instances.
    private var pool: [WKWebView] = []
    
    /// A concurrent queue used to synchronize access to the WebView pool.
    private let lockQueue = DispatchQueue(label: "com.webviewpool.lockQueue", attributes: .concurrent)
    
    // MARK: - Public Methods
    
    /// Pre-allocates `count` WKWebViews on the main thread so the pool
    /// is warm before the first cell tries to render.
    ///
    /// Use case: call this from the entry surface of the screen that
    /// will host the rendered content (e.g., a navigation transition or
    /// a list tap handler) so by the time
    /// `MarkdownLatexView.ViewModel.init()` pulls from the pool, the
    /// WKWebViews already exist. The screen-open path then skips the
    /// cold `WKWebView(frame:configuration:)`
    /// allocations on the visible cells, which are the dominant
    /// first-paint cost.
    ///
    /// Idempotent — repeated calls within the same process are no-ops
    /// after the first. Safe to call from any thread; allocation is
    /// dispatched to main (WKWebView requires it).
    ///
    /// Allocation is staggered one WKWebView per main-runloop hop, NOT
    /// batched in a single turn: each cold init costs ~hundreds of ms on
    /// low-end hardware, and batching `count` of them in one
    /// `DispatchQueue.main.async` block froze the screen-open transition for
    /// the whole combined duration. Interleaving lets touch handling and
    /// the nav animation run between allocations.
    ///
    /// - Parameter count: Number of WebViews to allocate. Clamped to the
    ///   pool's `maxPoolSize`, and further capped on constrained-memory
    ///   devices (they only benefit from warming the initially visible
    ///   cells; extra idle WebContent processes just invite jetsam).
    public func prewarm(count: Int = 5) {
        lockQueue.async(flags: .barrier) { [weak self] in
            guard let self = self, !self.didPrewarm else { return }
            self.didPrewarm = true

            let cap = WebViewPool.isConstrainedMemoryDevice ? 2 : count
            let target = min(count, cap, self.maxPoolSize)
            let needed = max(0, target - self.pool.count)
            guard needed > 0 else { return }
            self.prewarmNext(remaining: needed)
        }
    }

    /// Allocates one WKWebView on the main thread, banks it, then
    /// re-dispatches for the next — yielding the main runloop between
    /// each so prewarming never blocks a full transition frame budget.
    private func prewarmNext(remaining: Int) {
        guard remaining > 0 else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            let webView = self.createWebView()
            self.lockQueue.async(flags: .barrier) {
                if self.pool.count < self.maxPoolSize {
                    self.pool.append(webView)
                }
                self.prewarmNext(remaining: remaining - 1)
            }
        }
    }

    /// Retrieves a `WKWebView` instance from the pool or creates a new one if the pool is empty.
    ///
    /// - Returns: A `WKWebView` instance ready for use.
    ///
    /// This method ensures thread-safe access to the pool and avoids blocking the main thread.
    func getWebView() -> WKWebView {
        // Use a thread-safe queue to pop from the pool
        if let webView = lockQueue.sync(execute: { pool.popLast() }) {
            return webView
        }
        // If no WebView is available, create a new one
        return initializeWebView()
    }
    
    /// Cleans up and returns a `WKWebView` instance to the pool.
    ///
    /// - Parameter webView: The `WKWebView` instance to be returned to the pool.
    ///
    /// The method resets the WebView's state (e.g., clears content and removes delegates)
    /// and only appends it back to the pool if the pool has not reached its maximum size.
    func returnWebView(_ webView: WKWebView) {
        DispatchQueue.main.async {
            webView.stopLoading()
            webView.loadHTMLString("", baseURL: nil) // Cleanup content
            webView.navigationDelegate = nil        // Detach navigation delegate
            webView.uiDelegate = nil                // Detach UI delegate
            // Strip any script handlers a previous owner left attached.
            // `dismantleUIView` normally removes them, but a recycled
            // WebView must never re-enter the pool holding a strong ref
            // to a dead Coordinator (retain leak + stale-handler crashes
            // when the same name is re-added on next checkout).
            webView.configuration.userContentController.removeAllScriptMessageHandlers()

            // Return the cleaned-up WebView to the pool on a barrier queue
            self.lockQueue.async(flags: .barrier) {
                if self.pool.count < self.maxPoolSize {
                    self.pool.append(webView)
                }
            }
        }
    }
    
    // MARK: - Private Methods
    
    /// Creates or initializes a `WKWebView` instance on the appropriate thread.
    ///
    /// - Returns: A new `WKWebView` instance.
    ///
    /// This method ensures that the WebView initialization always occurs on the main thread,
    /// which is required by UIKit.
    private func initializeWebView() -> WKWebView {
        if Thread.isMainThread {
            return createWebView()
        } else {
            var webView: WKWebView?
            DispatchQueue.main.sync {
                webView = createWebView()
            }
            return webView!
        }
    }
    
    /// Creates a new instance of `WKWebView`.
    ///
    /// - Returns: A newly initialized `WKWebView` instance with default configurations.
    ///
    /// This method sets up a `WKWebView` with a user content controller and custom configuration.
    private func createWebView() -> WKWebView {
        let contentController = WKUserContentController()
        let configuration = WKWebViewConfiguration()
        configuration.userContentController = contentController
        return WKWebView(frame: .zero, configuration: configuration)
    }
}
