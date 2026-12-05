//
//  WebViewPool.swift
//  MDLatex
//
//  Created by Kumar Shubham on 19/01/25.
//

import SwiftUI
import WebKit

/// Something that shows a pooled `WKWebView` — a mounted `WebView`
/// representable's coordinator. Owners are tracked per WebView (see
/// `WebViewPool.claim`), so one row letting go never breaks another that
/// shows the same WebView.
protocol WebViewOwner: AnyObject {
    /// The previous current owner let go while this one still holds
    /// `webView`: re-attach handlers and show it again.
    func adoptWebView(_ webView: WKWebView)
}

/// A singleton class that manages a pool of reusable `WKWebView` instances.
///
/// `WebViewPool` is designed to optimize the creation and reuse of `WKWebView` objects,
/// reducing memory overhead and initialization costs by maintaining a pool of pre-configured WebViews.
///
/// ## Features
/// - Thread-safe access to the WebView pool using a concurrent queue with barrier writes.
/// - Holds at most 3 idle WebViews (2 on devices with ≤4 GiB RAM); each is a
///   WebContent process kept alive.
/// - Cleans up `WKWebView` instances before returning them to the pool.
/// - Drains itself on a system memory warning.
/// - Optional pre-warming: callers can request the pool fill ahead of
///   first use so the initial chat open doesn't pay the WKWebView
///   allocation + KaTeX skeleton-load tax on the visible cells.
///
/// ## Process budget
/// Live WebViews are the idle ones here plus the ones view models hold
/// (`MarkdownLatexViewModelStore`, capacity 12, or 4 on ≤4 GiB devices,
/// exceeded only by rows on screen). On a 4 GiB device that is at most
/// 2 + 4 plus the visible rows beyond 4.
///
/// ## Threading
/// `prewarm(count:)` is callable from any thread. Checkout/checkin
/// (`getWebView()` / `returnWebView(_:)`) and ownership calls are
/// **main-thread only** — they allocate and mutate `WKWebView`s, which UIKit
/// requires on main. Callers that may be off-main (e.g. a `deinit` running
/// on a background thread) must hop to main themselves.
public final class WebViewPool {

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

    /// Default cap on idle pooled WebViews: 3, or 2 on constrained devices.
    /// Idle WebViews only save the allocation of the next row; the view
    /// model store already keeps the visible window's WebViews loaded.
    static let defaultMaxPoolSize = isConstrainedMemoryDevice ? 2 : 3

    /// The maximum number of `WKWebView` instances that can be retained in
    /// the pool.
    let maxPoolSize: Int

    /// Tracks whether `prewarm(count:)` has already filled the pool.
    /// Multiple chat-bot entry points may call `prewarm` without
    /// coordination — this guard makes it idempotent for the same
    /// process lifetime.
    private var didPrewarm: Bool = false
    
    /// Internal array holding the pool of reusable `WKWebView` instances.
    private var pool: [WKWebView] = []

    /// Owners of each mounted WebView, oldest first; the last one is the
    /// current owner (its handlers are installed, its container shows the
    /// view). A WebView stays out of the pool while any owner remains.
    /// Main-thread only.
    private var owners: [ObjectIdentifier: [WebViewOwner]] = [:]

    /// Owned WebViews whose view model already let go of them. They go
    /// back to the pool when their last owner releases them, not before.
    /// Main-thread only.
    private var releasedWhileMounted = Set<ObjectIdentifier>()
    
    /// A concurrent queue used to synchronize access to the WebView pool.
    private let lockQueue = DispatchQueue(label: "com.webviewpool.lockQueue", attributes: .concurrent)

    private var memoryWarningObserver: NSObjectProtocol?

