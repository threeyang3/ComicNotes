import Foundation
#if os(macOS)
import AppKit
import FlutterMacOS
#else
import Flutter
import UIKit
import UniformTypeIdentifiers
#endif

/// Keeps system folder grants alive while Dart opens files by absolute path.
/// Selecting a new download destination retains older grants for existing copies.
final class LibraryFolders: NSObject {
  #if os(macOS)
  typealias PickerHost = NSWindow
  #else
  typealias PickerHost = UIViewController
  private var picker: UIDocumentPickerViewController?
  private var selection: (Purpose, FlutterResult)?
  #endif

  private enum Purpose: String {
    case downloads, notes

    var title: String {
      switch self {
      case .downloads: return ManjianLocale.text("选择漫画下载目录", "マンガのダウンロード先を選択")
      case .notes: return ManjianLocale.text("选择便携笔记目录", "持ち運び用ノートの保存先を選択")
      }
    }

    var message: String {
      switch self {
      case .downloads: return ManjianLocale.text("之后下载的漫画将存到这个文件夹。现有副本保留在原位置。", "今後ダウンロードするマンガをこのフォルダに保存します。既存のコピーは元の場所に残ります。")
      case .notes: return ManjianLocale.text("便携笔记将保存到这个文件夹下的「漫笺笔记」。", "このフォルダ内の「漫笺笔记」に持ち運び用ノートを保存します。")
      }
    }
  }

  private struct Grant: Codable, Equatable {
    let id: String
    var name: String
    var lastPath: String
    var bookmark: Data

    func reply(path: String?) -> [String: String] {
      var result = ["id": id, "name": name]
      if let path { result["path"] = path }
      return result
    }
  }

  private struct Settings: Codable, Equatable {
    var downloads: [Grant] = []
    var notes: Grant?
    var activeDownloadId: String?
  }

  private final class Scope {
    let url: URL
    let directory: URL
    private let accessed: Bool

    init(_ url: URL, allowPanelAccess: Bool = false) throws {
      let accessed = url.startAccessingSecurityScopedResource()
      let directory = url.resolvingSymlinksInPath().standardizedFileURL
      #if os(iOS)
      // Files can present the app's own Documents directory with no external
      // scope. Accessing the canonical sandbox directory needs no token.
      let container = URL(fileURLWithPath: NSHomeDirectory()).resolvingSymlinksInPath().standardizedFileURL.path
      let local = directory.path.hasPrefix(container + "/")
      #else
      let local = false
      #endif
      guard accessed || allowPanelAccess || local else { throw Failure.unavailable }
      do {
        let values = try directory.resourceValues(forKeys: [.isDirectoryKey])
        guard url.isFileURL, directory.path.hasPrefix("/"), values.isDirectory == true,
              FileManager.default.isReadableFile(atPath: directory.path) else { throw Failure.unavailable }
      } catch {
        if accessed { url.stopAccessingSecurityScopedResource() }
        throw error
      }
      self.url = url
      self.directory = directory
      self.accessed = accessed
    }

    var writable: Bool { FileManager.default.isWritableFile(atPath: directory.path) }

    deinit {
      if accessed { url.stopAccessingSecurityScopedResource() }
    }
  }

  private enum Failure: Error {
    case invalidPurpose, busy, unavailable, notWritable, bookmarkUnavailable, invalidNote, coordinationFailed

    var reply: FlutterError {
      let code: String
      let message: String
      switch self {
      case .invalidPurpose:
        (code, message) = ("invalid_purpose", "保存位置类型无效。")
      case .busy:
        (code, message) = ("picker_unavailable", "请关闭当前文件选择窗口，再选择保存位置。")
      case .unavailable:
        (code, message) = ("folder_unavailable", "无法访问这个文件夹。请确认它在本机可用，或选择其他文件夹。")
      case .notWritable:
        (code, message) = ("folder_not_writable", "这个文件夹不可写。请检查权限，或选择本机可写的文件夹。")
      case .bookmarkUnavailable:
        (code, message) = ("bookmark_unavailable", "系统无法保留对这个文件夹的访问。请重新选择或使用本机文件夹。")
      case .invalidNote:
        (code, message) = ("invalid_note", "无法写入这个便携笔记路径。")
      case .coordinationFailed:
        (code, message) = ("folder_io", "暂时无法更新便携笔记。请检查文件夹和文件权限。")
      }
      return FlutterError(code: code, message: message, details: nil)
    }
  }

