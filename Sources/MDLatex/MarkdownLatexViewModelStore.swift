//
//  MarkdownLatexViewModelStore.swift
//  MDLatex
//
//  Created by Kumar Shubham on 19/05/26.
//

import Foundation
#if canImport(UIKit)
import UIKit
#endif

/// Process-wide LRU store of `MarkdownLatexView.ViewModel` instances keyed by
/// a caller string (e.g. a message id, or a content hash for ad-hoc callers).
///
/// Hoists VM ownership above SwiftUI's `LazyVStack` cell lifecycle so a cell
/// scrolling off/on reuses the same VM (and its pre-loaded WebView + cached
/// HTML) instead of reloading the KaTeX skeleton on every remount.
///
/// LRU-capped at `capacity` (12; 4 on ≤4 GiB devices). Each entry pins a live `WKWebView`
/// (a WebContent process), so `capacity` bounds the live process count — keep
/// it near the visible-window size to avoid jetsam. Over-cap evicts LRU (the
/// VM's `deinit` returns its WebView to the pool). Drains on a system memory
/// warning and eagerly via `MDLatex.releaseCachedRenderers()`.
///
/// Call `viewModel(for:)` on the main thread (a miss builds a `WKWebView`).
/// `reset()` is lock-guarded and safe from any thread.
final class MarkdownLatexViewModelStore {

    /// Singleton — VM caching is process-global because `WebViewPool`
    /// is process-global too.
    static let shared = MarkdownLatexViewModelStore()

    /// LRU capacity — also the ceiling on live WebContent processes pinned.
    /// Keep near the visible-window size (~10 cells) to stay clear of jetsam.
    /// On ≤4 GiB hardware this cache — not the pool — is the real
    /// WebContent-process ceiling, and 12 pinned processes is jetsam bait
    /// there, so it runs at 4 (roughly the visible cells on an iPad).
    var capacity: Int = WebViewPool.isConstrainedMemoryDevice ? 4 : 12 {
        didSet { lock.withLock { evictIfNeededLocked() } }
    }

    private var cache: [String: MarkdownLatexView.ViewModel] = [:]
    private var lru: [String] = []
    private let lock = NSLock()

    /// Last reported content height per cellKey. Outlives VM eviction so a
    /// rebuilt cell mounts at its known height instead of collapsing to 0
    /// (the scroll-in flicker). One CGFloat per cell; cleared on `reset()`.
    private var heightByKey: [String: CGFloat] = [:]

    #if canImport(UIKit)
    private var memoryWarningObserver: NSObjectProtocol?
    #endif

    private init() {
        #if canImport(UIKit)
        // Auto-drain on memory pressure — hand WebContent processes back
        // before the OS jetsams. Posted on main; `reset()` is lock-guarded.
        memoryWarningObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.didReceiveMemoryWarningNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.reset()
        }
        #endif
    }

    deinit {
        #if canImport(UIKit)
        if let memoryWarningObserver {
            NotificationCenter.default.removeObserver(memoryWarningObserver)
        }
        #endif
    }

    /// Returns the cached `ViewModel` for `key`, creating one on miss
    /// and updating LRU order on hit. Evicts the oldest entry when the
    /// cache exceeds `capacity` — the evicted VM's `deinit` returns
    /// its WebView to the pool.
    func viewModel(for key: String) -> MarkdownLatexView.ViewModel {
        lock.lock()
        defer { lock.unlock() }

        if let existing = cache[key] {
            // Hit — move to most-recently-used position.
            if let idx = lru.firstIndex(of: key) {
                lru.remove(at: idx)
            }
            lru.append(key)
            return existing
        }

        // Miss — create, insert, then evict if over capacity.
        let new = MarkdownLatexView.ViewModel()
        cache[key] = new
        lru.append(key)
        evictIfNeededLocked()
        return new
    }

    /// Last height recorded for `key` (0 if never measured). Survives the
    /// owning VM's eviction so a rebuilt cell seeds its frame and skips the
    /// collapse-then-expand scroll flicker.
    func height(forKey key: String) -> CGFloat {
        lock.lock(); defer { lock.unlock() }
        return heightByKey[key] ?? 0
    }

    /// Records the latest measured content height for `key`.
    func recordHeight(_ height: CGFloat, forKey key: String) {
        lock.lock(); defer { lock.unlock() }
        heightByKey[key] = height
    }

    /// Drops everything; each released VM's `deinit` returns its WebView to
    /// the pool. Fires on memory warnings and via `releaseCachedRenderers()`.
    /// Safe from any thread.
    func reset() {
        lock.lock()
        // Deallocate VMs *after* unlocking — a VM `deinit` hops to the pool,
        // so keeping it off the lock avoids re-entrancy.
        let drained = Array(cache.values)
        cache.removeAll()
        lru.removeAll()
        heightByKey.removeAll()
        lock.unlock()
        withExtendedLifetime(drained) {}
    }

    // MARK: - Internals

    private func evictIfNeededLocked() {
        while lru.count > capacity {
            let oldestKey = lru.removeFirst()
            // The VM's deinit hands the WebView back to WebViewPool.
            cache.removeValue(forKey: oldestKey)
        }
    }
}

// MARK: - NSLock convenience

private extension NSLock {
    func withLock<T>(_ body: () -> T) -> T {
        lock()
        defer { unlock() }
        return body()
    }
}
