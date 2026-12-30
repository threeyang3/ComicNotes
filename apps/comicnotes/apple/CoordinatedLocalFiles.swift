import Darwin
import Foundation

/// File-provider materialization and disk copies run serially off the UI thread.
/// The caller keeps its security-scoped selection alive until completion.
final class ManjianCoordinatedLocalFiles {
  private let queue = DispatchQueue(label: "com.manjian.local-file-io", qos: .userInitiated)
  private let managedRoots: [String]

  init(managedRoots: [URL]) {
    self.managedRoots = managedRoots.map { Self.managedPath($0.standardizedFileURL.path) + "/" }
  }

  func listDirectory(_ path: String,
                     completion: @escaping (Result<[[String: Any]], Error>) -> Void) {
    queue.async {
      let result: Result<[[String: Any]], Error>
      do {
        let source = try Self.fileURL(path)
        var coordinationError: NSError?
        var operation: Result<[[String: Any]], Error>?
        NSFileCoordinator().coordinate(readingItemAt: source, options: .withoutChanges,
                                        error: &coordinationError) { coordinated in
          operation = Result {
            let rootValues = try coordinated.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            guard rootValues.isDirectory == true, rootValues.isSymbolicLink != true else {
              throw CocoaError(.fileReadUnsupportedScheme)
            }
            let keys: Set<URLResourceKey> = [.isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey, .isHiddenKey]
            let urls = try FileManager.default.contentsOfDirectory(
              at: coordinated, includingPropertiesForKeys: Array(keys), options: .skipsHiddenFiles
            )
            return try urls.compactMap { url -> [String: Any]? in
              let name = url.lastPathComponent
              guard !name.hasPrefix("."), name != "__MACOSX" else { return nil }
              let values = try url.resourceValues(forKeys: keys)
              guard values.isSymbolicLink != true, values.isHidden != true,
                    values.isDirectory == true || values.isRegularFile == true else { return nil }
              return ["path": url.standardizedFileURL.path, "directory": values.isDirectory == true]
            }
          }
        }
        if let coordinationError { throw coordinationError }
        guard let operation else { throw CocoaError(.fileReadUnknown) }
        result = operation
      } catch { result = .failure(error) }
      DispatchQueue.main.async { completion(result) }
    }
  }

  func copyFile(from sourcePath: String, to targetPath: String,
                completion: @escaping (Error?) -> Void) {
    queue.async {
      var failure: Error?
      do {
        let source = try Self.fileURL(sourcePath)
        guard !targetPath.split(separator: "/").contains(where: { $0 == "." || $0 == ".." }) else {
          throw CocoaError(.fileWriteInvalidFileName)
        }
        let target = Self.managedPath(try Self.fileURL(targetPath).path)
        guard self.managedRoots.contains(where: { target.hasPrefix($0) }) else {
          throw CocoaError(.fileWriteNoPermission)
        }
        let destination = target as NSString
        let parent = try Self.openDirectory(destination.deletingLastPathComponent)
        defer { close(parent) }
        try Self.copy(source, into: parent, name: destination.lastPathComponent)
      } catch { failure = error }
      let result = failure
      DispatchQueue.main.async { completion(result) }
    }
  }

  // Only expand Darwin's system aliases. Resolving links on the target URL
  // is unreliable when its last component or a parent does not exist yet.
  private static func managedPath(_ path: String) -> String {
    path.hasPrefix("/var/") || path.hasPrefix("/tmp/") ? "/private" + path : path
  }

  private static func fileError() -> Error {
    NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
  }

  // Anchor the walk at an existing directory without following any link.
  // A sandbox may allow access to this directory but not to the volume root.
  private static func openDirectory(_ path: String) throws -> Int32 {
    let flags = O_RDONLY | O_DIRECTORY | O_CLOEXEC
    var ancestor = path
    var missing = [String]()
    var directory = open(ancestor, flags | O_NOFOLLOW_ANY)
    while directory < 0 {
      guard errno == ENOENT, ancestor != "/" else { throw fileError() }
      let part = ancestor as NSString
      missing.append(part.lastPathComponent)
      ancestor = part.deletingLastPathComponent
      directory = open(ancestor, flags | O_NOFOLLOW_ANY)
    }
    do {
      for name in missing.reversed() {
        guard mkdirat(directory, name, 0o700) == 0 || errno == EEXIST else { throw fileError() }
        let child = openat(directory, name, flags | O_NOFOLLOW)
        guard child >= 0 else { throw fileError() }
        close(directory)
        directory = child
      }
      return directory
    } catch {
      close(directory)
      throw error
    }
  }

  private static func copy(_ source: URL, into directory: Int32, name: String) throws {
    var info = stat()
    if fstatat(directory, name, &info, AT_SYMLINK_NOFOLLOW) == 0 {
      throw CocoaError(.fileWriteFileExists)
    }
    guard errno == ENOENT else { throw fileError() }

    // Keep the same directory descriptor across the file-provider wait,
    // including the exclusive commit and cleanup after any failure.
    let staged = ".manjian-import-\(UUID().uuidString).partial"
    let output = openat(directory, staged, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
    guard output >= 0 else { throw fileError() }
    var committed = false
    defer {
      if !committed { unlinkat(directory, staged, 0) }
    }
    var coordinationError: NSError?
    var operation: Result<Void, Error>?
    NSFileCoordinator().coordinate(readingItemAt: source, options: .withoutChanges,
                                    error: &coordinationError) { coordinated in
      operation = Result {
        let values = try coordinated.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
        guard values.isRegularFile == true, values.isSymbolicLink != true else {
          throw CocoaError(.fileReadUnsupportedScheme)
        }
        let input = open(coordinated.path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
        guard input >= 0 else { throw fileError() }
        defer { close(input) }
        guard fcopyfile(input, output, nil, copyfile_flags_t(COPYFILE_DATA | COPYFILE_XATTR)) == 0 else {
          throw fileError()
        }
      }
    }
    guard close(output) == 0 else { throw fileError() }
    if let coordinationError { throw coordinationError }
    guard let operation else { throw CocoaError(.fileReadUnknown) }
    try operation.get()
    guard renameatx_np(directory, staged, directory, name, UInt32(RENAME_EXCL)) == 0 else {
      if errno == EEXIST { throw CocoaError(.fileWriteFileExists) }
      throw fileError()
    }
    committed = true
  }

  private static func fileURL(_ path: String) throws -> URL {
    guard path.hasPrefix("/"), !path.contains("\0") else {
      throw CocoaError(.fileReadInvalidFileName)
    }
    return URL(fileURLWithPath: path).standardizedFileURL
  }
}
