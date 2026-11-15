import Foundation
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

/// Foundation-only boundaries, shared by UIKit bridges and host-side tests.
enum IPadTransferPolicy {
  static func sourceLink(_ url: URL) -> String? {
    guard url.scheme?.lowercased() == "manjian",
          let host = url.host?.lowercased(),
          ["note", "series", "document"].contains(host),
          url.user == nil, url.password == nil, url.port == nil,
          url.path.isEmpty, url.fragment == nil,
          url.absoluteString.utf8.count <= 4096 else { return nil }
    // Dart checks exact fields, version and existing document/page identity.
    return url.absoluteString
  }

  static func isDescendant(_ candidate: URL, of root: URL) -> Bool {
    guard candidate.isFileURL, root.isFileURL else { return false }
    // URL normalization alone can leave a symlink parent unresolved when a
    // child does not exist. Publishing accepts only complete existing output.
    guard let targetPath = canonicalPath(candidate),
          let parentPath = canonicalPath(root) else { return false }
    let target = URL(fileURLWithPath: targetPath).pathComponents
    let parent = URL(fileURLWithPath: parentPath).pathComponents
    return target.count > parent.count && Array(target.prefix(parent.count)) == parent
  }

  private static func canonicalPath(_ url: URL) -> String? {
    guard !url.path.utf8.contains(0), let resolved = realpath(url.path, nil) else { return nil }
    defer { free(resolved) }
    return String(validatingUTF8: resolved)
  }
}
