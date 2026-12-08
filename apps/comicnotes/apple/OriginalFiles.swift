import Foundation

/// The library stores an opaque locator. Keep bookmark data outside
/// Application Support so an in-app library restore can keep current grants
/// without exporting the credentials as part of the snapshot.
final class IPadOriginalFiles {
  #if os(macOS)
  private static let locatorPrefix = "macos-bookmark:"
  private static let bookmarkOptions: URL.BookmarkCreationOptions = [.withSecurityScope, .securityScopeAllowOnlyReadAccess]
  private static let resolveOptions: URL.BookmarkResolutionOptions = [.withoutUI, .withSecurityScope]
  #else
  private static let locatorPrefix = "ios-bookmark:"
  private static let bookmarkOptions: URL.BookmarkCreationOptions = [.minimalBookmark]
  private static let resolveOptions: URL.BookmarkResolutionOptions = [.withoutUI]
  #endif
  private static let maximumReadSize = 8 * 1024 * 1024
  private let worker = DispatchQueue(label: "com.manjian.original-files", qos: .userInitiated)
  private let directory: URL
  private let container: URL
  private let leaseLock = NSLock()
  private var leases: [String: ReadLease] = [:]
  private var presentersEnabled = true

  struct OpenedFile {
    let path: String
    let lease: String
    let size: Int
  }

  enum ReadError: Error {
    case changed
  }

  private struct FileVersion: Equatable {
    let size: Int
    let modified: Date?
    let attributesModified: Date?
    let identity: NSObject?
    let generation: NSObject?
  }

  private final class ReadLease: NSObject, NSFilePresenter {
    let url: URL
    let access: Access
    let directoryAccess: Bool
    let version: FileVersion
    let presentedItemOperationQueue: OperationQueue = {
      let queue = OperationQueue()
      queue.maxConcurrentOperationCount = 1
      return queue
    }()
    private let stateLock = NSLock()
    private var invalidated = false

    init(url: URL, access: Access, directoryAccess: Bool, version: FileVersion) {
      self.url = url
      self.access = access
      self.directoryAccess = directoryAccess
      self.version = version
    }

    var presentedItemURL: URL? { url }
    var folder: URL? { directoryAccess ? access.url : nil }
    var isInvalidated: Bool { stateLock.withLock { invalidated } }

    func presentedItemDidChange() { invalidate() }
    func presentedItemDidMove(to newURL: URL) { invalidate() }

    func accommodatePresentedItemDeletion(completionHandler: @escaping (Error?) -> Void) {
      invalidate()
      completionHandler(nil)
    }

    private func invalidate() {
      stateLock.withLock { invalidated = true }
    }
  }

  private struct Bookmark: Codable {
    var data: Data
    // A selected folder's bookmark grants access to its descendants. Keep
    // the child relative to that folder so a moved root can still be resolved.
    let child: [String]
  }

  private final class Access {
    let url: URL
    private let scoped: Bool

    init(_ url: URL, container: URL) throws {
      guard url.isFileURL else { throw CocoaError(.fileReadUnsupportedScheme) }
      let scoped = url.startAccessingSecurityScopedResource()
      guard scoped || IPadOriginalFiles.contains(url, in: container) else {
        throw CocoaError(.fileReadNoPermission)
      }
      self.url = url
      self.scoped = scoped
    }

    deinit {
      if scoped { url.stopAccessingSecurityScopedResource() }
    }
  }

