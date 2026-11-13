import Foundation

/// Foundation-only boundaries, shared by UIKit bridges and host-side tests.
enum IPadTransferPolicy {
  static func sourceLink(_ url: URL) -> String? {
    guard url.scheme?.lowercased() == "manjian",
          let host = url.host?.lowercased(),
          ["note", "series", "document"].contains(host),
          url.user == nil, url.password == nil, url.port == nil,
          url.path.isEmpty, url.fragment == nil,
          url.absoluteString.utf8.count <= 4096 else { return nil }
    // Dart validates exact fields, version and existing document/page identity.
    return url.absoluteString
  }

  static func isDescendant(_ candidate: URL, of root: URL) -> Bool {
    guard candidate.isFileURL, root.isFileURL else { return false }
    let target = candidate.resolvingSymlinksInPath().standardizedFileURL.pathComponents
    let parent = root.resolvingSymlinksInPath().standardizedFileURL.pathComponents
    return target.count > parent.count && Array(target.prefix(parent.count)) == parent
  }
}
