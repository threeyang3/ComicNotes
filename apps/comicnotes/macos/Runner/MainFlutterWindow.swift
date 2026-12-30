import Cocoa
import FlutterMacOS
import Security
import AuthenticationServices
import ImageIO
import Photos
import UniformTypeIdentifiers

enum ManjianSystemSymbol {
  static func png(_ name: String) -> Data? {
    let configuration = NSImage.SymbolConfiguration(pointSize: 64, weight: .medium)
    guard let symbol = NSImage(systemSymbolName: name, accessibilityDescription: nil)?
      .withSymbolConfiguration(configuration) else { return nil }
    let width = symbol.size.width
    let height = symbol.size.height
    guard width > 0, height > 0 else { return nil }

    let pixels = 96
    let extent = CGFloat(pixels)
    let scale = extent * 0.92 / max(width, height)
    let bounds = CGRect(
      x: (extent - width * scale) / 2,
      y: (extent - height * scale) / 2,
      width: width * scale,
      height: height * scale
    )
    guard let bitmap = CGContext(data: nil, width: pixels, height: pixels,
                                 bitsPerComponent: 8, bytesPerRow: 0,
                                 space: CGColorSpaceCreateDeviceRGB(),
                                 bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
    bitmap.clear(CGRect(x: 0, y: 0, width: extent, height: extent))
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(cgContext: bitmap, flipped: false)
    symbol.draw(in: bounds)
    NSGraphicsContext.restoreGraphicsState()
    guard let image = bitmap.makeImage() else { return nil }
    return NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
  }
}

// Full-resolution excerpt images for paste targets such as Notes and Eagle.
// Prepare every representation before replacing any existing pasteboard data.
private enum ManjianImageClipboard {
  enum Failure: Error {
    case invalidImage, encodingFailed, writeFailed
    var code: String { self == .invalidImage ? "invalid_image" : "clipboard_failed" }
    var message: String {
      switch self {
      case .invalidImage: return ManjianLocale.text("笔记图片无法解码", "ノート画像をデコードできません")
      case .encodingFailed: return ManjianLocale.text("无法准备笔记图片", "ノート画像を準備できません")
      case .writeFailed: return ManjianLocale.text("无法写入系统剪贴板，请重试", "クリップボードに書き込めません。もう一度お試しください")
      }
    }
  }

  static func write(_ png: Data, to pasteboard: NSPasteboard = .general) throws {
    let signature: [UInt8] = [137, 80, 78, 71, 13, 10, 26, 10]
    guard png.starts(with: signature), let bitmap = NSBitmapImageRep(data: png),
          bitmap.pixelsWide > 0, bitmap.pixelsHigh > 0 else { throw Failure.invalidImage }
    guard let encodedPNG = bitmap.representation(using: .png, properties: [:]),
          let tiff = bitmap.representation(using: .tiff, properties: [:]) else { throw Failure.encodingFailed }
    let item = NSPasteboardItem()
    guard item.setData(encodedPNG, forType: .png), item.setData(tiff, forType: .tiff) else { throw Failure.encodingFailed }
    pasteboard.clearContents()
    guard pasteboard.writeObjects([item]) else { throw Failure.writeFailed }
  }
}

private enum ManjianReaderShare {
  static func isPNG(_ png: Data) -> Bool {
    guard let image = CGImageSourceCreateWithData(png as CFData, nil),
          let type = CGImageSourceGetType(image) else { return false }
    return (type as String) == UTType.png.identifier &&
      CGImageSourceGetCount(image) == 1 && CGImageSourceGetStatus(image) == .statusComplete
  }

  static func exportPageImage(_ png: Data, filename: String?, parent: NSWindow,
                              result: @escaping FlutterResult) {
    guard parent.attachedSheet == nil else {
      result(FlutterError(code: "sheet_open", message: ManjianLocale.text("请先关闭当前窗口。", "先に現在のシートを閉じてください。"), details: nil))
      return
    }
    let panel = NSSavePanel()
    panel.title = ManjianLocale.text("导出此页图片", "このページを画像として書き出す")
    panel.prompt = ManjianLocale.text("导出", "書き出す")
    panel.allowedContentTypes = [.png]
    panel.canCreateDirectories = true
    let proposed = filename.map { ($0 as NSString).lastPathComponent }
    if let proposed, proposed.hasSuffix(".png"), proposed.utf8.count <= 240,
       !proposed.contains("\0") {
      panel.nameFieldStringValue = proposed
    } else {
      panel.nameFieldStringValue = ManjianLocale.text("漫画页面.png", "コミックページ.png")
    }
    panel.beginSheetModal(for: parent) { response in
      guard response == .OK, let url = panel.url else { result(false); return }
      DispatchQueue.global(qos: .userInitiated).async {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        do {
          try png.write(to: url, options: .atomic)
          DispatchQueue.main.async { result(true) }
        } catch {
          DispatchQueue.main.async {
            result(FlutterError(code: "page_export_failed", message: ManjianLocale.text("无法保存图片，请检查所选位置后重试。", "画像を保存できませんでした。保存先を確認してやり直してください。"), details: nil))
          }
        }
      }
    }
  }

  static func saveToPhotos(_ png: Data, result: @escaping FlutterResult) {
    func saveIfAuthorized(_ status: PHAuthorizationStatus) {
      guard status == .authorized || status == .limited else {
        DispatchQueue.main.async {
          result(FlutterError(code: "photos_denied", message: ManjianLocale.text("请在系统设置中允许漫笺添加照片。", "システム設定で漫箋への写真追加を許可してください。"), details: nil))
        }
        return
      }
      PHPhotoLibrary.shared().performChanges {
        let options = PHAssetResourceCreationOptions()
        options.uniformTypeIdentifier = UTType.png.identifier
        options.originalFilename = ManjianLocale.text("漫画页面.png", "コミックページ.png")
        PHAssetCreationRequest.forAsset().addResource(with: .photo, data: png, options: options)
      } completionHandler: { success, _ in
        DispatchQueue.main.async {
          if success { result(nil) }
          else { result(FlutterError(code: "photos_save_failed", message: ManjianLocale.text("无法保存到照片，请重试。", "写真ライブラリに保存できませんでした。もう一度お試しください。"), details: nil)) }
        }
      }
    }

    let status = PHPhotoLibrary.authorizationStatus(for: .addOnly)
    if status == .notDetermined {
      PHPhotoLibrary.requestAuthorization(for: .addOnly, handler: saveIfAuthorized)
    } else {
      saveIfAuthorized(status)
    }
  }
}

struct ManjianReaderSwipe {
  enum Step: Equatable {
    case began(CGPoint, trackpadContact: Bool)
    case changed(CGPoint)
    case ended(CGPoint)
    case cancelled
  }

  private var trackpadContact = false
  private var displacement: CGPoint?

  mutating func cancel() -> Step? {
    let started = displacement != nil
    self = Self()
    return started ? .cancelled : nil
  }

  mutating func record(phase: NSEvent.Phase, momentum: NSEvent.Phase,
                       precise: Bool, inverted: Bool, delta: CGPoint) -> Step? {
    guard momentum.isEmpty else { return nil }
    switch phase {
    case .mayBegin:
      let interrupted = cancel()
      // AppKit sends this on two-finger contact, but not for Magic Mouse.
      trackpadContact = true
      return interrupted
    case .began:
      guard precise else { return cancel() }
      if displacement != nil { trackpadContact = false }
      displacement = .zero
      return accumulate(delta, inverted: inverted).map {
        .began($0, trackpadContact: trackpadContact)
      }
    case .changed:
      guard precise else { return nil }
      return accumulate(delta, inverted: inverted).map(Step.changed)
    case .ended:
      defer { self = Self() }
      let movement = precise ? accumulate(delta, inverted: inverted) : displacement
      return movement.map(Step.ended)
    case .cancelled, []:
      return cancel()
    default:
      return nil
    }
  }

  private mutating func accumulate(_ delta: CGPoint, inverted: Bool) -> CGPoint? {
    guard var movement = displacement else { return nil }
    // Normalize a confirmed trackpad's physical gesture. Other precise input
    // retains AppKit's deltas, which Flutter previously used to turn pages.
    let sign: CGFloat = trackpadContact && !inverted ? -1 : 1
    movement.x += delta.x * sign
    movement.y += delta.y * sign
    displacement = movement
    return movement
  }
}

private final class ManjianReaderGestures {
  private let channel: FlutterMethodChannel
  private var swipe = ManjianReaderSwipe()
  private(set) var isListening = false

  init(messenger: FlutterBinaryMessenger) {
    channel = FlutterMethodChannel(name: "comicnotes/reader-gestures", binaryMessenger: messenger)
    channel.setMethodCallHandler { [weak self] call, result in
      guard call.method == "setListening", let enabled = call.arguments as? Bool else {
        result(FlutterMethodNotImplemented)
        return
      }
      self?.cancel()
      self?.isListening = enabled
      result(enabled)
    }
  }

  func cancel() {
    if swipe.cancel() != nil { sendPhase("cancelled") }
  }

  static func isModified(_ event: NSEvent) -> Bool {
    !event.modifierFlags.intersection([.command, .control, .option, .shift]).isEmpty
  }

  func track(_ event: NSEvent, in view: NSView, windowKey: Bool) {
    guard NSEvent.pressedMouseButtons == 0, !Self.isModified(event) else {
      cancel()
      return
    }
    switch swipe.record(phase: event.phase, momentum: event.momentumPhase,
                        precise: event.hasPreciseScrollingDeltas, inverted: event.isDirectionInvertedFromDevice,
                        delta: CGPoint(x: event.scrollingDeltaX, y: event.scrollingDeltaY)) {
    case let .began(displacement, trackpadContact):
      let origin = view.convert(event.locationInWindow, from: nil)
      guard view.bounds.contains(origin) else { _ = swipe.cancel(); return }
      let x = origin.x - view.bounds.minX
      let y = view.isFlipped ? origin.y - view.bounds.minY : view.bounds.maxY - origin.y
      channel.invokeMethod("gesture", arguments: [
        "phase": "began", "x": x, "y": y, "trackpad": trackpadContact,
        "windowKey": windowKey,
      ])
      if displacement != .zero { sendDisplacement(displacement) }
    case let .changed(displacement):
      sendDisplacement(displacement)
    case let .ended(displacement):
      sendDisplacement(displacement)
      sendPhase("ended")
    case .cancelled:
      sendPhase("cancelled")
    case nil:
      break
    }
  }

  private func sendDisplacement(_ displacement: CGPoint) {
    channel.invokeMethod("gesture", arguments: [
      "phase": "changed", "dx": displacement.x, "dy": displacement.y,
    ])
  }

  private func sendPhase(_ phase: String) {
    channel.invokeMethod("gesture", arguments: ["phase": phase])
  }
}

class MainFlutterWindow: NSWindow, NSWindowDelegate, NSSharingServicePickerDelegate, ASWebAuthenticationPresentationContextProviding {
  struct LibraryWindowLayout: Equatable {
    static let windowed = LibraryWindowLayout(fullscreen: false, topInset: 0)

    let fullscreen: Bool
    let topInset: Double

    var methodArguments: [String: Any] { ["fullscreen": fullscreen, "topInset": topInset] }
  }

