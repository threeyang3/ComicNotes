import Cocoa
import FlutterMacOS

enum ManjianLocale {
  static var isJapanese = false
  static func text(_ zh: String, _ ja: String) -> String { isJapanese ? ja : zh }
}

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

  func applyLanguage(isJapanese: Bool) {
    ManjianLocale.isJapanese = isJapanese
    if let menu = NSApp.mainMenu {
      updateMenuTitles(menu)
    }
    if backgroundStatusItem != nil {
      hideBackgroundMenu()
      showBackgroundMenu()
    }
  }

  private func updateMenuTitles(_ menu: NSMenu) {
    let pairs: [(String, String)] = [
      ("关于 漫笺", "漫箋について"),
      ("设置…", "設定…"),
      ("服务", "サービス"),
      ("隐藏 漫笺", "漫箋を隠す"),
      ("隐藏其他", "ほかを隠す"),
      ("显示全部", "すべてを表示"),
      ("退出 漫笺", "漫箋を終了"),
      ("文件", "ファイル"),
      ("打开本地漫画…", "ローカルマンガを開く…"),
      ("导入漫画…", "マンガを読み込む…"),
      ("搜索…", "検索…"),
      ("编辑", "編集"),
      ("撤销", "取り消す"),
      ("重做", "やり直す"),
      ("剪切", "カット"),
      ("复制", "コピー"),
      ("粘贴", "ペースト"),
      ("粘贴并匹配样式", "ペーストしてスタイルを合わせる"),
      ("删除", "削除"),
      ("全选", "すべてを選択"),
      ("显示", "表示"),
      ("进入全屏幕", "フルスクリーンにする"),
      ("退出全屏幕", "フルスクリーンを解除"),
      ("窗口", "ウインドウ"),
      ("最小化", "しまう"),
      ("缩放", "拡大/縮小"),
      ("前置全部窗口", "すべてを手前に移動"),
    ]
    let toJa = Dictionary(uniqueKeysWithValues: pairs)
    let toZh = Dictionary(uniqueKeysWithValues: pairs.map { ($1, $0) })
    let map = ManjianLocale.isJapanese ? toJa : toZh
    func translate(_ title: String) -> String {
      if let mapped = map[title] { return mapped }
      if ManjianLocale.isJapanese {
        if title.hasPrefix("关于 ") { return "\(title.dropFirst(3))について" }
        if title.hasPrefix("隐藏 ") { return "\(title.dropFirst(3))を隠す" }
        if title.hasPrefix("退出 ") { return "\(title.dropFirst(3))を終了" }
      } else {
        if title.hasSuffix("について") { return "关于 \(title.dropLast(4))" }
        if title.hasSuffix("を隠す") { return "隐藏 \(title.dropLast(3))" }
        if title.hasSuffix("を終了") { return "退出 \(title.dropLast(3))" }
      }
      return title
    }
    func walk(_ m: NSMenu) {
      m.title = translate(m.title)
      for item in m.items {
        item.title = translate(item.title)
        if let sub = item.submenu { walk(sub) }
      }
    }
    walk(menu)
  }

  @IBAction func showManjianAbout(_ sender: Any?) {
    #if DEBUG
    let suffix = "\nDebug Build"
    #else
    let suffix = ""
    #endif
    NSApp.orderFrontStandardAboutPanel(options: [
      .applicationName: ManjianLocale.text("漫笺 Manjian", "漫箋 Manjian"),
      .credits: NSAttributedString(string: ManjianLocale.text(
        "ComicNotes · Comic Reading & Annotation\n阅读漫画，收藏灵感，记录思考。\(suffix)",
        "ComicNotes · Comic Reading & Annotation\nマンガを読み、ひらめきを集め、思考を残す。\(suffix)"
      ))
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

    let open = NSMenuItem(title: ManjianLocale.text("打开漫笺", "漫箋を開く"), action: #selector(openManjian(_:)), keyEquivalent: "")
    open.target = self
    let quit = NSMenuItem(title: ManjianLocale.text("退出漫笺", "漫箋を終了"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "")
    quit.target = NSApp

    let menu = NSMenu()
    menu.items = [open, .separator(), quit]

    let appName = ManjianLocale.text("漫笺", "漫箋")
    let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    let image = NSImage(systemSymbolName: "book.closed", accessibilityDescription: appName)
    image?.isTemplate = true
    statusItem.button?.image = image
    statusItem.button?.toolTip = appName
    statusItem.button?.setAccessibilityLabel(appName)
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
