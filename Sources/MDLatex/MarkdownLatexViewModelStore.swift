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
/// a caller string (chat message id, or a per-view key for callers without one).
///
/// Hoists VM ownership above SwiftUI's `LazyVStack` cell lifecycle so a cell
/// scrolling off/on reuses the same VM (and its pre-loaded WebView + cached
/// HTML) instead of reloading the KaTeX skeleton on every remount.
///
/// LRU-capped at `capacity` (12; 4 on ≤4 GiB devices). Each entry pins a live
/// `WKWebView` (a WebContent process), so `capacity` bounds the live process
/// count — keep it near the visible-window size to avoid jetsam. A VM whose
/// row is mounted (between the representable's `makeUIView` and
/// `dismantleUIView`) is never evicted or dropped: replacing it would leave
/// the visible row showing one WebView while the next render talks to
/// another. So the store exceeds `capacity` only by the rows on screen.
/// Over-cap evicts the least recently used unmounted VM (its `deinit`
/// returns its WebView to the pool). Drains on a system memory warning and
/// via `MDLatex.releaseCachedRenderers()`; mounted VMs are dropped when
/// their row lets go.
///
/// Call `viewModel(for:)`, `mount` and `unmount` on the main thread (a miss
/// builds a `WKWebView`). `reset()` is lock-guarded and safe from any thread.
final class MarkdownLatexViewModelStore {

    /// Singleton — VM caching is process-global because `WebViewPool`
    /// is process-global too.
    static let shared = MarkdownLatexViewModelStore()

    /// Where this store's view models take their WebViews from.
    let pool: WebViewPool

    /// LRU capacity — also the ceiling on live WebContent processes pinned
    /// by unmounted rows. Keep near the visible-window size (~10 cells) to
    /// stay clear of jetsam. On ≤4 GiB hardware 12 pinned processes is
    /// jetsam bait, so it runs at 4 (roughly the visible cells on an iPad).
    var capacity: Int = WebViewPool.isConstrainedMemoryDevice ? 4 : 12 {
        didSet { releaseOutsideLock(lock.withLock { evictIfNeededLocked(protecting: nil) }) }
    }

    private var cache: [String: MarkdownLatexView.ViewModel] = [:]
    private var lru: [String] = []
    /// Mounted representables per key (two overlap while SwiftUI swaps a row).
    private var mountCounts: [String: Int] = [:]
    /// Mounted keys `reset()` asked to drop; dropped on their last unmount.
    private var dropOnUnmount = Set<String>()
    private let lock = NSLock()

    /// Last measured content height per (cell, width, template). Outlives VM
    /// eviction so a rebuilt cell mounts at its known height instead of
    /// collapsing to 0 (the scroll-in flicker). LRU-bounded; cleared on `reset()`.
    private var heights = HeightCache(capacity: 500)

    #if canImport(UIKit)
    private var memoryWarningObserver: NSObjectProtocol?
    #endif

