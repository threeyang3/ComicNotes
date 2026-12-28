import Foundation
import CryptoKit
import Darwin

/// Validate the Flutter download again without unpacking or executing it.
/// The OS Installer alone owns the subsequent approval and installation.
struct ManjianUpdatePackage {
  static let bundleID = "com.example.comicnotes"

  static func supportsInstall(_ app: Bundle) -> Bool {
    app.bundleIdentifier == bundleID &&
      app.bundleURL.resolvingSymlinksInPath().path == "/Applications/漫笺.app" &&
      app.object(forInfoDictionaryKey: "ManjianCloudAuthLocalInstall") as? String != "YES" &&
      app.object(forInfoDictionaryKey: "ManjianCloudAuthBeta") as? String != "YES"
  }

  let file: URL
  let digest: String
  private let cache: URL

  init?(arguments: [String: Any], cache: URL, currentVersion: String, currentBuild: Int) {
    guard let version = arguments["version"] as? String,
          let build = arguments["build"] as? Int, build > currentBuild, currentBuild > 0,
          version.range(of: #"^(0|[1-9][0-9]{0,4})\.(0|[1-9][0-9]{0,4})\.(0|[1-9][0-9]{0,4})\z"#,
                        options: .regularExpression) != nil,
          version.compare(currentVersion, options: .numeric) != .orderedAscending,
          let digest = arguments["sha256"] as? String,
          digest.range(of: #"^[a-f0-9]{64}\z"#, options: .regularExpression) != nil,
          let path = arguments["path"] as? String else { return nil }
    let directory = URL(fileURLWithPath: path).deletingLastPathComponent().lastPathComponent
    guard directory.range(of: #"^install-[A-Za-z0-9_-]{6,128}\z"#, options: .regularExpression) != nil
    else { return nil }
    // path_provider_foundation appends the bundle ID to the macOS caches directory.
    self.cache = cache
    file = cache.appendingPathComponent(Self.bundleID)
      .appendingPathComponent("manjian-updates")
      .appendingPathComponent(directory)
      .appendingPathComponent("Manjian-\(version)+\(build)-macOS-universal.pkg")
    guard file.path == path else { return nil }
    self.digest = digest
  }

  private func validLocation() -> Bool {
    // Caches itself may sit behind an OS-managed alias. No descendant may
    // redirect a download to another bundle, filename or cache directory.
    let root = cache.resolvingSymlinksInPath()
    let relativePath = file.path.dropFirst(cache.path.count + 1)
    return file.resolvingSymlinksInPath().path == root.appendingPathComponent(String(relativePath)).path
  }

  func verify() throws -> Bool {
    guard validLocation() else { return false }
    let descriptor = open(file.path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK)
    guard descriptor >= 0 else { return false }
    let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
    defer { try? handle.close() }
    var initial = stat()
    guard fstat(descriptor, &initial) == 0, initial.st_mode & S_IFMT == S_IFREG,
          initial.st_nlink == 1, initial.st_uid == getuid(),
          (28...536_870_912).contains(initial.st_size) else { return false }
    var hash = SHA256()
    var length = 0
    while let bytes = try handle.read(upToCount: 1_048_576), !bytes.isEmpty {
      if length == 0 && !bytes.starts(with: "xar!".utf8) { return false }
      hash.update(data: bytes)
      length += bytes.count
      if length > initial.st_size { return false }
    }
    var checked = stat()
    return length == initial.st_size && validLocation() &&
      lstat(file.path, &checked) == 0 && checked.st_nlink == 1 &&
      initial.st_dev == checked.st_dev && initial.st_ino == checked.st_ino &&
      initial.st_size == checked.st_size &&
      initial.st_ctimespec.tv_sec == checked.st_ctimespec.tv_sec &&
      initial.st_ctimespec.tv_nsec == checked.st_ctimespec.tv_nsec &&
      hash.finalize().map { String(format: "%02x", $0) }.joined() == digest
  }
}
