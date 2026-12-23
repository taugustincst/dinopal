import AVFoundation
import UIKit

@main
final class AppDelegate: UIResponder, UIApplicationDelegate {
    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
        // "playback" sounds even with the ringer switch off (a music game);
        // "ambient" respects the switch and leaves the player's own music on.
        let audio = AVAudioSession.sharedInstance()
        if GameConfig.shared.audio == "playback" {
            try? audio.setCategory(.playback, mode: .default)
        } else {
            try? audio.setCategory(.ambient, mode: .default, options: [.mixWithOthers])
        }
        return true
    }
}

final class SceneDelegate: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?

    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options: UIScene.ConnectionOptions) {
        guard let scene = scene as? UIWindowScene else { return }
        let window = UIWindow(windowScene: scene)
        window.rootViewController = GameViewController()
        window.makeKeyAndVisible()
        self.window = window
    }

    func sceneWillResignActive(_ scene: UIScene) {
        (window?.rootViewController as? GameViewController)?.saveNow()
    }
}
