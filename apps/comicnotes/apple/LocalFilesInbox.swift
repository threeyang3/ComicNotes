import Foundation

/// File URLs can arrive before an engine exists. Retain security-scoped access
/// until Dart has copied the selected books or registered their bookmarks.
final class ManjianLocalFilesInbox {
  final class Selection {
    struct Item {
      let url: URL
      let hasScope: Bool
    }

    let canReference: Bool
    let items: [Item]

    fileprivate init(_ urls: [URL], canReference: Bool) {
      self.canReference = canReference
      items = urls.map { Item(url: $0, hasScope: $0.startAccessingSecurityScopedResource()) }
    }

    deinit {
      for item in items where item.hasScope { item.url.stopAccessingSecurityScopedResource() }
    }
  }

  private var pending: [[String: Any]] = []
  private var leases: [String: Selection] = [:]
  private var receiver: (([String: Any]) -> Void)?
  private var isReady = false
  static let extensions: Set<String> = ["cbz", "epub", "mobi", "pdf"]

  func bind(_ receiver: @escaping ([String: Any]) -> Void) {
    self.receiver = receiver
    isReady = false
  }

  func retain(_ urls: [URL], canReference: Bool = false) -> [String: Any]? {
    let files = urls.filter { $0.isFileURL }
    guard !files.isEmpty else { return nil }
    let id = UUID().uuidString
    leases[id] = Selection(files, canReference: canReference)
    var result: [String: Any] = ["lease": id, "paths": files.map { $0.standardizedFileURL.path }]
    if canReference { result["canReference"] = true }
    return result
  }

  func receive(_ urls: [URL], canReference: Bool = false) {
    guard var message = retain(urls, canReference: canReference) else { return }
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
  func selection(for id: String) -> Selection? { leases[id] }
  func release(_ id: String) { leases.removeValue(forKey: id) }
}
