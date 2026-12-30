import Cocoa
import FlutterMacOS

/// Each installation writes its own snapshot in an explicitly chosen iCloud Drive folder.
final class ManjianReadingProgressSync {
  private let worker = DispatchQueue(label: "manjian.reading-progress-sync")
  private let defaults = UserDefaults.standard
  private let folderKey = "ManjianReadingProgressFolderV1"
  private let librarySyncKey = "librarySyncEnabled"
  private let lastSuccessfulSyncKey = "lastSuccessfulSyncAt"
  private let deviceKey = "ManjianReadingProgressDeviceV1"
  private let prefix = "manjian-progress-"
  private let maximumSnapshotBytes = 8 * 1024 * 1024

  private enum Failure: LocalizedError {
    case folderAccess, invalidSnapshot

    var errorDescription: String? {
      switch self {
      case .folderAccess: return "无法访问同步文件夹，请重新选择。"
      case .invalidSnapshot: return "同步文件超出大小限制，无法写入。"
      }
    }
  }

  func handle(_ call: FlutterMethodCall, window: NSWindow?, result: @escaping FlutterResult) {
    if call.method == "chooseFolder" {
      let parent = window?.sheetParent == nil ? (NSApp.keyWindow ?? window) : window
      chooseFolder(parent: parent, result: result)
      return
    }
    run(result) {
      switch call.method {
      case "folderName":
        return self.defaults.dictionary(forKey: self.folderKey)?["name"] as? String
      case "librarySyncEnabled":
        return self.defaults.dictionary(forKey: self.folderKey)?[self.librarySyncKey] as? Bool ?? false
      case "setLibrarySyncEnabled":
        guard let enabled = call.arguments as? Bool,
              var configuration = self.defaults.dictionary(forKey: self.folderKey) else { throw Failure.folderAccess }
        configuration[self.librarySyncKey] = enabled
        self.defaults.set(configuration, forKey: self.folderKey)
        return nil
      case "lastSuccessfulSyncAt":
        return self.defaults.dictionary(forKey: self.folderKey)?[self.lastSuccessfulSyncKey] as? String
      case "recordSuccessfulSync":
        guard let value = call.arguments as? String,
              var configuration = self.defaults.dictionary(forKey: self.folderKey) else { throw Failure.folderAccess }
        configuration[self.lastSuccessfulSyncKey] = value
        self.defaults.set(configuration, forKey: self.folderKey)
        return nil
      case "readSnapshots":
        return try self.withFolder { try self.readSnapshots(in: $0) }
      case "writeSnapshot":
        guard let snapshot = call.arguments as? String,
              snapshot.utf8.count <= self.maximumSnapshotBytes else { throw Failure.invalidSnapshot }
        try self.withFolder { try self.writeSnapshot(snapshot, in: $0) }
        return nil
      case "disable":
        self.defaults.removeObject(forKey: self.folderKey)
        return nil
      default: return FlutterMethodNotImplemented
      }
    }
  }

  private func chooseFolder(parent: NSWindow?, result: @escaping FlutterResult) {
    guard let parent, parent.attachedSheet == nil else {
      result(FlutterError(code: "picker_unavailable", message: ManjianLocale.text("请先关闭当前窗口再选择同步文件夹。", "現在のウインドウを閉じてから同期フォルダを選んでください。"), details: nil))
      return
    }
    let panel = NSOpenPanel()
    panel.title = ManjianLocale.text("选择 iCloud Drive 同步文件夹", "iCloud Drive の同期フォルダを選択")
    panel.message = ManjianLocale.text("请在 iCloud Drive 中选择或新建文件夹。其他 Mac 也需要选择同一个文件夹。", "iCloud Drive でフォルダを選択または作成してください。ほかの Mac でも同じフォルダを選んでください。")
    panel.prompt = ManjianLocale.text("选择文件夹", "フォルダを選択")
    panel.canChooseDirectories = true
    panel.canChooseFiles = false
    panel.canCreateDirectories = true
    panel.allowsMultipleSelection = false
    panel.beginSheetModal(for: parent) { response in
      guard response == .OK, let url = panel.url else { result(nil); return }
      self.run(result) {
        let bookmark = try url.bookmarkData(options: .withSecurityScope, includingResourceValuesForKeys: nil, relativeTo: nil)
        let name = url.lastPathComponent
        self.defaults.set(["bookmark": bookmark, "name": name], forKey: self.folderKey)
        return name
      }
    }
  }

