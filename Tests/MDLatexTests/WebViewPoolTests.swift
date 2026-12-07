import XCTest
import WebKit
import UIKit
@testable import MDLatex

/// A WebView goes back to the pool only once nobody shows it: recycling one
/// that a row still owns blanks that row (`about:blank`) or lends it to
/// another row — the "avatar only" bot replies in long chats. Each test uses
/// its own pool, so the shared one is never drained or filled.
@MainActor
final class WebViewPoolTests: XCTestCase {

    private var pool: WebViewPool!

    override func setUp() async throws {
        pool = WebViewPool(maxPoolSize: 3, observesMemoryWarnings: false)
    }

    func testUnmountedWebViewIsRecycledWhenReleased() {
        let webView = pool.getWebView()
        pool.returnWebView(webView)
        XCTAssertTrue(pool.isPooled(webView))
    }

    func testMountedWebViewIsRecycledOnlyAfterRelease() {
        let owner = FakeOwner()
        let webView = pool.getWebView()
        pool.claim(webView, by: owner)

        pool.returnWebView(webView)
        XCTAssertFalse(pool.isPooled(webView), "a row still owns it")

        pool.release(webView, by: owner)
        XCTAssertTrue(pool.isPooled(webView), "recycled once the row let go")
    }

    func testReleaseAloneDoesNotRecycleAWebViewItsViewModelStillHolds() {
        let owner = FakeOwner()
        let webView = pool.getWebView()
        pool.claim(webView, by: owner)
        pool.release(webView, by: owner)
        XCTAssertFalse(pool.isPooled(webView), "its view model keeps it for the next mount")

        pool.returnWebView(webView)
        XCTAssertTrue(pool.isPooled(webView))
    }

    func testRemountedWebViewIsStillRecycledOnItsLastRelease() {
        let owner = FakeOwner()
        let webView = pool.getWebView()
        pool.claim(webView, by: owner)
        pool.returnWebView(webView)
        pool.claim(webView, by: owner)
        XCTAssertFalse(pool.isPooled(webView))

        pool.release(webView, by: owner)
        XCTAssertTrue(pool.isPooled(webView))
    }

    func testRecycledWebViewIsHandedOutAgain() {
        let owner = FakeOwner()
        let webView = pool.getWebView()
        pool.claim(webView, by: owner)
        pool.returnWebView(webView)
        XCTAssertFalse(pool.getWebView() === webView, "never lend a WebView a row still shows")
        pool.release(webView, by: owner)
        XCTAssertTrue(pool.getWebView() === webView)
    }

    // MARK: - Two owners (H3)

    /// The first of two releases must not make the pool think nobody shows
    /// the WebView any more.
    func testFirstOfTwoReleasesKeepsTheWebViewOwned() {
        let first = FakeOwner(), second = FakeOwner()
        let webView = pool.getWebView()
        pool.claim(webView, by: first)
        pool.claim(webView, by: second)
        pool.returnWebView(webView)

        pool.release(webView, by: first)
        XCTAssertEqual(pool.ownerCount(of: webView), 1)
        XCTAssertFalse(pool.isPooled(webView), "the second row still shows it")

        pool.release(webView, by: second)
        XCTAssertTrue(pool.isPooled(webView))
    }

    func testReleasingANonCurrentOwnerHandsNothingOver() {
        let first = FakeOwner(), second = FakeOwner()
        let webView = pool.getWebView()
        pool.claim(webView, by: first)
        pool.claim(webView, by: second)
        XCTAssertTrue(pool.isCurrentOwner(second, of: webView))

        XCTAssertNil(pool.release(webView, by: first), "the current owner keeps it")
        XCTAssertTrue(pool.isCurrentOwner(second, of: webView))
    }

    func testReleasingTheCurrentOwnerHandsTheWebViewToTheNextOne() {
        let first = FakeOwner(), second = FakeOwner()
        let webView = pool.getWebView()
        pool.claim(webView, by: first)
        pool.claim(webView, by: second)

        XCTAssertTrue(pool.release(webView, by: second) === first)
        XCTAssertTrue(pool.isCurrentOwner(first, of: webView))
    }

    // MARK: - Memory warning (M3)

    func testDefaultPoolIsSmall() {
        XCTAssertEqual(WebViewPool.defaultMaxPoolSize, WebViewPool.isConstrainedMemoryDevice ? 2 : 3)
        XCTAssertEqual(WebViewPool.shared.maxPoolSize, WebViewPool.defaultMaxPoolSize)
    }

    func testPoolDrainsOnMemoryWarning() {
        let pool = WebViewPool(maxPoolSize: 3, observesMemoryWarnings: true)
        pool.returnWebView(WebViewPool.makeWebView())
        pool.returnWebView(WebViewPool.makeWebView())
        XCTAssertEqual(pool.pooledCount, 2)

        NotificationCenter.default.post(name: UIApplication.didReceiveMemoryWarningNotification, object: nil)
        XCTAssertTrue(spin(timeout: 2) { pool.pooledCount == 0 }, "idle WebViews must be dropped")
    }

    /// The store drains into the pool, and the pool is drained after the
    /// view models' WebViews have come back.
    func testStoreMemoryWarningEndsWithAnEmptyPool() {
        let store = makeIsolatedStore()
        _ = store.viewModel(for: "a")
        _ = store.viewModel(for: "b")

        store.handleMemoryWarning()
        XCTAssertFalse(store.containsViewModel(for: "a"))
        pause(0.3)
        XCTAssertEqual(store.pool.pooledCount, 0)
    }
}
