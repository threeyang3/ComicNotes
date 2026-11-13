import Flutter
import UIKit
import UniformTypeIdentifiers

/// Transfers complete, staged backups through Files. It never retains access
/// to arbitrary user folders, moves an original comic, or edits the live DB.
final class ComicNotesIPadFileTransfer: NSObject, FlutterPlugin, UIDocumentPickerDelegate {
  private let queue = DispatchQueue(label: "com.manjian.ipad.file-transfer", qos: .userInitiated)
  private var result: FlutterResult?
  private var importing = false
  private var picker: UIDocumentPickerViewController?
  private var imported: [String: URL] = [:]

  static func register(with registrar: FlutterPluginRegistrar) {
    let instance = ComicNotesIPadFileTransfer()
    registrar.addMethodCallDelegate(instance,
      channel: FlutterMethodChannel(name: "comicnotes/ipad-files", binaryMessenger: registrar.messenger()))
  }

  func handle(_ call: FlutterMethodCall, result reply: @escaping FlutterResult) {
    if call.method == "releaseImport" {
      guard let token = call.arguments as? String, let directory = imported.removeValue(forKey: token) else {
        reply(nil); return
      }
      queue.async {
        do {
          try FileManager.default.removeItem(at: directory)
          DispatchQueue.main.async { reply(nil) }
        } catch {
          DispatchQueue.main.async { reply(FlutterError(code: "cleanup_failed",
            message: "临时备份未能清理，请检查可用存储。", details: nil)) }
        }
      }
      return
    }
    guard ["exportDirectory", "importBackup"].contains(call.method) else {
      reply(FlutterMethodNotImplemented); return
    }
    guard result == nil, let presenter = presenter() else {
      reply(FlutterError(code: "busy", message: "请关闭当前系统窗口后再选择文件。", details: nil)); return
    }
    result = reply
    importing = call.method == "importBackup"
    if importing {
      present(UIDocumentPickerViewController(forOpeningContentTypes: [.folder], asCopy: false), from: presenter)
      return
    }
    guard let path = call.arguments as? String else {
      finish(FlutterError(code: "invalid_path", message: "导出目录无效。", details: nil)); return
    }
    // Only the app's own temporary output can be exported by this bridge.
    let candidate = URL(fileURLWithPath: path, isDirectory: true).standardizedFileURL
    let root = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().standardizedFileURL
    let resolved = candidate.resolvingSymlinksInPath().standardizedFileURL
    guard resolved.path.hasPrefix(root.path + "/") else {
      finish(FlutterError(code: "invalid_path", message: "请先在临时目录生成完整导出。", details: nil)); return
    }
    queue.async { [weak self] in
      guard let self else { return }
      do {
        try self.checkTree(resolved)
        DispatchQueue.main.async {
          guard let presenter = self.presenter() else {
            self.finish(FlutterError(code: "unavailable", message: "请回到漫笺后重试。", details: nil)); return
          }
          self.present(UIDocumentPickerViewController(forExporting: [resolved], asCopy: true), from: presenter)
        }
      } catch {
        DispatchQueue.main.async {
          self.finish(FlutterError(code: "invalid_export", message: "导出内容不是完整的普通文件目录。", details: nil))
        }
      }
    }
  }

  private func present(_ picker: UIDocumentPickerViewController, from presenter: UIViewController) {
    picker.allowsMultipleSelection = false
    picker.delegate = self
    self.picker = picker
    presenter.present(picker, animated: true)
  }

  func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
    finish(importing ? nil : false)
  }

  func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
    guard let url = urls.first, urls.count == 1 else {
      finish(importing ? nil : false); return
    }
    if !importing { finish(true); return }
    let accessed = url.startAccessingSecurityScopedResource()
    queue.async { [weak self] in
      defer { if accessed { url.stopAccessingSecurityScopedResource() } }
      guard let self else { return }
      let token = UUID().uuidString
      let stage = FileManager.default.temporaryDirectory
        .appendingPathComponent("manjian-import-backup-" + token, isDirectory: true)
      do {
        try FileManager.default.createDirectory(at: stage, withIntermediateDirectories: false)
        let target = stage.appendingPathComponent("backup", isDirectory: true)
        var coordinationError: NSError?
        var copyError: Error?
        NSFileCoordinator().coordinate(readingItemAt: url, options: .withoutChanges,
          error: &coordinationError) { source in
          do {
            let manifest = source.appendingPathComponent("backup.json")
            let attrs = try manifest.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
            guard attrs.isRegularFile == true, attrs.isSymbolicLink != true,
                  let size = attrs.fileSize, size > 0, size <= 8 * 1024 * 1024 else {
              throw CocoaError(.fileReadCorruptFile)
            }
            try self.checkTree(source)
            try FileManager.default.copyItem(at: source, to: target)
            try self.checkTree(target)
          } catch { copyError = error }
        }
        if let failure = coordinationError { throw failure }
        if let failure = copyError { throw failure }
        guard FileManager.default.fileExists(atPath: target.appendingPathComponent("backup.json").path) else {
          throw CocoaError(.fileReadCorruptFile)
        }
        DispatchQueue.main.async {
          self.imported[token] = stage
          self.finish(["path": target.path, "token": token])
        }
      } catch {
        try? FileManager.default.removeItem(at: stage)
        DispatchQueue.main.async {
          self.finish(FlutterError(code: "import_failed",
            message: "未能读取备份。请选择含 backup.json 的完整漫笺备份目录，并检查空间与文件权限。", details: nil))
        }
      }
    }
  }

  private func checkTree(_ root: URL) throws {
    let keys: Set<URLResourceKey> = [.isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey]
    let attributes = try root.resourceValues(forKeys: keys)
    guard attributes.isDirectory == true, attributes.isSymbolicLink != true else {
      throw CocoaError(.fileReadCorruptFile)
    }
    var failure: Error?
    guard let enumerator = FileManager.default.enumerator(at: root,
      includingPropertiesForKeys: Array(keys), options: [], errorHandler: { _, error in
        failure = error; return false
      }) else { throw CocoaError(.fileReadNoPermission) }
    for case let file as URL in enumerator {
      let attributes = try file.resourceValues(forKeys: keys)
      guard attributes.isSymbolicLink != true,
            attributes.isDirectory == true || attributes.isRegularFile == true else {
        throw CocoaError(.fileReadCorruptFile)
      }
    }
    if let failure { throw failure }
  }

  private func presenter() -> UIViewController? {
    guard let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene })
      .first(where: { $0.activationState == .foregroundActive }),
      let root = scene.windows.first(where: { $0.isKeyWindow })?.rootViewController,
      root.viewIfLoaded?.window != nil, root.presentedViewController == nil else { return nil }
    return root
  }

  private func finish(_ value: Any?) {
    let reply = result
    result = nil
    picker = nil
    reply?(value)
  }

  deinit {
    for directory in imported.values { try? FileManager.default.removeItem(at: directory) }
  }
}
