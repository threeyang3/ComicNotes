import AppKit

enum ManjianCloudProviderMark {
  private static var assetsURL: URL? {
    guard let framework = Bundle.main.privateFrameworksURL?.appendingPathComponent("App.framework")
    else { return nil }
    return Bundle(url: framework)?.resourceURL?.appendingPathComponent("flutter_assets")
  }

  static func image(for providerId: String, size: CGFloat) -> NSImage? {
    switch providerId {
    case "baidu", "nutstore", "onedrive", "quark", "115":
      if let url = assetsURL?.appendingPathComponent("assets/cloud_providers/\(providerId).png"),
         let artwork = NSImage(contentsOf: url) {
        return NSImage(size: NSSize(width: size, height: size), flipped: false) { rect in
          NSBezierPath(roundedRect: rect, xRadius: size / 4, yRadius: size / 4).addClip()
          artwork.draw(in: rect)
          return true
        }
      }
    default:
      break
    }
    return NSImage(
      systemSymbolName: providerId == "webdav" ? "externaldrive" : "cloud",
      accessibilityDescription: nil
    )?.withSymbolConfiguration(.init(pointSize: size * 0.82, weight: .medium))
  }
}
