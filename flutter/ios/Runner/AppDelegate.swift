import Flutter
import UIKit
import UserNotifications

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    // Reminders: show notifications through the plugin (flutter_local_notifications).
    if #available(iOS 10.0, *) {
      UNUserNotificationCenter.current().delegate = self as UNUserNotificationCenterDelegate
    }

    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)

    let channel = FlutterMethodChannel(
      name: "gaamtachi/privacy",
      binaryMessenger: engineBridge.applicationRegistrar.messenger()
    )
    channel.setMethodCallHandler { call, result in
      guard call.method == "getSignInConfig" else {
        result(FlutterMethodNotImplemented)
        return
      }

      let info = Bundle.main.infoDictionary ?? [:]
      let googleServerClientId =
        (info["GIDServerClientID"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
      let appleSignInSetting =
        (info["GaamtachiAppleSignInEnabled"] as? String ?? "")
          .trimmingCharacters(in: .whitespacesAndNewlines)
          .lowercased()
      let advisorBaseUrl =
        (info["GaamtachiAdvisorBaseUrl"] as? String ?? "")
          .trimmingCharacters(in: .whitespacesAndNewlines)
      result([
        "googleServerClientId": googleServerClientId,
        "appleSignInEnabled": ["true", "yes", "1"].contains(appleSignInSetting),
        "advisorBaseUrl": advisorBaseUrl,
      ])
    }
  }
}
