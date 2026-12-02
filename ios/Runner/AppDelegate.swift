import Flutter
import UIKit
import FirebaseCore
import FirebaseMessaging
import UserNotifications

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  private static let notificationChannelName = "com.petdeveloper.bullyapp/notifications"
  private static var notificationChannel: FlutterMethodChannel?
  private static var pendingNotificationPayload: [String: Any]?
  private static var isDartReady = false

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    if FirebaseApp.app() == nil {
      FirebaseApp.configure()
    }

    if let remoteNotification = launchOptions?[.remoteNotification] as? [AnyHashable: Any] {
      NSLog("🚀 [AppDelegate] LaunchOptions contiene remoteNotification")
      AppDelegate.handleNotificationTapUserInfo(remoteNotification)
    }

    UNUserNotificationCenter.current().delegate = self
    application.registerForRemoteNotifications()

    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  override func application(
    _ application: UIApplication,
    didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data
  ) {
    #if DEBUG
    Messaging.messaging().setAPNSToken(deviceToken, type: .sandbox)
    NSLog("🔔 [APNs] Device token registrado en Firebase (entorno: SANDBOX)")
    #else
    Messaging.messaging().setAPNSToken(deviceToken, type: .prod)
    NSLog("🔔 [APNs] Device token registrado en Firebase (entorno: PRODUCTION)")
    #endif

    super.application(application, didRegisterForRemoteNotificationsWithDeviceToken: deviceToken)
  }

  override func application(
    _ application: UIApplication,
    didFailToRegisterForRemoteNotificationsWithError error: Error
  ) {
    NSLog("❌ [APNs] Error al registrar notificaciones remotas: %@", error.localizedDescription)
    super.application(application, didFailToRegisterForRemoteNotificationsWithError: error)
  }

  override func userNotificationCenter(
    _ center: UNUserNotificationCenter,
    willPresent notification: UNNotification,
    withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
  ) {
    if notification.request.trigger is UNPushNotificationTrigger {
      super.userNotificationCenter(
        center,
        willPresent: notification,
        withCompletionHandler: completionHandler
      )
    } else {
      if #available(iOS 14.0, *) {
        completionHandler([.banner, .list, .sound, .badge])
      } else {
        completionHandler([.alert, .sound, .badge])
      }
    }
  }

  override func userNotificationCenter(
    _ center: UNUserNotificationCenter,
    didReceive response: UNNotificationResponse,
    withCompletionHandler completionHandler: @escaping () -> Void
  ) {
    let userInfo = response.notification.request.content.userInfo
    NSLog("👉 [AppDelegate] Notificación presionada en iOS")
    AppDelegate.handleNotificationTapUserInfo(userInfo)
    super.userNotificationCenter(
      center,
      didReceive: response,
      withCompletionHandler: completionHandler
    )
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)

    let channel = FlutterMethodChannel(
      name: AppDelegate.notificationChannelName,
      binaryMessenger: engineBridge.applicationRegistrar.messenger()
    )
    AppDelegate.notificationChannel = channel

    channel.setMethodCallHandler { [weak self] call, result in
      guard let self = self else {
        result(nil)
        return
      }

      switch call.method {
      case "getInitialNotificationPayload":
        UNUserNotificationCenter.current().delegate = self
        AppDelegate.isDartReady = true
        let payload = AppDelegate.pendingNotificationPayload
        AppDelegate.pendingNotificationPayload = nil
        result(payload)

      case "restoreNotificationDelegate":
        UNUserNotificationCenter.current().delegate = self
        result(true)

      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  static func handleNotificationTapUserInfo(_ userInfo: [AnyHashable: Any]) {
    let sanitized = sanitizeDictionary(userInfo)
    guard !sanitized.isEmpty else { return }

    DispatchQueue.main.async {
      if isDartReady, let channel = notificationChannel {
        channel.invokeMethod("onNotificationTapped", arguments: sanitized)
      } else {
        pendingNotificationPayload = sanitized
      }
    }
  }

  private static func sanitizeDictionary(_ dict: [AnyHashable: Any]) -> [String: Any] {
    var result: [String: Any] = [:]
    for (key, value) in dict {
      let strKey = String(describing: key)
      if let sanitizedValue = sanitizeValue(value) {
        result[strKey] = sanitizedValue
      }
    }
    return result
  }

  private static func sanitizeValue(_ value: Any) -> Any? {
    if value is NSNull {
      return nil
    } else if let str = value as? String {
      return str
    } else if let num = value as? NSNumber {
      return num
    } else if let subDict = value as? [AnyHashable: Any] {
      return sanitizeDictionary(subDict)
    } else if let array = value as? [Any] {
      return array.compactMap { sanitizeValue($0) }
    } else {
      return String(describing: value)
    }
  }
}