  private var glassDisplayObserver: NSObjectProtocol?
  private var glassPowerObserver: NSObjectProtocol?
  private var localFileAccess: MacFileAccess?
  private var libraryFolders: LibraryFolders?
  private var authorizationSession: ASWebAuthenticationSession?
  private var authorizationGeneration = UUID()
  private var quarkAuthorization: QuarkAuthorizationWindow?
  private var quarkExperimentEnabled: Bool {
    #if DEBUG
    ComicNotesKeychain.usesQuarkExperimentBundle &&
      ProcessInfo.processInfo.environment["MANJIAN_QUARK_EXPERIMENT"] == "1"
    #else
    false
    #endif
  }
  func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor { self }
  private var livePanel: ManjianLivePanel?
  private var noteEditor: ManjianNoteEditor?
  private var settingsWindow: ManjianSettingsWindow?
  private var libraryWindowChannel: FlutterMethodChannel?
  private var readerWindowChannel: FlutterMethodChannel?
  private var privacyWindowChannel: FlutterMethodChannel?
  private var readerBackdropOwners: Set<Int> = []
  private var windowBackgroundMaterialEnabled = false
  private var windowBackdropMaterial: ManjianWindowBackdrop?
  private var opaqueWindowColors: (window: NSColor?, flutter: NSColor, opaque: Bool)?
  private var usesWindowBackgroundMaterial: Bool {
    windowBackgroundMaterialEnabled && ManjianGlassPolicy.systemAllowsGlass
  }
  private var readerPresentationOwners: Set<Int> = []
  private var presentationBeforeReading: NSApplication.PresentationOptions?
  private var proposedFullscreenPresentation: NSApplication.PresentationOptions?
  private var iCloudDriveSync: ICloudDriveSync?
  private var readerGestures: ManjianReaderGestures?
  private var openListAuthorization: OpenListAuthorizationWindow?
  private var readerSharePicker: NSSharingServicePicker?
  private var fullscreenTransitionTarget: Bool?
  private var pendingReaderFullscreen: Bool?
  private var detachedFullscreenToolbar: NSToolbar?
  private weak var libraryFullscreenTitlebar: NSWindow?
  private var libraryFullscreenTitlebarAlphaObserver: NSKeyValueObservation?
  private(set) var libraryWindowLayout = LibraryWindowLayout.windowed
  private var cloudAuthLocalInstallEnabled: Bool {
    #if DEBUG
    Bundle.main.bundleIdentifier == "com.example.comicnotes" &&
      Bundle.main.object(forInfoDictionaryKey: "ManjianCloudAuthLocalInstall") as? String == "YES"
    #else
    false
    #endif
  }
  private var cloudAuthBetaEnabled: Bool {
    #if DEBUG
    false
    #else
    Bundle.main.bundleIdentifier == "com.example.comicnotes" &&
      Bundle.main.object(forInfoDictionaryKey: "ManjianCloudAuthBeta") as? String == "YES"
    #endif
  }
  private var cloudWebAuthorizationEnabled: Bool {
    ComicNotesKeychain.usesCloudAuthPreviewBundle || cloudAuthLocalInstallEnabled || cloudAuthBetaEnabled
  }
  override func awakeFromNib() {
    if ComicNotesKeychain.usesCloudAuthPreviewBundle,
      ProcessInfo.processInfo.environment["MANJIAN_CLOUD_AUTH_CLEANUP_ONLY"] == "1" {
      exit(ComicNotesKeychain.clearCloudAuthPreviewRun() == 0 ? 0 : 1)
    }
    #if DEBUG
    if quarkExperimentEnabled,
      ProcessInfo.processInfo.environment["MANJIAN_QUARK_CLEANUP_ONLY"] == "1" {
      let status = ComicNotesKeychain.clearQuarkRun()
      exit(status == 0 ? 0 : 1)
    }
    #endif
    let flutterViewController = FlutterViewController()
    // Use the screen's work area for the cold-launch window. Subsequent
    // resizes and reopens continue to use the live window's frame.
    let windowFrame = (screen ?? NSScreen.main)?.visibleFrame ?? frame
    self.contentViewController = flutterViewController

    RegisterGeneratedPlugins(registry: flutterViewController)
    delegate = self
    let updates = FlutterMethodChannel(name: "comicnotes/update", binaryMessenger: flutterViewController.engine.binaryMessenger)
    updates.setMethodCallHandler { call, result in
      guard call.method == "install" else { result(FlutterMethodNotImplemented); return }
      let app = Bundle.main
      guard ManjianUpdatePackage.supportsInstall(app),
            let cache = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first,
            let version = app.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
            let number = app.object(forInfoDictionaryKey: "CFBundleVersion") as? String,
            let build = Int(number) else {
        result(FlutterError(code: "unsupported", message: nil, details: nil)); return
      }
      let invalid = FlutterError(code: "invalid_package", message: nil, details: nil)
      guard let arguments = call.arguments as? [String: Any],
            let package = ManjianUpdatePackage(arguments: arguments, cache: cache,
                                                currentVersion: version, currentBuild: build) else {
        result(invalid); return
      }
      DispatchQueue.global(qos: .userInitiated).async {
        guard (try? package.verify()) == true else {
          DispatchQueue.main.async { result(invalid) }
          return
        }
        DispatchQueue.main.async {
          let installer = URL(fileURLWithPath: "/System/Library/CoreServices/Installer.app")
          NSWorkspace.shared.open([package.file], withApplicationAt: installer,
                                  configuration: NSWorkspace.OpenConfiguration()) { application, error in
            DispatchQueue.main.async {
              guard error == nil, application?.bundleIdentifier == "com.apple.installer" else {
                result(FlutterError(code: "installer", message: nil, details: nil)); return
              }
              result(nil)
              // Use the normal app exit lifecycle so pending settings can flush.
              NSApp.terminate(nil)
            }
          }
        }
      }
    }
    let kindleImages = FlutterMethodChannel(name: "comicnotes/kindle-images", binaryMessenger: flutterViewController.engine.binaryMessenger)
    kindleImages.setMethodCallHandler { call, result in
      guard call.method == "render", let args = call.arguments as? [String: Any],
            let bytes = args["bytes"] as? FlutterStandardTypedData,
            let width = args["width"] as? Int, let height = args["height"] as? Int,
            let quality = args["quality"] as? Double, let scale = args["scale"] as? Double,
            let enhanceContrast = args["enhanceContrast"] as? Bool,
            let rtl = args["rtl"] as? Bool,
            let spread = args["spread"] as? String else {
        result(FlutterMethodNotImplemented); return
      }
      let cover = args["cover"] as? String
      DispatchQueue.global(qos: .userInitiated).async {
        let response: Any = autoreleasepool {
          do {
            return try ManjianKindleImages.render(bytes.data, width: width, height: height,
              quality: quality, scale: scale, rtl: rtl, spread: spread, cover: cover,
              enhanceContrast: enhanceContrast).map { page in
                ["bytes": FlutterStandardTypedData(bytes: page.data),
                 "width": page.width, "height": page.height] as [String: Any]
              }
          } catch {
            return FlutterError(code: "invalid_image", message: nil, details: nil)
          }
        }
        DispatchQueue.main.async { result(response) }
      }
    }
    let readingProgressSync = ManjianReadingProgressSync()
    let progressChannel = FlutterMethodChannel(name: "comicnotes/reading-progress-sync", binaryMessenger: flutterViewController.engine.binaryMessenger)
    progressChannel.setMethodCallHandler { [weak self] call, result in
      readingProgressSync.handle(call, window: self?.livePanel?.window ?? self?.attachedSheet ?? self, result: result)
    }
    iCloudDriveSync = ICloudDriveSync(messenger: flutterViewController.engine.binaryMessenger) { [weak self] in
      self?.livePanel?.window ?? NSApp.keyWindow ?? self
    }
    libraryFolders = LibraryFolders(messenger: flutterViewController.engine.binaryMessenger) { [weak self] in
      self?.livePanel?.window ?? NSApp.keyWindow ?? self?.attachedSheet ?? self
    }
    let libraryWindowChannel = FlutterMethodChannel(
      name: "comicnotes/library-window",
      binaryMessenger: flutterViewController.engine.binaryMessenger
    )
    self.libraryWindowChannel = libraryWindowChannel
    libraryWindowChannel.setMethodCallHandler { [weak self] call, result in
      guard call.method == "getLibraryWindowLayout" else { result(FlutterMethodNotImplemented); return }
      result((self?.libraryWindowLayout ?? .windowed).methodArguments)
    }
    let readerWindowChannel = FlutterMethodChannel(name: "comicnotes/reader-window", binaryMessenger: flutterViewController.engine.binaryMessenger)
    self.readerWindowChannel = readerWindowChannel
    privacyWindowChannel = FlutterMethodChannel(name: "comicnotes/privacy-window", binaryMessenger: flutterViewController.engine.binaryMessenger)
    privacyWindowChannel?.setMethodCallHandler { [weak self] call, result in
      guard call.method == "dismissSheets" else { result(FlutterMethodNotImplemented); return }
      self?.dismissLibrarySheets()
      result(nil)
    }
    readerWindowChannel.setMethodCallHandler { [weak self] call, result in
      switch call.method {
      case "enterFullscreen": result(self?.requestReaderFullscreen(true) ?? false)
      case "exitFullscreen": result(self?.requestReaderFullscreen(false) ?? false)
      case "setReaderBackdrop":
        guard let self, let args = call.arguments as? [String: Any],
              let owner = args["owner"] as? Int, let active = args["active"] as? Bool else {
          result(FlutterError(code: "invalid_reader_backdrop", message: nil, details: nil)); return
        }
        if active { self.readerBackdropOwners.insert(owner) }
        else { self.readerBackdropOwners.remove(owner) }
        self.refreshWindowBackdrop()
        result(nil)
      default: result(FlutterMethodNotImplemented)
      }
    }
    let readerPresentationChannel = FlutterMethodChannel(
      name: "comicnotes/reader-presentation",
      binaryMessenger: flutterViewController.engine.binaryMessenger
    )
    readerPresentationChannel.setMethodCallHandler { [weak self] call, result in
      guard call.method == "setActive" else { result(FlutterMethodNotImplemented); return }
      guard let self, let args = call.arguments as? [String: Any],
            let owner = args["owner"] as? Int, let active = args["active"] as? Bool else {
        result(FlutterError(code: "invalid_reader_presentation", message: nil, details: nil))
        return
      }
      if active { self.readerPresentationOwners.insert(owner) }
      else { self.readerPresentationOwners.remove(owner) }
      self.updateReaderPresentation()
      if self.fullscreenTransitionTarget == nil {
        self.updateLibraryFullscreen(self.styleMask.contains(.fullScreen))
      }
      result(nil)
    }
    readerGestures = ManjianReaderGestures(messenger: flutterViewController.engine.binaryMessenger)
    let localeChannel = FlutterMethodChannel(name: "comicnotes/locale", binaryMessenger: flutterViewController.engine.binaryMessenger)
    localeChannel.setMethodCallHandler { [weak self] call, result in
      guard call.method == "setLanguage" else { result(FlutterMethodNotImplemented); return }
      guard let lang = call.arguments as? String else {
        result(FlutterError(code: "invalid_language", message: ManjianLocale.text("无效的语言设置", "無効な言語設定です"), details: nil)); return
      }
      let isJapanese = lang == "ja"
      (NSApp.delegate as? AppDelegate)?.applyLanguage(isJapanese: isJapanese)
      self?.settingsWindow?.refreshLanguage()
      if let self, self.title == "漫笺" || self.title == "漫箋" {
        self.title = isJapanese ? "漫箋" : "漫笺"
      }
      result(nil)
    }
    let appearanceChannel = FlutterMethodChannel(name: "comicnotes/appearance", binaryMessenger: flutterViewController.engine.binaryMessenger)
    appearanceChannel.setMethodCallHandler { call, result in
      guard call.method == "setTheme" else { result(FlutterMethodNotImplemented); return }
      guard let theme = call.arguments as? String else {
        result(FlutterError(code: "invalid_theme", message: ManjianLocale.text("无效的外观设置", "無効な外観設定です"), details: nil)); return
      }
      // Flutter's platform handler runs on the macOS main thread. This affects
      // only Manjian, including native menus, sheets and embedded controls.
      switch theme {
      case "system": NSApp.appearance = nil
      case "light": NSApp.appearance = NSAppearance(named: .aqua)
      case "dark": NSApp.appearance = NSAppearance(named: .darkAqua)
      default:
        result(FlutterError(code: "invalid_theme", message: ManjianLocale.text("不支持的外观设置", "未対応の外観設定です"), details: nil)); return
      }
      result(nil)
    }
    let settingsChannel = FlutterMethodChannel(name: "comicnotes/settings", binaryMessenger: flutterViewController.engine.binaryMessenger)
    settingsWindow = ManjianSettingsWindow(channel: settingsChannel) { [weak self] in
      self?.showLibrary()
    }
    settingsChannel.setMethodCallHandler { [weak self] call, result in
      guard let self else { result(FlutterError(code: "unavailable", message: "Window unavailable", details: nil)); return }
      let args = call.arguments as? [String: Any] ?? [:]
      switch call.method {
      case "show": self.settingsWindow?.show(args); result(true)
      case "update": self.settingsWindow?.update(args); result(nil)
      case "close": self.settingsWindow?.close(); result(nil)
      default: result(FlutterMethodNotImplemented)
      }
    }
    let menuChannel = FlutterMethodChannel(name: "comicnotes/menu", binaryMessenger: flutterViewController.engine.binaryMessenger)
    menuChannel.setMethodCallHandler { call, result in
      guard call.method == "updateShortcuts", let bindings = call.arguments as? [String: [String: Any]] else {
        result(FlutterMethodNotImplemented); return
      }
      (NSApp.delegate as? AppDelegate)?.updateMenuShortcuts(bindings)
      result(nil)
    }
    localFileAccess = MacFileAccess(messenger: flutterViewController.engine.binaryMessenger, window: self, inbox: AppDelegate.localFiles)
    let sourceLinksChannel = FlutterMethodChannel(name: "comicnotes/source-links", binaryMessenger: flutterViewController.engine.binaryMessenger)
    AppDelegate.sourceLinks.bind { url in sourceLinksChannel.invokeMethod("open", arguments: url) }
    sourceLinksChannel.setMethodCallHandler { call, result in
      if call.method == "ready" { result(AppDelegate.sourceLinks.ready()) }
      else if call.method == "pause" { AppDelegate.sourceLinks.pause(); result(nil) }
      else { result(FlutterMethodNotImplemented) }
    }
    let glassRegistrar = flutterViewController.registrar(forPlugin: "ManjianNativeGlass")
    glassRegistrar.register(ManjianGlassFactory(messenger: glassRegistrar.messenger), withId: "comicnotes/native-glass")
    glassRegistrar.register(ManjianGlassBackdropFactory(), withId: "comicnotes/glass-backdrop")
    ManjianBookInspector.register(window: self, messenger: glassRegistrar.messenger)
    let glassChannel = FlutterMethodChannel(name: "comicnotes/native-glass", binaryMessenger: glassRegistrar.messenger)
    glassChannel.setMethodCallHandler { [weak self] call, result in
      switch call.method {
      case "available":
        if #available(macOS 26.0, *) { result(true) } else { result(false) }
      case "systemAllowsGlass":
        result(ManjianGlassPolicy.systemAllowsGlass)
      case "systemSymbol":
        let data = (call.arguments as? String).flatMap(ManjianSystemSymbol.png)
        result(data.map { FlutterStandardTypedData(bytes: $0) })
      case "setEnabled":
        guard let enabled = call.arguments as? Bool else {
          result(FlutterError(code: "invalid_glass_preference", message: nil, details: nil)); return
        }
        ManjianGlassPolicy.setEnabled(enabled)
        self?.refreshWindowBackdrop()
        result(nil)
      default: result(FlutterMethodNotImplemented)
      }
    }
    FlutterMethodChannel(
      name: "comicnotes/window-background-material", binaryMessenger: glassRegistrar.messenger
    ).setMethodCallHandler { [weak self] call, result in
      guard call.method == "setWindowBackgroundMaterial" else {
        result(FlutterMethodNotImplemented); return
      }
      guard let enabled = call.arguments as? Bool else {
        result(FlutterError(code: "invalid_window_background_material", message: nil, details: nil))
        return
      }
      guard let self else { result(false); return }
      self.windowBackgroundMaterialEnabled = enabled
      self.refreshWindowBackdrop()
      result(self.usesWindowBackgroundMaterial && self.windowBackdropMaterial != nil)
    }
    if #available(macOS 26.0, *) {
      let systemChanged: @Sendable (Notification) -> Void = { [weak self] _ in
        MainActor.assumeIsolated {
          ManjianGlassPolicy.systemDidChange()
          self?.refreshWindowBackdrop()
          glassChannel.invokeMethod("systemChanged", arguments: ManjianGlassPolicy.systemAllowsGlass)
        }
      }
      glassDisplayObserver = NSWorkspace.shared.notificationCenter.addObserver(
        forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification,
        object: nil, queue: .main, using: systemChanged)
      glassPowerObserver = NotificationCenter.default.addObserver(
        forName: .NSProcessInfoPowerStateDidChange, object: nil, queue: .main, using: systemChanged)
    }

    let imageClipboardChannel = FlutterMethodChannel(name: "comicnotes/image-clipboard", binaryMessenger: glassRegistrar.messenger)
    imageClipboardChannel.setMethodCallHandler { call, result in
      guard call.method == "writeImage" else { result(FlutterMethodNotImplemented); return }
      guard let args = call.arguments as? [String: Any], let png = args["png"] as? FlutterStandardTypedData else {
        result(FlutterError(code: "invalid_image", message: ManjianLocale.text("笔记图片为空", "ノート画像がありません"), details: nil)); return
      }
      do {
        try ManjianImageClipboard.write(png.data)
        result(nil)
      } catch let error as ManjianImageClipboard.Failure {
        result(FlutterError(code: error.code, message: error.message, details: nil))
      } catch {
        result(FlutterError(code: "clipboard_failed", message: ManjianLocale.text("无法复制笔记图片，请重试", "ノート画像をコピーできませんでした。やり直してください"), details: nil))
      }
    }

    let readerShareChannel = FlutterMethodChannel(name: "comicnotes/reader-share", binaryMessenger: glassRegistrar.messenger)
    ManjianReaderSuperResolution.register(with: glassRegistrar.messenger)
    readerShareChannel.setMethodCallHandler { [weak self] call, result in
      guard ["shareImage", "saveToPhotos", "exportPageImage"].contains(call.method) else {
        result(FlutterMethodNotImplemented); return
      }
      guard let args = call.arguments as? [String: Any],
            let png = args["png"] as? FlutterStandardTypedData,
            ManjianReaderShare.isPNG(png.data) else {
        result(FlutterError(code: "invalid_image", message: ManjianLocale.text("漫画图片无法解码。", "マンガ画像をデコードできません。"), details: nil)); return
      }
      if call.method == "saveToPhotos" {
        ManjianReaderShare.saveToPhotos(png.data, result: result)
        return
      }
      if call.method == "exportPageImage" {
        guard let self, self.isVisible else {
          result(FlutterError(code: "export_unavailable", message: ManjianLocale.text("阅读窗口已关闭。", "読書ウインドウは閉じられました。"), details: nil)); return
        }
        ManjianReaderShare.exportPageImage(png.data, filename: args["filename"] as? String,
                                          parent: self, result: result)
        return
      }
      guard let self, let view = self.contentViewController?.view,
            view.window === self, let image = NSImage(data: png.data) else {
        result(FlutterError(code: "share_unavailable", message: ManjianLocale.text("无法打开系统分享，请重试。", "共有メニューを開けませんでした。やり直してください。"), details: nil)); return
      }
      self.shareReaderImage(image, arguments: args, in: view)
      result(nil)
    }

    let panelChannel = FlutterMethodChannel(name: "comicnotes/panel", binaryMessenger: glassRegistrar.messenger)
    panelChannel.setMethodCallHandler { [weak self] call, result in
      guard let self else { result(nil); return }
      let args = call.arguments as? [String:Any] ?? [:]
      if call.method == "show" {
        let fromSettings = args["parentSettings"] as? Bool == true
        let parent: NSWindow
        if fromSettings {
          guard let settings = self.settingsWindow?.visibleWindow else {
            result(FlutterError(code: "settings_closed", message: ManjianLocale.text("请重新打开设置窗口。", "設定ウインドウを開き直してください。"), details: nil)); return
          }
          parent = settings
        } else {
          parent = self
        }
        guard self.livePanel == nil, parent.attachedSheet == nil else {
          result(FlutterError(code: "panel_open", message: ManjianLocale.text("请先关闭当前面板", "現在のパネルを先に閉じてください"), details: nil)); return
        }
        let items = args["items"] as? [[String: Any]] ?? []
        let navigator = items.first.flatMap { $0["type"] as? String == "navigator" ? $0 : nil }
        let providerTabs = items.first { $0["type"] as? String == "providerTabs" }
        let panel = ManjianLivePanel(
          title: args["title"] as? String ?? "", channel: panelChannel,
          closeLabel: args["closeLabel"] as? String,
          navigator: navigator, providerTabs: providerTabs,
          glassBackground: args["glassBackground"] as? Bool == true)
        self.livePanel = panel
        if navigator == nil { panel.render(items) }
        panel.present(asSheetOf: parent, dismissOnOutsideClick: args["dismissOnOutsideClick"] as? Bool == true) { [weak self] in
          self?.livePanel = nil
          if fromSettings, parent.isVisible { parent.makeKeyAndOrderFront(nil) }
          result(panel.resultValue)
        }
      } else if call.method == "directory" || call.method == "file" {
        let parent = self.livePanel?.window ?? self
        guard parent.attachedSheet == nil else {
          result(FlutterError(code: "sheet_open", message: ManjianLocale.text("请先关闭当前窗口", "現在のウインドウを先に閉じてください"), details: nil)); return
        }
        let picker = NSOpenPanel()
        let directory = call.method == "directory"
        picker.canChooseDirectories = directory
        picker.canChooseFiles = !directory
        picker.canCreateDirectories = directory
        if let ext = args["extension"] as? String, !directory {
          picker.allowedContentTypes = [UTType(filenameExtension: ext) ?? .data]
        }
        picker.allowsMultipleSelection = false
        picker.prompt = args["prompt"] as? String ?? ManjianLocale.text("选择", "選択")
        picker.beginSheetModal(for: parent) { response in
          result(response == .OK ? picker.url?.path : nil)
        }
      } else if call.method == "update" {
        self.livePanel?.render(args["items"] as? [[String:Any]] ?? [])
        result(nil)
      } else if call.method == "close" {
        self.livePanel?.finish(args["result"] as? String)
        result(nil)
      } else { result(FlutterMethodNotImplemented) }
    }

    let formsChannel = FlutterMethodChannel(name: "comicnotes/forms", binaryMessenger: glassRegistrar.messenger)
    formsChannel.setMethodCallHandler { [weak self] call, result in
      guard let self, ["show", "alert"].contains(call.method), let args = call.arguments as? [String:Any] else {
        result(FlutterMethodNotImplemented); return
      }
      let parent: NSWindow
      if args["parentSettings"] as? Bool == true {
        guard let settings = self.settingsWindow?.visibleWindow else {
          result(FlutterError(code: "settings_closed", message: ManjianLocale.text("请重新打开设置窗口。", "設定ウインドウを開き直してください。"), details: nil)); return
        }
        parent = settings.attachedSheet ?? settings
      } else {
        parent = self.livePanel?.window ?? self
      }
      guard parent.attachedSheet == nil else {
        result(FlutterError(code: "sheet_open", message: ManjianLocale.text("请先关闭当前窗口", "現在のウインドウを先に閉じてください"), details: nil)); return
      }
      if call.method == "alert" {
        showManjianAlert(window: parent, args: args, result: result)
      } else {
        showManjianForm(window: parent, args: args, result: result)
      }
    }
    // Menus work on every supported macOS version, not just the glass host.
    let contextMenuChannel = FlutterMethodChannel(name: "comicnotes/context-menu", binaryMessenger: glassRegistrar.messenger)
    contextMenuChannel.setMethodCallHandler { [weak self] call, result in
      guard let self, call.method == "show", let args = call.arguments as? [String: Any],
            let view = self.contentViewController?.view else {
        result(FlutterMethodNotImplemented); return
      }
      showManjianContextMenu(view: view, args: args, result: result)
    }
    let seriesChannel = FlutterMethodChannel(name: "comicnotes/series-editor", binaryMessenger: glassRegistrar.messenger)
    seriesChannel.setMethodCallHandler { [weak self] call, result in
      guard let self = self, let args = call.arguments as? [String:Any], ["edit", "move"].contains(call.method) else { result(FlutterMethodNotImplemented); return }
      guard self.attachedSheet == nil else {
        result(FlutterError(code: "sheet_open", message: ManjianLocale.text("请先关闭当前窗口", "現在のウインドウを先に閉じてください"), details: nil)); return
      }
      showManjianSeriesEditor(window: self, mode: call.method, args: args, result: result)
    }