    /// - Parameters:
    ///   - maxPoolSize: Idle WebViews kept for reuse.
    ///   - observesMemoryWarnings: Drain the pool on
    ///     `UIApplication.didReceiveMemoryWarningNotification`.
    init(maxPoolSize: Int = WebViewPool.defaultMaxPoolSize, observesMemoryWarnings: Bool = true) {
        self.maxPoolSize = maxPoolSize
        guard observesMemoryWarnings else { return }
        memoryWarningObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.didReceiveMemoryWarningNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.drain()
        }
    }

    deinit {
        if let memoryWarningObserver {
            NotificationCenter.default.removeObserver(memoryWarningObserver)
        }
    }
    
    // MARK: - Public Methods
    
    /// Pre-allocates `count` WKWebViews on the main thread so the pool
    /// is warm before the first cell tries to render.
    ///
    /// Use case: call this from the chat-bot screen's entry surface
    /// (e.g., the navigation transition into a chat or the chat-list tap
    /// handler) so by the time `MarkdownLatexView.ViewModel.init()`
    /// pulls from the pool, the WKWebViews already exist. The chat-bot
    /// open path then skips the cold `WKWebView(frame:configuration:)`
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
    /// `DispatchQueue.main.async` block froze the chat-open transition for
    /// the whole combined duration. Interleaving lets touch handling and
    /// the nav animation run between allocations.
    ///
    /// - Parameter count: Number of WebViews to allocate. Clamped to the
    ///   pool's size (3, or 2 on constrained-memory devices).
    public func prewarm(count: Int = 3) {
        lockQueue.async(flags: .barrier) { [weak self] in
            guard let self = self, !self.didPrewarm else { return }
            self.didPrewarm = true

            let target = min(count, self.maxPoolSize)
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
            let webView = Self.makeWebView()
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
    /// **Must be called on the main thread.** A `WKWebView` can only be
    /// allocated there; the previous implementation bounced a cold create
    /// through `DispatchQueue.main.sync`, which deadlocked whenever a
    /// background caller raced a main thread already waiting on the pool's
    /// `lockQueue`. Requiring main removes the cross-queue wait entirely.
    func getWebView() -> WKWebView {
        assertMainQueue()
        // Use a thread-safe queue to pop from the pool
        if let webView = lockQueue.sync(execute: { pool.popLast() }) {
            return webView
        }
        // If no WebView is available, create a new one (already on main).
        return Self.makeWebView()
    }
    
    /// Cleans up and returns a `WKWebView` instance to the pool.
    ///
    /// - Parameter webView: The `WKWebView` instance to be returned to the pool.
    ///
    /// The method resets the WebView's state (e.g., clears content and removes delegates)
    /// and only appends it back to the pool if the pool has not reached its maximum size.
    ///
    /// **Must be called on the main thread** (WebView teardown touches UIKit).
    /// Owners whose release can happen off-main — e.g. `ViewModel.deinit` —
    /// dispatch to main before calling.
    ///
    /// A WebView that a representable still owns (see `claim`) is not
    /// recycled yet: its view model can be released while SwiftUI keeps the
    /// row — even briefly outside the view tree while scrolling — and
    /// wiping or lending it then blanks that row or moves it into another
    /// one. It is recycled when its last owner releases it.
    func returnWebView(_ webView: WKWebView) {
        assertMainQueue()
        let id = ObjectIdentifier(webView)
        if owners[id] != nil {
            releasedWhileMounted.insert(id)
            return
        }
        recycle(webView)
    }

    /// `owner` (a representable's coordinator, in `makeUIView` or when it
    /// switches WebViews) now shows `webView` and becomes its current owner.
    func claim(_ webView: WKWebView, by owner: WebViewOwner) {
        assertMainQueue()
        let id = ObjectIdentifier(webView)
        var list = owners[id] ?? []
        list.removeAll { $0 === owner }
        list.append(owner)
        owners[id] = list
    }

    /// `owner` let go of `webView` (`dismantleUIView`, or a switch to
    /// another WebView). Returns the owner that becomes current when
    /// `owner` was current and others remain — the caller hands the view
    /// over with `adoptWebView`. A WebView its view model already released
    /// is recycled once no owner is left.
    @discardableResult
    func release(_ webView: WKWebView, by owner: WebViewOwner) -> WebViewOwner? {
        assertMainQueue()
        let id = ObjectIdentifier(webView)
        guard var list = owners[id], let index = list.firstIndex(where: { $0 === owner }) else { return nil }
        let wasCurrent = index == list.count - 1
        list.remove(at: index)
        if list.isEmpty {
            owners[id] = nil
            if releasedWhileMounted.remove(id) != nil {
                recycle(webView)
            }
            return nil
        }
        owners[id] = list
        return wasCurrent ? list.last : nil
    }

    /// Whether `owner` is the current owner of `webView`.
    func isCurrentOwner(_ owner: WebViewOwner, of webView: WKWebView) -> Bool {
        owners[ObjectIdentifier(webView)]?.last === owner
    }

    /// How many owners hold `webView`.
    func ownerCount(of webView: WKWebView) -> Int {
        owners[ObjectIdentifier(webView)]?.count ?? 0
    }

    /// Drops every idle WebView (memory warning). Owned WebViews are
    /// untouched.
    func drain() {
        let drained: [WKWebView] = lockQueue.sync(flags: .barrier) {
            let all = pool
            pool.removeAll()
            return all
        }
        if !drained.isEmpty {
            MDLatexLog.debug("WebViewPool drained \(drained.count)")
        }
    }

    /// Whether `webView` is waiting in the pool (tests).
    func isPooled(_ webView: WKWebView) -> Bool {
        lockQueue.sync { pool.contains { $0 === webView } }
    }

    /// Number of WebViews waiting in the pool (tests).
    var pooledCount: Int {
        lockQueue.sync { pool.count }
    }

    // MARK: - Private Methods

    /// Clears `webView` and banks it for the next checkout.
    private func recycle(_ webView: WKWebView) {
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
        webView.removeFromSuperview()

        // Return the cleaned-up WebView to the pool on a barrier queue
        lockQueue.async(flags: .barrier) {
            if self.pool.count < self.maxPoolSize {
                self.pool.append(webView)
            }
        }
    }

    /// Traps in DEBUG when a main-thread-only entry point is called from
    /// anywhere else. Compiled out of release builds, exactly like `assert`.
    private func assertMainQueue() {
        #if DEBUG
        dispatchPrecondition(condition: .onQueue(.main))
        #endif
    }

    /// Creates a new `WKWebView` configured the way every renderer needs:
    /// its own user content controller, and the `mdl-resource:` scheme that
    /// serves skin and theme fonts and images (`ResourceSchemeHandler`).
    static func makeWebView() -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.userContentController = WKUserContentController()
        configuration.setURLSchemeHandler(ResourceSchemeHandler.shared, forURLScheme: ResourceRegistry.scheme)
        return WKWebView(frame: .zero, configuration: configuration)
    }
}
