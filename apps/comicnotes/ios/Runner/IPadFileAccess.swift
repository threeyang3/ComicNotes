import Flutter
import UIKit
import UniformTypeIdentifiers

final class IPadFileAccess: NSObject, UIDocumentPickerDelegate {
  static let inbox = ManjianLocalFilesInbox()
  private let channel: FlutterMethodChannel
  private let fileIO: ManjianCoordinatedLocalFiles
  private var pickerResult: FlutterResult?

  init(messenger: FlutterBinaryMessenger) {
    fileIO = ManjianCoordinatedLocalFiles(managedRoots:
      FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).map {
        $0.resolvingSymlinksInPath().standardizedFileURL.appendingPathComponent("documents")
      }
    )
    channel = FlutterMethodChannel(name: "comicnotes/file-access", binaryMessenger: messenger)
    super.init()
    Self.inbox.bind { [weak self] message in self?.channel.invokeMethod("open", arguments: message) }
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self else { result(FlutterMethodNotImplemented); return }
      self.handle(call, result: result)
    }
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
    case "ready": result(Self.inbox.ready())
    case "pause": Self.inbox.pause(); result(nil)
    case "release":
      if let id = call.arguments as? String { Self.inbox.release(id) }
      result(nil)
    case "pickFolder", "pickFiles":
      guard pickerResult == nil, let presenter = Self.presenter() else {
        result(FlutterError(code: "busy", message: "请关闭当前文件选择窗口后重试", details: nil)); return
      }
      let folder = call.method == "pickFolder"
      let types: [UTType] = folder ? [.folder] : ["cbz", "epub", "mobi", "json"].compactMap { UTType(filenameExtension: $0) }
      let picker = UIDocumentPickerViewController(forOpeningContentTypes: types, asCopy: false)
      picker.allowsMultipleSelection = !folder
      picker.delegate = self
      pickerResult = result
      presenter.present(picker, animated: true)
    default: result(FlutterMethodNotImplemented)
    }
  }

  func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
    let result = pickerResult
    pickerResult = nil
    result?(Self.inbox.retain(urls))
  }
  func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
    let result = pickerResult
    pickerResult = nil
    result?(nil)
  }
  private static func presenter() -> UIViewController? {
    let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
      .first { $0.activationState == .foregroundActive }
    var controller = scene?.windows.first(where: \.isKeyWindow)?.rootViewController
    while let child = controller?.presentedViewController { controller = child }
    return controller
  }
}