    let noteChannel = FlutterMethodChannel(name: "comicnotes/note-editor", binaryMessenger: glassRegistrar.messenger)
    noteChannel.setMethodCallHandler { [weak self] call, result in
      guard let self = self, call.method == "create", let args = call.arguments as? [String: Any] else {
        result(FlutterMethodNotImplemented); return
      }
      guard self.noteEditor == nil, self.attachedSheet == nil else {
        result(FlutterError(code: "editor_open", message: ManjianLocale.text("笔记窗口已打开", "ノートウインドウはすでに開いています"), details: nil)); return
      }
      let editor = ManjianNoteEditor(title: args["title"] as? String ?? "", page: args["page"] as? Int ?? 1)
      self.noteEditor = editor
      self.beginSheet(editor.panel) { [weak self] response in
        result(response == .OK ? editor.text.string.trimmingCharacters(in: .whitespacesAndNewlines) : nil)
        self?.noteEditor = nil
      }
      editor.panel.makeFirstResponder(editor.text)
    }

    let channel = FlutterMethodChannel(name: "comicnotes/platform",
      binaryMessenger: flutterViewController.engine.binaryMessenger)
    let webAuthorization = FlutterMethodChannel(name: "comicnotes/web-authorization",
      binaryMessenger: flutterViewController.engine.binaryMessenger)
    webAuthorization.setMethodCallHandler { [weak self] call, result in
      guard let self, let args = call.arguments as? [String: String],
        let sessionId = args["sessionId"], UUID(uuidString: sessionId) != nil else {
        result(FlutterError(code: "protocol", message: nil, details: nil)); return
      }
      switch call.method {
      case "start":
        guard self.cloudWebAuthorizationEnabled else {
          result(FlutterError(code: "unavailable", message: nil, details: nil)); return
        }
        guard self.openListAuthorization == nil else {
          result(FlutterError(code: "unavailable", message: nil, details: nil)); return
        }
        guard let provider = args["provider"], let flow = OpenListWebFlow(provider: provider, japanese: ManjianLocale.isJapanese) else {
          result(FlutterError(code: "protocol", message: nil, details: nil)); return
        }
        let authorization = OpenListAuthorizationWindow(sessionId: sessionId, flow: flow) { [weak self] response in
          self?.openListAuthorization = nil
          result(response)
        }
        self.openListAuthorization = authorization
        authorization.show()
      case "cancel":
        if self.openListAuthorization?.sessionId == sessionId {
          self.openListAuthorization?.cancel()
        }
        result(nil)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
    let quarkAuthorizationChannel = FlutterMethodChannel(name: "comicnotes/quark-authorization",
      binaryMessenger: flutterViewController.engine.binaryMessenger)
    let keychainQueue = ComicNotesKeychain.queue
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self else { result(FlutterError(code: "unavailable", message: "Window unavailable", details: nil)); return }
      if call.method == "usesCompactWindowToolbar" {
        result(self.styleMask.contains(.fullSizeContentView)); return
      }
      if call.method == "cloudAuthPreviewStorage" {
        result(ComicNotesKeychain.cloudAuthPreviewStorage); return
      }
      if call.method == "cloudAuthLocalInstallAvailable" {
        result(self.cloudAuthLocalInstallEnabled); return
      }
      if call.method == "cloudAuthBetaAvailable" {
        result(self.cloudAuthBetaEnabled); return
      }
      if call.method == "showLibraryWindow" {
        self.showLibrary()
        result(nil); return
      }
      let args = call.arguments as? [String: String] ?? [:]
      if call.method == "openBangumiTokenPage" {
        guard let url = URL(string: "https://next.bgm.tv/demo/access-token") else { result(false); return }
        result(NSWorkspace.shared.open(url)); return
      }
      if call.method == "openQQMail" {
        guard let url = URL(string: "https://mail.qq.com/") else { result(false); return }
        result(NSWorkspace.shared.open(url)); return
      }
      if call.method == "openMetadataLink" {
        guard let raw = args["url"], let url = URL(string: raw),
          url.scheme == "https", url.query == nil, url.user == nil, url.password == nil,
          (url.port == nil || url.port == 443) else {
          result(FlutterError(code: "invalid_link", message: "Invalid metadata link", details: nil)); return
        }
        let bangumi = url.host == "bgm.tv" &&
          url.path.range(of: "^/subject/[0-9]+$", options: .regularExpression) != nil
        let wikipedia = ["zh.wikipedia.org", "ja.wikipedia.org"].contains(url.host ?? "") &&
          url.path.hasPrefix("/wiki/") && url.path.count > "/wiki/".count
        let moegirl = ["zh.moegirl.org.cn", "mzh.moegirl.org.cn"].contains(url.host ?? "") &&
          url.pathComponents.count == 2 &&
          !url.lastPathComponent.contains(":") && !url.lastPathComponent.contains("/") &&
          !url.lastPathComponent.lowercased().hasSuffix(".php") &&
          ![".", ".."].contains(url.lastPathComponent)
        guard bangumi || wikipedia || moegirl else {
          result(FlutterError(code: "invalid_link", message: "Invalid metadata link", details: nil)); return
        }
        result(NSWorkspace.shared.open(url)); return
      }
      if call.method == "openSeriesWebLink" {
        guard let raw = args["url"], !raw.contains("\\"),
          raw.rangeOfCharacter(from: .whitespacesAndNewlines.union(.controlCharacters)) == nil,
          let url = URL(string: raw), let scheme = url.scheme?.lowercased(),
          scheme == "https" || scheme == "http", let host = url.host, !host.isEmpty,
          url.user == nil, url.password == nil else { result(false); return }
        result(NSWorkspace.shared.open(url)); return
      }
      if call.method == "closeAuthorization" {
        self.authorizationGeneration = UUID()
        self.authorizationSession?.cancel()
        self.authorizationSession = nil
        result(nil); return
      }
      if call.method == "openQuarkAuthorization" || call.method == "closeQuarkAuthorization" {
        if call.method == "closeQuarkAuthorization" {
          self.quarkAuthorization?.close()
          result(nil); return
        }
        guard self.quarkAuthorization == nil else {
          result(FlutterError(code: "authorization_open", message: ManjianLocale.text("夸克登录窗口已打开。", "Quark ログインウィンドウはすでに開いています。"), details: nil)); return
        }
        let authorization = QuarkAuthorizationWindow(confirmAccountManually: args["confirmAccount"] == "true", verify: { cookies, verified in
          quarkAuthorizationChannel.invokeMethod("verifyQuarkAuthorization", arguments: cookies) { response in
            if response == nil || response is NSNull {
              verified(nil)
            } else if let message = response as? String, !message.isEmpty {
              verified(message)
            } else {
              verified(ManjianLocale.text("暂时无法核验夸克登录，请重试。", "Quark のログイン確認ができませんでした。もう一度お試しください。"))
            }
          }
        }, completion: { [weak self] verified in
          self?.quarkAuthorization = nil
          result(verified)
        })
        self.quarkAuthorization = authorization
        authorization.show()
        return
      }
      if call.method == "openAuthorization" || call.method == "openOneDriveAuthorization" {
        guard let raw = args["url"], let url = URL(string: raw),
          url.scheme == "https", let host = url.host,
          (url.port == nil || url.port == 443), url.user == nil, url.password == nil,
          url.query == nil, url.fragment == nil else {
          result(FlutterError(code: "denied", message: "Untrusted authorization URL", details: nil)); return
        }
        let allowed = call.method == "openAuthorization"
          ? host == "openapi.baidu.com" && ["/device", "/oauth/2.0/device"].contains(url.path)
          : (["www.microsoft.com", "microsoft.com"].contains(host) && ["/link", "/devicelogin"].contains(url.path))
            || (host == "login.microsoftonline.com" && url.path == "/common/oauth2/deviceauth")
        guard allowed else {
          result(FlutterError(code: "denied", message: "Untrusted authorization URL", details: nil)); return
        }
        self.authorizationSession?.cancel()
        let generation = UUID()
        self.authorizationGeneration = generation
        let session = ASWebAuthenticationSession(url: url, callbackURLScheme: nil) { [weak self] _, _ in
          DispatchQueue.main.async { [weak self] in
            if self?.authorizationGeneration == generation { self?.authorizationSession = nil }
          }
        }
        session.presentationContextProvider = self
        session.prefersEphemeralWebBrowserSession = false
        self.authorizationSession = session
        let started = session.start()
        if !started { self.authorizationSession = nil }
        result(started); return
      }
      // Explicit user action only: allow the system to ask for access to this
      // Mac's personal app configuration. Normal startup reads stay silent.
      if call.method == "authorizeAccountCredentials" {
        var providers = ["baidu", "nutstore", "webdav", "onedrive", "quark"]
        if self.cloudWebAuthorizationEnabled { providers.append("115") }
        let prefixes = providers.map { "comicnotes/\($0)/" }
        guard let values = call.arguments as? [String: Any], let keys = values["keys"] as? [String],
              keys.allSatisfy({ key in prefixes.contains { key.hasPrefix($0) } }) else {
          result(FlutterError(code: "denied", message: "Invalid credential reference", details: nil)); return
        }
        keychainQueue.async {
          var failure: OSStatus = errSecSuccess
          for key in keys {
            let (status, _) = ComicNotesKeychain.read(key, allowInteraction: true)
            if status != errSecSuccess && status != errSecItemNotFound { failure = status; break }
          }
          let finalStatus = failure
          DispatchQueue.main.async {
            if finalStatus == errSecSuccess { result(nil) }
            else { result(FlutterError(code: ComicNotesKeychain.errorCode(finalStatus, operation: "read"), message: "Credential storage unavailable", details: nil)) }
          }
        }
        return
      }
      if call.method == "readPersonalConfiguration" {
        keychainQueue.async {
          let (status, value) = ComicNotesKeychain.read("comicnotes/personal-baidu-app/v1", allowInteraction: true)
          DispatchQueue.main.async {
            if status == errSecSuccess || status == errSecItemNotFound { result(value) }
            else { result(FlutterError(code: ComicNotesKeychain.errorCode(status, operation: "read"), message: "Credential storage unavailable", details: nil)) }
          }
        }
        return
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
    title = ManjianLocale.text("漫笺", "漫箋")
    minSize = NSSize(width: 360, height: 480)
    styleMask.insert(.fullSizeContentView)
    titleVisibility = .hidden
    titlebarAppearsTransparent = true
    // The empty native toolbar aligns the system window buttons with Flutter's
    // top controls and leaves the window background available for dragging.
    let windowToolbar = NSToolbar(identifier: "ManjianWindowToolbar")
    windowToolbar.showsBaselineSeparator = false
    toolbar = windowToolbar
    toolbarStyle = .unified
    isMovableByWindowBackground = true
    backgroundColor = .windowBackgroundColor
    setFrame(windowFrame, display: true)
  }

  private func refreshWindowBackdrop() {
    let windowMaterial = usesWindowBackgroundMaterial
    settingsWindow?.setWindowBackgroundMaterial(windowMaterial)
    guard let flutter = contentViewController as? FlutterViewController else { return }
    let readerBackdrop = !readerBackdropOwners.isEmpty &&
      (ManjianGlassPolicy.usesGlass || windowMaterial)
    if readerBackdrop || windowMaterial {
      let pageTintVisible = !readerBackdrop
      if let material = windowBackdropMaterial {
        guard material.pageTintVisible != pageTintVisible else { return }
        material.pageTintVisible = pageTintVisible
        invalidateShadow()
        return
      }
      opaqueWindowColors = (backgroundColor, flutter.backgroundColor ?? .black, isOpaque)
      isOpaque = false
      backgroundColor = .clear
      flutter.backgroundColor = .clear

      let root = flutter.view
      let material = ManjianWindowBackdrop(frame: root.bounds)
      material.pageTintVisible = pageTintVisible
      root.addSubview(material, positioned: .below, relativeTo: nil)
      windowBackdropMaterial = material
    } else {
      guard let previous = opaqueWindowColors else { return }
      windowBackdropMaterial?.removeFromSuperview()
      windowBackdropMaterial = nil
      flutter.backgroundColor = previous.flutter
      backgroundColor = previous.window
      isOpaque = previous.opaque
      opaqueWindowColors = nil
    }
    invalidateShadow()
  }

  func showLibrary() {
    if NSApp.isHidden { NSApp.unhide(nil) }
    if isMiniaturized { deminiaturize(nil) }
    NSApp.activate(ignoringOtherApps: true)
    makeKeyAndOrderFront(nil)
  }

  deinit {
    if let glassDisplayObserver { NSWorkspace.shared.notificationCenter.removeObserver(glassDisplayObserver) }
    if let glassPowerObserver { NotificationCenter.default.removeObserver(glassPowerObserver) }
  }

  func windowShouldClose(_ sender: NSWindow) -> Bool {
    // Keep the live Flutter view, including the open reader or editor.
    privacyWindowChannel?.invokeMethod("lock", arguments: nil)
    orderOut(nil)
    (NSApp.delegate as? AppDelegate)?.showBackgroundMenu()
    return false
  }

  private func dismissLibrarySheets() {
    let roots: [NSWindow?] = [self, livePanel?.window]
    for root in roots {
      var sheets: [(NSWindow, NSWindow)] = []
      var parent = root
      while let window = parent, let sheet = window.attachedSheet {
        sheets.append((window, sheet))
        parent = sheet
      }
      for (window, sheet) in sheets.reversed() {
        window.endSheet(sheet, returnCode: .cancel)
      }
    }
  }

  func windowDidBecomeKey(_ notification: Notification) {
    (NSApp.delegate as? AppDelegate)?.hideBackgroundMenu()
    updateReaderPresentation()
    refreshLibraryWindowLayout()
  }

  func windowDidResignKey(_ notification: Notification) {
    readerGestures?.cancel()
    restoreReaderPresentation()
  }

  func windowDidMove(_ notification: Notification) { refreshLibraryWindowLayout() }
  func windowDidResize(_ notification: Notification) { refreshLibraryWindowLayout() }
  func windowDidChangeScreen(_ notification: Notification) { refreshLibraryWindowLayout() }

  func windowWillBeginSheet(_ notification: Notification) {
    readerGestures?.cancel()
  }

  override func sendEvent(_ event: NSEvent) {
    if let readerGestures, readerGestures.isListening {
      let windowKey = isKeyWindow
      // AppKit can send trackpad scrolls to the visible window under the cursor.
      let acceptsWindowEvent = windowKey ||
        (event.window === self && isVisible && !isMiniaturized && !NSApp.isHidden)
      if !acceptsWindowEvent || attachedSheet != nil || NSApp.modalWindow != nil {
        readerGestures.cancel()
      } else {
        switch event.type {
        case .scrollWheel:
          if let view = contentViewController?.view {
            readerGestures.track(event, in: view, windowKey: windowKey)
          } else {
            readerGestures.cancel()
          }
        case .magnify, .rotate, .leftMouseDown, .rightMouseDown, .otherMouseDown:
          readerGestures.cancel()
        case .flagsChanged where ManjianReaderGestures.isModified(event):
          readerGestures.cancel()
        default:
          break
        }
      }
    }
    if event.type == .leftMouseDown, event.clickCount == 2,
       fullscreenTransitionTarget == nil, !styleMask.contains(.fullScreen),
       toolbar?.isVisible == true {
      // Flutter draws behind the title bar. Handle the top gutter above its
      // controls before the content view receives the second click.
      let point = event.locationInWindow
      if point.y >= frame.height - 10, point.y < frame.height {
        performZoom(nil)
        return
      }
    }
    super.sendEvent(event)
  }

  func windowWillUseStandardFrame(_ window: NSWindow, defaultFrame: NSRect) -> NSRect {
    window.screen?.visibleFrame ?? defaultFrame
  }

  private func updateReaderPresentation() {
    guard fullscreenTransitionTarget == nil else { return }
    guard isKeyWindow, !readerPresentationOwners.isEmpty else {
      restoreReaderPresentation()
      return
    }
    guard presentationBeforeReading == nil else { return }
    let previous = NSApp.presentationOptions
    let options = readerPresentationOptions(previous)
    guard options != previous else { return }
    presentationBeforeReading = previous
    NSApp.presentationOptions = options
  }

  private func readerPresentationOptions(
    _ proposed: NSApplication.PresentationOptions
  ) -> NSApplication.PresentationOptions {
    var options = proposed
    options.remove(.hideMenuBar)
    options.insert(.autoHideMenuBar)
    // AppKit requires a Dock hiding mode when the menu bar auto-hides.
    if !options.contains(.hideDock) {
      options.insert(.autoHideDock)
    }
    return options
  }

  private func restoreReaderPresentation() {
    guard let previous = presentationBeforeReading else { return }
    presentationBeforeReading = nil
    NSApp.presentationOptions = previous
  }

  private func requestReaderFullscreen(_ fullscreen: Bool) -> Bool {
    let effectiveFullscreen = pendingReaderFullscreen ?? fullscreenTransitionTarget ?? styleMask.contains(.fullScreen)
    guard fullscreen != effectiveFullscreen else { return false }
    pendingReaderFullscreen = fullscreen
    applyReaderFullscreenRequest()
    return true
  }

  private func shareReaderImage(_ image: NSImage, arguments: [String: Any], in view: NSView) {
    var items: [Any] = [image]
    if let text = arguments["text"] as? String,
       !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
      items.append(text)
    }
    let bounds = view.bounds
    var anchor = view.convert(mouseLocationOutsideOfEventStream, from: nil)
    if let x = arguments["anchorX"] as? Double,
       let y = arguments["anchorY"] as? Double, x.isFinite, y.isFinite {
      anchor = NSPoint(x: bounds.minX + x, y: view.isFlipped ? bounds.minY + y : bounds.maxY - y)
    }
    if !bounds.contains(anchor) { anchor = NSPoint(x: bounds.midX, y: bounds.midY) }

    if #available(macOS 13.0, *) { readerSharePicker?.close() }
    let picker = NSSharingServicePicker(items: items)
    picker.delegate = self
    readerSharePicker = picker
    picker.show(
      relativeTo: NSRect(origin: anchor, size: NSSize(width: 1, height: 1)),
      of: view,
      preferredEdge: view.isFlipped ? .maxY : .minY
    )
  }

  func sharingServicePicker(_ sharingServicePicker: NSSharingServicePicker, didChoose service: NSSharingService?) {
    if readerSharePicker === sharingServicePicker { readerSharePicker = nil }
  }

  private func applyReaderFullscreenRequest() {
    guard fullscreenTransitionTarget == nil, let target = pendingReaderFullscreen else { return }
    pendingReaderFullscreen = nil
    guard styleMask.contains(.fullScreen) != target else {
      readerWindowChannel?.invokeMethod("fullscreenChanged", arguments: target)
      return
    }
    fullscreenTransitionTarget = target
    toggleFullScreen(nil)
  }

  private func finishFullscreenTransition(_ fullscreen: Bool) {
    if !fullscreen, let detachedFullscreenToolbar {
      toolbar = detachedFullscreenToolbar
      self.detachedFullscreenToolbar = nil
    }
    toolbar?.isVisible = !fullscreen
    fullscreenTransitionTarget = nil
    updateLibraryFullscreen(fullscreen)
    if fullscreen, let proposedFullscreenPresentation {
      presentationBeforeReading = proposedFullscreenPresentation
    }
    proposedFullscreenPresentation = nil
    if let pendingReaderFullscreen, pendingReaderFullscreen != fullscreen {
      // AppKit must finish handling the current transition before another begins.
      DispatchQueue.main.async { [weak self] in self?.applyReaderFullscreenRequest() }
    } else {
      pendingReaderFullscreen = nil
      updateReaderPresentation()
      readerWindowChannel?.invokeMethod("fullscreenChanged", arguments: fullscreen)
    }
  }

  func window(
    _ window: NSWindow,
    willUseFullScreenPresentationOptions proposedOptions: NSApplication.PresentationOptions
  ) -> NSApplication.PresentationOptions {
    guard !readerPresentationOwners.isEmpty else { return proposedOptions.subtracting(.autoHideToolbar) }
    let options = readerPresentationOptions(proposedOptions)
    if options != proposedOptions {
      proposedFullscreenPresentation = proposedOptions
    }
    return options
  }

  func windowWillEnterFullScreen(_ notification: Notification) {
    restoreReaderPresentation()
    fullscreenTransitionTarget = true
    if readerPresentationOwners.isEmpty {
      detachToolbarForLibraryFullscreen()
    } else {
      toolbar?.isVisible = false
    }
  }
  func windowWillExitFullScreen(_ notification: Notification) {
    restoreReaderPresentation()
    fullscreenTransitionTarget = false
  }
  func windowDidEnterFullScreen(_ notification: Notification) { finishFullscreenTransition(true) }
  func windowDidExitFullScreen(_ notification: Notification) { finishFullscreenTransition(false) }
  func windowDidFailToEnterFullScreen(_ window: NSWindow) { finishFullscreenTransition(false) }
  func windowDidFailToExitFullScreen(_ window: NSWindow) { finishFullscreenTransition(true) }

  private func detachToolbarForLibraryFullscreen() {
    guard let toolbar else { return }
    // AppKit can reveal an attached toolbar with the menu bar in fullscreen.
    detachedFullscreenToolbar = toolbar
    self.toolbar = nil
  }

  private func updateLibraryFullscreen(_ fullscreen: Bool) {
    let showingLibraryFullscreen = fullscreen && readerPresentationOwners.isEmpty
    if showingLibraryFullscreen { detachToolbarForLibraryFullscreen() }
    observeLibraryFullscreenTitlebar(fullscreen: showingLibraryFullscreen)
  }

  private func refreshLibraryWindowLayout() {
    observeLibraryFullscreenTitlebar(fullscreen: libraryWindowLayout.fullscreen)
  }

  private func observeLibraryFullscreenTitlebar(fullscreen: Bool) {
    guard fullscreenTransitionTarget == nil else { return }
    // AppKit moves the standard controls to a separate reveal window in fullscreen.
    let buttonWindow = fullscreen ? standardWindowButton(.closeButton)?.window : nil
    let titlebar = buttonWindow === self ? nil : buttonWindow
    if titlebar !== libraryFullscreenTitlebar {
      let center = NotificationCenter.default
      let geometryChanges = [NSWindow.didMoveNotification, NSWindow.didResizeNotification]
      if let previous = libraryFullscreenTitlebar {
        for name in geometryChanges { center.removeObserver(self, name: name, object: previous) }
      }
      libraryFullscreenTitlebarAlphaObserver?.invalidate()
      libraryFullscreenTitlebarAlphaObserver = nil
      libraryFullscreenTitlebar = titlebar
      if let titlebar {
        libraryFullscreenTitlebarAlphaObserver = titlebar.observe(\.alphaValue) { [weak self] _, _ in
          guard let self else { return }
          self.publishLibraryWindowLayout(fullscreen: self.libraryWindowLayout.fullscreen)
        }
        for name in geometryChanges {
          center.addObserver(self, selector: #selector(libraryFullscreenTitlebarGeometryChanged(_:)),
                             name: name, object: titlebar)
        }
      }
    }
    publishLibraryWindowLayout(fullscreen: fullscreen)
  }

  @objc private func libraryFullscreenTitlebarGeometryChanged(_ notification: Notification) {
    publishLibraryWindowLayout(fullscreen: libraryWindowLayout.fullscreen)
  }

  private func publishLibraryWindowLayout(fullscreen: Bool) {
    guard fullscreenTransitionTarget == nil else { return }
    var inset: Double = 0
    if fullscreen, let view = contentView, let titlebar = libraryFullscreenTitlebar,
       titlebar.alphaValue > 0 {
      let contentFrame = convertToScreen(view.convert(view.bounds, to: nil))
      let overlap = contentFrame.intersection(titlebar.frame)
      if !overlap.isEmpty, overlap.maxY == contentFrame.maxY { inset = Double(overlap.height) }
    }
    let layout = LibraryWindowLayout(fullscreen: fullscreen, topInset: inset)
    guard libraryWindowLayout != layout else { return }
    libraryWindowLayout = layout
    libraryWindowChannel?.invokeMethod("libraryWindowLayoutChanged", arguments: layout.methodArguments)
  }
}

final class ManjianWindowBackdrop: NSView {
  private let pageTint = NSBox()

