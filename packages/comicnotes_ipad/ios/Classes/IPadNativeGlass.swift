import Flutter
import UIKit

@MainActor
final class IPadNativeGlass: NSObject, @preconcurrency FlutterPlatformViewFactory {
  private let channel: FlutterMethodChannel
  private let plates = NSHashTable<UIVisualEffectView>.weakObjects()
  private var enabled = false

  static func register(with registrar: FlutterPluginRegistrar) {
    let bridge = IPadNativeGlass(messenger: registrar.messenger())
    registrar.register(bridge, withId: "comicnotes/ipad-native-glass")
  }

  private init(messenger: FlutterBinaryMessenger) {
    channel = FlutterMethodChannel(name: "comicnotes/native-glass", binaryMessenger: messenger)
    super.init()
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self else {
        result(FlutterMethodNotImplemented)
        return
      }
      switch call.method {
      case "available":
        result(self.available)
      case "systemAllowsGlass":
        result(self.systemAllowsGlass)
      case "setEnabled":
        guard let enabled = call.arguments as? Bool else {
          result(FlutterError(code: "invalid_glass_preference", message: nil, details: nil))
          return
        }
        if self.enabled != enabled {
          self.enabled = enabled
          self.refreshPlates()
        }
        result(nil)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
    if available {
      NotificationCenter.default.addObserver(
        self, selector: #selector(reduceTransparencyChanged),
        name: UIAccessibility.reduceTransparencyStatusDidChangeNotification, object: nil)
    }
  }

  private var available: Bool {
    guard #available(iOS 26.0, *) else { return false }
    return UIDevice.current.userInterfaceIdiom == .pad
  }

  private var systemAllowsGlass: Bool {
    available && !UIAccessibility.isReduceTransparencyEnabled
  }

  @objc nonisolated private func reduceTransparencyChanged() {
    Task { @MainActor [weak self] in
      guard let self else { return }
      self.refreshPlates()
      self.channel.invokeMethod("systemChanged", arguments: self.systemAllowsGlass)
    }
  }

  private func makeEffect() -> UIVisualEffect? {
    guard #available(iOS 26.0, *), enabled, systemAllowsGlass else { return nil }
    let glass = UIGlassEffect(style: .regular)
    glass.isInteractive = false
    return glass
  }

  private func refreshPlates() {
    let effect = makeEffect()
    for plate in plates.allObjects {
      plate.effect = effect
    }
  }

  nonisolated func createArgsCodec() -> FlutterMessageCodec & NSObjectProtocol {
    FlutterStandardMessageCodec.sharedInstance()
  }

  func create(withFrame frame: CGRect, viewIdentifier viewId: Int64,
              arguments args: Any?) -> FlutterPlatformView {
    let requestedRadius = ((args as? [String: Any])?["radius"] as? NSNumber)?.doubleValue
    let radius = requestedRadius.flatMap { $0.isFinite && $0 >= 0 ? $0 : nil } ?? 18
    let plate = UIVisualEffectView(effect: makeEffect())
    plate.frame = frame
    plate.isOpaque = false
    plate.isUserInteractionEnabled = false
    plate.isAccessibilityElement = false
    plate.accessibilityElementsHidden = true
    if #available(iOS 26.0, *), available {
      plate.cornerConfiguration = .uniformCorners(radius: .fixed(radius))
    }
    plates.add(plate)
    return IPadGlassPlate(plate)
  }
}

private final class IPadGlassPlate: NSObject, FlutterPlatformView {
  private let plate: UIVisualEffectView

  init(_ plate: UIVisualEffectView) {
    self.plate = plate
  }

  func view() -> UIView { plate }
}
