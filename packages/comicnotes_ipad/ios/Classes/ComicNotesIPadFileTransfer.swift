import Flutter
import UIKit
import UniformTypeIdentifiers

/// Files receives complete copies. The live library and selected originals
/// are never modified by this bridge; temporary imports carry an opaque lease.
final class ComicNotesIPadFileTransfer: NSObject, FlutterPlugin,
    UIDocumentPickerDelegate, UIAdaptivePresentationControllerDelegate {
  private let queue = DispatchQueue(label: "com.manjian.ipad.file-transfer", qos: .userInitiated)
  private var result: FlutterResult?
  private var importing = false
  private var processing = false
  private var picker: UIDocumentPickerViewController?
  private var imported: [String: URL] = [:]
  private var releasing: Set<String> = []

  static func register(with registrar: FlutterPluginRegistrar) {
    let instance = ComicNotesIPadFileTransfer()
    registrar.addMethodCallDelegate(instance,
      channel: FlutterMethodChannel(name: "comicnotes/ipad-files", binaryMessenger: registrar.messenger()))
  }

  func handle(_ call: FlutterMethodCall, result reply: @escaping FlutterResult) {
    if call.method == "releaseImport" {
      guard let token = call.arguments as? String, let directory = imported[token] else {
        reply(nil); return
      }
      guard !releasing.contains(token) else {
        reply(failure("busy", "临时备份正在清理。")); return
      }
      releasing.insert(token)
      queue.async { [weak self] in
        guard let self else { return }
        do {
          if FileManager.default.fileExists(atPath: directory.path) {
            try FileManager.default.removeItem(at: directory)
          }
          DispatchQueue.main.async {
            self.releasing.remove(token)
            self.imported.removeValue(forKey: token)
            reply(nil)
          }
        } catch {
          DispatchQueue.main.async {
            self.releasing.remove(token)
            // Retain the lease so cleanup can be retried after a failure.
            reply(self.failure("cleanup_failed", "临时备份未能清理，请检查可用存储。"))
          }
        }
      }
      return
    }
    guard ["exportDirectory", "importBackup"].contains(call.method) else {
      reply(FlutterMethodNotImplemented); return
    }
    guard result == nil, let presenter = presenter() else {
      reply(failure("busy", "请关闭当前系统窗口后再选择文件。")); return
    }
    result = reply
    importing = call.method == "importBackup"
    if importing {
      present(UIDocumentPickerViewController(forOpeningContentTypes: [.folder], asCopy: false), from: presenter)
      return
    }
    guard let path = call.arguments as? String else {
      finish(failure("invalid_path", "导出目录无效。")); return
    }
    let candidate = URL(fileURLWithPath: path, isDirectory: true).standardizedFileURL
    let root = FileManager.default.temporaryDirectory
    guard IPadTransferPolicy.isDescendant(candidate, of: root) else {
      finish(failure("invalid_path", "请先在临时目录生成完整导出。")); return
    }
    let resolved = candidate.resolvingSymlinksInPath().standardizedFileURL
    processing = true
    queue.async { [weak self] in
      guard let self else { return }
      do {
        try self.checkTree(resolved)
        DispatchQueue.main.async {
          guard let presenter = self.presenter() else {
            self.finish(self.failure("unavailable", "请回到漫笺后重试。")); return
          }
          self.processing = false
          self.present(UIDocumentPickerViewController(forExporting: [resolved], asCopy: true), from: presenter)
        }
      } catch {
        DispatchQueue.main.async {
          self.finish(self.failure("invalid_export", "导出内容不是完整的普通文件目录。"))
        }
      }
    }
  }

  private func present(_ picker: UIDocumentPickerViewController, from presenter: UIViewController) {
    picker.allowsMultipleSelection = false
    picker.delegate = self
    self.picker = picker
    presenter.present(picker, animated: true)
    picker.presentationController?.delegate = self
  }

  func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
    if !processing { finish(importing ? nil : false) }
  }

  func presentationControllerDidDismiss(_ presentationController: UIPresentationController) {
    if !processing { finish(importing ? nil : false) }
  }

  func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
    guard result != nil, !processing else { return }
    guard let url = urls.first, urls.count == 1 else {
      finish(importing ? nil : false); return
    }
    if !importing { finish(true); return }
    processing = true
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
        NSFileCoordinator(filePresenter: nil).coordinate(readingItemAt: url, options: .withoutChanges,
          error: &coordinationError) { source in
          do {
            let manifest = source.appendingPathComponent("backup.json")
            let attrs = try manifest.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
            guard attrs.isRegularFile == true, attrs.isSymbolicLink != true,
                  let size = attrs.fileSize, size > 0, size <= 8 * 1024 * 1024 else {
              throw CocoaError(.fileReadCorruptFile)
            }
            let data = try Data(contentsOf: manifest)
            guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                  json["format"] as? String == "manjian-library-backup",
                  let version = json["version"] as? Int, (1...3).contains(version) else {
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
          self.finish(self.failure("import_failed",
            "未能读取备份。请选择含 backup.json 的完整漫笺备份目录，并检查空间与文件权限。"))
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
      root.viewIfLoaded?.window != nil, root.presentedViewController == nil,
      !root.isBeingPresented, !root.isBeingDismissed else { return nil }
    return root
  }

  private func failure(_ code: String, _ message: String) -> FlutterError {
    FlutterError(code: code, message: message, details: nil)
  }

  private func finish(_ value: Any?) {
    let reply = result
    result = nil
    processing = false
    picker = nil
    reply?(value)
  }

  deinit {
    for directory in imported.values { try? FileManager.default.removeItem(at: directory) }
  }
}