  var pageTintVisible: Bool {
    get { !pageTint.isHidden }
    set { pageTint.isHidden = !newValue }
  }

  override init(frame frameRect: NSRect) {
    super.init(frame: frameRect)
    autoresizingMask = [.width, .height]
    setAccessibilityElement(false)

    let effect = NSVisualEffectView(frame: bounds)
    effect.material = .underWindowBackground
    effect.blendingMode = .behindWindow
    effect.state = .active
    effect.alphaValue = 0.91
    effect.autoresizingMask = [.width, .height]
    effect.setAccessibilityElement(false)
    addSubview(effect)

    pageTint.frame = bounds
    pageTint.boxType = .custom
    pageTint.borderWidth = 0
    pageTint.autoresizingMask = [.width, .height]
    pageTint.setAccessibilityElement(false)
    addSubview(pageTint)
    updatePageTint()
  }

  required init?(coder: NSCoder) { nil }

  override func hitTest(_ point: NSPoint) -> NSView? { nil }

  override func viewDidChangeEffectiveAppearance() {
    super.viewDidChangeEffectiveAppearance()
    updatePageTint()
  }

  private func updatePageTint() {
    let dark = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
    let redAndGreen = CGFloat(dark ? 0x19 : 0xe9) / 255
    let blue = CGFloat(dark ? 0x19 : 0xe7) / 255
    pageTint.fillColor = NSColor(srgbRed: redAndGreen, green: redAndGreen, blue: blue, alpha: 0.47)
  }
}

enum ManjianGlassPolicy {
  static let didChange = Notification.Name("ManjianGlassPreferenceDidChange")
  private static var enabled = false

  static func setEnabled(_ value: Bool) {
    guard enabled != value else { return }
    enabled = value
    systemDidChange()
  }

  static func systemDidChange() {
    NotificationCenter.default.post(name: didChange, object: nil)
  }

  static var systemAllowsGlass: Bool {
    guard #available(macOS 26.0, *) else { return false }
    let workspace = NSWorkspace.shared
    return !workspace.accessibilityDisplayShouldReduceTransparency &&
      !workspace.accessibilityDisplayShouldIncreaseContrast &&
      !ProcessInfo.processInfo.isLowPowerModeEnabled
  }

  static var usesGlass: Bool { enabled && systemAllowsGlass }
}

/// A passive backplate behind existing controls. Sheets restore their own
/// background when glass is off. Flutter can also provide a fallback fill.
final class ManjianGlassPlate: NSView {
  private let radius: CGFloat
  private let fallback: NSColor?
  private var effect: NSView?
  private var observer: NSObjectProtocol?

  init(radius: CGFloat = 18, fallback: NSColor? = nil, appearance: NSAppearance? = nil) {
    self.radius = radius
    self.fallback = fallback
    super.init(frame: .zero)
    self.appearance = appearance
    setAccessibilityElement(false)
    if #available(macOS 26.0, *) {
      observer = NotificationCenter.default.addObserver(
        forName: ManjianGlassPolicy.didChange, object: nil, queue: .main
      ) { [weak self] _ in self?.refresh() }
    }
    refresh()
  }

  required init?(coder: NSCoder) { nil }

  static func place(in parent: NSView, firstControl: NSView, lastControl: NSView) {
    let plate = ManjianGlassPlate()
    plate.translatesAutoresizingMaskIntoConstraints = false
    parent.addSubview(plate, positioned: .below, relativeTo: nil)
    NSLayoutConstraint.activate([
      plate.leadingAnchor.constraint(equalTo: firstControl.leadingAnchor, constant: -6),
      plate.trailingAnchor.constraint(equalTo: lastControl.trailingAnchor, constant: 6),
      plate.topAnchor.constraint(equalTo: lastControl.topAnchor, constant: -4),
      plate.bottomAnchor.constraint(equalTo: lastControl.bottomAnchor, constant: 4),
    ])
  }

  deinit {
    if let observer { NotificationCenter.default.removeObserver(observer) }
  }

  override func hitTest(_ point: NSPoint) -> NSView? { nil }

  override func draw(_ dirtyRect: NSRect) {
    guard effect == nil, let fallback else { return }
    fallback.setFill()
    NSBezierPath(roundedRect: bounds, xRadius: radius, yRadius: radius).fill()
  }

  private func refresh() {
    if #available(macOS 26.0, *), ManjianGlassPolicy.usesGlass {
      guard effect == nil else { return }
      let glass = NSGlassEffectView()
      glass.style = .regular
      glass.cornerRadius = radius
      glass.contentView = NSView()
      glass.frame = bounds
      glass.autoresizingMask = [.width, .height]
      addSubview(glass)
      effect = glass
      needsDisplay = true
    } else {
      guard let effect else { return }
      effect.removeFromSuperview()
      self.effect = nil
      needsDisplay = true
    }
  }
}

/// A button's native bezel keeps the glass, focus ring, and hit area together.
final class ManjianGlassButtons {
  private let buttons: [(NSButton, NSButton.BezelStyle)]
  private var observer: NSObjectProtocol?

  init(_ buttons: [NSButton]) {
    self.buttons = buttons.map { ($0, $0.bezelStyle) }
    if #available(macOS 26.0, *), !buttons.isEmpty {
      observer = NotificationCenter.default.addObserver(
        forName: ManjianGlassPolicy.didChange, object: nil, queue: .main
      ) { [weak self] _ in self?.refresh() }
    }
    refresh()
  }

  deinit {
    if let observer { NotificationCenter.default.removeObserver(observer) }
  }

  private func refresh() {
    for (button, original) in buttons {
      if #available(macOS 26.0, *), ManjianGlassPolicy.usesGlass {
        button.bezelStyle = .glass
      } else {
        button.bezelStyle = original
      }
    }
  }
}

private final class ManjianGlassBackdropFactory: NSObject, FlutterPlatformViewFactory {
  func createArgsCodec() -> (FlutterMessageCodec & NSObjectProtocol)? { FlutterStandardMessageCodec.sharedInstance() }
  func create(withViewIdentifier viewId: Int64, arguments args: Any?) -> NSView {
    let options = args as? [String: Any] ?? [:]
    let color = (options["fallback"] as? NSNumber)?.uint32Value ?? 0xFFF6F6F7
    let radius = options["radius"] as? CGFloat ?? 16
    let fallback = NSColor(srgbRed: CGFloat((color >> 16) & 255) / 255,
      green: CGFloat((color >> 8) & 255) / 255, blue: CGFloat(color & 255) / 255,
      alpha: CGFloat((color >> 24) & 255) / 255)
    let appearance = NSAppearance(named: options["dark"] as? Bool == true ? .darkAqua : .aqua)
    return ManjianGlassPlate(radius: radius, fallback: fallback, appearance: appearance)
  }
}

private final class ManjianGlassFactory: NSObject, FlutterPlatformViewFactory {
  let messenger: FlutterBinaryMessenger
  init(messenger: FlutterBinaryMessenger) { self.messenger = messenger }
  func createArgsCodec() -> (FlutterMessageCodec & NSObjectProtocol)? { FlutterStandardMessageCodec.sharedInstance() }
  func create(withViewIdentifier viewId: Int64, arguments args: Any?) -> NSView {
    if #available(macOS 26.0, *) {
      return ManjianGlassView(messenger: messenger, viewId: viewId, args: args as? [String: Any] ?? [:])
    }
    return NSView()
  }
}

@available(macOS 26.0, *)
private final class ManjianGlassView: NSView, NSMenuDelegate {
  let stack = NSStackView()
  let channel: FlutterMethodChannel
  private let drawsBackground: Bool
  private var radius: CGFloat = 20
  private var surface: NSView?
  private var surfaceConstraints: [NSLayoutConstraint] = []
  private var displayObserver: NSObjectProtocol?
  private var powerObserver: NSObjectProtocol?
  private var preferenceObserver: NSObjectProtocol?
  var menus: [String: NSMenu] = [:]
  private var menuIDs: [ObjectIdentifier: String] = [:]
  private var selectedMenus: Set<Int> = []
  private var trackingMenus: Set<ObjectIdentifier> = []
  private var menuSessions: [ObjectIdentifier: Int] = [:]
  private var nextMenuSession = 0
  private var pendingUpdate: [String: Any]?
  init(messenger: FlutterBinaryMessenger, viewId: Int64, args: [String:Any]) {
    channel = FlutterMethodChannel(name: "comicnotes/native-glass/\(viewId)", binaryMessenger: messenger)
    drawsBackground = args["background"] as? Bool ?? true
    super.init(frame: .zero)
    stack.orientation = .horizontal
    stack.alignment = .centerY
    stack.spacing = 0
    stack.edgeInsets = drawsBackground
      ? NSEdgeInsets(top: 3, left: 8, bottom: 3, right: 8) : NSEdgeInsetsZero
    if drawsBackground {
      displayObserver = NSWorkspace.shared.notificationCenter.addObserver(
        forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification,
        object: nil, queue: .main
      ) { [weak self] _ in self?.refreshMaterial() }
      powerObserver = NotificationCenter.default.addObserver(
        forName: .NSProcessInfoPowerStateDidChange, object: nil, queue: .main
      ) { [weak self] _ in self?.refreshMaterial() }
      preferenceObserver = NotificationCenter.default.addObserver(
        forName: ManjianGlassPolicy.didChange, object: nil, queue: .main
      ) { [weak self] _ in self?.refreshMaterial() }
    }
    update(args)
    channel.setMethodCallHandler { [weak self] call, result in
      if call.method == "update", let args = call.arguments as? [String:Any] { self?.update(args); result(nil) }
      else { result(FlutterMethodNotImplemented) }
    }
  }
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
  deinit {
    channel.setMethodCallHandler(nil)
    if let displayObserver { NSWorkspace.shared.notificationCenter.removeObserver(displayObserver) }
    if let powerObserver { NotificationCenter.default.removeObserver(powerObserver) }
    if let preferenceObserver { NotificationCenter.default.removeObserver(preferenceObserver) }
  }

  private func refreshMaterial() {
    // Leave the controls in place while a menu is tracking.
    guard trackingMenus.isEmpty else { return }
    let useGlass = drawsBackground && ManjianGlassPolicy.usesGlass
    if let glass = surface as? NSGlassEffectView, useGlass {
      glass.cornerRadius = radius
      return
    }
    if let opaque = surface as? ManjianOpaqueControlSurface, !useGlass {
      opaque.radius = radius
      return
    }
    if surface === stack && !drawsBackground { return }
    let focused = window?.firstResponder as? NSView
    let restoreFocus = focused?.isDescendant(of: stack) == true
    NSLayoutConstraint.deactivate(surfaceConstraints)
    if let glass = surface as? NSGlassEffectView { glass.contentView = nil }
    stack.removeFromSuperview()
    surface?.removeFromSuperview()
    let next: NSView
    if useGlass {
      let glass = NSGlassEffectView()
      glass.style = .regular
      glass.cornerRadius = radius
      glass.contentView = stack
      next = glass
    } else if drawsBackground {
      let opaque = ManjianOpaqueControlSurface()
      opaque.radius = radius
      opaque.addSubview(stack)
      next = opaque
    } else {
      next = stack
    }
    addSubview(next)
    surface = next
    surfaceConstraints = pin(next, to: self)
    if next is ManjianOpaqueControlSurface { surfaceConstraints += pin(stack, to: next) }
    NSLayoutConstraint.activate(surfaceConstraints)
    if restoreFocus { window?.makeFirstResponder(focused) }
  }

