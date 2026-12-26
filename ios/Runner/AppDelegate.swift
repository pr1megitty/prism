import AVFoundation
import Flutter
import MediaPlayer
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

  /// The player's volume swipe moves the phone's media volume. iOS only allows that through
  /// MPVolumeView's slider; the view sits off-screen, which also hides the system volume pop-up.
  private let volumeView = MPVolumeView(frame: CGRect(x: -2000, y: -2000, width: 1, height: 1))

  private func setSystemVolume(_ v: Float) {
    if volumeView.superview == nil {
      let window = UIApplication.shared.connectedScenes
        .compactMap { ($0 as? UIWindowScene)?.windows.first }.first
      window?.addSubview(volumeView)
    }
    // the slider exists only after the view is laid out
    DispatchQueue.main.async {
      self.volumeView.subviews.compactMap { $0 as? UISlider }.first?.value = v
    }
  }

  /// Voice chat without Apple's call sound, which turns the movie down and gives the volume buttons a
  /// call to change. WebRTC then filters the echo itself. flutter_webrtc has no Dart call for this, so
  /// it is looked up by name; false when a later version no longer has it.
  private func plainVoiceSound() -> Bool {
    func get(_ o: AnyObject?, _ name: String) -> AnyObject? {
      let s = NSSelectorFromString(name)
      guard let o = o, o.responds(to: s) else { return nil }
      return o.perform(s)?.takeUnretainedValue()
    }
    let plugin = get(NSClassFromString("FlutterWebRTCPlugin"), "sharedSingleton")
    let set = NSSelectorFromString("setPlatformVoiceProcessingAllowed:")
    guard let module = get(get(plugin, "peerConnectionFactory"), "audioDeviceModule") as? NSObject,
      module.responds(to: set)
    else { return false }
    typealias Setter = @convention(c) (AnyObject, Selector, ObjCBool) -> Int
    return unsafeBitCast(module.method(for: set), to: Setter.self)(module, set, false) == 0
  }

  private func deviceChannel(_ messenger: FlutterBinaryMessenger) {
    let ch = FlutterMethodChannel(name: "prism/device", binaryMessenger: messenger)
    ch.setMethodCallHandler { [weak self] call, result in
      guard let self = self else { return result(nil) }
      switch call.method {
      case "getVolume":
        result(Double(AVAudioSession.sharedInstance().outputVolume))
      case "setVolume":
        let v = (call.arguments as? [String: Any])?["value"] as? Double ?? 0.5
        self.setSystemVolume(Float(v))
        result(nil)
      case "plainVoiceSound":
        result(self.plainVoiceSound())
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
