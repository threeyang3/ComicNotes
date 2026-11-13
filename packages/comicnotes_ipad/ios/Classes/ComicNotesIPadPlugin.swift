import Flutter
import UIKit
import Photos
import ImageIO
import UniformTypeIdentifiers

/// iPad system boundaries for existing shared Dart workflows. No networking,
/// credentials, PDF engine, background scanning or extra runtime is installed.
public final class ComicNotesIPadPlugin: NSObject, FlutterPlugin, UIAdaptivePresentationControllerDelegate {
  private static weak var active: ComicNotesIPadPlugin?
  private static var pendingLink: String?
  private var linksReady = false
  private let links: FlutterMethodChannel
  private let fileQueue = DispatchQueue(label: "com.manjian.ipad.export", qos: .userInitiated)
  private var shareResult: FlutterResult?
  private var shareDirectory: URL?
  private var shareController: UIActivityViewController?
  private var appearance: UIUserInterfaceStyle = .unspecified
  private var windowObserver: NSObjectProtocol?

  private init(messenger: FlutterBinaryMessenger) {
    links = FlutterMethodChannel(name: "comicnotes/source-links", binaryMessenger: messenger)
    super.init()
    windowObserver = NotificationCenter.default.addObserver(
      forName: UIWindow.didBecomeKeyNotification, object: nil, queue: .main
    ) { [weak self] notification in
      guard let self, let window = notification.object as? UIWindow else { return }
      window.overrideUserInterfaceStyle = self.appearance
    }
  }

  public static func register(with registrar: FlutterPluginRegistrar) {
    let instance = ComicNotesIPadPlugin(messenger: registrar.messenger())
    active = instance
    registrar.addMethodCallDelegate(instance, channel: instance.links)
    for name in ["comicnotes/image-clipboard", "comicnotes/reader-share", "comicnotes/appearance"] {
      registrar.addMethodCallDelegate(instance,
        channel: FlutterMethodChannel(name: name, binaryMessenger: registrar.messenger()))
    }
    registrar.addApplicationDelegate(instance)
  }

  /// Called by SceneDelegate for cold and warm launches. Keep only the newest
  /// pending navigation intent, matching Dart's existing ready/pause contract.
  @discardableResult
  public static func receive(_ url: URL) -> Bool {
    guard url.scheme?.lowercased() == "manjian",
          let host = url.host?.lowercased(), ["note", "series", "document"].contains(host),
          url.user == nil, url.password == nil, url.absoluteString.utf8.count <= 4096 else { return false }
    let value = url.absoluteString
    if let receiver = active, receiver.linksReady {
      receiver.links.invokeMethod("open", arguments: value)
    } else {
      pendingLink = value
    }
    return true
  }

  public func application(_ application: UIApplication, open url: URL,
    options: [UIApplication.OpenURLOptionsKey: Any] = [:]) -> Bool {
    Self.receive(url)
  }