  private func pin(_ view: NSView, to parent: NSView) -> [NSLayoutConstraint] {
    view.translatesAutoresizingMaskIntoConstraints = false
    return [
      view.leadingAnchor.constraint(equalTo: parent.leadingAnchor),
      view.trailingAnchor.constraint(equalTo: parent.trailingAnchor),
      view.topAnchor.constraint(equalTo: parent.topAnchor),
      view.bottomAnchor.constraint(equalTo: parent.bottomAnchor),
    ]
  }
  func update(_ args: [String:Any]) {
    // Flutter can rebuild before the asynchronous menuOpened message reaches
    // Dart. Keep tracked AppKit controls alive until their close/action pair.
    guard trackingMenus.isEmpty else { pendingUpdate = args; return }
    pendingUpdate = nil
    radius = args["radius"] as? CGFloat ?? 20
    refreshMaterial()
    for view in stack.arrangedSubviews { stack.removeArrangedSubview(view); view.removeFromSuperview() }
    menus.removeAll()
    menuIDs = menuIDs.filter { trackingMenus.contains($0.key) }
    for item in args["items"] as? [[String:Any]] ?? [] {
      let id = item["id"] as? String ?? ""
      let label = item["label"] as? String ?? ""
      let kind = item["kind"] as? String ?? ""
      let view: NSView
      if kind == "menu", item["presentation"] as? String == "popup" {
        let popup = NSPopUpButton(frame: .zero, pullsDown: false)
        popup.font = .systemFont(ofSize: 13)
        popup.menu?.autoenablesItems = false
        if let menu = popup.menu {
          menu.delegate = self
          menuIDs[ObjectIdentifier(menu)] = id
        }
        popup.identifier = NSUserInterfaceItemIdentifier(id)
        popup.setAccessibilityLabel(label)
        popup.toolTip = label
        popup.isEnabled = item["enabled"] as? Bool ?? true
        popup.setContentHuggingPriority(.defaultLow, for: .horizontal)
        popup.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        popup.cell?.lineBreakMode = .byTruncatingMiddle
        for option in item["options"] as? [[String:Any]] ?? [] {
          // Adding by title removes an existing equal title. Source labels can
          // repeat across files, so keep each stable option identity in NSMenu.
          let entry = NSMenuItem(title: option["label"] as? String ?? "", action: nil, keyEquivalent: "")
          entry.representedObject = option["id"]
          entry.isEnabled = option["enabled"] as? Bool ?? true
          popup.menu?.addItem(entry)
          if option["checked"] as? Bool == true { popup.select(entry) }
        }
        popup.target = self
        popup.action = #selector(choosePopup(_:))
        stack.addArrangedSubview(popup)
        // AppKit requires a common ancestor before activating this constraint.
        popup.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        continue
      } else if kind == "label" {
        let field = NSTextField(labelWithString: label)
        field.font = .monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        field.alignment = .center
        field.widthAnchor.constraint(equalToConstant: 72).isActive = true
        view = field
      } else if kind == "slider" {
        let slider = NSSlider(value: item["value"] as? Double ?? 0, minValue: item["min"] as? Double ?? 0, maxValue: item["max"] as? Double ?? 1, target: self, action: #selector(slide(_:)))
        slider.identifier = NSUserInterfaceItemIdentifier(id)
        slider.isContinuous = false
        slider.isEnabled = item["enabled"] as? Bool ?? true
        slider.setAccessibilityLabel(label)
        slider.setContentHuggingPriority(.defaultLow, for: .horizontal)
        view = slider
      } else {
        let name = item["symbol"] as? String ?? "ellipsis"
        let fallback = item["fallbackSymbol"] as? String ?? "ellipsis"
        let image = NSImage(systemSymbolName: name, accessibilityDescription: label) ??
          NSImage(systemSymbolName: fallback, accessibilityDescription: label)
        let button = NSButton(image: image ?? NSImage(), target: self, action: #selector(press(_:)))
        button.identifier = NSUserInterfaceItemIdentifier(id)
        button.toolTip = label
        button.setAccessibilityLabel(label)
        button.isBordered = false
        button.bezelStyle = .regularSquare
        button.contentTintColor = item["selected"] as? Bool == true ? .controlAccentColor : .labelColor
        button.isEnabled = item["enabled"] as? Bool ?? true
        let pointSize = item["symbolSize"] as? CGFloat ?? 19
        button.image = button.image?.withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: pointSize, weight: .medium))
        button.imageScaling = .scaleProportionallyDown
        button.widthAnchor.constraint(equalToConstant: 34).isActive = true
        button.heightAnchor.constraint(equalToConstant: 34).isActive = true
        if kind == "menu" {
          let menu = NSMenu(title: label)
          menu.autoenablesItems = false
          menu.delegate = self
          menuIDs[ObjectIdentifier(menu)] = id
          for option in item["options"] as? [[String:Any]] ?? [] {
            if option["separator"] as? Bool == true { menu.addItem(.separator()); continue }
            let entry = NSMenuItem(title: option["label"] as? String ?? "", action: #selector(choose(_:)), keyEquivalent: "")
            entry.target = self
            entry.representedObject = option["id"]
            entry.state = option["checked"] as? Bool == true ? .on : .off
            entry.isEnabled = option["enabled"] as? Bool ?? true
            if let symbol = option["symbol"] as? String {
              entry.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
                .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 13, weight: .regular))
            }
            menu.addItem(entry)
          }
          menus[id] = menu
        }
        view = button
      }
      stack.addArrangedSubview(view)
    }
  }
  @objc func press(_ sender: NSButton) {
    guard let id = sender.identifier?.rawValue else { return }
    if let menu = menus[id] {
      guard trackingMenus.isEmpty else { return }
      menu.popUp(positioning: nil, at: NSPoint(x: sender.bounds.maxX - menu.size.width, y: sender.bounds.maxY + 5), in: sender)
    } else { channel.invokeMethod("action", arguments: ["id":id]) }
  }
  func menuWillOpen(_ menu: NSMenu) {
    let identity = ObjectIdentifier(menu)
    guard let id = menuIDs[identity] else { return }
    nextMenuSession += 1
    let session = nextMenuSession
    menuSessions[identity] = session
    trackingMenus.insert(identity)
    channel.invokeMethod("menuOpened", arguments: ["id": id, "session": session])
  }
  func menuDidClose(_ menu: NSMenu) {
    let identity = ObjectIdentifier(menu)
    guard let id = menuIDs[identity], let session = menuSessions[identity] else { return }
    // AppKit may send the selected control's action after menuDidClose.
    // Keep the tracking lease until that action is delivered. A delayed close
    // must never remove a later opening of this same logical menu.
    DispatchQueue.main.async { [weak self] in
      guard let self else { return }
      if self.menuSessions[identity] == session {
        self.trackingMenus.remove(identity)
        self.menuSessions.removeValue(forKey: identity)
      }
      self.refreshMaterial()
      let selected = self.selectedMenus.remove(session) != nil
      self.channel.invokeMethod("menuClosed", arguments: ["id": id, "session": session, "selected": selected]) { [weak self] _ in
        // Dart can send a newer deferred update while handling this close.
        // Prefer that update over an earlier one queued during tracking.
        guard let self, self.trackingMenus.isEmpty, let pending = self.pendingUpdate else { return }
        self.update(pending)
      }
    }
  }
  @objc func choose(_ sender: NSMenuItem) {
    var arguments: [String: Any] = ["id": sender.representedObject as? String ?? ""]
    if let menu = sender.menu {
      let identity = ObjectIdentifier(menu)
      if let id = menuIDs[identity], let session = menuSessions[identity] {
        selectedMenus.insert(session)
        arguments["menuId"] = id
        arguments["session"] = session
      }
    }
    channel.invokeMethod("action", arguments: arguments)
  }
  @objc func choosePopup(_ sender: NSPopUpButton) {
    var arguments: [String: Any] = ["id": sender.selectedItem?.representedObject as? String ?? ""]
    if let id = sender.identifier?.rawValue, let menu = sender.menu,
       let session = menuSessions[ObjectIdentifier(menu)] {
      selectedMenus.insert(session)
      arguments["menuId"] = id
      arguments["session"] = session
    }
    channel.invokeMethod("action", arguments: arguments)
  }
  @objc func slide(_ sender: NSSlider) {
    guard let id = sender.identifier?.rawValue else { return }
    channel.invokeMethod("action", arguments: ["id": id, "value": sender.doubleValue])
  }
}

private final class ManjianOpaqueControlSurface: NSView {
  var radius: CGFloat = 20 { didSet { needsDisplay = true } }

  override func viewDidChangeEffectiveAppearance() {
    super.viewDidChangeEffectiveAppearance()
    needsDisplay = true
  }

  override func draw(_ dirtyRect: NSRect) {
    let border = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5),
      xRadius: radius, yRadius: radius)
    NSColor.windowBackgroundColor.setFill()
    border.fill()
    NSColor.separatorColor.setStroke()
    border.lineWidth = 1
    border.stroke()
  }
}

private final class ManjianContextMenuSelection: NSObject {
  var selected: Int?
  @objc func choose(_ sender: NSMenuItem) { selected = sender.representedObject as? Int }
}

private var manjianContextMenuTracking = false

private func showManjianContextMenu(view: NSView, args: [String: Any], result: FlutterResult) {
  guard !manjianContextMenuTracking else { result(nil); return }
  manjianContextMenuTracking = true
  defer { manjianContextMenuTracking = false }
  let menu = NSMenu(title: args["label"] as? String ?? "")
  menu.autoenablesItems = false
  let selection = ManjianContextMenuSelection()
  for item in args["items"] as? [[String: Any]] ?? [] {
    if item["separator"] as? Bool == true { menu.addItem(.separator()); continue }
    guard let id = item["id"] as? Int else { continue }
    let entry = NSMenuItem(title: item["label"] as? String ?? "", action: #selector(ManjianContextMenuSelection.choose(_:)), keyEquivalent: "")
    entry.target = selection
    entry.representedObject = id
    entry.isEnabled = item["enabled"] as? Bool ?? true
    entry.state = item["checked"] as? Bool == true ? .on : .off
    menu.addItem(entry)
  }
  let x = min(max(CGFloat(args["x"] as? Double ?? 0), 0), view.bounds.width)
  let top = min(max(CGFloat(args["y"] as? Double ?? 0), 0), view.bounds.height)
  let point = NSPoint(x: x, y: view.isFlipped ? top : view.bounds.height - top)
  withExtendedLifetime(selection) { _ = menu.popUp(positioning: nil, at: point, in: view) }
  // NSMenu owns a nested event loop. Its close event can finish after popUp
  // returns and reclaim first responder, so restore Flutter again on the next
  // main-queue turn. Without this, subsequent hardware keys disappear.
  DispatchQueue.main.async {
    guard let window = view.window else { return }
    _ = window.makeFirstResponder(view)
    window.makeKey()
  }
  result(selection.selected)
}

private func showManjianAlert(window: NSWindow, args: [String: Any], result: @escaping FlutterResult) {
  let actions = (args["actions"] as? [[String: Any]] ?? []).enumerated().sorted { left, right in
    func priority(_ action: [String: Any]) -> Int {
      if action["default"] as? Bool == true { return 0 }
      return action["cancel"] as? Bool == true ? 2 : 1
    }
    let a = priority(left.element), b = priority(right.element)
    return a == b ? left.offset < right.offset : a < b
  }.map { $0.element }
  guard !actions.isEmpty else { result(nil); return }
  let alert = NSAlert()
  alert.messageText = args["title"] as? String ?? ""
  alert.informativeText = args["message"] as? String ?? ""
  var defaultButton: NSButton?
  var cancelButton: NSButton?
  for action in actions {
    let button = alert.addButton(withTitle: action["label"] as? String ?? "")
    button.keyEquivalent = ""
    if action["default"] as? Bool == true { defaultButton = button }
    if action["cancel"] as? Bool == true {
      button.keyEquivalent = "\u{1b}"
      cancelButton = button
    }
    button.hasDestructiveAction = action["destructive"] as? Bool == true
  }
  // A destructive choice is never implicitly activated by Return.
  alert.window.defaultButtonCell = (defaultButton ?? cancelButton)?.cell as? NSButtonCell
  let glass = ManjianGlassButtons(defaultButton == nil ? [] : cancelButton.map { [$0] } ?? [])
  alert.beginSheetModal(for: window) { [glass] response in
    _ = glass
    let index = response.rawValue - NSApplication.ModalResponse.alertFirstButtonReturn.rawValue
    result(actions.indices.contains(index) ? actions[index]["id"] : nil)
  }
}

private func showManjianSeriesEditor(window: NSWindow, mode: String, args: [String:Any], result: @escaping FlutterResult) {
  let alert = NSAlert()
  alert.messageText = mode == "edit"
    ? ManjianLocale.text("编辑系列", "シリーズを編集")
    : ManjianLocale.text("更改所属系列", "所属シリーズを変更")
  alert.informativeText = mode == "edit"
    ? ManjianLocale.text("自定义系列信息，阅读进度与笔记保持不变。", "シリーズ情報を編集します。読書進捗とノートは保持されます。")
    : (args["title"] as? String ?? "")
  alert.addButton(withTitle: mode == "edit"
    ? ManjianLocale.text("保存", "保存")
    : ManjianLocale.text("移动", "移動"))
  let cancel = alert.addButton(withTitle: ManjianLocale.text("取消", "キャンセル"))
  let form = NSStackView()
  form.orientation = .vertical
  form.alignment = .leading
  form.spacing = 8
  form.frame = NSRect(x:0,y:0,width:360,height:mode == "edit" ? 220 : 112)
  func label(_ title: String) { let field = NSTextField(labelWithString:title); field.font = .systemFont(ofSize:12); field.textColor = .secondaryLabelColor; form.addArrangedSubview(field) }
  func input(_ value: String) -> NSTextField {
    let field = NSTextField(string:value)
    field.font = .systemFont(ofSize:13)
    field.widthAnchor.constraint(equalToConstant:360).isActive = true
    form.addArrangedSubview(field)
    return field
  }
  let choices = args["series"] as? [[String:String]] ?? []
  let popup = NSPopUpButton(frame: .zero, pullsDown:false)
  if mode == "move" {
    label(ManjianLocale.text("目标系列", "移動先シリーズ"))
    let currentId = args["current"] as? String
    var selectedItem: NSMenuItem?
    for choice in choices {
      let entry = NSMenuItem(title: choice["title"] ?? "", action: nil, keyEquivalent: "")
      entry.representedObject = choice["id"]
      popup.menu?.addItem(entry)
      if selectedItem == nil && choice["id"] == currentId { selectedItem = entry }
    }
    let createEntry = NSMenuItem(title: ManjianLocale.text("新建系列…", "新規シリーズ…"), action: nil, keyEquivalent: "")
    createEntry.representedObject = ""
    popup.menu?.addItem(createEntry)
    if let selectedItem { popup.select(selectedItem) }
    popup.widthAnchor.constraint(equalToConstant:360).isActive = true
    form.addArrangedSubview(popup)
  }
  label(mode == "edit"
    ? ManjianLocale.text("系列名称", "シリーズ名")
    : ManjianLocale.text("新系列名称（选择新建时填写）", "新しいシリーズ名（新規作成時に入力）"))
  let name = input(args["name"] as? String ?? "")
  var author: NSTextField?
  var description: NSTextView?
  if mode == "edit" {
    label(ManjianLocale.text("作者", "作者"))
    author = input(args["author"] as? String ?? "")
    label(ManjianLocale.text("简介", "あらすじ"))
    let scroll = NSScrollView(frame:NSRect(x:0,y:0,width:360,height:76))
    scroll.hasVerticalScroller = true
    scroll.borderType = .bezelBorder
    let text = NSTextView(frame:scroll.contentView.bounds)
    text.isRichText = false
    text.font = .systemFont(ofSize:13)
    text.textContainerInset = NSSize(width: 6, height: 6)
    text.string = args["description"] as? String ?? ""
    text.isVerticallyResizable = true
    text.autoresizingMask = [.width]
    scroll.documentView = text
    scroll.widthAnchor.constraint(equalToConstant:360).isActive = true
    scroll.heightAnchor.constraint(equalToConstant:76).isActive = true
    form.addArrangedSubview(scroll)
    description = text
  }
  alert.accessoryView = form
  let glass = ManjianGlassButtons([cancel])
  func present() {
    alert.beginSheetModal(for:window) { [glass] response in
      _ = glass
      guard response == .alertFirstButtonReturn else { result(nil); return }
      let title = name.stringValue.trimmingCharacters(in:.whitespacesAndNewlines)
      let id = popup.selectedItem?.representedObject as? String ?? ""
      if (mode == "edit" || id.isEmpty) && title.isEmpty {
        alert.informativeText = ManjianLocale.text("请输入系列名称。", "シリーズ名を入力してください。")
        present()
        return
      }
      result(["name":title,"id":id,"author":author?.stringValue ?? "","description":description?.string ?? ""])
    }
  }
  present()
}

private final class ManjianBorderedScrollView: NSScrollView {
  override func viewDidChangeEffectiveAppearance() {
    super.viewDidChangeEffectiveAppearance()
    effectiveAppearance.performAsCurrentDrawingAppearance {
      layer?.borderColor = NSColor.separatorColor.cgColor
    }
  }
}

// A document-attached editor: native text editing, keyboard commands and buttons.
private final class ManjianNoteEditor: NSObject, NSTextViewDelegate {
  let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 520, height: 390),
                      styleMask: [.titled, .resizable], backing: .buffered, defer: false)
  let text = NSTextView()
  private let save = NSButton()
  private var glassButtons: ManjianGlassButtons?

  init(title: String, page: Int) {
    super.init()
    panel.minSize = NSSize(width: 480, height: 350)
    panel.title = ManjianLocale.text("添加笔记", "ノートを追加")
    panel.titleVisibility = .hidden
    panel.titlebarAppearsTransparent = true
    panel.isReleasedWhenClosed = false
    let root = NSView()
    panel.contentView = root
    func label(_ value: String, size: CGFloat, weight: NSFont.Weight, color: NSColor) -> NSTextField {
      let field = NSTextField(labelWithString: value)
      field.font = .systemFont(ofSize: size, weight: weight)
      field.textColor = color
      field.lineBreakMode = .byTruncatingTail
      field.translatesAutoresizingMaskIntoConstraints = false
      root.addSubview(field)
      return field
    }
    let heading = label(ManjianLocale.text("添加笔记", "ノートを追加"), size: 18, weight: .semibold, color: .labelColor)
    let context = label(ManjianLocale.text("\(title) · 第 \(page) 页", "\(title) ・ \(page) ページ"), size: 12, weight: .regular, color: .secondaryLabelColor)
    let hint = label(ManjianLocale.text("记录对选中区域的想法", "選択した箇所へのメモを記録"), size: 12, weight: .regular, color: .secondaryLabelColor)
    let shortcut = label(ManjianLocale.text("⌘Return 保存", "⌘Return で保存"), size: 11, weight: .regular, color: .tertiaryLabelColor)
    let scroll = ManjianBorderedScrollView()
    scroll.translatesAutoresizingMaskIntoConstraints = false
    scroll.hasVerticalScroller = true
    scroll.autohidesScrollers = true
    scroll.drawsBackground = true
    scroll.backgroundColor = .textBackgroundColor
    scroll.wantsLayer = true
    scroll.layer?.cornerRadius = 10
    scroll.layer?.borderWidth = 0.5
    scroll.layer?.borderColor = NSColor.separatorColor.cgColor
    text.isRichText = false
    text.isAutomaticQuoteSubstitutionEnabled = false
    text.font = .systemFont(ofSize: 14)
    text.textColor = .textColor
    text.backgroundColor = .textBackgroundColor
    text.textContainerInset = NSSize(width: 12, height: 12)
    text.isVerticallyResizable = true
    text.isHorizontallyResizable = false
    text.autoresizingMask = [.width]
    text.textContainer?.widthTracksTextView = true
    text.textContainer?.containerSize = NSSize(width: 408, height: CGFloat.greatestFiniteMagnitude)
    text.frame = NSRect(x: 0, y: 0, width: 432, height: 170)
    text.delegate = self
    text.setAccessibilityLabel(ManjianLocale.text("笔记内容", "ノート内容"))
    scroll.documentView = text
    root.addSubview(scroll)
    func button(_ title: String, action: Selector) -> NSButton {
      let button = NSButton(title: title, target: self, action: action)
      button.bezelStyle = .rounded
      button.translatesAutoresizingMaskIntoConstraints = false
      root.addSubview(button)
      return button
    }
    let cancel = button(ManjianLocale.text("取消", "キャンセル"), action: #selector(cancelNote))
    cancel.keyEquivalent = "\u{1b}"
    save.title = ManjianLocale.text("保存笔记", "ノートを保存")
    save.target = self
    save.action = #selector(saveNote)
    save.bezelStyle = .rounded
    save.keyEquivalent = "\r"
    save.keyEquivalentModifierMask = [.command]
    save.isEnabled = false
    save.translatesAutoresizingMaskIntoConstraints = false
    root.addSubview(save)
    glassButtons = ManjianGlassButtons([cancel, save])
    NSLayoutConstraint.activate([
      heading.topAnchor.constraint(equalTo: root.topAnchor, constant: 22),
      heading.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 24),
      context.topAnchor.constraint(equalTo: heading.bottomAnchor, constant: 6),
      context.leadingAnchor.constraint(equalTo: heading.leadingAnchor),
      context.trailingAnchor.constraint(lessThanOrEqualTo: root.trailingAnchor, constant: -24),
      hint.topAnchor.constraint(equalTo: context.bottomAnchor, constant: 18),
      hint.leadingAnchor.constraint(equalTo: heading.leadingAnchor),
      scroll.topAnchor.constraint(equalTo: hint.bottomAnchor, constant: 8),
      scroll.leadingAnchor.constraint(equalTo: heading.leadingAnchor),
      scroll.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -24),
      scroll.bottomAnchor.constraint(equalTo: save.topAnchor, constant: -18),
      save.trailingAnchor.constraint(equalTo: scroll.trailingAnchor),
      save.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -20),
      cancel.trailingAnchor.constraint(equalTo: save.leadingAnchor, constant: -8),
      cancel.centerYAnchor.constraint(equalTo: save.centerYAnchor),
      shortcut.leadingAnchor.constraint(equalTo: heading.leadingAnchor),
      shortcut.centerYAnchor.constraint(equalTo: save.centerYAnchor),
    ])
  }
  func textDidChange(_ notification: Notification) {
    save.isEnabled = !text.string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
  }
  func textView(_ textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
    if commandSelector == #selector(NSResponder.cancelOperation(_:)) { cancelNote(); return true }
    return false
  }
  @objc private func cancelNote() { panel.sheetParent?.endSheet(panel, returnCode: .cancel) }
  @objc private func saveNote() {
    guard !text.string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
    panel.sheetParent?.endSheet(panel, returnCode: .OK)
  }
}


