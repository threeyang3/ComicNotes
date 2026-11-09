import Foundation

/// File URLs can arrive before an engine exists. Retain security-scoped access
/// until Dart has copied the selected books into the managed library.
final class ManjianLocalFilesInbox {
  private var pending: [[String: Any]] = []
  private var leases: [String: [URL]] = [:]
  private var receiver: (([String: Any]) -> Void)?
  private var isReady = false
  static let extensions: Set<String> = ["cbz", "epub", "mobi", "pdf"]

  func bind(_ receiver: @escaping ([String: Any]) -> Void) {
    self.receiver = receiver
    isReady = false
  }

  func retain(_ urls: [URL]) -> [String: Any]? {
    let files = urls.filter { $0.isFileURL }
    guard !files.isEmpty else { return nil }
    let id = UUID().uuidString
    leases[id] = files.filter { $0.startAccessingSecurityScopedResource() }
    return ["lease": id, "paths": files.map { $0.standardizedFileURL.path }]
  }

  func receive(_ urls: [URL]) {
    guard var message = retain(urls) else { return }
    let supported = urls.filter {
      $0.isFileURL && (Self.extensions.contains($0.pathExtension.lowercased()) ||
        (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true)
    }
    guard !supported.isEmpty else {
      if let lease = message["lease"] as? String { release(lease) }
      return
    }
    message["paths"] = supported.map { $0.standardizedFileURL.path }
    if isReady, let receiver { receiver(message) }
    else { pending.append(message) }
  }

  func ready() -> [[String: Any]] {
    isReady = true
    let messages = pending
    pending.removeAll()
    return messages
  }
  func pause() { isReady = false }
  func release(_ id: String) {
    for url in leases.removeValue(forKey: id) ?? [] {
      url.stopAccessingSecurityScopedResource()
    }
  }
  deinit {
    for urls in leases.values {
      for url in urls { url.stopAccessingSecurityScopedResource() }
    }
  }
}
