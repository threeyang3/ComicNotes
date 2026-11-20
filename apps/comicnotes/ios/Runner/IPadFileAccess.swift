import Flutter
import UIKit
import UniformTypeIdentifiers

final class IPadFileAccess: NSObject, UIDocumentPickerDelegate {
  static let inbox = ManjianLocalFilesInbox()
  private let channel: FlutterMethodChannel
  private let fileIO: ManjianCoordinatedLocalFiles
  private let originals: IPadOriginalFiles
  private var pickerResult: FlutterResult?

  init(messenger: FlutterBinaryMessenger) {
    let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
      ?? URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true)
        .appendingPathComponent("Library/Application Support", isDirectory: true)
    fileIO = ManjianCoordinatedLocalFiles(managedRoots: [
      support.resolvingSymlinksInPath().standardizedFileURL.appendingPathComponent("documents")
    ])
    originals = IPadOriginalFiles(libraryDirectory: support.deletingLastPathComponent())
    channel = FlutterMethodChannel(name: "comicnotes/file-access", binaryMessenger: messenger)
    super.init()
    originals.setPresentersEnabled(UIApplication.shared.applicationState != .background)
    NotificationCenter.default.addObserver(
      self, selector: #selector(suspendOriginalFilePresenters),
      name: UIApplication.didEnterBackgroundNotification, object: nil
    )
    NotificationCenter.default.addObserver(
      self, selector: #selector(resumeOriginalFilePresenters),
      name: UIApplication.willEnterForegroundNotification, object: nil
    )
    Self.inbox.bind { [weak self] message in self?.channel.invokeMethod("open", arguments: message) }
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self else { result(FlutterMethodNotImplemented); return }
      self.handle(call, result: result)
    }
  }

  deinit { NotificationCenter.default.removeObserver(self) }

  @objc private func suspendOriginalFilePresenters() {
    originals.setPresentersEnabled(false)
  }

  @objc private func resumeOriginalFilePresenters() {
    originals.setPresentersEnabled(true)
  }

  private func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    switch call.method {
    case "listDirectory":
      guard let path = call.arguments as? String else {
        result(FlutterError(code: "invalid_path", message: "目录路径无效", details: nil)); return
      }
      fileIO.listDirectory(path) { outcome in
        switch outcome {
        case .success(let rows): result(rows)
        case .failure(let error):
          result(FlutterError(code: "directory_read_failed", message: error.localizedDescription, details: nil))
        }
      }
    case "copyFile":
      guard let args = call.arguments as? [String: String],
            let source = args["source"], let target = args["target"] else {
        result(FlutterError(code: "invalid_path", message: "文件路径无效", details: nil)); return
      }
      fileIO.copyFile(from: source, to: target) { error in
        if let error { result(FlutterError(code: "file_copy_failed", message: error.localizedDescription, details: nil)) }
        else { result(nil) }
      }
    case "createOriginalReference":
      guard let args = call.arguments as? [String: String],
            let path = args["path"], let lease = args["lease"],
            let selection = Self.inbox.selection(for: lease) else {
        result(FlutterError(code: "invalid_path", message: "无法确认所选文件的授权，请重新选择。", details: nil)); return
      }
      originals.create(path: path, selection: selection) { outcome in
        switch outcome {
        case .success(let locator): result(locator)
        case .failure:
          result(FlutterError(code: "original_reference_failed",
                              message: "无法保存原文件的访问授权。", details: nil))
        }
      }
    case "openOriginalReference":
      guard let locator = call.arguments as? String else {
        result(FlutterError(code: "invalid_path", message: "原文件位置无效。", details: nil)); return
      }
      originals.open(locator) { Self.finishOriginalOpen($0, result: result) }
    case "openOriginalSelection":
      guard let args = call.arguments as? [String: String],
            let path = args["path"], let lease = args["lease"],
            let selection = Self.inbox.selection(for: lease) else {
        result(FlutterError(code: "invalid_path", message: "无法确认所选文件的授权，请重新选择。", details: nil)); return
      }
      originals.openSelection(path: path, selection: selection) { Self.finishOriginalOpen($0, result: result) }
    case "readOriginalReference":
      guard let args = call.arguments as? [String: Any], let lease = args["lease"] as? String,
            let offset = args["offset"] as? Int, let length = args["length"] as? Int,
            offset >= 0, length >= 0 else {
        result(FlutterError(code: "invalid_path", message: "无效的原文件读取范围。", details: nil)); return
      }
      originals.read(lease, offset: offset, length: length) { outcome in
        switch outcome {
        case .success(let data): result(FlutterStandardTypedData(bytes: data))
        case .failure(let error): result(Self.originalReadError(error))
        }
      }
    case "closeOriginalReference":
      guard let lease = call.arguments as? String else {
        result(FlutterError(code: "invalid_path", message: "原文件授权无效。", details: nil)); return
      }
      originals.close(lease) { _ in result(nil) }
    case "forgetOriginalReference":
      guard let locator = call.arguments as? String else {
        result(FlutterError(code: "invalid_path", message: "原文件位置无效。", details: nil)); return
      }
      originals.forget(locator) { outcome in
        switch outcome {
        case .success: result(nil)
        case .failure:
          result(FlutterError(code: "original_reference_failed",
                              message: "无法移除本机原文件授权。", details: nil))
        }
      }
    case "ready": result(Self.inbox.ready())
    case "pause": Self.inbox.pause(); result(nil)
    case "release":
      if let id = call.arguments as? String { Self.inbox.release(id) }
      result(nil)
    case "pickFolder", "pickFiles", "pickComicToRead":
      guard pickerResult == nil, let presenter = Self.presenter() else {
        result(FlutterError(code: "busy", message: "请关闭当前文件选择窗口后重试", details: nil)); return
      }
      let folder = call.method == "pickFolder"
      let reading = call.method == "pickComicToRead"
      let extensions = ["cbz", "epub", "mobi"] + (reading ? [] : ["json"])
      let types: [UTType] = folder ? [.folder] : [.pdf] + extensions.compactMap { UTType(filenameExtension: $0) }
      let picker = UIDocumentPickerViewController(forOpeningContentTypes: types, asCopy: false)
      picker.allowsMultipleSelection = !folder && !reading
      picker.delegate = self
      pickerResult = result
      presenter.present(picker, animated: true)
    default: result(FlutterMethodNotImplemented)
    }
  }

  func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
    let result = pickerResult
    pickerResult = nil
    result?(Self.inbox.retain(urls, canReference: Self.canReference(urls)))
  }
  func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
    let result = pickerResult
    pickerResult = nil
    result?(nil)
  }
  static func receive(_ contexts: Set<UIOpenURLContext>) {
    let files = contexts.filter { $0.url.isFileURL }
    let urls = files.map { $0.url }
    let inPlace = files.allSatisfy { $0.options.openInPlace } && canReference(urls)
    inbox.receive(urls, canReference: inPlace)
  }

  private static func finishOriginalOpen(_ outcome: Result<IPadOriginalFiles.OpenedFile, Error>,
                                         result: FlutterResult) {
    switch outcome {
    case .success(let file): result(["path": file.path, "lease": file.lease, "size": file.size])
    case .failure(let error): result(originalReadError(error))
    }
  }

  private static func originalReadError(_ error: Error) -> FlutterError {
    if case IPadOriginalFiles.ReadError.changed = error {
      return FlutterError(code: "original_changed", message: "原文件在阅读期间发生变化，请重新打开。", details: nil)
    }
    return FlutterError(code: "original_unavailable",
                        message: "暂时无法读取原文件。请检查文件位置、下载状态或重新选择原文件。", details: nil)
  }

  private static func canReference(_ urls: [URL]) -> Bool {
    !urls.isEmpty && urls.allSatisfy { IPadOriginalFiles.isDurableSelection($0) }
  }

  private static func presenter() -> UIViewController? {
    let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
      .first { $0.activationState == .foregroundActive }
    var controller = scene?.windows.first(where: \.isKeyWindow)?.rootViewController
    while let child = controller?.presentedViewController { controller = child }
    return controller
  }
}
