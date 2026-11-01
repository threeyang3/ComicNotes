import Cocoa
import FlutterMacOS
import Security

class MainFlutterWindow: NSWindow {
  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    let windowFrame = self.frame
    self.contentViewController = flutterViewController
    self.setFrame(windowFrame, display: true)

    RegisterGeneratedPlugins(registry: flutterViewController)

    let channel = FlutterMethodChannel(name: "comicnotes/platform",
      binaryMessenger: flutterViewController.engine.binaryMessenger)
    let keychainQueue = DispatchQueue(label: "comicnotes.keychain")
    channel.setMethodCallHandler { call, result in
      let args = call.arguments as? [String: String] ?? [:]
      if call.method == "openAuthorization" {
        guard let raw = args["url"], let url = URL(string: raw),
          url.scheme == "https", url.host == "openapi.baidu.com",
          (url.port == nil || url.port == 443), url.user == nil, url.password == nil,
          ["/device", "/oauth/2.0/device"].contains(url.path), url.query == nil, url.fragment == nil else {
          result(FlutterError(code: "denied", message: "Untrusted authorization URL", details: nil)); return
        }
        result(NSWorkspace.shared.open(url)); return
      }
      guard ["read", "write", "delete"].contains(call.method),
        let key = args["key"], key.hasPrefix("comicnotes/") else {
        result(FlutterError(code: "denied", message: "Invalid credential operation", details: nil)); return
      }
      keychainQueue.async {
        var status: OSStatus = errSecSuccess
        var value: String?
        switch call.method {
        case "read": (status, value) = ComicNotesKeychain.read(key)
        case "write":
          if let data = args["value"] { status = ComicNotesKeychain.write(key, value: data) }
          else { status = errSecParam }
        case "delete": status = ComicNotesKeychain.delete(key)
        default: status = errSecParam
        }
        let finalStatus = status
        let finalValue = value
        DispatchQueue.main.async {
          if finalStatus == errSecSuccess || (call.method == "read" && finalStatus == errSecItemNotFound) {
            result(finalValue)
          } else {
            result(FlutterError(code: ComicNotesKeychain.errorCode(finalStatus, operation: call.method),
              message: "Credential storage unavailable", details: nil))
          }
        }
      }
    }

    super.awakeFromNib()
  }
}
