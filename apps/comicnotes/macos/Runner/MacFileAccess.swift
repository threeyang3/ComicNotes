import Cocoa
import FlutterMacOS
import UniformTypeIdentifiers

final class MacFileAccess {
  private weak var window: NSWindow?
  private var picker: NSOpenPanel?
  private let inbox: ManjianLocalFilesInbox
  private let channel: FlutterMethodChannel
  private let fileIO: ManjianCoordinatedLocalFiles

  init(messenger: FlutterBinaryMessenger, window: NSWindow, inbox: ManjianLocalFilesInbox) {
    self.window = window
    self.inbox = inbox
    fileIO = ManjianCoordinatedLocalFiles(managedRoots: Self.managedRoots())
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
    case "ready": result(inbox.ready())
    case "pause": inbox.pause(); result(nil)
    case "release":
      if let id = call.arguments as? String { inbox.release(id) }
      result(nil)
    case "pickFolder", "pickFiles", "pickComicToRead":
      guard picker == nil else {
        result(FlutterError(code: "busy", message: "文件选择窗口已打开", details: nil)); return
      }
      let folder = call.method == "pickFolder"
      let reading = call.method == "pickComicToRead"
      let panel = NSOpenPanel()
      panel.canChooseDirectories = folder
      panel.canChooseFiles = !folder
      panel.allowsMultipleSelection = !folder && !reading
      panel.prompt = folder ? "扫描文件夹" : (reading ? "打开" : "导入")
      if !folder {
        panel.allowedFileTypes = reading ? ["cbz", "epub", "mobi", "pdf"] : ["cbz", "epub", "mobi", "pdf", "json"]
      }
      picker = panel
      let completion: (NSApplication.ModalResponse) -> Void = { [weak self] response in
        guard let self else { result(nil); return }
        self.picker = nil
        result(response == .OK ? self.inbox.retain(panel.urls) : nil)
      }
      if let window { panel.beginSheetModal(for: window, completionHandler: completion) }
      else { panel.begin(completionHandler: completion) }
    case "setDefault":
      guard let ext = call.arguments as? String,
            ManjianLocalFilesInbox.extensions.contains(ext) else {
        result(FlutterError(code: "unsupported", message: "不支持此文件格式", details: nil)); return
      }
      if #available(macOS 12.0, *), let type = UTType(filenameExtension: ext) {
        NSWorkspace.shared.setDefaultApplication(at: Bundle.main.bundleURL, toOpen: type) { error in
          DispatchQueue.main.async {
            if let error { result(FlutterError(code: "association_failed", message: error.localizedDescription, details: nil)) }
            else { result(nil) }
          }
        }
      } else {
        result(FlutterError(code: "unsupported_system", message: "请在 Finder 的“显示简介 → 打开方式”中选择漫笺，并点“全部更改”。", details: nil))
      }
    default: result(FlutterMethodNotImplemented)
    }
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