  private static let settingsKey = "ManjianLibraryFoldersV1"
  private static let notesDirectoryName = "漫笺笔记"
  private static let maximumNoteBytes = 8 * 1024 * 1024
  private let channel: FlutterMethodChannel
  private let host: () -> PickerHost?
  private let worker = DispatchQueue(label: "com.manjian.library-folders", qos: .utility)
  private let defaults = UserDefaults.standard
  private var choosing = false
  // Only the worker modifies settings or any live grant.
  private var scopes: [String: Scope] = [:]

  init(messenger: FlutterBinaryMessenger, host: @escaping () -> PickerHost?) {
    channel = FlutterMethodChannel(name: "comicnotes/library-folders", binaryMessenger: messenger)
    self.host = host
    super.init()
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self else { result(FlutterMethodNotImplemented); return }
      self.handle(call, result: result)
    }
  }

  private func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    switch call.method {
    case "restore":
      run(result) { try self.restore() }
    case "replaceNoteIfMatches":
      run(result) { try self.replaceNoteIfMatches(call.arguments) }
    case "choose", "useDefault":
      guard let raw = call.arguments as? String, let purpose = Purpose(rawValue: raw) else {
        result(Failure.invalidPurpose.reply); return
      }
      guard !choosing else { result(Failure.busy.reply); return }
      if call.method == "choose" {
        choose(purpose, result: result)
      } else {
        run(result) {
          var settings = try self.settings()
          let retiredNotesId = purpose == .notes ? settings.notes?.id : nil
          switch purpose {
          case .downloads: settings.activeDownloadId = nil
          case .notes: settings.notes = nil
          }
          try self.save(settings)
          if let retiredNotesId { self.scopes.removeValue(forKey: retiredNotesId) }
          return nil
        }
      }
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  private func replaceNoteIfMatches(_ arguments: Any?) throws -> Bool {
    guard let args = arguments as? [String: Any], let locationId = args["locationId"] as? String,
          let path = args["path"] as? [String],
          path.count == 2, path[0] == Self.notesDirectoryName,
          path[1].range(of: #"\Anote-[a-f0-9]{64}\.md\z"#, options: .regularExpression) != nil,
          let expected = (args["expected"] as? FlutterStandardTypedData)?.data,
          let replacement = (args["replacement"] as? FlutterStandardTypedData)?.data,
          expected.count <= Self.maximumNoteBytes, replacement.count <= Self.maximumNoteBytes else {
      throw Failure.invalidNote
    }
    guard let grant = try settings().notes, grant.id == locationId,
          let scope = scopes[grant.id] else { throw Failure.unavailable }
    guard scope.writable else { throw Failure.notWritable }
    let parent = scope.directory.appendingPathComponent(Self.notesDirectoryName, isDirectory: true)
    let name = path[1]
    do {
      try Self.verifyDirectory(parent, directlyUnder: scope.directory)
      return try Self.coordinatedWrite(parent) { coordinated in
        try Self.verifyDirectory(coordinated, directlyUnder: scope.directory)
        // Ask the parent which names exist before coordinating a child.
        // Some file providers report denied for a missing child URL.
        let names = try FileManager.default.contentsOfDirectory(atPath: coordinated.path)
        guard names.contains(name) else { return false }
        let child = coordinated.appendingPathComponent(name)
        try Self.verifyNote(child, name: name, directlyUnder: coordinated)
        return try Self.coordinatedWrite(child) { target in
          try Self.verifyDirectory(coordinated, directlyUnder: scope.directory)
          try Self.verifyNote(target, name: name, directlyUnder: coordinated)
          let handle = try FileHandle(forReadingFrom: target)
          defer { try? handle.close() }
          var actual = Data()
          while let chunk = try handle.read(upToCount: min(64 * 1024, expected.count + 1 - actual.count)),
                !chunk.isEmpty {
            actual.append(chunk)
            if actual.count > expected.count { return false }
          }
          guard actual == expected else { return false }
          try replacement.write(to: target, options: .atomic)
          return true
        }
      }
    } catch let missing as CocoaError where missing.code == .fileNoSuchFile || missing.code == .fileReadNoSuchFile {
      return false
    }
  }

  private static func verifyDirectory(_ directory: URL, directlyUnder root: URL) throws {
    let values = try directory.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
    let canonical = directory.resolvingSymlinksInPath().standardizedFileURL
    guard values.isDirectory == true, values.isSymbolicLink != true,
          canonical.lastPathComponent == Self.notesDirectoryName,
          canonical.deletingLastPathComponent().path == root.path else { throw Failure.invalidNote }
  }

  private static func verifyNote(_ file: URL, name: String, directlyUnder directory: URL) throws {
    let values = try file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
    let canonical = file.resolvingSymlinksInPath().standardizedFileURL
    guard values.isRegularFile == true, values.isSymbolicLink != true,
          canonical.lastPathComponent == name, canonical.deletingLastPathComponent().path == directory.path else {
      throw Failure.invalidNote
    }
  }

  private static func coordinatedWrite<T>(_ url: URL, _ body: (URL) throws -> T) throws -> T {
    var issue: NSError?
    var outcome: Result<T, Error>?
    NSFileCoordinator().coordinate(writingItemAt: url, options: [], error: &issue) { coordinated in
      outcome = Result { try body(coordinated) }
    }
    if let issue { throw issue }
    guard let outcome else { throw Failure.coordinationFailed }
    return try outcome.get()
  }

  private func choose(_ purpose: Purpose, result: @escaping FlutterResult) {
    guard let host = host() else { result(Failure.busy.reply); return }
    #if os(macOS)
    guard host.attachedSheet == nil else { result(Failure.busy.reply); return }
    choosing = true
    let panel = NSOpenPanel()
    panel.title = purpose.title
    panel.message = purpose.message
    panel.prompt = ManjianLocale.text("选择文件夹", "フォルダを選択")
    panel.canChooseDirectories = true
    panel.canChooseFiles = false
    panel.canCreateDirectories = true
    panel.allowsMultipleSelection = false
    panel.beginSheetModal(for: host) { response in
      self.finishSelection(response == .OK ? panel.url : nil, purpose: purpose, result: result)
    }
    #else
    choosing = true
    let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.folder], asCopy: false)
    picker.title = purpose.title
    picker.allowsMultipleSelection = false
    picker.delegate = self
    self.picker = picker
    selection = (purpose, result)
    host.present(picker, animated: true)
    picker.presentationController?.delegate = self
    #endif
  }

  private func finishSelection(_ url: URL?, purpose: Purpose, result: @escaping FlutterResult) {
    guard let url else { choosing = false; result(nil); return }
    run({ value in
      self.choosing = false
      result(value)
    }) {
      #if os(macOS)
      // NSOpenPanel grants immediate access even when the picker URL has no explicit scope.
      let picked = try Scope(url, allowPanelAccess: true)
      #else
      let picked = try Scope(url)
      #endif
      guard picked.writable else { throw Failure.notWritable }
      let bookmark = try self.bookmark(for: picked.url)
      let restored = try self.open(bookmark).scope
      guard restored.directory.path == picked.directory.path, restored.writable else {
        throw Failure.bookmarkUnavailable
      }
      var settings = try self.settings()
      let path = restored.directory.path
      let candidates = purpose == .downloads ? settings.downloads : [settings.notes].compactMap { $0 }
      let sameDirectory = candidates.first { grant in
        if self.scopes[grant.id]?.directory.path == path { return true }
        if let reopened = try? self.open(grant.bookmark).scope { return reopened.directory.path == path }
        return grant.lastPath == path
      }
      let grant = Grant(id: sameDirectory?.id ?? UUID().uuidString.lowercased(), name: restored.directory.lastPathComponent,
                        lastPath: path, bookmark: bookmark)
      let retiredNotesId = purpose == .notes && settings.notes?.id != grant.id ? settings.notes?.id : nil
      switch purpose {
      case .downloads:
        if let index = settings.downloads.firstIndex(where: { $0.id == grant.id }) {
          settings.downloads[index] = grant
        } else {
          settings.downloads.append(grant)
        }
        settings.activeDownloadId = grant.id
      case .notes:
        settings.notes = grant
      }
      try self.save(settings)
      self.scopes[grant.id] = restored
      if let retiredNotesId { self.scopes.removeValue(forKey: retiredNotesId) }
      return grant.reply(path: path)
    }
  }

  private func restore() throws -> [String: Any] {
    var settings = try self.settings()
    let before = settings
    var retained: [String: Scope] = [:]
    let active = settings.activeDownloadId
    let downloads = settings.downloads.indices.map { index in
      let requireWrite = settings.downloads[index].id == active
      return restore(&settings.downloads[index], requireWrite: requireWrite, retaining: &retained)
    }
    let notes = settings.notes.map { grant in
      var grant = grant
      let reply = restore(&grant, requireWrite: true, retaining: &retained)
      settings.notes = grant
      return reply
    }
    if before != settings { try save(settings) }
    scopes = retained
    return ["downloads": downloads, "notes": notes as Any? ?? NSNull(), "activeDownloadId": active as Any? ?? NSNull()]
  }

  private func restore(_ grant: inout Grant, requireWrite: Bool, retaining retained: inout [String: Scope]) -> [String: String] {
    do {
      let opened = try open(grant.bookmark)
      if opened.stale { grant.bookmark = try bookmark(for: opened.scope.url) }
      grant.lastPath = opened.scope.directory.path
      grant.name = opened.scope.directory.lastPathComponent
      retained[grant.id] = opened.scope
      return grant.reply(path: requireWrite && !opened.scope.writable ? nil : grant.lastPath)
    } catch {
      // Keep the grant's stable ID and bookmark so it can be retried after
      // a provider comes online or the user reauthorizes the same directory.
      return grant.reply(path: nil)
    }
  }

  private func open(_ bookmark: Data) throws -> (scope: Scope, stale: Bool) {
    #if os(macOS)
    let options: URL.BookmarkResolutionOptions = [.withSecurityScope, .withoutUI, .withoutMounting]
    #else
    let options: URL.BookmarkResolutionOptions = [.withoutUI]
    #endif
    do {
      var stale = false
      let url = try URL(resolvingBookmarkData: bookmark, options: options, relativeTo: nil, bookmarkDataIsStale: &stale)
      return (try Scope(url), stale)
    } catch {
      throw Failure.bookmarkUnavailable
    }
  }

  private func bookmark(for url: URL) throws -> Data {
    #if os(macOS)
    let options: URL.BookmarkCreationOptions = .withSecurityScope
    #else
    let options: URL.BookmarkCreationOptions = .minimalBookmark
    #endif
    do {
      return try url.bookmarkData(options: options, includingResourceValuesForKeys: nil, relativeTo: nil)
    } catch {
      throw Failure.bookmarkUnavailable
    }
  }

  private func settings() throws -> Settings {
    guard let data = defaults.data(forKey: Self.settingsKey) else { return Settings() }
    return try JSONDecoder().decode(Settings.self, from: data)
  }

  private func save(_ settings: Settings) throws {
    defaults.set(try JSONEncoder().encode(settings), forKey: Self.settingsKey)
  }

  private func run(_ result: @escaping FlutterResult, operation: @escaping () throws -> Any?) {
    worker.async {
      let value: Any?
      do { value = try operation() }
      catch let error as Failure { value = error.reply }
      catch { value = Failure.unavailable.reply }
      DispatchQueue.main.async { result(value) }
    }
  }
}

#if os(iOS)
extension LibraryFolders: UIDocumentPickerDelegate, UIAdaptivePresentationControllerDelegate {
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
    guard let (purpose, result) = selection else { return }
    selection = nil
    picker = nil
    finishSelection(url, purpose: purpose, result: result)
  }
}
#endif