  private func run(_ result: @escaping FlutterResult, operation: @escaping () throws -> Any?) {
    worker.async {
      let value: Any?
      do {
        value = try operation()
      } catch let error as Failure {
        value = FlutterError(code: "progress_sync_failed", message: error.localizedDescription, details: nil)
      } catch {
        value = FlutterError(code: "progress_sync_failed", message: "无法读写同步文件夹，请检查文件夹权限及 iCloud Drive 状态。", details: nil)
      }
      DispatchQueue.main.async { result(value) }
    }
  }

  private func withFolder<T>(_ access: (URL) throws -> T) throws -> T {
    guard var configuration = defaults.dictionary(forKey: folderKey),
          let bookmark = configuration["bookmark"] as? Data else { throw Failure.folderAccess }
    var stale = false
    let url = try URL(
      resolvingBookmarkData: bookmark,
      options: [.withSecurityScope, .withoutUI, .withoutMounting],
      relativeTo: nil,
      bookmarkDataIsStale: &stale
    )
    guard url.startAccessingSecurityScopedResource() else { throw Failure.folderAccess }
    defer { url.stopAccessingSecurityScopedResource() }
    if stale {
      let refreshed = try url.bookmarkData(options: .withSecurityScope, includingResourceValuesForKeys: nil, relativeTo: nil)
      configuration["bookmark"] = refreshed
      configuration["name"] = url.lastPathComponent
      defaults.set(configuration, forKey: folderKey)
    }
    return try access(url)
  }

  private var snapshotName: String {
    if let saved = defaults.string(forKey: deviceKey), let id = UUID(uuidString: saved) {
      return "\(prefix)\(id.uuidString).json"
    }
    let id = UUID().uuidString
    defaults.set(id, forKey: deviceKey)
    return "\(prefix)\(id).json"
  }

  private func readSnapshots(in folder: URL) throws -> [String: Any] {
    let files = FileManager.default
    let ownName = snapshotName
    let children = try files.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
    var snapshots: [String: URL] = [:]
    var placeholders = Set<String>()
    for url in children {
      let raw = url.lastPathComponent
      let isPlaceholder = raw.hasPrefix(".") && raw.hasSuffix(".json.icloud")
      let name = isPlaceholder ? String(raw.dropFirst().dropLast(".icloud".count)) : raw
      guard name.hasPrefix(prefix), name.hasSuffix(".json"),
            UUID(uuidString: String(name.dropFirst(prefix.count).dropLast(".json".count))) != nil else { continue }
      if isPlaceholder {
        placeholders.insert(name)
      } else {
        snapshots[name] = url
      }
    }

    var pending = Set<String>()
    var peers: [String] = []
    var own: String?
    for name in Set(snapshots.keys).union(placeholders).sorted() {
      let url = folder.appendingPathComponent(name)
      if let existing = snapshots[name] {
        let values = try existing.resourceValues(forKeys: [.ubiquitousItemDownloadingStatusKey, .isSymbolicLinkKey])
        if values.isSymbolicLink == true { continue }
        if values.ubiquitousItemDownloadingStatus != .notDownloaded {
          let text = try readSnapshot(existing)
          if name == ownName { own = text } else { peers.append(text) }
          continue
        }
      }
      try files.startDownloadingUbiquitousItem(at: url)
      pending.insert(name)
    }
    var result: [String: Any] = [
      "peers": peers,
      "pending": !pending.isEmpty,
      "ownPending": pending.contains(ownName)
    ]
    if let own { result["ownSnapshot"] = own }
    return result
  }

  private func readSnapshot(_ url: URL) throws -> String {
    var coordinationError: NSError?
    var value: Result<String, Error>?
    NSFileCoordinator().coordinate(readingItemAt: url, options: .withoutChanges, error: &coordinationError) { coordinated in
      value = Result {
        let values = try coordinated.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
        guard values.isRegularFile == true, values.isSymbolicLink != true,
              let size = values.fileSize, size <= maximumSnapshotBytes else { return "" }
        return String(data: try Data(contentsOf: coordinated), encoding: .utf8) ?? ""
      }
    }
    if let coordinationError { throw coordinationError }
    guard let value else { throw Failure.folderAccess }
    return try value.get()
  }

  private func writeSnapshot(_ snapshot: String, in folder: URL) throws {
    let url = folder.appendingPathComponent(snapshotName)
    var coordinationError: NSError?
    var writeError: Error?
    NSFileCoordinator().coordinate(writingItemAt: url, options: .forReplacing, error: &coordinationError) { coordinated in
      do {
        try Data(snapshot.utf8).write(to: coordinated, options: .atomic)
      } catch { writeError = error }
    }
    if let coordinationError { throw coordinationError }
    if let writeError { throw writeError }
  }
}
