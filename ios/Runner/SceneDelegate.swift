import Flutter
import UIKit

class SceneDelegate: FlutterSceneDelegate {
  override func scene(
    _ scene: UIScene,
    willConnectTo session: UISceneSession,
    options connectionOptions: UIScene.ConnectionOptions
  ) {
    if let shortcutType = connectionOptions.shortcutItem?.type {
      AppDelegate.pendingLaunchMode = shortcutType
    }
    super.scene(scene, willConnectTo: session, options: connectionOptions)
  }

  override func windowScene(
    _ windowScene: UIWindowScene,
    performActionFor shortcutItem: UIApplicationShortcutItem,
    completionHandler: @escaping (Bool) -> Void
  ) {
    AppDelegate.pendingLaunchMode = shortcutItem.type
    super.windowScene(
      windowScene,
      performActionFor: shortcutItem,
      completionHandler: completionHandler
    )
  }

  override func sceneWillEnterForeground(_ scene: UIScene) {
    super.sceneWillEnterForeground(scene)
    AppDelegate.syncIdleTimer(active: true)
  }

  override func sceneDidBecomeActive(_ scene: UIScene) {
    super.sceneDidBecomeActive(scene)
    AppDelegate.syncIdleTimer(active: true)
    (UIApplication.shared.delegate as? AppDelegate)?.reapplyGlobalScreenGuardIfNeeded()
  }

  override func sceneWillResignActive(_ scene: UIScene) {
    super.sceneWillResignActive(scene)
    AppDelegate.syncIdleTimer(active: false)
    (UIApplication.shared.delegate as? AppDelegate)?.restoreSavedBrightnessIfNeeded()
  }

  override func sceneDidEnterBackground(_ scene: UIScene) {
    super.sceneDidEnterBackground(scene)
    AppDelegate.syncIdleTimer(active: false)
    (UIApplication.shared.delegate as? AppDelegate)?.restoreSavedBrightnessIfNeeded()
  }
}
