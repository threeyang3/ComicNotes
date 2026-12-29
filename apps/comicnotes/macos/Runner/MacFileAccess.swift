import Cocoa
import FlutterMacOS
import UniformTypeIdentifiers

final class MacFileAccess {
  private weak var window: NSWindow?
  private var picker: NSOpenPanel?
  private let inbox: ManjianLocalFilesInbox
  private let channel: FlutterMethodChannel
  private let fileIO: ManjianCoordinatedLocalFiles
  private let originals: IPadOriginalFiles

  init(messenger: FlutterBinaryMessenger, window: NSWindow, inbox: ManjianLocalFilesInbox) {
    self.window = window
    self.inbox = inbox
    fileIO = ManjianCoordinatedLocalFiles(managedRoots: Self.managedRoots())
    let library = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask).first
      ?? URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true).appendingPathComponent("Library")
    originals = IPadOriginalFiles(libraryDirectory: library)
    channel = FlutterMethodChannel(name: "comicnotes/file-access", binaryMessenger: messenger)
    inbox.bind { [weak self] message in self?.channel.invokeMethod("open", arguments: message) }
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
    case "createOriginalReference", "openOriginalSelection":
      guard let args = call.arguments as? [String: String],
            let path = args["path"], let lease = args["lease"],
            let selection = inbox.selection(for: lease) else {
        result(Self.originalError()); return
      }
      if call.method == "createOriginalReference" {
        originals.create(path: path, selection: selection) { outcome in
          switch outcome {
          case .success(let locator): result(locator)
          case .failure(let error): result(Self.originalError(error))
          }
        }
      } else {
        originals.openSelection(path: path, selection: selection) { Self.completeOpen($0, result) }
      }
    case "openOriginalReference":
      guard let locator = call.arguments as? String else { result(Self.originalError()); return }
      originals.open(locator) { Self.completeOpen($0, result) }
    case "readOriginalReference":
      guard let args = call.arguments as? [String: Any], let lease = args["lease"] as? String,
            let offset = args["offset"] as? Int, let count = args["length"] as? Int,
            offset >= 0, count >= 0 else { result(Self.originalError()); return }
      originals.read(lease, offset: offset, length: count) { outcome in
        switch outcome {
        case .success(let data): result(FlutterStandardTypedData(bytes: data))
        case .failure(let error): result(Self.originalError(error))
        }
      }
    case "closeOriginalReference":
      guard let lease = call.arguments as? String else { result(Self.originalError()); return }
      originals.close(lease) { _ in result(nil) }
    case "forgetOriginalReference":
      guard let locator = call.arguments as? String else { result(Self.originalError()); return }
      originals.forget(locator) { outcome in
        switch outcome {
        case .success: result(nil)
        case .failure(let error): result(Self.originalError(error))
        }
      }
    case "bookmarkImportFolder":
      guard let lease = call.arguments as? String,
            let selection = inbox.selection(for: lease),
            let item = selection.items.first, selection.items.count == 1,
            selection.canReference else { result(Self.folderError()); return }
      DispatchQueue.global(qos: .userInitiated).async {
        // Hold the original picker scope while obtaining durable access.
        let data = withExtendedLifetime(selection) {
          guard (try? item.url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true else {
            return nil as Data?
          }
          return try? item.url.bookmarkData(options: .withSecurityScope,
                                            includingResourceValuesForKeys: nil, relativeTo: nil)
        }
        DispatchQueue.main.async {
          if let data { result(FlutterStandardTypedData(bytes: data)) }
          else { result(Self.folderError()) }
        }
      }
    case "reopenImportFolder":
      guard let bookmark = call.arguments as? FlutterStandardTypedData,
            bookmark.data.count <= 1024 * 1024 else { result(Self.folderError()); return }
      DispatchQueue.global(qos: .userInitiated).async { [weak self] in
        var stale = false
        let url = try? URL(resolvingBookmarkData: bookmark.data,
                           options: [.withoutUI, .withSecurityScope], relativeTo: nil,
                           bookmarkDataIsStale: &stale)
        DispatchQueue.main.async { [weak self] in
          guard let self, let url,
                let retained = self.inbox.retain([url], canReference: true),
                let lease = retained["lease"] as? String else { result(Self.folderError()); return }
          guard (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true else {
            self.inbox.release(lease)
            result(Self.folderError()); return
          }
          result(retained)
        }
      }
    case "ready": result(inbox.ready())
    case "pause": inbox.pause(); result(nil)
    case "release":
      if let id = call.arguments as? String { inbox.release(id) }
      result(nil)
    case "pickFolder", "pickFiles", "pickComicToRead":
      guard picker == nil else {
        result(FlutterError(code: "busy", message: ManjianLocale.text("文件选择窗口已打开", "ファイル選択ウィンドウはすでに開いています"), details: nil)); return
      }
      let folder = call.method == "pickFolder"
      let reading = call.method == "pickComicToRead"
      let panel = NSOpenPanel()
      panel.canChooseDirectories = folder
      panel.canChooseFiles = !folder
      panel.allowsMultipleSelection = !folder && !reading
      panel.prompt = folder
        ? ManjianLocale.text("扫描文件夹", "フォルダをスキャン")
        : (reading ? ManjianLocale.text("打开", "開く") : ManjianLocale.text("导入", "インポート"))
      if !folder {
        let extensions = reading ? ["cbz", "epub", "mobi", "pdf"] : ["cbz", "epub", "mobi", "pdf", "json"]
        if #available(macOS 12.0, *) {
          panel.allowedContentTypes = extensions.compactMap { UTType(filenameExtension: $0) }
        } else {
          panel.allowedFileTypes = extensions
        }
      }
      picker = panel
      let completion: (NSApplication.ModalResponse) -> Void = { [weak self] response in
        guard let self else { result(nil); return }
        self.picker = nil
        let canReference = panel.urls.allSatisfy { IPadOriginalFiles.isDurableSelection($0) }
        result(response == .OK ? self.inbox.retain(panel.urls, canReference: canReference) : nil)
      }
      if let window { panel.beginSheetModal(for: window, completionHandler: completion) }
      else { panel.begin(completionHandler: completion) }
    case "setDefault":
      guard let ext = call.arguments as? String,
            ManjianLocalFilesInbox.extensions.contains(ext) else {
        result(FlutterError(code: "unsupported", message: ManjianLocale.text("不支持此文件格式", "このファイル形式はサポートされていません"), details: nil)); return
      }
      if #available(macOS 12.0, *), let type = UTType(filenameExtension: ext) {
        NSWorkspace.shared.setDefaultApplication(at: Bundle.main.bundleURL, toOpen: type) { error in
          DispatchQueue.main.async {
            if let error { result(FlutterError(code: "association_failed", message: error.localizedDescription, details: nil)) }
            else { result(nil) }
          }
        }
      } else {
        result(FlutterError(code: "unsupported_system", message: ManjianLocale.text("请在 Finder 的“显示简介 → 打开方式”中选择漫笺，并点“全部更改”。", "Finder の「情報を見る → このアプリケーションで開く」で漫箋を選び、「すべてを変更」をクリックしてください。"), details: nil))
      }
    default: result(FlutterMethodNotImplemented)
    }
  }

  private static func completeOpen(_ outcome: Result<IPadOriginalFiles.OpenedFile, Error>,
                                   _ result: FlutterResult) {
    switch outcome {
    case .success(let file): result(["path": file.path, "lease": file.lease, "size": file.size])
    case .failure(let error): result(originalError(error))
    }
  }

  private static func originalError(_ error: Error? = nil) -> FlutterError {
    if let error, case IPadOriginalFiles.ReadError.changed = error {
      return FlutterError(code: "original_changed", message: ManjianLocale.text("原文件在阅读期间发生变化。", "閲覧中に元のファイルが変更されました。"), details: nil)
    }
    return FlutterError(code: "original_unavailable", message: ManjianLocale.text("无法读取原文件或保存访问权限，请重新选择。", "元のファイルを読み込めないかアクセス権を保存できません。もう一度選択してください。"), details: nil)
  }

  private static func folderError() -> FlutterError {
    FlutterError(code: "import_folder_unavailable", message: ManjianLocale.text("无法打开上次导入的文件夹，请检查位置和访问权限。", "前回インポートしたフォルダを開けません。場所とアクセス権を確認してください。"), details: nil)
  }

  private static func managedRoots() -> [URL] {
    guard let support = FileManager.default.urls(for: .applicationSupportDirectory,
                                                 in: .userDomainMask).first,
          let bundle = Bundle.main.bundleIdentifier else { return [] }
    let base = support.resolvingSymlinksInPath().standardizedFileURL
    var roots = [base.appendingPathComponent(bundle).appendingPathComponent("documents")]
    if bundle == "com.example.comicnotes.cloud-auth-preview" {
      roots.append(base.appendingPathComponent("ManjianCloudPreview/documents"))
    }
    #if DEBUG
    let container = URL(fileURLWithPath: NSHomeDirectory()).resolvingSymlinksInPath().standardizedFileURL
    let temporaryRoot = container.appendingPathComponent("tmp").path + "/"
    let environment = ProcessInfo.processInfo.environment
    for (key, expectedBundle, prefix) in [
      ("MANJIAN_QUARK_WORKSPACE", "com.example.comicnotes.quark-experiment", "manjian-quark."),
      ("MANJIAN_CLOUD_AUTH_WORKSPACE", "com.example.comicnotes.cloud-auth-preview", "manjian-cloud."),
    ] {
      if bundle == expectedBundle, let path = environment[key] {
        let workspace = URL(fileURLWithPath: path).standardizedFileURL
        if workspace.path == workspace.resolvingSymlinksInPath().path,
           workspace.deletingLastPathComponent().path + "/" == temporaryRoot,
           workspace.lastPathComponent.hasPrefix(prefix) {
          roots.append(workspace.appendingPathComponent("documents"))
        }
      }
    }
    #endif
    return roots
  }
}
