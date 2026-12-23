import StoreKitTest
import WebKit
import XCTest
@testable import Game

/// Runs inside the real app on a simulator, against the real page.
@MainActor
final class GameTests: XCTestCase {
    private func game() async throws -> GameViewController {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let screen = try XCTUnwrap(scenes.first?.windows.first?.rootViewController as? GameViewController)
        try await wait("the page to load") { screen.ready }
        return screen
    }

    private func wait(_ what: String, seconds: Double = 30, until done: () async throws -> Bool) async throws {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end {
            if try await done() { return }
            try await Task.sleep(nanoseconds: 200_000_000)
        }
        XCTFail("Waited \(Int(seconds)) s for \(what)")
        throw CancellationError()
    }

    private func js(_ game: GameViewController, _ body: String) async throws -> Any? {
        try await game.webView.callAsyncJavaScript(body, arguments: [:], in: nil, contentWorld: .page)
    }

    func testThePageLoadsWithEveryFileAndNoErrors() async throws {
        let game = try await game()
        try await Task.sleep(nanoseconds: 2_000_000_000)
        let elements = try await js(game, "return document.querySelectorAll('body *').length") as? Int ?? 0
        XCTAssertGreaterThan(elements, 10)
        XCTAssertEqual(game.files.missing, [])
        XCTAssertEqual(game.scriptErrors, [])
        // Nothing runs off the side of the screen, and nothing sits under the camera.
        let page = try await js(game, "return [innerWidth, document.documentElement.scrollWidth, visualViewport.width].map(Math.round)") as? [Int] ?? []
        print("GAME_LAYOUT inner, content, visible = \(page), view = \(game.webView.frame), safe = \(game.view.safeAreaInsets)")
        XCTAssertEqual(page.count, 3)
        if page.count == 3 { XCTAssertLessThanOrEqual(page[1], page[2] + 1, "the page is wider than the screen") }
        if !GameConfig.shared.edgeToEdge {
            XCTAssertGreaterThanOrEqual(game.webView.frame.minY, game.view.safeAreaInsets.top)
        } else {
            let handled = try await js(game, "return [...document.styleSheets].some(s => { try { return [...s.cssRules].some(r => r.cssText.includes('safe-area-inset-top')) } catch { return false } })") as? Bool
            XCTAssertEqual(handled, true, "the page does not make room for the notch")
        }
    }

    func testTheOtherStoreIsNeverNamed() async throws {
        let game = try await game()
        let text = try await js(game, """
            const page = document.body.cloneNode(true);
            page.querySelectorAll('script, style').forEach(e => e.remove());
            return page.textContent
            """) as? String ?? ""
        for word in ["Google", "Android", "Play Store"] {
            XCTAssertFalse(text.contains(word), "the page says \(word)")
        }
    }

    func testSavesSurviveTheWebViewLosingThem() async throws {
        let game = try await game()
        _ = try await js(game, "localStorage.setItem('ios-test', 'kept'); window.__iosSaveNow(); return 1")
        let mirror = SaveMirror()
        try await wait("the second copy") { mirror.read()?.contains("ios-test") == true }

        // A new web view with empty storage, as after iOS has cleared it.
        let fresh = GameViewController(saves: mirror, dataStore: .nonPersistent())
        fresh.loadViewIfNeeded()
        try await wait("the fresh page") { fresh.ready }
        let kept = try await js(fresh, "return localStorage.getItem('ios-test')") as? String
        XCTAssertEqual(kept, "kept")
        _ = try await js(game, "localStorage.removeItem('ios-test'); window.__iosSaveNow(); return 1")
    }

    func testBuyingAndRefundingTheUnlock() async throws {
        guard let sold = GameConfig.shared.store else { throw XCTSkip("nothing is sold in this game") }
        let game = try await game()
        let session = try SKTestSession(configurationFileNamed: "Products")
        session.resetToDefaultState()
        session.disableDialogs = true
        session.clearTransactions()

        // Listen in on the answers while the page's own code handles them.
        let receiver = sold.bridge == "AndroidBilling" ? "__billingEvent" : "__elderonPlayReply"
        _ = try await js(game, """
            window.__heard = [];
            const real = window.\(receiver);
            window.\(receiver) = j => { window.__heard.push(JSON.parse(j)); real(j); };
            return 1
            """)
        func heard(_ test: String) async throws -> Bool {
            try await js(game, "return window.__heard.some(m => \(test))") as? Bool ?? false
        }
        func call(_ name: String) async throws {
            _ = try await js(game, sold.bridge == "AndroidBilling"
                ? "window.AndroidBilling.\(name == "query" ? "start" : name)('\(sold.pageProduct)'); return 1"
                : "window.ElderonPlay.\(name)('test-\(name)'); return 1")
        }

        try await call("query")
        try await wait("the price") { try await heard("typeof m.price === 'string' && m.price.length > 1") }
        try await wait("not owned yet") { try await heard("m.owned === false") }

        try await call("buy")
        try await wait("the purchase") { try await heard("m.type === 'purchased' || (m.op === 'buy' && m.status === 'owned')") }

        _ = try await js(game, "window.__heard = []; return 1")
        try await call("query")
        try await wait("the purchase to be remembered") { try await heard("m.owned === true") }

        _ = try await js(game, "window.__heard = []; return 1")
        let bought = try XCTUnwrap(session.allTransactions().first)
        try session.refundTransaction(identifier: bought.identifier)
        try await wait("the refund to lock it again") { try await heard("m.owned === false") }
        XCTAssertEqual(game.scriptErrors, [])
    }
}
