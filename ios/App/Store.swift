import StoreKit
import WebKit

/// The one-time purchase, sold through the App Store.
///
/// The game's page was written against its Google Play bridge. bridge.js gives
/// it the same object here, so the page's own code runs unchanged, and this
/// class answers with the same events, from StoreKit 2. Apple does the selling
/// and keeps the receipt. There is no server of ours.
@MainActor
final class Store {
    private let sold: GameConfig.Store
    private weak var webView: WKWebView?
    private var product: Product?
    private var updates: Task<Void, Never>?

    init(_ sold: GameConfig.Store, webView: WKWebView) {
        self.sold = sold
        self.webView = webView
        // Purchases that finish outside the sheet: Ask to Buy approved later,
        // a refund, a purchase on the player's other device.
        updates = Task { [weak self] in
            for await update in Transaction.updates {
                guard case .verified(let transaction) = update else { continue }
                await transaction.finish()
                guard let self else { return }
                if transaction.productID == self.sold.productID {
                    self.tellOwned(await self.isOwned(), id: nil, op: "update")
                }
            }
        }
    }

    deinit { updates?.cancel() }

    func handle(_ message: [String: Any]) {
        guard let call = message["call"] as? String else { return }
        let id = message["id"] as? String
        Task {
            switch call {
            case "start", "query": await refresh(id, op: "query")
            case "restore":
                // Signs in and fetches purchases again; the player may cancel it.
                try? await AppStore.sync()
                await refresh(id, op: "query")
            case "buy": await buy(id)
            default: break
            }
        }
    }

    private func isOwned() async -> Bool {
        for await entitlement in Transaction.currentEntitlements {
            if case .verified(let transaction) = entitlement, transaction.productID == sold.productID,
               transaction.revocationDate == nil { return true }
        }
        return false
    }

    private func loadProduct() async {
        if product != nil { return }
        do {
            product = try await Product.products(for: [sold.productID]).first
            if product == nil { print("GAME_STORE no product \(sold.productID)") }
        } catch {
            print("GAME_STORE \(error)")
        }
    }

    private func refresh(_ id: String?, op: String) async {
        await loadProduct()
        let owned = await isOwned()
        if product == nil && !owned {
            // The App Store cannot be reached. That is "unknown", not "not
            // owned": the page keeps what it last knew.
            return tellUnavailable(id, op: op)
        }
        tellOwned(owned, id: id, op: op)
    }

    private func buy(_ id: String?) async {
        await loadProduct()
        guard let product else { return tellUnavailable(id, op: "buy") }
        do {
            switch try await purchase(product) {
            case .success(.verified(let transaction)):
                await transaction.finish()
                tell(unlock: ["type": "purchased"], elderon: ["status": "owned", "owned": true], id: id, op: "buy")
            case .success(.unverified):
                tellFailed(id)
            case .pending:
                tell(unlock: ["type": "pending"], elderon: ["status": "pending", "pending": true], id: id, op: "buy")
            case .userCancelled:
                tell(unlock: ["type": "cancelled"], elderon: ["status": "cancelled"], id: id, op: "buy")
            @unknown default:
                tellFailed(id)
            }
        } catch {
            print("GAME_STORE \(error)")
            tellFailed(id)
        }
    }

    private func purchase(_ product: Product) async throws -> Product.PurchaseResult {
        if #available(iOS 17.0, *), let scene = webView?.window?.windowScene {
            return try await product.purchase(confirmIn: scene)
        }
        return try await product.purchase()
    }

    // MARK: Answers to the page

    private func tellOwned(_ owned: Bool, id: String?, op: String) {
        if sold.bridge == "AndroidBilling" {
            send(["type": "ready"])
            if let product { send(["type": "price", "price": product.displayPrice]) }
        }
        tell(unlock: ["type": "owned", "owned": owned, "pending": false],
             elderon: ["status": "ok", "owned": owned], id: id, op: op)
    }

    private func tellUnavailable(_ id: String?, op: String) {
        tell(unlock: ["type": "unavailable", "message": "The App Store can't be reached right now. Check your connection, then try again."],
             elderon: ["status": "unavailable"], id: id, op: op)
    }

    private func tellFailed(_ id: String?) {
        tell(unlock: ["type": "error", "message": "The purchase did not go through. Nothing was charged."],
             elderon: ["status": "error"], id: id, op: "buy")
    }

    private func tell(unlock: [String: Any], elderon: [String: Any], id: String?, op: String) {
        if sold.bridge == "AndroidBilling" { return send(unlock) }
        var reply: [String: Any] = ["id": id ?? NSNull(), "op": op, "owned": false, "pending": false,
                                    "price": product?.displayPrice ?? NSNull(), "title": product?.displayName ?? NSNull()]
        reply.merge(elderon) { $1 }
        send(reply)
    }

    private func send(_ event: [String: Any]) {
        var event = event
        var receiver = "__elderonPlayReply"
        if sold.bridge == "AndroidBilling" {
            event["product"] = sold.pageProduct
            receiver = "__billingEvent"
        }
        // The page takes a JSON string, so the event is encoded twice.
        let literal = GameViewController.js(GameViewController.js(event))
        webView?.evaluateJavaScript("window.\(receiver) && window.\(receiver)(\(literal))")
    }
}
