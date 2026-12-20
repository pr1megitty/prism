import Flutter
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    if let reg = engineBridge.pluginRegistry.registrar(forPlugin: "PrismDevice") {
      deviceChannel(reg.messenger())
    }
  }

  /// Screen brightness for the player's left-side swipe. iOS brightness is system-wide, so the
  /// level from before the first swipe is put back when the player closes ("resetBrightness").
  private var savedBrightness: CGFloat?

  private func deviceChannel(_ messenger: FlutterBinaryMessenger) {
    let ch = FlutterMethodChannel(name: "prism/device", binaryMessenger: messenger)
    ch.setMethodCallHandler { [weak self] call, result in
      guard let self = self else { return result(nil) }
      switch call.method {
      case "getBrightness":
        result(Double(UIScreen.main.brightness))
      case "setBrightness":
        if self.savedBrightness == nil { self.savedBrightness = UIScreen.main.brightness }
        let v = (call.arguments as? [String: Any])?["value"] as? Double ?? 0.5
        UIScreen.main.brightness = CGFloat(v)
        result(nil)
      case "resetBrightness":
        if let s = self.savedBrightness { UIScreen.main.brightness = s }
        self.savedBrightness = nil
        result(nil)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }
}
