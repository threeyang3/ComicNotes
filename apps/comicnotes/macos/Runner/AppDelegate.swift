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
  static let localFiles = ManjianLocalFilesInbox()
  // FlutterAppDelegate's nib outlet is weak. Keep the window and its engine
  // alive when the library window is ordered out.
  private var libraryWindow: MainFlutterWindow?
  private var backgroundStatusItem: NSStatusItem?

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
    let files = urls.filter { $0.isFileURL }
    if !files.isEmpty {
      libraryWindow?.showLibrary()
      Self.localFiles.receive(files, canReference: files.allSatisfy { IPadOriginalFiles.isDurableSelection($0) })
    }
    let other = urls.filter { !$0.isFileURL && $0.scheme?.lowercased() != "manjian" }
    if !other.isEmpty { super.application(application, open: other) }
  }

  @IBAction func importComic(_ sender: Any?) {
    invokeLibraryMenu("importComic")
  }

  @IBAction func openComic(_ sender: Any?) {
    invokeLibraryMenu("openComic")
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

  func updateMenuShortcuts(_ bindings: [String: [String: Any]]) {
    let actions = [
      #selector(showManjianSettings(_:)): "settings",
      #selector(showManjianSearch(_:)): "search",
      #selector(importComic(_:)): "importFiles",
    ]
    func update(_ menu: NSMenu) {
      for item in menu.items {
        if let submenu = item.submenu { update(submenu) }
        guard let action = item.action, let id = actions[action],
              let binding = bindings[id], let key = binding["key"] as? String else { continue }
        let modifiers = Set(binding["modifiers"] as? [String] ?? [])
        var mask: NSEvent.ModifierFlags = []
        if modifiers.contains("control") { mask.insert(.control) }
        if modifiers.contains("alt") { mask.insert(.option) }
        if modifiers.contains("meta") { mask.insert(.command) }
        if modifiers.contains("shift") { mask.insert(.shift) }
        item.keyEquivalent = key
        item.keyEquivalentModifierMask = mask
      }
    }
    if let menu = NSApp.mainMenu { update(menu) }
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

  func showBackgroundMenu() {
    guard backgroundStatusItem == nil else { return }

    let open = NSMenuItem(title: "打开漫笺", action: #selector(openManjian(_:)), keyEquivalent: "")
    open.target = self
    let quit = NSMenuItem(title: "退出漫笺", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "")
    quit.target = NSApp

    let menu = NSMenu()
    menu.items = [open, .separator(), quit]

    let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    let image = NSImage(systemSymbolName: "book.closed", accessibilityDescription: "漫笺")
    image?.isTemplate = true
    statusItem.button?.image = image
    statusItem.button?.toolTip = "漫笺"
    statusItem.button?.setAccessibilityLabel("漫笺")
    statusItem.menu = menu
    backgroundStatusItem = statusItem
  }

  func hideBackgroundMenu() {
    guard let statusItem = backgroundStatusItem else { return }
    NSStatusBar.system.removeStatusItem(statusItem)
    backgroundStatusItem = nil
  }

  @objc private func openManjian(_ sender: Any?) {
    libraryWindow?.showLibrary()
  }

  override func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool {
    return true
  }
}
