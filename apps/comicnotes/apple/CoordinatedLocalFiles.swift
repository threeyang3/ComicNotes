import Foundation

/// File-provider materialization and disk copies run serially off the UI thread.
/// The caller keeps its security-scoped selection alive until completion.
final class ManjianCoordinatedLocalFiles {
  private let queue = DispatchQueue(label: "com.manjian.local-file-io", qos: .userInitiated)
  private let managedRoots: [URL]

  init(managedRoots: [URL]) {
    self.managedRoots = managedRoots.map { $0.standardizedFileURL }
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
      var staged: URL?
      let files = FileManager.default
      do {
        let source = try Self.fileURL(sourcePath)
        let target = try Self.fileURL(targetPath)
        guard self.permitsTarget(target) else { throw CocoaError(.fileWriteNoPermission) }
        let parent = target.deletingLastPathComponent()
        try files.createDirectory(at: parent, withIntermediateDirectories: true)
        guard self.permitsTarget(target) else { throw CocoaError(.fileWriteNoPermission) }
        guard !files.fileExists(atPath: target.path) else { throw CocoaError(.fileWriteFileExists) }
        // A failed copy or an existing final target must never remove old data.
        let temporary = parent.appendingPathComponent(".manjian-import-\(UUID().uuidString).partial")
        staged = temporary
        var coordinationError: NSError?
        var copyError: Error?
        var copied = false
        NSFileCoordinator().coordinate(readingItemAt: source, options: .withoutChanges,
                                        error: &coordinationError) { coordinated in
          do {
            let values = try coordinated.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
            guard values.isRegularFile == true, values.isSymbolicLink != true else {
              throw CocoaError(.fileReadUnsupportedScheme)
            }
            try files.copyItem(at: coordinated, to: temporary)
            copied = true
          } catch { copyError = error }
        }
        if let coordinationError { throw coordinationError }
        if let copyError { throw copyError }
        guard copied else { throw CocoaError(.fileReadUnknown) }
        try files.moveItem(at: temporary, to: target)
        staged = nil
      } catch { failure = error }
      if let staged { try? files.removeItem(at: staged) }
      let result = failure
      DispatchQueue.main.async { completion(result) }
    }
  }

  private func permitsTarget(_ target: URL) -> Bool {
    let resolved = target.resolvingSymlinksInPath().standardizedFileURL.path
    return managedRoots.contains { resolved.hasPrefix($0.path + "/") }
  }

  private static func fileURL(_ path: String) throws -> URL {
    guard path.hasPrefix("/"), !path.contains("\0") else {
      throw CocoaError(.fileReadInvalidFileName)
    }
    return URL(fileURLWithPath: path).standardizedFileURL
  }
}
