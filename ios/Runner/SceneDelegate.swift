import Flutter
import UIKit

class SceneDelegate: FlutterSceneDelegate {
  override func scene(
    _ scene: UIScene,
    willConnectTo session: UISceneSession,
    options connectionOptions: UIScene.ConnectionOptions
  ) {
    if let notificationResponse = connectionOptions.notificationResponse {
      let userInfo = notificationResponse.notification.request.content.userInfo
      NSLog("🚀 [SceneDelegate] App abierta desde notificación (Terminated)")
      AppDelegate.handleNotificationTapUserInfo(userInfo)
    }
    super.scene(scene, willConnectTo: session, options: connectionOptions)
  }
}