    /// - Parameters:
    ///   - pool: The pool view models check WebViews out of.
    ///   - observesMemoryWarnings: Drain on
    ///     `UIApplication.didReceiveMemoryWarningNotification`.
    init(pool: WebViewPool = .shared, observesMemoryWarnings: Bool = true) {
        self.pool = pool
        #if canImport(UIKit)
        guard observesMemoryWarnings else { return }
        // Auto-drain on memory pressure — hand WebContent processes back
        // before the OS jetsams. Posted on main; `reset()` is lock-guarded.
        memoryWarningObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.didReceiveMemoryWarningNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.handleMemoryWarning()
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
    /// and updating LRU order on hit. Evicts the least recently used
    /// unmounted entry when the cache exceeds `capacity` — never `key`
    /// itself, which the caller is about to show.
    func viewModel(for key: String) -> MarkdownLatexView.ViewModel {
        lock.lock()
        if let existing = cache[key] {
            touchLocked(key)
            lock.unlock()
            return existing
        }
        let new = MarkdownLatexView.ViewModel(pool: pool)
        cache[key] = new
        lru.append(key)
        let evicted = evictIfNeededLocked(protecting: key)
        lock.unlock()
        releaseOutsideLock(evicted)
        return new
    }

    /// A representable now shows `viewModel` for `key`. While any is
    /// mounted the entry is never evicted or dropped. If the store no
    /// longer holds this VM for `key` (evicted between the view's init and
    /// its mount), the mounted one is adopted back, so the next render of
    /// the row gets the VM whose WebView it shows.
    func mount(_ key: String, viewModel: MarkdownLatexView.ViewModel) {
        lock.lock()
        let wasMounted = (mountCounts[key] ?? 0) > 0
        mountCounts[key, default: 0] += 1
        var replaced: MarkdownLatexView.ViewModel?
        if cache[key] !== viewModel, !wasMounted || cache[key] == nil {
            replaced = cache.updateValue(viewModel, forKey: key)
        }
        if lru.contains(key) { touchLocked(key) } else { lru.append(key) }
        dropOnUnmount.remove(key)
        let evicted = evictIfNeededLocked(protecting: key)
        lock.unlock()
        releaseOutsideLock(evicted + [replaced].compactMap { $0 })
    }

    /// A representable for `key` let go (`dismantleUIView`).
    func unmount(_ key: String) {
        lock.lock()
        var dropped: [MarkdownLatexView.ViewModel] = []
        let remaining = (mountCounts[key] ?? 0) - 1
        if remaining > 0 {
            mountCounts[key] = remaining
        } else {
            mountCounts[key] = nil
            if dropOnUnmount.remove(key) != nil {
                if let vm = cache.removeValue(forKey: key) { dropped.append(vm) }
                lru.removeAll { $0 == key }
            }
            dropped += evictIfNeededLocked(protecting: nil)
        }
        lock.unlock()
        releaseOutsideLock(dropped)
    }

    /// Whether a representable currently shows `key` (tests).
    func isMounted(_ key: String) -> Bool {
        lock.withLock { (mountCounts[key] ?? 0) > 0 }
    }

    /// Whether `key` has a cached view model (tests).
    func containsViewModel(for key: String) -> Bool {
        lock.withLock { cache[key] != nil }
    }

    /// Last height recorded for this cell at this width and template, or
    /// `nil` if never measured. Survives the owning VM's eviction so a
    /// rebuilt cell seeds its frame and skips the collapse-then-expand
    /// scroll flicker.
    func height(forKey key: String, width: CGFloat, templateSignature: String) -> CGFloat? {
        lock.withLock { heights.value(for: HeightKey(key, width, templateSignature)) }
    }

    /// Records the latest measured content height for the cell.
    func recordHeight(_ height: CGFloat, forKey key: String, width: CGFloat, templateSignature: String) {
        lock.withLock { heights.set(height, for: HeightKey(key, width, templateSignature)) }
    }

    /// Drops every view model no row shows (each released VM's `deinit`
    /// returns its WebView to the pool) and marks mounted ones to be
    /// dropped when their row lets go. Clears the height cache. Fires on
    /// memory warnings and via `releaseCachedRenderers()`. Safe from any
    /// thread.
    func reset() {
        lock.lock()
        var drained: [MarkdownLatexView.ViewModel] = []
        for (key, vm) in cache {
            if (mountCounts[key] ?? 0) > 0 {
                dropOnUnmount.insert(key)
            } else {
                drained.append(vm)
                cache[key] = nil
            }
        }
        lru.removeAll { cache[$0] == nil }
        heights.removeAll()
        lock.unlock()
        releaseOutsideLock(drained)
    }

    /// Memory warning: drain the store, then the pool. The pool drain runs
    /// after the main-queue hops in which released view models return their
    /// WebViews, so they don't refill it.
    func handleMemoryWarning() {
        reset()
        let pool = self.pool
        DispatchQueue.main.async { pool.drain() }
    }

    // MARK: - Internals

    private func touchLocked(_ key: String) {
        if let idx = lru.firstIndex(of: key) {
            lru.remove(at: idx)
        }
        lru.append(key)
    }

    /// Removes least recently used unmounted entries (other than
    /// `protected`) until the store is within `capacity`, and returns them
    /// so the caller releases them after unlocking.
    private func evictIfNeededLocked(protecting protected: String?) -> [MarkdownLatexView.ViewModel] {
        var evicted: [MarkdownLatexView.ViewModel] = []
        var index = 0
        while lru.count > capacity, index < lru.count {
            let key = lru[index]
            if key == protected || (mountCounts[key] ?? 0) > 0 {
                index += 1
                continue
            }
            lru.remove(at: index)
            if let vm = cache.removeValue(forKey: key) { evicted.append(vm) }
        }
        return evicted
    }

    /// Deallocates view models *after* unlocking — a VM `deinit` hops to
    /// the pool, so keeping it off the lock avoids re-entrancy.
    private func releaseOutsideLock(_ viewModels: [MarkdownLatexView.ViewModel]) {
        withExtendedLifetime(viewModels) {}
    }
}

// MARK: - Height cache

/// A cell's height depends on its width and on everything in the skeleton
/// (skin, font, size), so all three key it.
struct HeightKey: Hashable {
    let cellKey: String
    let width: Int
    let templateSignature: String

    init(_ cellKey: String, _ width: CGFloat, _ templateSignature: String) {
        self.cellKey = cellKey
        // `Int(_:)` traps on ±infinity and NaN (`width: .infinity` is a
        // common SwiftUI idiom); such a width has no cached height anyway.
        self.width = width.isFinite ? Int(width.rounded()) : -1
        self.templateSignature = templateSignature
    }
}

/// Small LRU map (not thread-safe; the store locks around it).
struct HeightCache {
    let capacity: Int
    private var values: [HeightKey: CGFloat] = [:]
    private var order: [HeightKey] = []

    init(capacity: Int) {
        self.capacity = capacity
    }

    var count: Int { values.count }

    mutating func value(for key: HeightKey) -> CGFloat? {
        guard let value = values[key] else { return nil }
        touch(key)
        return value
    }

    mutating func set(_ value: CGFloat, for key: HeightKey) {
        if values.updateValue(value, forKey: key) == nil {
            order.append(key)
        } else {
            touch(key)
        }
        while order.count > capacity {
            values[order.removeFirst()] = nil
        }
    }

    mutating func removeAll() {
        values.removeAll()
        order.removeAll()
    }

    private mutating func touch(_ key: HeightKey) {
        if let idx = order.lastIndex(of: key) {
            order.remove(at: idx)
        }
        order.append(key)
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
