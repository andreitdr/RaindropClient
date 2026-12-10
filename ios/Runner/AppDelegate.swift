import Flutter
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    // Notifications' delegate, before launch finishes: the one that launched
    // the app is delivered to it too.
    MessageNotifications.shared.start()
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  override func application(
    _ application: UIApplication,
    didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data
  ) {
    MessageNotifications.shared.registered(deviceToken: deviceToken)
  }

  override func application(
    _ application: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: Error
  ) {
    MessageNotifications.shared.registrationFailed()
  }

  /// A quiet push from a server: a channel was read on another device.
  override func application(
    _ application: UIApplication,
    didReceiveRemoteNotification userInfo: [AnyHashable: Any],
    fetchCompletionHandler completionHandler: @escaping (UIBackgroundFetchResult) -> Void
  ) {
    MessageNotifications.shared.received(userInfo)
    completionHandler(.noData)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)

    // The call as a Live Activity — see CallActivity.
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "RaindropCallActivity") {
      CallActivity.shared.attach(messenger: registrar.messenger())
      // A tap on the activity opens the app at `raindrop://call`.
      registrar.addSceneDelegate(CallActivityLink.shared)
    }

    // Message notifications and pushes — see MessageNotifications.
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "RaindropNotifications") {
      MessageNotifications.shared.attach(messenger: registrar.messenger())
    }
  }

  /// Swiping the app away ends the call (Dart leaves it on its way out) and so
  /// its Live Activity, which iOS would otherwise leave on the Lock Screen.
  override func applicationWillTerminate(_ application: UIApplication) {
    CallActivity.endAllBeforeExit()
    super.applicationWillTerminate(application)
  }
}