private final class ManjianTagTokenCompletions: NSObject, NSTokenFieldDelegate {
  let suggestions: [String]
  init(suggestions: [String]) { self.suggestions = suggestions }

  func tokenField(_ tokenField: NSTokenField, completionsForSubstring substring: String,
                  indexOfToken tokenIndex: Int, indexOfSelectedItem selectedIndex: UnsafeMutablePointer<Int>?) -> [Any]? {
    selectedIndex?.pointee = -1
    let selected = tokenField.objectValue as? [String] ?? []
    return Array(suggestions.filter {
      !selected.contains($0) && $0.localizedCaseInsensitiveContains(substring)
    }.prefix(12))
  }
}

private final class ManjianFormSecondaryAction: NSObject {
  weak var parent: NSWindow?
  weak var alert: NSAlert?

  @objc func selectSecondary() {
    guard let parent, let alert, parent.attachedSheet === alert.window else { return }
    parent.endSheet(alert.window, returnCode: .alertThirdButtonReturn)
  }
}

/// Native AppKit sheets keep system typography, focus, menus and button behavior.
private func showManjianForm(window: NSWindow, args: [String:Any], result: @escaping FlutterResult) {
  let alert = NSAlert()
  let fields = args["fields"] as? [[String:Any]] ?? []
  let inlineTitle = args["inlineTitle"] as? Bool == true && !fields.isEmpty
  let title = args["title"] as? String ?? ""
  alert.messageText = inlineTitle ? "" : title
  let message = args["message"] as? String ?? ""
  alert.informativeText = message
  let submit = alert.addButton(withTitle: args["submit"] as? String ?? ManjianLocale.text("保存", "保存"))
  let cancel = alert.addButton(withTitle: ManjianLocale.text("取消", "キャンセル"))
  let secondary = (args["secondaryAction"] as? String).map { _ in ManjianFormSecondaryAction() }
  secondary?.parent = window
  secondary?.alert = alert
  let destructive = args["destructive"] as? Bool == true
  submit.keyEquivalent = destructive ? "" : "\r"
  cancel.keyEquivalent = "\u{1b}"
  if inlineTitle {
    submit.font = .systemFont(ofSize: 13, weight: .semibold)
    cancel.font = .systemFont(ofSize: 13, weight: .medium)
  }
  if #available(macOS 11.0, *), destructive {
    submit.hasDestructiveAction = true
  }
  if destructive {
    alert.window.defaultButtonCell = cancel.cell as? NSButtonCell
  }
  let glass = ManjianGlassButtons([cancel])
  var readers: [String: () -> String] = [:]
  var fieldResponders: [String: NSView] = [:]
  var firstResponder: NSView?
  if !fields.isEmpty || secondary != nil {
    let form = NSStackView()
    form.orientation = .vertical
    form.alignment = .leading
    form.spacing = 7
    var height: CGFloat = 0
    if inlineTitle {
      let heading = NSTextField(labelWithString: title)
      heading.font = .systemFont(ofSize: 18, weight: .semibold)
      form.addArrangedSubview(heading)
      form.setCustomSpacing(18, after: heading)
      height += 42
    }
    for field in fields {
      guard let id = field["id"] as? String else { continue }
      let label = NSTextField(labelWithString: field["label"] as? String ?? "")
      label.font = .systemFont(ofSize: inlineTitle ? 13 : 12)
      label.textColor = .secondaryLabelColor
      form.addArrangedSubview(label)
      height += 24
      let value = field["value"] as? String ?? ""
      if let options = field["options"] as? [[String:String]] {
        let popup = NSPopUpButton(frame: .zero, pullsDown: false)
        for option in options {
          let entry = NSMenuItem(title: option["label"] ?? "", action: nil, keyEquivalent: "")
          entry.representedObject = option["value"] ?? ""
          popup.menu?.addItem(entry)
        }
        if let index = options.firstIndex(where: { $0["value"] == value }) { popup.selectItem(at: index) }
        popup.widthAnchor.constraint(equalToConstant: 360).isActive = true
        form.addArrangedSubview(popup)
        readers[id] = { popup.selectedItem?.representedObject as? String ?? "" }
        fieldResponders[id] = popup
        firstResponder = firstResponder ?? popup
        height += 36
      } else if field["type"] as? String == "tags" {
        let input = NSTokenField(frame: .zero)
        input.font = .systemFont(ofSize: 13)
        input.tokenStyle = .rounded
        input.tokenizingCharacterSet = CharacterSet(charactersIn: ",，\n")
        input.objectValue = value.components(separatedBy: input.tokenizingCharacterSet)
          .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        input.placeholderString = field["placeholder"] as? String
        input.setAccessibilityLabel(field["label"] as? String)
        input.cell?.wraps = true
        input.widthAnchor.constraint(equalToConstant: 360).isActive = true
        input.heightAnchor.constraint(equalToConstant: 54).isActive = true
        let completions = ManjianTagTokenCompletions(suggestions: field["suggestions"] as? [String] ?? [])
        input.delegate = completions
        form.addArrangedSubview(input)
        readers[id] = { [completions] in
          withExtendedLifetime(completions) {
            (input.objectValue as? [String])?.joined(separator: ", ") ?? input.stringValue
          }
        }
        firstResponder = firstResponder ?? input
        fieldResponders[id] = input
        height += 64
      } else if field["multiline"] as? Bool == true {
        let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 360, height: 130))
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.borderType = .bezelBorder
        let text = NSTextView(frame: scroll.contentView.bounds)
        text.isRichText = false
        text.font = .systemFont(ofSize: 13)
        text.string = value
        text.textContainerInset = NSSize(width: 8, height: 8)
        text.isVerticallyResizable = true
        text.isHorizontallyResizable = false
        text.autoresizingMask = [.width]
        text.textContainer?.widthTracksTextView = true
        text.setAccessibilityLabel(field["label"] as? String)
        scroll.documentView = text
        scroll.widthAnchor.constraint(equalToConstant: 360).isActive = true
        scroll.heightAnchor.constraint(equalToConstant: 130).isActive = true
        form.addArrangedSubview(scroll)
        readers[id] = { text.string }
        firstResponder = firstResponder ?? text
        fieldResponders[id] = text
        height += 140
      } else {
        let input = NSTextField(string: value)
        input.font = .systemFont(ofSize: 13)
        input.placeholderString = field["placeholder"] as? String
        input.setAccessibilityLabel(field["label"] as? String)
        input.widthAnchor.constraint(equalToConstant: 360).isActive = true
        form.addArrangedSubview(input)
        readers[id] = { input.stringValue }
        firstResponder = firstResponder ?? input
        fieldResponders[id] = input
        height += 34
      }
      if let help = field["help"] as? String, !help.isEmpty {
        let hint = NSTextField(wrappingLabelWithString: help)
        hint.font = .systemFont(ofSize: 11)
        hint.textColor = .secondaryLabelColor
        hint.preferredMaxLayoutWidth = 360
        hint.widthAnchor.constraint(equalToConstant: 360).isActive = true
        form.addArrangedSubview(hint)
        height += hint.fittingSize.height + 7
      }
      form.setCustomSpacing(14, after: form.arrangedSubviews.last!)
    }
    if let secondary, let label = args["secondaryAction"] as? String {
      let button = NSButton(title: label, target: secondary,
                            action: #selector(ManjianFormSecondaryAction.selectSecondary))
      button.bezelStyle = .inline
      button.font = .systemFont(ofSize: 12)
      form.addArrangedSubview(button)
      height += button.fittingSize.height + 12
    }
    form.frame = NSRect(x: 0, y: 0, width: 360, height: height)
    alert.accessoryView = form
  }
  func present(focus: NSView?) {
    alert.beginSheetModal(for: window) { [glass] response in
      _ = glass
      if secondary != nil, response == .alertThirdButtonReturn {
        result(["_secondary": true])
        return
      }
      guard response == .alertFirstButtonReturn else { result(nil); return }
      // Commit a token still being edited before reading the represented tags.
      alert.window.makeFirstResponder(nil)
      let values = readers.mapValues { $0().trimmingCharacters(in: .whitespacesAndNewlines) }
      for field in fields {
        guard let id = field["id"] as? String else { continue }
        if let maximum = field["maxLength"] as? Int, (values[id] ?? "").count > maximum {
          let name = field["label"] as? String ?? ManjianLocale.text("内容", "内容")
          alert.informativeText = ManjianLocale.text("\(name)最多 \(maximum) 个字符。", "\(name)は最大 \(maximum) 文字までです。")
          present(focus: fieldResponders[id])
          return
        }
        if field["positiveInteger"] as? Bool == true, (Int(values[id] ?? "") ?? 0) < 1 {
          alert.informativeText = ManjianLocale.text("请输入大于零的页数。", "1 以上のページ番号を入力してください。")
          present(focus: fieldResponders[id])
          return
        }
        let conditional = field["requiredWhen"] as? String
        let required = field["required"] as? Bool == true ||
          conditional.map { values[$0] == "" } == true
        if required && (values[id] ?? "").isEmpty {
          let name = field["label"] as? String ?? ManjianLocale.text("必填项", "必須項目")
          alert.informativeText = ManjianLocale.text("请填写\(name)。", "\(name)を入力してください。")
          present(focus: fieldResponders[id])
          return
        }
      }
      result(values)
    }
    if let focus { alert.window.makeFirstResponder(focus) }
  }
  present(focus: firstResponder)
}


private final class ManjianPanelStack: NSStackView {
  override var isFlipped: Bool { true }
}

private final class ManjianPanelDocument: NSView {
  override var isFlipped: Bool { true }
}

private final class ManjianNavigatorTable: NSTableView {
  var activateRow: ((Int) -> Void)?

  override func keyDown(with event: NSEvent) {
    if (event.charactersIgnoringModifiers == "\r" || event.charactersIgnoringModifiers == "\u{3}"),
       selectedRow >= 0 {
      activateRow?(selectedRow)
    } else {
      super.keyDown(with: event)
    }
  }
}

private final class ManjianReaderNavigator: NSView, NSTableViewDataSource, NSTableViewDelegate {
  private struct Destination {
    let title: String
    let detail: String
    let action: String
    let isCurrentChapter: Bool
  }
  private struct NoteScope {
    let label: String
    let emptyLabel: String
    let destinations: [Destination]
  }

