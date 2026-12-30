import Foundation

// Compile on macOS alongside apple/CoordinatedLocalFiles.swift. This uses only
// a temporary tree and exercises the same Foundation path on both Apple hosts.
@main
struct TestCoordinatedLocalFiles {
  static func main() async throws {
    let files = FileManager.default
    let temporary = ProcessInfo.processInfo.environment["TMPDIR"]
      .map { URL(fileURLWithPath: $0, isDirectory: true) } ?? files.temporaryDirectory
    let root = temporary.appendingPathComponent("manjian-coordinated-\(UUID().uuidString)")
    try files.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? files.removeItem(at: root) }
    let source = root.appendingPathComponent("source")
    let managed = root.appendingPathComponent("documents")
    let outside = root.appendingPathComponent("outside")
    for folder in [source, managed, outside, source.appendingPathComponent("nested")] {
      try files.createDirectory(at: folder, withIntermediateDirectories: true)
    }
    let original = source.appendingPathComponent("book.cbz")
    let bytes = Data("fixture-book".utf8)
    try bytes.write(to: original)
    try bytes.write(to: source.appendingPathComponent(".hidden.cbz"))
    try files.createSymbolicLink(at: source.appendingPathComponent("linked.cbz"), withDestinationURL: original)
    let io = ManjianCoordinatedLocalFiles(managedRoots: [managed.resolvingSymlinksInPath()])

    let listing = await withCheckedContinuation { continuation in
      io.listDirectory(source.path) { continuation.resume(returning: $0) }
    }
    let rows = try listing.get()
    precondition(Set(rows.compactMap { ($0["path"] as? String).map { URL(fileURLWithPath: $0).lastPathComponent } }) == ["book.cbz", "nested"])
    precondition(rows.filter { $0["directory"] as? Bool == true }.count == 1)

    func copy(_ from: URL, _ to: URL, using service: ManjianCoordinatedLocalFiles = io) async -> Error? {
      await withCheckedContinuation { continuation in
        service.copyFile(from: from.path, to: to.path) { continuation.resume(returning: $0) }
      }
    }
    let target = managed.appendingPathComponent("copy.cbz")
    let copied = await copy(original, target)
    precondition(copied == nil)
    let copyBytes = try Data(contentsOf: target)
    precondition(copyBytes == bytes)
    let old = Data("existing-library-file".utf8)
    try old.write(to: target)
    let duplicate = await copy(original, target)
    precondition(duplicate != nil)
    let retained = try Data(contentsOf: target)
    precondition(retained == old)
    let rejected = outside.appendingPathComponent("book.cbz")
    let escaped = await copy(original, rejected)
    precondition(escaped != nil)
    precondition(!files.fileExists(atPath: rejected.path))
    let missing = source.appendingPathComponent("missing.cbz")
    let missingResult = await copy(missing, managed.appendingPathComponent("missing.cbz"))
    precondition(missingResult != nil)
    try files.createSymbolicLink(at: managed.appendingPathComponent("escape"), withDestinationURL: outside)
    let aliasResult = await copy(original, managed.appendingPathComponent("escape/alias.cbz"))
    precondition(aliasResult != nil)
    precondition(!files.fileExists(atPath: outside.appendingPathComponent("alias.cbz").path))
    // Reject a linked ancestor before creating any missing directories.
    let deeper = await copy(original, managed.appendingPathComponent("escape/new/sub/book.cbz"))
    precondition(deeper != nil)
    let dangling = outside.appendingPathComponent("missing")
    let leaf = managed.appendingPathComponent("dangling")
    try files.createSymbolicLink(at: leaf, withDestinationURL: dangling)
    let missingParent = await copy(original, leaf.appendingPathComponent("sub/file.cbz"))
    precondition(missingParent != nil)
    let occupied = await copy(original, leaf)
    precondition(occupied != nil)
    let linkTarget = try files.destinationOfSymbolicLink(atPath: leaf.path)
    precondition(linkTarget == dangling.path)
    let sibling = root.appendingPathComponent("documents-other")
    let wrongPrefix = await copy(original, sibling.appendingPathComponent("file.cbz"))
    precondition(wrongPrefix != nil && !files.fileExists(atPath: sibling.path))

    // Initial imports can precede creation of the managed directory. Accept
    // both spellings of the Darwin temporary path, including non-ASCII names.
    let fresh = root.appendingPathComponent("app/documents")
    let freshIO = ManjianCoordinatedLocalFiles(managedRoots: [fresh])
    let nested = fresh.appendingPathComponent("日本語/第１巻/表紙.cbz")
    let alternate: String
    if fresh.path.hasPrefix("/private/var/") || fresh.path.hasPrefix("/private/tmp/") {
      alternate = String(fresh.path.dropFirst("/private".count))
    } else if fresh.path.hasPrefix("/var/") || fresh.path.hasPrefix("/tmp/") {
      alternate = "/private" + fresh.path
    } else {
      alternate = fresh.path
    }
    let alias = URL(fileURLWithPath: alternate, isDirectory: true)
    let initial = await copy(original, alias.appendingPathComponent("日本語/第１巻/表紙.cbz"), using: freshIO)
    precondition(initial == nil)
    let imported = try Data(contentsOf: nested)
    precondition(imported == bytes)
    let aliasIO = ManjianCoordinatedLocalFiles(managedRoots: [alias])
    let reverse = await copy(original, fresh.appendingPathComponent("第二巻.cbz"), using: aliasIO)
    precondition(reverse == nil)
    let nestedFailure = await copy(missing, nested.deletingLastPathComponent().appendingPathComponent("missing.cbz"), using: freshIO)
    precondition(nestedFailure != nil)

    // Replacing a configured root with a link must not redirect future copies.
    try files.moveItem(at: fresh, to: root.appendingPathComponent("saved"))
    try files.createSymbolicLink(at: fresh, withDestinationURL: outside)
    let replacedRoot = await copy(original, fresh.appendingPathComponent("new/file.cbz"), using: freshIO)
    precondition(replacedRoot != nil)
    let outsideItems = try files.contentsOfDirectory(atPath: outside.path)
    precondition(outsideItems.isEmpty)
    let remaining = try files.subpathsOfDirectory(atPath: root.path)
    precondition(remaining.allSatisfy { !$0.hasSuffix(".partial") })
    print("Coordinated local listing, managed copies and non-destructive failures passed")
  }
}
