import Flutter
import UIKit
import UserNotifications

class SceneDelegate: FlutterSceneDelegate {
  override func scene(
    _ scene: UIScene,
    willConnectTo session: UISceneSession,
    options connectionOptions: UIScene.ConnectionOptions
  ) {
    if let response = connectionOptions.notificationResponse {
      // Retain the tap before the Flutter workspace starts restoring its session.
      (UIApplication.shared.delegate as? AppDelegate)?.acceptNotificationResponse(response)
    }
    super.scene(scene, willConnectTo: session, options: connectionOptions)
  }

  override func sceneDidBecomeActive(_ scene: UIScene) {
    super.sceneDidBecomeActive(scene)
    (UIApplication.shared.delegate as? AppDelegate)?.backgroundSync.resumeRemoteNotifications()
  }

  override func sceneWillResignActive(_ scene: UIScene) {
    super.sceneWillResignActive(scene)
    (UIApplication.shared.delegate as? AppDelegate)?.backgroundSync.prepareForBackground()
  }
}
