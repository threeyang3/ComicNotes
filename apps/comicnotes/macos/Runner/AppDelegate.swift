import Cocoa
import FlutterMacOS

/// The application may receive a URL before the window, engine, or Dart library
/// screen exists. Keep the newest request until Dart explicitly installs its
/// receiver, then deliver later requests directly on the AppKit main thread.
final class ManjianSourceLinksInbox {
  private var pending: String?
  private var receiver: ((String) -> Void)?
  private var dartReady = false

  func bind(_ receiver: @escaping (String) -> Void) {
    self.receiver = receiver
    dartReady = false
  }

  func receive(_ url: URL) {
    guard url.scheme?.lowercased() == "manjian" else { return }
    if dartReady, let receiver {
      receiver(url.absoluteString)
    } else {
      pending = url.absoluteString
    }
  }

  func ready() -> String? {
    dartReady = true
    let value = pending
    pending = nil
    return value
  }

  func pause() { dartReady = false }
}

@main
class AppDelegate: FlutterAppDelegate {
  // Static storage is available even if MainFlutterWindow.awakeFromNib runs
  // before NSApplication has connected its delegate outlet.
  static let sourceLinks = ManjianSourceLinksInbox()

  override func application(_ application: NSApplication, open urls: [URL]) {
    let incoming = urls.filter { $0.scheme?.lowercased() == "manjian" }
    for url in incoming { Self.sourceLinks.receive(url) }
    if !incoming.isEmpty {
      application.activate(ignoringOtherApps: true)
      application.windows.first(where: { $0.contentViewController is FlutterViewController })?
        .makeKeyAndOrderFront(nil)
    }
    let other = urls.filter { $0.scheme?.lowercased() != "manjian" }
    if !other.isEmpty { super.application(application, open: other) }
  }

  @IBAction func importComic(_ sender: Any?) {
    guard let controller = NSApp.windows.compactMap({ $0.contentViewController as? FlutterViewController }).first else { return }
    FlutterMethodChannel(name: "comicnotes/menu", binaryMessenger: controller.engine.binaryMessenger)
      .invokeMethod("importComic", arguments: nil)
  }

  @IBAction func showManjianSettings(_ sender: Any?) {
    invokeLibraryMenu("showSettings")
  }

  @IBAction func showManjianSearch(_ sender: Any?) {
    invokeLibraryMenu("showSearch")
  }

  private func invokeLibraryMenu(_ method: String) {
    guard let controller = NSApp.windows.compactMap({ $0.contentViewController as? FlutterViewController }).first else { return }
    FlutterMethodChannel(name: "comicnotes/menu", binaryMessenger: controller.engine.binaryMessenger)
      .invokeMethod(method, arguments: nil)
  }

  @IBAction func showManjianAbout(_ sender: Any?) {
    NSApp.orderFrontStandardAboutPanel(options: [
      .applicationName: "漫笺 Manjian",
      .credits: NSAttributedString(string: "ComicNotes · Comic Reading & Annotation\n阅读漫画，收藏灵感，记录思考。\nMac Internal Test")
    ])
  }

  override func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
    return true
  }

  override func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool {
    return true
  }
}