  private let pageCount: Int
  private let currentPage: Int
  private var chapters: [Destination]
  private var chaptersStatus: String?
  private var retryChaptersAction: String?
  private let noteScopes: [NoteScope]
  private let bookmarks: [Destination]
  private let jump: (String) -> Void
  private let sendAction: (String) -> Void
  private let sections = NSSegmentedControl(
    labels: [ManjianLocale.text("目录", "目次"), ManjianLocale.text("笔记", "ノート"), ManjianLocale.text("页面", "ページ")],
    trackingMode: .selectOne, target: nil, action: nil)
  private let scopes = NSSegmentedControl(labels: [], trackingMode: .selectOne,
                                          target: nil, action: nil)
  private let table = ManjianNavigatorTable()
  private let emptySection = NSTextField(labelWithString: "")
  private let chapterStatusLabel = NSTextField(labelWithString: "")
  private let chapterRetryButton = NSButton()
  private let chapterStatus = NSStackView()
  private let pageField = NSTextField()
  private let pageHint = NSTextField(labelWithString: "")
  private let pageJump = NSStackView()
  private let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("destination"))

  var initialFocus: NSView { table }

  private static func chapterDestinations(_ rows: Any?, pageCount: Int) -> [Destination] {
    (rows as? [[String: Any]] ?? []).compactMap { item in
      guard let title = item["title"] as? String, let page = item["page"] as? Int,
            page >= 0, page < pageCount else { return nil }
      return Destination(
        title: title, detail: ManjianLocale.text("第 \(page + 1) 页", "\(page + 1) ページ"), action: String(page),
        isCurrentChapter: item["selected"] as? Bool == true)
    }
  }

  func updateChapters(_ payload: [String: Any]) {
    chapters = Self.chapterDestinations(payload["chapters"], pageCount: pageCount)
    chaptersStatus = payload["chaptersStatus"] as? String
    retryChaptersAction = payload["retryChaptersAction"] as? String
    sections.setLabel(ManjianLocale.text("目录 \(chapters.count)", "目次 \(chapters.count)"), forSegment: 0)
    if sections.selectedSegment == 0 { changeSection() }
  }

  init(_ payload: [String: Any], jump: @escaping (String) -> Void,
       sendAction: @escaping (String) -> Void) {
    let count = payload["pageCount"] as? Int ?? 0
    func savedDestinations(_ rows: Any?) -> [Destination] {
      (rows as? [[String: Any]] ?? []).compactMap { item in
        guard let title = item["title"] as? String, let detail = item["detail"] as? String,
              let action = item["action"] as? String, !action.isEmpty else { return nil }
        return Destination(title: title, detail: detail, action: action, isCurrentChapter: false)
      }
    }
    pageCount = count
    currentPage = payload["currentPage"] as? Int ?? 0
    chapters = Self.chapterDestinations(payload["chapters"], pageCount: count)
    chaptersStatus = payload["chaptersStatus"] as? String
    retryChaptersAction = payload["retryChaptersAction"] as? String
    let notes = savedDestinations(payload["notes"])
    bookmarks = savedDestinations(payload["bookmarks"])
    let scopedNotes = (payload["noteScopes"] as? [[String: Any]] ?? []).compactMap { scope -> NoteScope? in
      guard let label = scope["label"] as? String,
            let empty = scope["emptyLabel"] as? String else { return nil }
      return NoteScope(label: label, emptyLabel: empty, destinations: savedDestinations(scope["items"]))
    }
    noteScopes = scopedNotes.isEmpty
      ? [NoteScope(label: ManjianLocale.text("全系列", "シリーズ全体"), emptyLabel: ManjianLocale.text("这个系列还没有笔记", "このシリーズにはまだノートがありません"), destinations: notes)]
      : scopedNotes
    self.jump = jump
    self.sendAction = sendAction
    super.init(frame: .zero)

    sections.selectedSegment = 0
    sections.target = self
    sections.action = #selector(changeSection)
    sections.segmentStyle = .automatic
    sections.controlSize = .large
    sections.segmentDistribution = .fillEqually
    sections.setAccessibilityLabel(ManjianLocale.text("阅读导航", "閲覧ナビゲーション"))
    sections.setLabel(ManjianLocale.text("目录 \(chapters.count)", "目次 \(chapters.count)"), forSegment: 0)
    sections.setLabel(ManjianLocale.text("笔记 \(noteScopes.last?.destinations.count ?? notes.count)", "ノート \(noteScopes.last?.destinations.count ?? notes.count)"), forSegment: 1)
    scopes.segmentCount = noteScopes.count
    for (index, scope) in noteScopes.enumerated() {
      scopes.setLabel(scope.label, forSegment: index)
    }
    let initialScope = payload["initialNoteScope"] as? Int ?? 0
    scopes.selectedSegment = noteScopes.indices.contains(initialScope) ? initialScope : 0
    scopes.target = self
    scopes.action = #selector(changeSection)
    scopes.segmentStyle = .automatic
    scopes.controlSize = .regular
    scopes.segmentDistribution = .fillEqually
    scopes.setAccessibilityLabel(ManjianLocale.text("笔记范围", "ノートの範囲"))
    table.addTableColumn(column)
    table.headerView = nil
    table.autoresizingMask = [.width]
    table.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
    table.style = .inset
    table.backgroundColor = .clear
    table.rowHeight = 32
    table.intercellSpacing = NSSize(width: 0, height: 0)
    table.gridStyleMask = .solidHorizontalGridLineMask
    table.gridColor = .separatorColor
    table.delegate = self
    table.dataSource = self
    table.target = self
    table.action = #selector(clickRow)
    table.activateRow = { [weak self] row in self?.openRow(row) }

    let scroll = NSScrollView()
    scroll.documentView = table
    scroll.hasVerticalScroller = true
    scroll.autohidesScrollers = true
    scroll.borderType = .noBorder
    scroll.drawsBackground = false
    emptySection.textColor = .secondaryLabelColor
    chapterStatusLabel.textColor = .secondaryLabelColor
    chapterRetryButton.title = ManjianLocale.text("重试目录", "目次を再読み込み")
    chapterRetryButton.bezelStyle = .rounded
    chapterRetryButton.target = self
    chapterRetryButton.action = #selector(retryChapters)
    chapterStatus.orientation = .horizontal
    chapterStatus.alignment = .centerY
    chapterStatus.spacing = 8
    chapterStatus.addArrangedSubview(chapterStatusLabel)
    chapterStatus.addArrangedSubview(chapterRetryButton)
    pageField.stringValue = "\(currentPage + 1)"
    pageField.setAccessibilityLabel(ManjianLocale.text("跳转页码", "移動先ページ"))
    pageField.target = self
    pageField.action = #selector(jumpToPage)
    pageHint.stringValue = "/ \(pageCount)"
    pageHint.textColor = .secondaryLabelColor
    let button = NSButton(title: ManjianLocale.text("跳转", "移動"), target: self, action: #selector(jumpToPage))
    button.bezelStyle = .rounded
    pageJump.orientation = .horizontal
    pageJump.alignment = .centerY
    pageJump.spacing = 8
    [pageField, pageHint, button].forEach { pageJump.addArrangedSubview($0) }

    let content = NSStackView(views: [sections, scopes, pageJump, chapterStatus, scroll])
    content.orientation = .vertical
    content.alignment = .centerX
    content.spacing = 12
    content.translatesAutoresizingMaskIntoConstraints = false
    emptySection.translatesAutoresizingMaskIntoConstraints = false
    addSubview(content)
    addSubview(emptySection)
    NSLayoutConstraint.activate([
      content.leadingAnchor.constraint(equalTo: leadingAnchor),
      content.trailingAnchor.constraint(equalTo: trailingAnchor),
      content.topAnchor.constraint(equalTo: topAnchor),
      content.bottomAnchor.constraint(equalTo: bottomAnchor),
      sections.widthAnchor.constraint(equalToConstant: 240),
      scopes.widthAnchor.constraint(equalToConstant: 300),
      scroll.widthAnchor.constraint(equalTo: content.widthAnchor),
      pageField.widthAnchor.constraint(equalToConstant: 60),
      emptySection.centerXAnchor.constraint(equalTo: scroll.centerXAnchor),
      emptySection.centerYAnchor.constraint(equalTo: scroll.centerYAnchor),
    ])
    changeSection()
  }

  required init?(coder: NSCoder) { nil }

  private var showingPages: Bool { sections.selectedSegment == 2 }
  private var activeNoteScope: NoteScope {
    noteScopes[noteScopes.indices.contains(scopes.selectedSegment) ? scopes.selectedSegment : 0]
  }
  private var destinations: [Destination] {
    switch sections.selectedSegment {
    case 1: activeNoteScope.destinations
    case 2: bookmarks
    default: chapters
    }
  }

  func numberOfRows(in tableView: NSTableView) -> Int {
    destinations.count
  }

  func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
    let destination = destinations[row]
    let cell = NSTableCellView()
    let title = NSTextField(labelWithString: destination.title)
    title.translatesAutoresizingMaskIntoConstraints = false
    title.lineBreakMode = .byTruncatingTail
    title.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    title.toolTip = destination.title
    cell.textField = title
    let details = NSTextField(labelWithString: destination.detail)
    details.translatesAutoresizingMaskIntoConstraints = false
    details.textColor = .secondaryLabelColor
    details.font = .monospacedDigitSystemFont(ofSize: NSFont.smallSystemFontSize, weight: .regular)
    details.lineBreakMode = .byTruncatingHead
    details.toolTip = destination.detail
    cell.addSubview(title)
    cell.addSubview(details)
    NSLayoutConstraint.activate([
      title.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 10),
      title.trailingAnchor.constraint(lessThanOrEqualTo: details.leadingAnchor, constant: -12),
      title.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
      details.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -10),
      details.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
    ])
    return cell
  }

  @objc private func changeSection() {
    pageJump.isHidden = !showingPages
    scopes.isHidden = sections.selectedSegment != 1 || noteScopes.count == 1
    chapterStatusLabel.stringValue = chaptersStatus ?? ""
    chapterRetryButton.isHidden = retryChaptersAction == nil
    chapterRetryButton.isEnabled = retryChaptersAction != nil
    chapterStatus.isHidden = sections.selectedSegment != 0 || chaptersStatus == nil
      || (chapters.isEmpty && retryChaptersAction == nil)
    switch sections.selectedSegment {
    case 1: emptySection.stringValue = activeNoteScope.emptyLabel
    case 2: emptySection.stringValue = ManjianLocale.text("这个系列还没有页面书签", "このシリーズにはまだしおりがありません")
    default: emptySection.stringValue = chaptersStatus ?? ManjianLocale.text("此卷没有可用的章节目录", "この巻には利用可能な目次がありません")
    }
    emptySection.isHidden = !destinations.isEmpty || !chapterStatus.isHidden
    let label: String? = sections.selectedSegment == 1 ? activeNoteScope.label
      : showingPages ? ManjianLocale.text("页面书签", "しおり") : sections.label(forSegment: sections.selectedSegment)
    table.setAccessibilityLabel(label)
    table.reloadData()
    let row = destinations.firstIndex { $0.isCurrentChapter }
    if let row, (0..<table.numberOfRows).contains(row) {
      table.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
      table.scrollRowToVisible(row)
    } else {
      table.deselectAll(nil)
      if table.numberOfRows > 0 { table.scrollRowToVisible(0) }
    }
  }

  @objc private func clickRow() { openRow(table.clickedRow) }

  @objc private func retryChapters() {
    guard let retryChaptersAction else { return }
    chapterRetryButton.isEnabled = false
    sendAction(retryChaptersAction)
  }

  private func openRow(_ row: Int) {
    guard (0..<table.numberOfRows).contains(row) else { return }
    jump(destinations[row].action)
  }

  @objc private func jumpToPage() {
    guard let page = Int(pageField.stringValue.trimmingCharacters(in: .whitespaces)),
          page >= 1, page <= pageCount else {
      pageHint.stringValue = ManjianLocale.text("请输入 1–\(pageCount)", "1–\(pageCount) を入力")
      pageHint.textColor = .systemRed
      pageField.selectText(nil)
      return
    }
    jump(String(page - 1))
  }
}