  init(libraryDirectory: URL, container: URL = URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true)) {
    self.directory = libraryDirectory.appendingPathComponent("original-file-references", isDirectory: true)
    self.container = container
  }

  static func isDurableSelection(_ url: URL, container: URL = URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true)) -> Bool {
    guard url.isFileURL else { return false }
    let inbox = container.appendingPathComponent("Documents/Inbox", isDirectory: true)
    let temporary = container.appendingPathComponent("tmp", isDirectory: true)
    return !contains(url, in: inbox) && !contains(url, in: temporary)
  }

  func create(path: String, selection: ManjianLocalFilesInbox.Selection,
              completion: @escaping (Result<String, Error>) -> Void) {
    run(completion) {
      let requested = URL(fileURLWithPath: path).standardizedFileURL
      guard selection.canReference, path.hasPrefix("/"), !path.contains("\0"),
            ManjianLocalFilesInbox.extensions.contains(requested.pathExtension.lowercased()),
            Self.isDurableSelection(requested, container: self.container) else {
        throw CocoaError(.fileReadNoPermission)
      }
      for item in selection.items {
        let anchor = item.url.standardizedFileURL
        let prefix = anchor.pathComponents
        guard requested.pathComponents.starts(with: prefix),
              item.hasScope || Self.contains(anchor, in: self.container) else { continue }
        let child = Array(requested.pathComponents.dropFirst(prefix.count))
        // Keep the original scoped URL from the picker. Reconstructing it from
        // the path would discard the capability needed to make this bookmark.
        let target = try self.target(at: item.url, child: child)
        guard target.standardizedFileURL.path == requested.path else {
          throw CocoaError(.fileReadNoPermission)
        }
        let record = Bookmark(data: try Self.bookmark(for: item.url), child: child)
        let id = UUID()
        try FileManager.default.createDirectory(at: self.directory, withIntermediateDirectories: true)
        try self.save(record, at: self.recordURL(id))
        return Self.locatorPrefix + id.uuidString
      }
      throw CocoaError(.fileReadNoPermission)
    }
  }

  func open(_ locator: String, completion: @escaping (Result<OpenedFile, Error>) -> Void) {
    run(completion) {
      let recordURL = try self.recordURL(locator)
      var record = try JSONDecoder().decode(Bookmark.self, from: Data(contentsOf: recordURL))
      var stale = false
      let anchor = try URL(resolvingBookmarkData: record.data, options: Self.resolveOptions,
                           relativeTo: nil, bookmarkDataIsStale: &stale)
      let access = try Access(anchor, container: self.container)
      let target = try self.target(at: anchor, child: record.child)
      let folder = record.child.isEmpty ? nil : anchor
      let opened = try self.openReadLease(target: target, folder: folder, access: access)
      if stale, let data = try? Self.bookmark(for: access.url) {
        record.data = data
        // A blocked metadata refresh must not discard an otherwise usable open.
        try? self.save(record, at: recordURL)
      }
      return opened
    }
  }

  func openSelection(path: String, selection: ManjianLocalFilesInbox.Selection,
                     completion: @escaping (Result<OpenedFile, Error>) -> Void) {
    run(completion) {
      let requested = URL(fileURLWithPath: path).standardizedFileURL
      guard selection.canReference, path.hasPrefix("/"), !path.contains("\0"),
            ManjianLocalFilesInbox.extensions.contains(requested.pathExtension.lowercased()),
            let item = selection.items.first(where: { $0.url.standardizedFileURL.path == requested.path }) else {
        throw CocoaError(.fileReadNoPermission)
      }
      let access = try Access(item.url, container: self.container)
      let target = try self.target(at: access.url, child: [])
      return try self.openReadLease(target: target, folder: nil, access: access)
    }
  }

  private func openReadLease(target: URL, folder: URL?, access: Access) throws -> OpenedFile {
    let leaseID = UUID().uuidString
    do {
      return try coordinateFile(target, folder: folder) { url, _ in
        // Confirm access and record the version after materialization.
        let file = try FileHandle(forReadingFrom: url)
        try file.close()
        let version = try Self.fileVersion(at: url)
        // A provider can supply a different URL within an accessor. Retain
        // the authorized target for subsequent coordinated reads.
        let lease = ReadLease(url: target, access: access,
                              directoryAccess: folder != nil, version: version)
        leaseLock.withLock {
          leases[leaseID] = lease
          if presentersEnabled { NSFileCoordinator.addFilePresenter(lease) }
        }
        return OpenedFile(path: url.standardizedFileURL.path, lease: leaseID, size: version.size)
      }
    } catch {
      releaseLease(leaseID)
      throw error
    }
  }

  func read(_ leaseID: String, offset: Int, length: Int,
            completion: @escaping (Result<Data, Error>) -> Void) {
    run(completion) {
      // Hold the scope for the entire read, even if the reader closes while
      // File Provider is preparing access. Queued reads look up the lease when
      // they start and fail without performing I/O after a close.
      guard let lease = self.leaseLock.withLock({ self.leases[leaseID] }) else {
        throw CocoaError(.fileReadNoPermission)
      }
      guard offset >= 0, length >= 0, offset <= lease.version.size else {
        throw CocoaError(.fileReadUnknown)
      }
      guard !lease.isInvalidated else { throw ReadError.changed }
      let count = min(length, Self.maximumReadSize, lease.version.size - offset)
      return try self.coordinateFile(lease.url, folder: lease.folder, presenter: lease) { url, version in
        guard version == lease.version, !lease.isInvalidated else { throw ReadError.changed }
        if count == 0 { return Data() }
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        try file.seek(toOffset: UInt64(offset))
        let data = try file.read(upToCount: count) ?? Data()
        guard !lease.isInvalidated, try Self.fileVersion(at: url) == lease.version,
              data.count == count else { throw ReadError.changed }
        return data
      }
    }
  }

  func close(_ lease: String, completion: @escaping (Result<Void, Error>) -> Void) {
    releaseLease(lease)
    completion(.success(()))
  }

  /// Cocoa file presenters must be unregistered when iPadOS suspends the app.
  /// File identity is checked again on reads, including after foregrounding.
  func setPresentersEnabled(_ enabled: Bool) {
    leaseLock.withLock {
      guard enabled != presentersEnabled else { return }
      presentersEnabled = enabled
      for lease in leases.values {
        if enabled { NSFileCoordinator.addFilePresenter(lease) }
        else { NSFileCoordinator.removeFilePresenter(lease) }
      }
    }
  }

  private func releaseLease(_ id: String) {
    leaseLock.withLock {
      if let lease = leases.removeValue(forKey: id), presentersEnabled {
        NSFileCoordinator.removeFilePresenter(lease)
      }
    }
  }

  deinit {
    setPresentersEnabled(false)
  }

  func forget(_ locator: String, completion: @escaping (Result<Void, Error>) -> Void) {
    run(completion) {
      let url = try self.recordURL(locator)
      do { try FileManager.default.removeItem(at: url) }
      catch let error as CocoaError where error.code == .fileNoSuchFile { }
    }
  }

  private func coordinateFile<Value>(_ target: URL, folder: URL?,
                                     presenter: NSFilePresenter? = nil,
                                     operation: (URL, FileVersion) throws -> Value) throws -> Value {
    var coordinationError: NSError?
    var result: Result<Value, Error>?
    NSFileCoordinator(filePresenter: presenter).coordinate(
      readingItemAt: target, options: .withoutChanges, error: &coordinationError
    ) { url in
      result = Result {
        guard Self.isDurableSelection(url, container: self.container),
              folder.map({ Self.contains(url, in: $0) }) ?? true else {
          throw CocoaError(.fileReadNoPermission)
        }
        return try operation(url, Self.fileVersion(at: url))
      }
    }
    if let coordinationError { throw coordinationError }
    guard let result else { throw CocoaError(.fileReadUnknown) }
    return try result.get()
  }

  private static func fileVersion(at path: URL) throws -> FileVersion {
    // URL instances may cache resource values even when the item changes.
    var url = path
    url.removeAllCachedResourceValues()
    let values = try url.resourceValues(forKeys: [
      .isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey, .contentModificationDateKey,
      .attributeModificationDateKey, .fileResourceIdentifierKey, .generationIdentifierKey
    ])
    guard values.isRegularFile == true, values.isSymbolicLink != true,
          let size = values.fileSize, size >= 0,
          values.contentModificationDate != nil || values.generationIdentifier != nil else {
      throw CocoaError(.fileReadUnsupportedScheme)
    }
    return FileVersion(
      size: size,
      modified: values.contentModificationDate,
      attributesModified: values.attributeModificationDate,
      identity: values.fileResourceIdentifier as? NSObject,
      generation: values.generationIdentifier as? NSObject
    )
  }

  private func target(at anchor: URL, child: [String]) throws -> URL {
    let values = try anchor.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
    guard values.isSymbolicLink != true else { throw CocoaError(.fileReadNoPermission) }
    if child.isEmpty { return anchor }
    guard values.isDirectory == true,
          child.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." && !$0.contains("/") && !$0.contains("\0") }) else {
      throw CocoaError(.fileReadNoPermission)
    }
    let url = child.reduce(anchor) { $0.appendingPathComponent($1) }
    // Reject paths that discover a link partway down a selected directory.
    let expected = anchor.resolvingSymlinksInPath().standardizedFileURL.pathComponents + child
    guard url.resolvingSymlinksInPath().standardizedFileURL.pathComponents == expected else {
      throw CocoaError(.fileReadNoPermission)
    }
    return url
  }

  private static func contains(_ url: URL, in directory: URL) -> Bool {
    url.resolvingSymlinksInPath().standardizedFileURL.pathComponents.starts(with:
      directory.resolvingSymlinksInPath().standardizedFileURL.pathComponents)
  }

  private static func bookmark(for url: URL) throws -> Data {
    try url.bookmarkData(options: Self.bookmarkOptions, includingResourceValuesForKeys: nil, relativeTo: nil)
  }

  private func recordURL(_ locator: String) throws -> URL {
    guard locator.hasPrefix(Self.locatorPrefix),
          let id = UUID(uuidString: String(locator.dropFirst(Self.locatorPrefix.count))) else {
      throw CocoaError(.fileReadInvalidFileName)
    }
    return recordURL(id)
  }

  private func recordURL(_ id: UUID) -> URL {
    directory.appendingPathComponent(id.uuidString).appendingPathExtension("json")
  }

  private func save(_ value: Bookmark, at url: URL) throws {
    try JSONEncoder().encode(value).write(to: url, options: .atomic)
  }

  private func run<Value>(_ completion: @escaping (Result<Value, Error>) -> Void,
                          _ operation: @escaping () throws -> Value) {
    worker.async {
      let result = Result(catching: operation)
      DispatchQueue.main.async { completion(result) }
    }
  }
}
