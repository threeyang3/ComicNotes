import Foundation
#if os(macOS)
import AppKit
import Darwin
import FlutterMacOS
#else
import Flutter
import UIKit
import UniformTypeIdentifiers
#endif

/// Accesses one directory explicitly authorized through the system picker.
/// Bookmarks stay local to the app. Only files in that directory reach iCloud.
final class ICloudDriveSync: NSObject {
  #if os(macOS)
  typealias PickerHost = NSWindow
  #else
  typealias PickerHost = UIViewController
  private var picker: UIDocumentPickerViewController?
  private var pickReply: FlutterResult?
  #endif

  private static let bookmarkKey = "ManjianICloudDriveSyncFolderV1"
  private static let maximumBytes = 256 * 1024 * 1024
  private let channel: FlutterMethodChannel
  private let host: () -> PickerHost?
  private let worker = DispatchQueue(label: "com.manjian.icloud-drive-sync", qos: .utility)
  private let defaults = UserDefaults.standard
  private let files = FileManager.default
  private var choosing = false

  init(messenger: FlutterBinaryMessenger, host: @escaping () -> PickerHost?) {
    channel = FlutterMethodChannel(name: "comicnotes/icloud-drive-sync", binaryMessenger: messenger)
    self.host = host
    super.init()
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self else { result(FlutterMethodNotImplemented); return }
      self.handle(call, result: result)
    }
  }

  private enum Failure: Error {
    case pickerUnavailable, folderUnavailable, notICloudFolder, invalidArguments, invalidEntry
    case tooLarge, cloudPending, coordinationFailed

    var reply: FlutterError {
      let code: String
      let message: String
      switch self {
      case .pickerUnavailable:
        (code, message) = ("picker_unavailable", "请关闭当前系统窗口，再选择同步文件夹。")
      case .folderUnavailable:
        (code, message) = ("folder_unavailable", "同步文件夹无法访问，请重新选择。")
      case .notICloudFolder:
        (code, message) = ("not_icloud_folder", "请选择 iCloud Drive 里的专用文件夹。")
      case .invalidArguments, .invalidEntry:
        (code, message) = ("invalid_arguments", "同步文件路径或参数无效。")
      case .tooLarge:
        (code, message) = ("too_large", "同步文件超过允许的大小。")
      case .cloudPending:
        (code, message) = ("cloud_pending", "iCloud Drive 正在下载同步文件，请稍后重试。")
      case .coordinationFailed:
        (code, message) = ("folder_io", "同步文件暂时无法读写，请检查 iCloud Drive。")
      }
      return FlutterError(code: code, message: message, details: nil)
    }
  }

  private func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    switch call.method {
    case "choose":
      choose(result)
    case "status":
      run(result) {
        do { return try self.withFolder { ["name": $0.lastPathComponent] } }
        catch Failure.folderUnavailable { return nil }
      }
    case "clear":
      run(result) {
        self.defaults.removeObject(forKey: Self.bookmarkKey)
        return nil
      }
    case "list", "read", "mkdir", "write", "move", "delete", "replaceIfMatches":
      run(result) {
        try self.withFolder { try self.operate(call, in: $0) }
      }
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  private func choose(_ result: @escaping FlutterResult) {
    guard !choosing, let host = host() else { result(Failure.pickerUnavailable.reply); return }
    #if os(macOS)
    guard host.attachedSheet == nil else { result(Failure.pickerUnavailable.reply); return }
    choosing = true
    let panel = NSOpenPanel()
    panel.title = ManjianLocale.text("选择 iCloud Drive 同步文件夹", "iCloud Drive の同期フォルダを選択")
    panel.message = ManjianLocale.text("请在 iCloud Drive 里选择或新建一个漫笺专用文件夹，并在其他设备选择同一个文件夹。", "iCloud Drive で漫箋専用のフォルダを選択または作成し、ほかの端末でも同じフォルダを選んでください。")
    panel.prompt = ManjianLocale.text("选择文件夹", "フォルダを選択")
    panel.canChooseDirectories = true
    panel.canChooseFiles = false
    panel.canCreateDirectories = true
    panel.allowsMultipleSelection = false
    panel.directoryURL = iCloudRoot
    panel.beginSheetModal(for: host) { response in
      self.saveSelection(response == .OK ? panel.url : nil, result: result)
    }
    #else
    choosing = true
    let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.folder], asCopy: false)
    picker.title = ManjianLocale.text("选择 iCloud Drive 同步文件夹", "iCloud Drive の同期フォルダを選択")
    picker.allowsMultipleSelection = false
    picker.delegate = self
    self.picker = picker
    pickReply = result
    host.present(picker, animated: true)
    picker.presentationController?.delegate = self
    #endif
  }

  private func saveSelection(_ url: URL?, result: @escaping FlutterResult) {
    guard let url else {
      choosing = false
      result(nil)
      return
    }
    run({ value in
      self.choosing = false
      result(value)
    }) {
      #if os(iOS)
      // The Files picker supplies a security-scoped URL. The open panel
      // already extends the sandbox on macOS even if it gives no scope token.
      guard url.startAccessingSecurityScopedResource() else { throw Failure.folderUnavailable }
      defer { url.stopAccessingSecurityScopedResource() }
      #endif
      let directory = try self.selectedDirectory(url)
      let bookmark = try self.bookmark(for: url)
      self.defaults.set(bookmark, forKey: Self.bookmarkKey)
      return ["name": directory.lastPathComponent]
    }
  }

  private var iCloudRoot: URL {
    #if os(macOS)
    // Foundation's home can point into the app sandbox. CloudDocs lives
    // beneath the login account's home, as recorded in the user database.
    let home: String
    if let accountHome = getpwuid(getuid())?.pointee.pw_dir {
      home = String(cString: accountHome)
    } else {
      home = NSHomeDirectoryForUser(NSUserName()) ?? NSHomeDirectory()
    }
    #else
    let home = "/var/mobile"
    #endif
    return URL(fileURLWithPath: home, isDirectory: true)
      .appendingPathComponent("Library/Mobile Documents/com~apple~CloudDocs", isDirectory: true)
  }

  private func selectedDirectory(_ url: URL) throws -> URL {
    let directory = url.resolvingSymlinksInPath().standardizedFileURL
    let cloud = iCloudRoot.resolvingSymlinksInPath().standardizedFileURL
    let selectedComponents = directory.pathComponents
    let cloudComponents = cloud.pathComponents
    guard url.isFileURL, selectedComponents.count > cloudComponents.count,
          selectedComponents.starts(with: cloudComponents) else {
      #if os(macOS)
      // Log provider ancestry only; omit user-directory and selection names.
      let provider = ["Library", "Mobile Documents", "com~apple~CloudDocs"]
      let selectedProvider = selectedComponents.indices.contains { index in
        selectedComponents[index...].starts(with: provider)
      }
      NSLog("Manjian iCloud folder refused: selected CloudDocs ancestry=%@, expected root suffix=%@, selected depth=%ld, expected depth=%ld",
        selectedProvider ? "present" : "absent", cloudComponents.suffix(3).joined(separator: "/"),
        selectedComponents.count, cloudComponents.count)
      #endif
      throw Failure.notICloudFolder
    }
    let attrs = try directory.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
    guard attrs.isDirectory == true, attrs.isSymbolicLink != true else { throw Failure.folderUnavailable }
    return directory
  }

  private func bookmark(for url: URL) throws -> Data {
    #if os(macOS)
    let options: URL.BookmarkCreationOptions = .withSecurityScope
    #else
    let options: URL.BookmarkCreationOptions = .minimalBookmark
    #endif
    return try url.bookmarkData(options: options, includingResourceValuesForKeys: nil, relativeTo: nil)
  }

  private func withFolder<T>(_ operation: (URL) throws -> T) throws -> T {
    guard let bookmark = defaults.data(forKey: Self.bookmarkKey) else { throw Failure.folderUnavailable }
    #if os(macOS)
    let options: URL.BookmarkResolutionOptions = [.withSecurityScope, .withoutUI, .withoutMounting]
    #else
    let options: URL.BookmarkResolutionOptions = [.withoutUI]
    #endif
    var stale = false
    let url: URL
    do {
      url = try URL(resolvingBookmarkData: bookmark, options: options, relativeTo: nil, bookmarkDataIsStale: &stale)
    } catch {
      throw Failure.folderUnavailable
    }
    guard url.startAccessingSecurityScopedResource() else { throw Failure.folderUnavailable }
    defer { url.stopAccessingSecurityScopedResource() }
    let directory: URL
    do { directory = try selectedDirectory(url) }
    catch { throw Failure.folderUnavailable }
    if stale {
      // Refresh only after resolving the bookmark, regaining scope and
      // verifying the current location. Keep it if iCloud is unreachable.
      defaults.set(try self.bookmark(for: url), forKey: Self.bookmarkKey)
    }
    return try operation(directory)
  }

  private func run(_ result: @escaping FlutterResult, operation: @escaping () throws -> Any?) {
    worker.async {
      let value: Any?
      do {
        value = try operation()
      } catch let error as Failure {
        let reply = error.reply
        NSLog("Manjian iCloud operation paused: %@", reply.code)
        value = reply
      } catch {
        let issue = error as NSError
        NSLog("Manjian iCloud file operation failed: %@ / %ld", issue.domain, issue.code)
        value = FlutterError(code: "folder_io", message: "同步文件暂时无法读写，请检查 iCloud Drive。",
          details: ["domain": issue.domain, "code": issue.code])
      }
      DispatchQueue.main.async { result(value) }
    }
  }

  private func operate(_ call: FlutterMethodCall, in root: URL) throws -> Any? {
    let args = call.arguments as? [String: Any]
    switch call.method {
    case "list":
      let path = try Self.relativePath(call.arguments, allowRoot: true)
      guard let directory = try directory(path, in: root) else { return nil }
      let entries = try coordinatedRead(directory) { try self.children(in: $0) }
      let placeholders = entries.filter(\.legacyPlaceholder)
      for entry in placeholders {
        try files.startDownloadingUbiquitousItem(at: entry.url)
      }
      if !placeholders.isEmpty { throw Failure.cloudPending }
      return entries.map(\.reply)
    case "read":
      let path = try Self.relativePath(args?["path"])
      guard let max = args?["maxBytes"] as? Int, (0...Self.maximumBytes).contains(max) else {
        throw Failure.invalidArguments
      }
      guard let bytes = try read(path, in: root, maxBytes: max) else { return nil }
      return FlutterStandardTypedData(bytes: bytes)
    case "mkdir":
      let path = try Self.relativePath(call.arguments)
      return try coordinatedParent(of: path, in: root) { parent, name in
        if let found = try self.child(named: name, in: parent) {
          try self.checkAvailable(found)
          guard found.directory else { throw Failure.invalidEntry }
          return false
        }
        let url = parent.appendingPathComponent(name, isDirectory: true)
        do { try self.files.createDirectory(at: url, withIntermediateDirectories: false) }
        catch where Self.exists(error) {
          guard try self.child(named: name, in: parent)?.directory == true else { throw error }
          return false
        }
        return true
      }
    case "write":
      let path = try Self.relativePath(args?["path"])
      guard let bytes = args?["bytes"] as? FlutterStandardTypedData, let createOnly = args?["createOnly"] as? Bool else {
        throw Failure.invalidArguments
      }
      guard bytes.data.count <= Self.maximumBytes else { throw Failure.tooLarge }
      return try write(bytes.data, to: path, in: root, createOnly: createOnly)
    case "replaceIfMatches":
      let path = try Self.relativePath(args?["path"])
      guard let expected = args?["expected"] as? FlutterStandardTypedData,
            let replacement = args?["replacement"] as? FlutterStandardTypedData else {
        throw Failure.invalidArguments
      }
      guard expected.data.count <= Self.maximumBytes, replacement.data.count <= Self.maximumBytes else {
        throw Failure.tooLarge
      }
      return try replaceIfMatches(path, in: root, expected: expected.data, replacement: replacement.data)
    case "move":
      let from = try Self.relativePath(args?["from"])
      let to = try Self.relativePath(args?["to"])
      guard from != to, let overwrite = args?["overwrite"] as? Bool,
            let bytes = try read(from, in: root, maxBytes: Self.maximumBytes) else { throw Failure.invalidArguments }
      // Publish at the final filename first. File Provider tracks writes and
      // removals in the existing parent with the selected folder's scope.
      guard try write(bytes, to: to, in: root, createOnly: !overwrite) else { return false }
      _ = try remove(from, in: root)
      return true
    case "delete":
      return try remove(Self.relativePath(call.arguments), in: root)
    default:
      return FlutterMethodNotImplemented
    }
  }

  private struct Entry {
    let url: URL
    let directory: Bool
    let size: Int?
    let pending: Bool
    let legacyPlaceholder: Bool

    var reply: [String: Any] {
      var result: [String: Any] = ["name": url.lastPathComponent, "directory": directory]
      if let size { result["size"] = size }
      return result
    }
  }

  private func children(in directory: URL, named filter: String? = nil) throws -> [Entry] {
    let keys: Set<URLResourceKey> = [.isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey,
      .ubiquitousItemDownloadingStatusKey]
    let urls = try files.contentsOfDirectory(at: directory, includingPropertiesForKeys: Array(keys))
    var matches: [String: Entry] = [:]
    for url in urls {
      let raw = url.lastPathComponent
      let placeholder = raw.hasPrefix(".") && raw.hasSuffix(".icloud") && raw.count > ".icloud".count + 1
      let name = placeholder ? String(raw.dropFirst().dropLast(".icloud".count)) : raw
      guard Self.safeComponent(name), filter == nil || filter == name else { continue }
      if placeholder {
        if matches[name] == nil {
          matches[name] = Entry(url: directory.appendingPathComponent(name), directory: false, size: nil,
            pending: true, legacyPlaceholder: true)
        }
        continue
      }
      let values = try url.resourceValues(forKeys: keys)
      guard values.isSymbolicLink != true, values.isDirectory == true || values.isRegularFile == true else {
        if filter != nil { throw Failure.invalidEntry }
        continue
      }
      let isDirectory = values.isDirectory == true
      let size = isDirectory ? nil : values.fileSize
      matches[name] = Entry(url: url, directory: isDirectory, size: size,
        pending: values.ubiquitousItemDownloadingStatus == .notDownloaded, legacyPlaceholder: false)
    }
    return matches.values.sorted { $0.url.lastPathComponent < $1.url.lastPathComponent }
  }

  private func child(named name: String, in directory: URL) throws -> Entry? {
    try children(in: directory, named: name).first
  }

  private func checkAvailable(_ entry: Entry) throws {
    if entry.pending && !entry.directory {
      try files.startDownloadingUbiquitousItem(at: entry.url)
      throw Failure.cloudPending
    }
  }

  private func directory(_ path: [String], in root: URL) throws -> URL? {
    var parent = root
    for name in path {
      guard let entry = try coordinatedRead(parent, { try self.child(named: name, in: $0) }) else { return nil }
      try checkAvailable(entry)
      guard entry.directory else { throw Failure.invalidEntry }
      let resolved = entry.url.resolvingSymlinksInPath().standardizedFileURL
      guard resolved.path.hasPrefix(root.path + "/") else { throw Failure.invalidEntry }
      parent = resolved
    }
    return parent
  }

  private func read(_ path: [String], in root: URL, maxBytes: Int) throws -> Data? {
    guard let name = path.last, let parent = try directory(Array(path.dropLast()), in: root),
          let entry = try coordinatedRead(parent, { try self.child(named: name, in: $0) }) else { return nil }
    // Some providers report permission denied when asked to coordinate a
    // nonexistent child. Checking the existing parent distinguishes absence.
    // A coordinated read can hydrate a visible File Provider item on demand.
    // Only a legacy placeholder lacks a concrete file item to coordinate.
    if entry.legacyPlaceholder { try checkAvailable(entry) }
    guard !entry.directory else { throw Failure.invalidEntry }
    if let size = entry.size, size > maxBytes { throw Failure.tooLarge }
    return try coordinatedRead(entry.url) { try self.readBytes(at: $0, maxBytes: maxBytes) }
  }

  private func readBytes(at url: URL, maxBytes: Int) throws -> Data {
    let values = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
    guard values.isRegularFile == true, values.isSymbolicLink != true else { throw Failure.invalidEntry }
    let handle = try FileHandle(forReadingFrom: url)
    defer { try? handle.close() }
    var bytes = Data()
    while let chunk = try handle.read(upToCount: min(1024 * 1024, maxBytes + 1 - bytes.count)),
          !chunk.isEmpty {
      bytes.append(chunk)
      guard bytes.count <= maxBytes else { throw Failure.tooLarge }
    }
    return bytes
  }

  private func replaceIfMatches(_ path: [String], in root: URL, expected: Data, replacement: Data) throws -> Bool {
    guard let name = path.last, let parent = try directory(Array(path.dropLast()), in: root) else { return false }
    return try coordinatedWrite(parent) { directory in
      guard let current = try self.child(named: name, in: directory) else { return false }
      try self.checkAvailable(current)
      // Coordinate the child too. A coordinator on a plain parent directory
      // doesn't serialize writes with editors coordinating individual files.
      return try self.coordinatedWrite(current.url) { target in
        do {
          guard try self.readBytes(at: target, maxBytes: expected.count) == expected else { return false }
        } catch Failure.tooLarge {
          return false
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile {
          return false
        }
        try replacement.write(to: target, options: .atomic)
        return true
      }
    }
  }

  private func write(_ bytes: Data, to path: [String], in root: URL, createOnly: Bool) throws -> Bool {
    try coordinatedParent(of: path, in: root) { parent, name in
      if let existing = try self.child(named: name, in: parent) {
        guard !existing.directory else { throw Failure.invalidEntry }
        if createOnly { return false }
        try self.checkAvailable(existing)
      }
      let target = parent.appendingPathComponent(name, isDirectory: false)
      do { try bytes.write(to: target, options: createOnly ? .withoutOverwriting : .atomic) }
      catch where createOnly && Self.exists(error) { return false }
      return true
    }
  }

  private func remove(_ path: [String], in root: URL) throws -> Bool {
    guard let name = path.last, let parent = try directory(Array(path.dropLast()), in: root) else { return false }
    return try coordinatedWrite(parent) { coordinated in
      guard let entry = try self.child(named: name, in: coordinated) else { return false }
      try self.checkAvailable(entry)
      guard !entry.directory else { throw Failure.invalidEntry }
      try self.files.removeItem(at: entry.url)
      return true
    }
  }

  private func coordinatedParent<T>(of path: [String], in root: URL, _ operation: (URL, String) throws -> T) throws -> T {
    guard let name = path.last, let parent = try directory(Array(path.dropLast()), in: root) else {
      throw Failure.invalidEntry
    }
    return try coordinatedWrite(parent) { try operation($0, name) }
  }

  private func coordinatedRead<T>(_ url: URL, _ operation: (URL) throws -> T) throws -> T {
    var issue: NSError?
    var result: Result<T, Error>?
    NSFileCoordinator().coordinate(readingItemAt: url, options: .withoutChanges, error: &issue) { coordinated in
      result = Result { try operation(coordinated) }
    }
    if let issue { throw issue }
    guard let result else { throw Failure.coordinationFailed }
    return try result.get()
  }

  private func coordinatedWrite<T>(_ url: URL, _ operation: (URL) throws -> T) throws -> T {
    var issue: NSError?
    var result: Result<T, Error>?
    NSFileCoordinator().coordinate(writingItemAt: url, options: [], error: &issue) { coordinated in
      result = Result { try operation(coordinated) }
    }
    if let issue { throw issue }
    guard let result else { throw Failure.coordinationFailed }
    return try result.get()
  }

  private static func exists(_ error: Error) -> Bool {
    let issue = error as NSError
    return (issue.domain == NSCocoaErrorDomain && issue.code == CocoaError.fileWriteFileExists.rawValue)
      || (issue.domain == NSPOSIXErrorDomain && issue.code == Int(EEXIST))
  }

  private static func relativePath(_ value: Any?, allowRoot: Bool = false) throws -> [String] {
    guard let path = value as? [String], path.count <= 8, path.allSatisfy(safeComponent),
          allowRoot || !path.isEmpty else { throw Failure.invalidArguments }
    return path
  }

  private static func safeComponent(_ name: String) -> Bool {
    !name.isEmpty && name.utf8.count <= 255 && !name.hasPrefix(".")
      && !name.contains("/") && !name.contains("\\")
      && name.unicodeScalars.allSatisfy { !CharacterSet.controlCharacters.contains($0) }
  }
}

#if os(iOS)
extension ICloudDriveSync: UIDocumentPickerDelegate, UIAdaptivePresentationControllerDelegate {
  func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
    if controller === picker { finishPick(urls.count == 1 ? urls.first : nil) }
  }

  func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
    if controller === picker { finishPick(nil) }
  }

  func presentationControllerDidDismiss(_ controller: UIPresentationController) {
    if controller.presentedViewController === picker { finishPick(nil) }
  }

  private func finishPick(_ url: URL?) {
    guard let result = pickReply else { return }
    pickReply = nil
    picker = nil
    saveSelection(url, result: result)
  }
}
#endif