private final class ManjianLivePanel: NSObject {
  let window = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 500, height: 560),
                       styleMask: [.titled, .resizable], backing: .buffered, defer: false)
  private let stack = ManjianPanelStack()
  private let document = ManjianPanelDocument()
  private let scroll = NSScrollView()
  private let channel: FlutterMethodChannel
  private let done = NSButton()
  private let navigatorEditorialDestination: String?
  private var readerNavigator: ManjianReaderNavigator?
  private var doneGlass: ManjianGlassButtons?
  private var glassAppearanceObserver: NSObjectProtocol?
  private var outsideClickMonitor: Any?
  private var providerTabs: NSSegmentedControl?
  private var providerValues: [String] = []
  var resultValue: String?
  private var fittedHeight: CGFloat?
  private var sizedProvider: String?
  private var sizedForDraft = false
  private var fields = [String: NSTextField]()
  private var draftKey: String?
  private let horizontalInset: CGFloat = 24
  private let documentBottomInset: CGFloat = 12

  init(title: String, channel: FlutterMethodChannel, closeLabel: String?, navigator: [String: Any]?,
       providerTabs: [String: Any]?, glassBackground: Bool) {
    self.channel = channel
    navigatorEditorialDestination = navigator?["editorialAction"] as? String
    super.init()
    window.title = title
    window.minSize = NSSize(width: 420, height: 260)
    window.isReleasedWhenClosed = false
    let root = NSView()
    window.contentView = root
    var contentLayoutTop = root.topAnchor
    if #available(macOS 26.0, *), glassBackground {
      installGlassBackground(in: root)
      contentLayoutTop = (window.contentLayoutGuide as? NSLayoutGuide)?.topAnchor ?? root.topAnchor
    }
    let content: NSView
    if let navigator {
      let readerNavigator = ManjianReaderNavigator(navigator, jump: { [weak self] destination in
        self?.finish(destination)
      }, sendAction: { [weak self] action in
        self?.send(action, NSNull())
      })
      self.readerNavigator = readerNavigator
      content = readerNavigator
      window.setContentSize(NSSize(width: 500, height: 394))
    } else {
      scroll.hasVerticalScroller = true
      scroll.autohidesScrollers = true
      scroll.drawsBackground = false
      stack.orientation = .vertical
      stack.alignment = .leading
      stack.spacing = 12
      stack.translatesAutoresizingMaskIntoConstraints = false
      document.translatesAutoresizingMaskIntoConstraints = false
      scroll.documentView = document
      document.addSubview(stack)
      NSLayoutConstraint.activate([
        document.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor),
        stack.leadingAnchor.constraint(equalTo: document.leadingAnchor),
        stack.trailingAnchor.constraint(equalTo: document.trailingAnchor),
        stack.topAnchor.constraint(equalTo: document.topAnchor),
        stack.bottomAnchor.constraint(equalTo: document.bottomAnchor, constant: -documentBottomInset),
      ])
      content = scroll
    }
    content.translatesAutoresizingMaskIntoConstraints = false
    root.addSubview(content)
    let contentTop: NSLayoutConstraint
    if let providerTabs,
       let options = providerTabs["options"] as? [[String: String]], !options.isEmpty {
      let tabs = NSSegmentedControl(labels: options.map { $0["label"] ?? "" },
                                    trackingMode: .selectOne, target: self,
                                    action: #selector(providerAction(_:)))
      tabs.identifier = NSUserInterfaceItemIdentifier(providerTabs["id"] as? String ?? "")
      tabs.setAccessibilityLabel(providerTabs["label"] as? String)
      tabs.segmentStyle = .rounded
      tabs.controlSize = .large
      providerValues = options.map { $0["value"] ?? "" }
      for (index, provider) in providerValues.enumerated() {
        tabs.setImage(ManjianCloudProviderMark.image(for: provider, size: 18), forSegment: index)
        tabs.setImageScaling(.scaleNone, forSegment: index)
      }
      tabs.translatesAutoresizingMaskIntoConstraints = false
      root.addSubview(tabs)
      ManjianGlassPlate.place(in: root, firstControl: tabs, lastControl: tabs)
      NSLayoutConstraint.activate([
        tabs.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: horizontalInset),
        tabs.trailingAnchor.constraint(lessThanOrEqualTo: root.trailingAnchor, constant: -horizontalInset),
        tabs.topAnchor.constraint(equalTo: contentLayoutTop, constant: 18),
      ])
      self.providerTabs = tabs
      contentTop = content.topAnchor.constraint(equalTo: tabs.bottomAnchor, constant: 16)
      let minimumWidth = max(420, ceil(tabs.fittingSize.width) + 2 * horizontalInset)
      window.minSize = NSSize(width: minimumWidth, height: 260)
      window.setContentSize(NSSize(width: max(568, minimumWidth), height: 560))
    } else {
      contentTop = content.topAnchor.constraint(equalTo: contentLayoutTop, constant: 20)
    }
    if let readerNavigator = content as? ManjianReaderNavigator {
      window.initialFirstResponder = readerNavigator.initialFocus
    }
    done.title = closeLabel ?? ManjianLocale.text("完成", "完了")
    done.bezelStyle = .rounded
    done.target = self
    done.action = #selector(closePanel)
    done.keyEquivalent = "\u{1b}"
    done.translatesAutoresizingMaskIntoConstraints = false
    root.addSubview(done)
    if navigatorEditorialDestination != nil {
      let editorial = NSButton(title: ManjianLocale.text("章节与资料…", "目次とメタデータ…"), target: self,
                               action: #selector(openNavigatorEditorial))
      editorial.bezelStyle = .rounded
      editorial.translatesAutoresizingMaskIntoConstraints = false
      root.addSubview(editorial)
      NSLayoutConstraint.activate([
        editorial.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: horizontalInset),
        editorial.centerYAnchor.constraint(equalTo: done.centerYAnchor),
      ])
    }
    if navigator == nil, self.providerTabs == nil {
      doneGlass = ManjianGlassButtons([done])
    }
    NSLayoutConstraint.activate([
      contentTop,
      content.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: horizontalInset),
      content.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -horizontalInset),
      content.bottomAnchor.constraint(equalTo: done.topAnchor, constant: -18),
      done.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -horizontalInset),
      done.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -18),
    ])
  }

  deinit {
    stopOutsideClickMonitor()
    if let glassAppearanceObserver {
      NotificationCenter.default.removeObserver(glassAppearanceObserver)
    }
  }

  func present(asSheetOf parent: NSWindow, dismissOnOutsideClick: Bool,
               completion: @escaping () -> Void) {
    if dismissOnOutsideClick {
      outsideClickMonitor = NSEvent.addLocalMonitorForEvents(
        matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]
      ) { [weak self] event in
        guard let self, self.done.isEnabled, self.window.sheetParent != nil,
              self.window.attachedSheet == nil, let target = event.window,
              target !== self.window, target.parent !== self.window,
              target.sheetParent !== self.window else { return event }
        self.finish(nil)
        return nil
      }
    }
    parent.beginSheet(window) { [weak self] _ in
      self?.stopOutsideClickMonitor()
      completion()
    }
  }

  private func stopOutsideClickMonitor() {
    guard let outsideClickMonitor else { return }
    NSEvent.removeMonitor(outsideClickMonitor)
    self.outsideClickMonitor = nil
  }

  @available(macOS 26.0, *)
  private func installGlassBackground(in root: NSView) {
    let originalBackground = window.backgroundColor
    let originallyOpaque = window.isOpaque
    let originalTitlebarTransparency = window.titlebarAppearsTransparent
    let originalTitlebarSeparator = window.titlebarSeparatorStyle
    window.styleMask.insert(.fullSizeContentView)
    let plate = ManjianGlassPlate(radius: 22)
    plate.frame = root.bounds
    plate.autoresizingMask = [.width, .height]
    root.addSubview(plate, positioned: .below, relativeTo: nil)

    let refresh = { [weak window] in
      guard let window else { return }
      let glass = ManjianGlassPolicy.usesGlass
      window.backgroundColor = glass ? .clear : originalBackground
      window.isOpaque = glass ? false : originallyOpaque
      window.titlebarAppearsTransparent = glass || originalTitlebarTransparency
      window.titlebarSeparatorStyle = glass ? .none : originalTitlebarSeparator
      window.invalidateShadow()
    }
    glassAppearanceObserver = NotificationCenter.default.addObserver(
      forName: ManjianGlassPolicy.didChange, object: nil, queue: .main
    ) { _ in refresh() }
    refresh()
  }

  func render(_ items: [[String:Any]]) {
    if let readerNavigator {
      if let navigator = items.first, navigator["type"] as? String == "navigator" {
        readerNavigator.updateChapters(navigator)
      }
      return
    }
    var offset = scroll.contentView.bounds.origin
    let nextDraftKey = items.compactMap { $0["draftKey"] as? String }.first
    let draft = nextDraftKey != nil && nextDraftKey == draftKey
      ? fields.mapValues { $0.currentEditor()?.string ?? $0.stringValue } : [:]
    draftKey = nextDraftKey
    fields.removeAll()
    for view in stack.arrangedSubviews { stack.removeArrangedSubview(view); view.removeFromSuperview() }
    for item in items {
      let kind = item["type"] as? String ?? "text"
      let title = item["label"] as? String ?? ""
      let id = item["id"] as? String ?? ""
      let enabled = item["enabled"] as? Bool ?? true
      let view: NSView
      if kind == "providerTabs" {
        providerTabs?.selectedSegment = providerValues.firstIndex(of: item["value"] as? String ?? "") ?? 0
        providerTabs?.isEnabled = enabled
        continue
      } else if kind == "review" {
        view = makeReviewCard(item, title: title)
      } else if kind == "account" {
        let card = NSStackView()
        card.orientation = .vertical
        card.alignment = .leading
        card.spacing = 8
        card.edgeInsets = NSEdgeInsets(top: 12, left: 12, bottom: 12, right: 12)
        card.translatesAutoresizingMaskIntoConstraints = false
        let identity = NSStackView()
        identity.orientation = .horizontal
        identity.alignment = .centerY
        identity.distribution = .fill
        identity.spacing = 12
        let avatar = NSImageView()
        if let provider = item["provider"] as? String {
          avatar.image = ManjianCloudProviderMark.image(for: provider, size: 32)
        } else {
          avatar.image = NSImage(systemSymbolName: "person.crop.circle.fill", accessibilityDescription: nil)
          avatar.contentTintColor = .secondaryLabelColor
        }
        avatar.imageScaling = .scaleProportionallyDown
        avatar.wantsLayer = true
        avatar.layer?.cornerRadius = 18
        avatar.layer?.masksToBounds = true
        avatar.widthAnchor.constraint(equalToConstant: 36).isActive = true
        avatar.heightAnchor.constraint(equalToConstant: 36).isActive = true
        if let raw = item["avatar"] as? String, let url = URL(string: raw), url.scheme == "https" {
          URLSession.shared.dataTask(with: url) { [weak avatar] data, _, _ in
            guard let data, data.count < 4_000_000, let image = NSImage(data: data) else { return }
            DispatchQueue.main.async { avatar?.image = image; avatar?.contentTintColor = nil }
          }.resume()
        }
        let details = NSStackView()
        details.orientation = .vertical
        details.alignment = .leading
        details.spacing = 3
        let name = NSTextField(wrappingLabelWithString: title)
        name.font = .systemFont(ofSize: 14, weight: .semibold)
        name.textColor = .labelColor
        name.isSelectable = true
        details.addArrangedSubview(name)
        for text in [item["subtitle"] as? String ?? "", item["status"] as? String ?? ""] where !text.isEmpty {
          let label = NSTextField(wrappingLabelWithString: text)
          label.font = .systemFont(ofSize: 12)
          label.textColor = .secondaryLabelColor
          label.isSelectable = true
          details.addArrangedSubview(label)
        }
        identity.addArrangedSubview(avatar)
        identity.addArrangedSubview(details)
        card.addArrangedSubview(identity)
        identity.widthAnchor.constraint(equalTo: card.widthAnchor, constant: -24).isActive = true
        if let buttons = item["buttons"] as? [[String: Any]], !buttons.isEmpty {
          let controls = makeButtonRow(buttons, extraInset: 24)
          if buttons.count <= 2 {
            controls.setContentCompressionResistancePriority(.required, for: .horizontal)
            identity.addArrangedSubview(NSView())
            identity.addArrangedSubview(controls)
          } else {
            card.addArrangedSubview(controls)
          }
        }
        // Keep semantic NSColors on the drawing view so the sheet's
        // appearance resolves them even when the app's appearance differs.
        let surface = NSBox()
        surface.boxType = .custom
        surface.titlePosition = .noTitle
        surface.borderWidth = 1
        surface.borderColor = .separatorColor
        surface.fillColor = .controlBackgroundColor
        surface.cornerRadius = 12
        surface.addSubview(card)
        NSLayoutConstraint.activate([
          card.leadingAnchor.constraint(equalTo: surface.leadingAnchor),
          card.trailingAnchor.constraint(equalTo: surface.trailingAnchor),
          card.topAnchor.constraint(equalTo: surface.topAnchor),
          card.bottomAnchor.constraint(equalTo: surface.bottomAnchor),
        ])
        view = surface
      } else if kind == "button" {
        view = makeButton(item)
      } else if kind == "buttonRow" {
        guard let buttons = item["buttons"] as? [[String: Any]], !buttons.isEmpty else { continue }
        view = makeButtonRow(buttons)
      } else if kind == "field" || kind == "secureField" {
        let row = NSStackView()
        row.orientation = .vertical
        row.alignment = .leading
        row.spacing = 5
        let label = NSTextField(labelWithString: title)
        label.font = .systemFont(ofSize: 12, weight: .medium)
        let field: NSTextField = kind == "secureField" ? NSSecureTextField() : NSTextField()
        field.stringValue = draft[id] ?? (item["value"] as? String ?? "")
        field.placeholderString = item["placeholder"] as? String
        field.isEnabled = enabled
        field.setAccessibilityLabel(title)
        field.translatesAutoresizingMaskIntoConstraints = false
        row.addArrangedSubview(label)
        row.addArrangedSubview(field)
        field.widthAnchor.constraint(equalTo: row.widthAnchor).isActive = true
        fields[id] = field
        view = row
      } else if kind == "toggle" {
        let button = NSButton(checkboxWithTitle: title, target: self, action: #selector(toggleAction(_:)))
        button.identifier = NSUserInterfaceItemIdentifier(id)
        button.state = item["value"] as? Bool == true ? .on : .off
        button.isEnabled = enabled
        view = button
      } else if kind == "choice" {
        let row = NSStackView()
        row.orientation = .horizontal
        row.alignment = .centerY
        row.distribution = .fill
        row.spacing = 12
        let label = NSTextField(labelWithString: title)
        label.setContentHuggingPriority(.required, for: .horizontal)
        label.setContentCompressionResistancePriority(.required, for: .horizontal)
        let popup = NSPopUpButton(frame: .zero, pullsDown: false)
        popup.setContentHuggingPriority(.defaultLow, for: .horizontal)
        popup.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        popup.cell?.lineBreakMode = .byTruncatingMiddle
        popup.widthAnchor.constraint(greaterThanOrEqualToConstant: 80).isActive = true
        for choice in item["options"] as? [[String:String]] ?? [] {
          let entry = NSMenuItem(title: choice["label"] ?? "", action: nil, keyEquivalent: "")
          entry.representedObject = choice["value"] ?? ""
          popup.menu?.addItem(entry)
          if choice["value"] == item["value"] as? String { popup.select(entry) }
        }
        popup.identifier = NSUserInterfaceItemIdentifier(id)
        popup.target = self
        popup.action = #selector(choiceAction(_:))
        popup.isEnabled = enabled
        row.addArrangedSubview(label)
        row.addArrangedSubview(popup)
        view = row
      } else if kind == "slider" {
        let slider = NSSlider(value: item["value"] as? Double ?? 1,
          minValue: item["min"] as? Double ?? 0, maxValue: item["max"] as? Double ?? 1,
          target: self, action: #selector(sliderAction(_:)))
        slider.identifier = NSUserInterfaceItemIdentifier(id)
        slider.isContinuous = false
        slider.isEnabled = enabled
        slider.setAccessibilityLabel(title)
        view = slider
      } else if kind == "image", let data = item["bytes"] as? FlutterStandardTypedData,
                let image = NSImage(data: data.data) {
        let imageView = NSImageView()
        imageView.image = image
        imageView.imageScaling = .scaleProportionallyUpOrDown
        imageView.heightAnchor.constraint(equalToConstant: 240).isActive = true
        imageView.setAccessibilityLabel(title)
        view = imageView
      } else {
        let label = NSTextField(wrappingLabelWithString: title)
        label.isSelectable = true
        label.font = .systemFont(ofSize: kind == "heading" ? 15 : 13,
          weight: kind == "heading" ? .semibold : .regular)
        label.textColor = kind == "heading" ? .labelColor : .secondaryLabelColor
        view = label
      }
      view.translatesAutoresizingMaskIntoConstraints = false
      stack.addArrangedSubview(view)
      if kind != "button" && kind != "toggle" {
        view.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
      }
    }
    done.isEnabled = !items.contains { $0["busy"] as? Bool == true }
    window.contentView?.layoutSubtreeIfNeeded()
    let provider = items.first(where: { $0["id"] as? String == "provider" })?["value"] as? String
    let hasDraft = nextDraftKey != nil
    let needsFit = fittedHeight == nil || provider != sizedProvider || hasDraft != sizedForDraft
    let contentSize = window.contentView?.bounds.size ?? NSSize(width: 500, height: 0)
    // Status text can push the draft buttons below the viewport. Grow a panel
    // that is still at its fitted height without undoing a manual resize.
    let canGrowDraft = hasDraft && fittedHeight.map { abs($0 - contentSize.height) < 1 } == true
    if needsFit {
      sizedProvider = provider
      sizedForDraft = hasDraft
      offset = .zero
    }
    if needsFit || canGrowDraft {
      let chrome = providerTabs.map { $0.fittingSize.height + 94 } ?? 80
      let titlebarInset = window.styleMask.contains(.fullSizeContentView)
        ? max(0, contentSize.height - window.contentLayoutRect.height) : 0
      let height = min(620, max(260, ceil(document.fittingSize.height + chrome + titlebarInset)))
      if needsFit || height > contentSize.height {
        window.setContentSize(NSSize(width: contentSize.width, height: height))
        window.contentView?.layoutSubtreeIfNeeded()
        fittedHeight = window.contentView?.bounds.height ?? height
      }
    }
    let clip = scroll.contentView
    let restored = clip.constrainBoundsRect(NSRect(origin: offset, size: clip.bounds.size))
    clip.scroll(to: restored.origin)
    scroll.reflectScrolledClipView(clip)
  }

  private func makeReviewCard(_ item: [String: Any], title: String) -> NSBox {
    let current = item["current"] as? Bool == true
    let surface = NSBox()
    surface.boxType = .custom
    surface.titlePosition = .noTitle
    surface.cornerRadius = 10
    surface.borderWidth = 1
    surface.borderColor = current ? .controlAccentColor : .separatorColor
    surface.fillColor = .controlBackgroundColor

    func label(_ text: String, heading: Bool) -> NSTextField {
      let field = NSTextField(wrappingLabelWithString: text)
      field.isSelectable = true
      field.maximumNumberOfLines = 0
      field.font = .systemFont(ofSize: 13, weight: heading ? .semibold : .regular)
      field.textColor = .labelColor
      field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
      field.setContentCompressionResistancePriority(.required, for: .vertical)
      return field
    }

    let header = NSStackView()
    header.orientation = .horizontal
    header.alignment = .centerY
    header.distribution = .fill
    header.spacing = 8
    header.translatesAutoresizingMaskIntoConstraints = false
    if current, let image = NSImage(systemSymbolName: "checkmark.circle.fill", accessibilityDescription: nil) {
      let mark = NSImageView(image: image)
      mark.contentTintColor = .controlAccentColor
      mark.setContentHuggingPriority(.required, for: .horizontal)
      header.addArrangedSubview(mark)
    }
    let heading = label(title, heading: true)
    heading.setContentHuggingPriority(.defaultLow, for: .horizontal)
    header.addArrangedSubview(heading)
    if let action = item["action"] as? String, !action.isEmpty,
       let id = item["id"] as? String, !id.isEmpty {
      let button = makeButton(["id": id, "label": action, "enabled": item["enabled"] as? Bool ?? true])
      button.setAccessibilityLabel("\(title) · \(action)")
      button.setContentHuggingPriority(.required, for: .horizontal)
      button.setContentCompressionResistancePriority(.required, for: .horizontal)
      header.addArrangedSubview(button)
    }
    surface.addSubview(header)
    let inset: CGFloat = 12
    NSLayoutConstraint.activate([
      header.leadingAnchor.constraint(equalTo: surface.leadingAnchor, constant: inset),
      header.trailingAnchor.constraint(equalTo: surface.trailingAnchor, constant: -inset),
      header.topAnchor.constraint(equalTo: surface.topAnchor, constant: 10),
    ])
    var bottom = header.bottomAnchor
    if let text = item["detail"] as? String, !text.isEmpty {
      // Give differences the full width even when the action label is long.
      let detail = label(text, heading: false)
      detail.translatesAutoresizingMaskIntoConstraints = false
      surface.addSubview(detail)
      NSLayoutConstraint.activate([
        detail.leadingAnchor.constraint(equalTo: header.leadingAnchor),
        detail.trailingAnchor.constraint(equalTo: header.trailingAnchor),
        detail.topAnchor.constraint(equalTo: header.bottomAnchor, constant: 6),
      ])
      bottom = detail.bottomAnchor
    }
    bottom.constraint(equalTo: surface.bottomAnchor, constant: -10).isActive = true
    return surface
  }

  private func makeButton(_ item: [String: Any]) -> NSButton {
    let button = NSButton(title: item["label"] as? String ?? "", target: self, action: #selector(buttonAction(_:)))
    button.bezelStyle = .rounded
    button.identifier = NSUserInterfaceItemIdentifier(item["id"] as? String ?? "")
    button.isEnabled = item["enabled"] as? Bool ?? true
    if item["submitFields"] as? Bool == true {
      button.tag = item["requestEmailCode"] as? Bool == true ? 2 : 1
    }
    if let symbol = item["symbol"] as? String {
      button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
      button.imagePosition = .imageLeading
    }
    if #available(macOS 11.0, *), item["destructive"] as? Bool == true { button.hasDestructiveAction = true }
    return button
  }

  private func makeButtonRow(_ items: [[String: Any]], extraInset: CGFloat = 0) -> NSStackView {
    let group = NSStackView()
    group.orientation = .vertical
    group.alignment = .leading
    group.spacing = 8

    // Keep rows valid at the sheet's minimum width, even with legacy scroll bars.
    let availableWidth = window.minSize.width - 2 * horizontalInset - extraInset -
      NSScroller.scrollerWidth(for: .regular, scrollerStyle: .legacy)
    let gap: CGFloat = 8
    var row: NSStackView?
    var usedWidth: CGFloat = 0
    for item in items {
      let button = makeButton(item)
      let width = min(ceil(button.fittingSize.width), availableWidth)
      if row == nil || usedWidth + gap + width > availableWidth {
        let next = NSStackView()
        next.orientation = .horizontal
        next.alignment = .centerY
        next.spacing = gap
        group.addArrangedSubview(next)
        row = next
        usedWidth = 0
      }
      button.cell?.lineBreakMode = .byTruncatingTail
      button.widthAnchor.constraint(lessThanOrEqualToConstant: availableWidth).isActive = true
      row?.addArrangedSubview(button)
      usedWidth += (usedWidth == 0 ? 0 : gap) + width
    }
    return group
  }
  func finish(_ value: String?) {
    guard done.isEnabled, let parent = window.sheetParent else { return }
    resultValue = value
    stopOutsideClickMonitor()
    parent.endSheet(window)
  }
  @objc private func closePanel() { finish(nil) }

  @objc private func openNavigatorEditorial() { finish(navigatorEditorialDestination) }
  private func send(_ id: String?, _ value: Any) {
    guard let id else { return }
    channel.invokeMethod("action", arguments: ["id": id, "value": value])
  }
  @objc private func buttonAction(_ button: NSButton) {
    guard button.tag == 1 || button.tag == 2 else { send(button.identifier?.rawValue, NSNull()); return }
    window.makeFirstResponder(nil)
    if button.tag == 2 {
      // Requesting a code is an intermediate step. Keep the invitation or
      // current password in this draft only, never in a panel snapshot.
      fields["code"]?.stringValue = ""
      var values = ["email": fields["email"]?.stringValue ?? ""]
      values["invite"] = fields["invite"]?.stringValue
      values["currentPassword"] = fields["currentPassword"]?.stringValue
      send(button.identifier?.rawValue, values)
      return
    }
    let values = fields.mapValues { $0.stringValue }
    for field in fields.values where field is NSSecureTextField { field.stringValue = "" }
    send(button.identifier?.rawValue, values)
  }
  @objc private func toggleAction(_ button: NSButton) { send(button.identifier?.rawValue, button.state == .on) }
  @objc private func providerAction(_ tabs: NSSegmentedControl) {
    guard providerValues.indices.contains(tabs.selectedSegment) else { return }
    send(tabs.identifier?.rawValue, providerValues[tabs.selectedSegment])
  }
  @objc private func choiceAction(_ popup: NSPopUpButton) { send(popup.identifier?.rawValue, popup.selectedItem?.representedObject ?? "") }
  @objc private func sliderAction(_ slider: NSSlider) { send(slider.identifier?.rawValue, slider.doubleValue) }
}