  public func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    switch call.method {
    case "ready":
      linksReady = true
      let pending = Self.pendingLink
      Self.pendingLink = nil
      result(pending)
    case "pause":
      linksReady = false
      result(nil)
    case "setTheme":
      guard let name = call.arguments as? String,
            ["light", "dark", "system"].contains(name) else {
        result(error("invalid_theme", "无法识别外观设置。")); return
      }
      appearance = name == "light" ? .light : name == "dark" ? .dark : .unspecified
      for scene in UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }) {
        for window in scene.windows { window.overrideUserInterfaceStyle = appearance }
      }
      result(nil)
    case "writeImage", "shareImage", "saveToPhotos":
      guard let args = call.arguments as? [String: Any],
            let data = (args["png"] as? FlutterStandardTypedData)?.data,
            Self.validPNG(data) else {
        result(error("invalid_image", "图片为空、格式不正确或超过安全尺寸限制。")); return
      }
      if call.method == "writeImage" {
        // Never read the clipboard, and do not turn an image copy into a path.
        UIPasteboard.general.setData(data, forPasteboardType: UTType.png.identifier)
        result(nil)
      } else if call.method == "saveToPhotos" {
        savePhoto(data, result: result)
      } else {
        share(data, args: args, result: result)
      }
    default: result(FlutterMethodNotImplemented)
    }
  }

  private static func validPNG(_ data: Data) -> Bool {
    guard !data.isEmpty, data.count <= 64 * 1024 * 1024,
          data.starts(with: [137, 80, 78, 71, 13, 10, 26, 10]),
          let source = CGImageSourceCreateWithData(data as CFData, nil),
          CGImageSourceGetCount(source) == 1,
          let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
          let width = props[kCGImagePropertyPixelWidth] as? NSNumber,
          let height = props[kCGImagePropertyPixelHeight] as? NSNumber else { return false }
    let w = width.int64Value, h = height.int64Value
    return w > 0 && h > 0 && w <= 65536 && h <= 65536 && w * h <= 64 * 1024 * 1024
  }

  private func error(_ code: String, _ message: String) -> FlutterError {
    FlutterError(code: code, message: message, details: nil)
  }

  private func presenter() -> UIViewController? {
    guard let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene })
      .first(where: { $0.activationState == .foregroundActive }),
      let root = scene.windows.first(where: { $0.isKeyWindow })?.rootViewController,
      root.viewIfLoaded?.window != nil, root.presentedViewController == nil else { return nil }
    return root
  }

  private func share(_ png: Data, args: [String: Any], result: @escaping FlutterResult) {
    guard shareResult == nil, presenter() != nil else {
      result(error("busy", "请先关闭当前系统窗口，再分享图片。")); return
    }
    let text = args["text"] as? String ?? ""
    guard text.utf8.count <= 1024 * 1024 else {
      result(error("invalid_text", "分享文字过长。")); return
    }
    shareResult = result
    fileQueue.async { [weak self] in
      guard let self else { return }
      let directory = FileManager.default.temporaryDirectory
        .appendingPathComponent("manjian-share-" + UUID().uuidString, isDirectory: true)
      do {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        let file = directory.appendingPathComponent("漫画页面.png")
        try png.write(to: file, options: .atomic)
        DispatchQueue.main.async {
          self.shareDirectory = directory
          guard let presenter = self.presenter() else {
            self.finishShare(self.error("unavailable", "当前窗口不可分享，请回到漫笺重试。")); return
          }
          var items: [Any] = [file]
          if !text.isEmpty { items.append(text) }
          let sheet = UIActivityViewController(activityItems: items, applicationActivities: nil)
          sheet.overrideUserInterfaceStyle = self.appearance
          if let popover = sheet.popoverPresentationController {
            popover.sourceView = presenter.view
            let bounds = presenter.view.bounds
            let requestedX = (args["anchorX"] as? NSNumber)?.doubleValue
            let requestedY = (args["anchorY"] as? NSNumber)?.doubleValue
            let x = requestedX?.isFinite == true ? CGFloat(requestedX!) : bounds.midX
            let y = requestedY?.isFinite == true ? CGFloat(requestedY!) : bounds.midY
            popover.sourceRect = CGRect(x: min(max(x, bounds.minX), max(bounds.minX, bounds.maxX - 1)),
              y: min(max(y, bounds.minY), max(bounds.minY, bounds.maxY - 1)), width: 1, height: 1)
            popover.permittedArrowDirections = []
          }
          sheet.completionWithItemsHandler = { [weak self] _, _, _, failure in
            DispatchQueue.main.async {
              guard let self else { return }
              self.finishShare(failure == nil ? nil : self.error("share_failed", "未能完成分享，请重试。"))
            }
          }
          self.shareController = sheet
          presenter.present(sheet, animated: true)
          sheet.presentationController?.delegate = self
        }
      } catch {
        try? FileManager.default.removeItem(at: directory)
        DispatchQueue.main.async { self.finishShare(self.error("export_failed", "无法准备分享图片，请检查可用空间。")) }
      }
    }
  }

  private func finishShare(_ failure: FlutterError?) {
    guard let result = shareResult else { return }
    shareResult = nil
    shareController = nil
    if let directory = shareDirectory {
      fileQueue.async { try? FileManager.default.removeItem(at: directory) }
    }
    shareDirectory = nil
    result(failure)
  }

  public func presentationControllerDidDismiss(_ presentationController: UIPresentationController) {
    finishShare(nil)
  }

  private func savePhoto(_ png: Data, result: @escaping FlutterResult) {
    guard Bundle.main.object(forInfoDictionaryKey: "NSPhotoLibraryAddUsageDescription") is String else {
      result(error("missing_permission_description", "当前构建未配置相册写入说明。")); return
    }
    PHPhotoLibrary.requestAuthorization(for: .addOnly) { [weak self] status in
      guard let self else { return }
      guard status == .authorized || status == .limited else {
        DispatchQueue.main.async { result(self.error("photo_access_denied", "相册写入未获授权，可改用系统分享。")) }
        return
      }
      PHPhotoLibrary.shared().performChanges({
        PHAssetCreationRequest.forAsset().addResource(with: .photo, data: png, options: nil)
      }, completionHandler: { success, _ in
        DispatchQueue.main.async { result(success ? nil : self.error("photo_save_failed", "图片未能保存到相册。")) }
      })
    }
  }

  deinit {
    if let observer = windowObserver { NotificationCenter.default.removeObserver(observer) }
    if let directory = shareDirectory { try? FileManager.default.removeItem(at: directory) }
  }
}
