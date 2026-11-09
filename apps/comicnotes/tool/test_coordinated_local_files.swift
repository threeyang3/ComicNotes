import Foundation

// Compile on macOS alongside apple/CoordinatedLocalFiles.swift. This uses only
// a temporary tree and exercises the same Foundation path on both Apple hosts.
@main
struct TestCoordinatedLocalFiles {
  static func main() async throws {
    let files = FileManager.default
    let root = files.temporaryDirectory.appendingPathComponent("manjian-coordinated-\(UUID().uuidString)")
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

    func copy(_ from: URL, _ to: URL) async -> Error? {
      await withCheckedContinuation { continuation in
        io.copyFile(from: from.path, to: to.path) { continuation.resume(returning: $0) }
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
    let remaining = try files.contentsOfDirectory(atPath: managed.path)
    precondition(remaining.allSatisfy { !$0.hasSuffix(".partial") })
    print("Coordinated local listing, managed copies and non-destructive failures passed")
  }
}
