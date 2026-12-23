import UIKit

/// What differs from game to game, read from game.json in the app bundle.
struct GameConfig: Decodable {
    /// The page's background, shown before the first frame and behind the notch.
    let background: String
    let darkBackground: Bool
    /// "ambient" or "playback" (see AppDelegate).
    let audio: String
    /// true when the page handles the notch itself (viewport-fit=cover).
    let edgeToEdge: Bool
    let keepAwake: Bool
    /// true when the page is one phone-width column, which an iPad should show larger.
    let enlargeOnPad: Bool
    let store: Store?

    struct Store: Decodable {
        /// Which page-side bridge the game was written for: "AndroidBilling" or "ElderonPlay".
        let bridge: String
        /// The product name the page uses, and its App Store product ID.
        let pageProduct: String
        let productID: String
    }

    static let shared: GameConfig = {
        guard let url = Bundle.main.url(forResource: "game", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let config = try? JSONDecoder().decode(GameConfig.self, from: data) else {
            fatalError("game.json is missing from the app or is not valid")
        }
        return config
    }()

    var backgroundColor: UIColor {
        let hex = UInt32(background.dropFirst(), radix: 16) ?? 0
        return UIColor(red: CGFloat((hex >> 16) & 0xff) / 255, green: CGFloat((hex >> 8) & 0xff) / 255,
                       blue: CGFloat(hex & 0xff) / 255, alpha: 1)
    }
}
