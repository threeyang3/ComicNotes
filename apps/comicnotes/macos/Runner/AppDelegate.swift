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
  // FlutterAppDelegate's nib outlet is weak. Keep the window and its engine
  // alive when the library window is ordered out.
  private var libraryWindow: MainFlutterWindow?

  override func applicationWillFinishLaunching(_ notification: Notification) {
    super.applicationWillFinishLaunching(notification)
    libraryWindow = mainFlutterWindow as? MainFlutterWindow
  }

  override func application(_ application: NSApplication, open urls: [URL]) {
    let incoming = urls.filter { $0.scheme?.lowercased() == "manjian" }
    if !incoming.isEmpty {
      libraryWindow?.showLibrary()
      for url in incoming { Self.sourceLinks.receive(url) }
    }
    let other = urls.filter { $0.scheme?.lowercased() != "manjian" }
    if !other.isEmpty { super.application(application, open: other) }
  }

  @IBAction func importComic(_ sender: Any?) {
    invokeLibraryMenu("importComic")
  }

  @IBAction func showManjianSettings(_ sender: Any?) {
    invokeLibraryMenu("showSettings")
  }

  @IBAction func showManjianSearch(_ sender: Any?) {
    invokeLibraryMenu("showSearch")
  }

  private func invokeLibraryMenu(_ method: String) {
    guard let window = libraryWindow,
          let controller = window.contentViewController as? FlutterViewController else { return }
    if method != "showSettings" { window.showLibrary() }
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
    return false
  }

  override func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
    guard let window = libraryWindow, !window.isVisible || window.isMiniaturized else { return true }
    window.showLibrary()
    return false
  }

  override func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool {
    return true
  }
}
