import XCTest
@testable import Runner

class RunnerTests: XCTestCase {
  func testQuarkLoginKeepsTheResolvedLanguageThroughRetries() {
    let ja = QuarkAuthorizationStrings(language: "ja")
    let zh = QuarkAuthorizationStrings(language: "zh")
    XCTAssertEqual(ja.title, "Quark ログイン")
    XCTAssertEqual(ja.cancel, "キャンセル")
    XCTAssertEqual(ja.verifyButton(manual: false), "ログイン確認")
    XCTAssertEqual(ja.verifyButton(manual: false, retry: true), "再確認")
    XCTAssertEqual(ja.verifyButton(manual: true, retry: true), "接続を確認")
    XCTAssertEqual(ja.verifying, "Quark のログインを確認中…")
    XCTAssertEqual(zh.verifying, "正在核验夸克登录状态…")
    XCTAssertEqual(zh.verifyButton(manual: false, retry: true), "重试核验")
    XCTAssertEqual(QuarkAuthorizationStrings(language: nil).title, zh.title)
    XCTAssertTrue(ja.instructions(manual: false).contains("自動的に接続を確認します"))
    for message in [
      ja.instructions(manual: true),
      ja.unavailable, ja.loginRequired, ja.loginAgain, ja.missingSession,
      ja.verificationFailed, ja.pageUnavailable,
    ] {
      XCTAssertTrue(message.contains("ください"), message)
    }
  }

  func testApprovedFolderReferenceReopensAndForgettingLeavesFile() async throws {
    let files = FileManager.default
    let workspace = files.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    let library = workspace.appendingPathComponent("Library", isDirectory: true)
    let support = library.appendingPathComponent("Application Support", isDirectory: true)
    let selected = workspace.appendingPathComponent("selected", isDirectory: true)
    let series = selected.appendingPathComponent("series", isDirectory: true)
    let original = series.appendingPathComponent("volume.cbz")
    let outside = workspace.appendingPathComponent("outside.cbz")
    let link = series.appendingPathComponent("link.cbz")
    let bytes = Data([1, 2, 3, 4])
    try files.createDirectory(at: series, withIntermediateDirectories: true)
    addTeardownBlock { try FileManager.default.removeItem(at: workspace) }
    try files.createDirectory(at: support, withIntermediateDirectories: true)
    try bytes.write(to: original)
    try bytes.write(to: outside)
    try files.createSymbolicLink(at: link, withDestinationURL: outside)

    let inbox = ManjianLocalFilesInbox()
    let pickerLease = try XCTUnwrap(inbox.retain([selected], canReference: true)?["lease"] as? String)
    let selection = try XCTUnwrap(inbox.selection(for: pickerLease))
    let store = IPadOriginalFiles(libraryDirectory: library, container: workspace)
    for url in [outside, link] {
      let outcome: Result<String, Error> = await withCheckedContinuation { continuation in
        store.create(path: url.path, selection: selection) { continuation.resume(returning: $0) }
      }
      if case .success = outcome { XCTFail("Accepted a file outside the selected folder") }
    }

    let locator: String = try await complete { store.create(path: original.path, selection: selection, completion: $0) }
    inbox.release(pickerLease)
    XCTAssertNil(inbox.selection(for: pickerLease))
    try files.moveItem(at: support, to: library.appendingPathComponent("before-restore"))
    try files.createDirectory(at: support, withIntermediateDirectories: true)
    let reopened = IPadOriginalFiles(libraryDirectory: library, container: workspace)
    let opened = try await complete { reopened.open(locator, completion: $0) }
    let returned = URL(fileURLWithPath: opened.path)
    XCTAssertEqual(returned.resolvingSymlinksInPath(), original.resolvingSymlinksInPath())
    XCTAssertEqual(opened.size, bytes.count)
    let range = try await complete { reopened.read(opened.lease, offset: 1, length: 2, completion: $0) }
    XCTAssertEqual(range, Data([2, 3]))
    let finalByte = try await complete { reopened.read(opened.lease, offset: 3, length: 100, completion: $0) }
    XCTAssertEqual(finalByte, Data([4]))
    XCTAssertTrue(try files.contentsOfDirectory(atPath: support.path).isEmpty)
    let stored = try files.contentsOfDirectory(
      at: library.appendingPathComponent("original-file-references"), includingPropertiesForKeys: nil
    )
    XCTAssertEqual(stored.map { $0.pathExtension }, ["json"])

    // The provider may replace the archive while the app is suspended and
    // its presenter is unregistered, even with another file of equal size.
    let replacement = Data([8, 7, 6, 5])
    reopened.setPresentersEnabled(false)
    try replacement.write(to: original, options: .atomic)
    reopened.setPresentersEnabled(true)
    let changed: Result<Data, Error> = await withCheckedContinuation { continuation in
      reopened.read(opened.lease, offset: 0, length: 4) { continuation.resume(returning: $0) }
    }
    if case .failure(IPadOriginalFiles.ReadError.changed) = changed {
      // The old reader cannot mix bytes from different versions.
    } else {
      XCTFail("The existing lease did not reject the changed archive")
    }

    let _: Void = try await complete { reopened.close(opened.lease, completion: $0) }
    let newVersion = try await complete { reopened.open(locator, completion: $0) }
    let newRange = try await complete { reopened.read(newVersion.lease, offset: 0, length: 4, completion: $0) }
    XCTAssertEqual(newRange, replacement)
    let _: Void = try await complete { reopened.close(newVersion.lease, completion: $0) }
    let _: Void = try await complete { reopened.forget(locator, completion: $0) }
    let forgotten: Result<IPadOriginalFiles.OpenedFile, Error> = await withCheckedContinuation { continuation in
      reopened.open(locator) { continuation.resume(returning: $0) }
    }
    if case .success = forgotten { XCTFail("A forgotten bookmark reopened") }
    XCTAssertEqual(try Data(contentsOf: original), replacement)
  }

  func testApprovedPDFReferenceReopensAndReadsOriginalBytes() async throws {
    let files = FileManager.default
    let workspace = files.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    try files.createDirectory(at: workspace, withIntermediateDirectories: true)
    addTeardownBlock { try FileManager.default.removeItem(at: workspace) }
    let library = workspace.appendingPathComponent("Library", isDirectory: true)
    let original = workspace.appendingPathComponent("volume.PDF")
    let bytes = Data("%PDF-1.7\n".utf8)
    try bytes.write(to: original)

    let inbox = ManjianLocalFilesInbox()
    let pickerLease = try XCTUnwrap(inbox.retain([original], canReference: true)?["lease"] as? String)
    let selection = try XCTUnwrap(inbox.selection(for: pickerLease))
    let store = IPadOriginalFiles(libraryDirectory: library, container: workspace)
    let locator = try await complete { store.create(path: original.path, selection: selection, completion: $0) }
    inbox.release(pickerLease)

    let reopened = IPadOriginalFiles(libraryDirectory: library, container: workspace)
    let opened = try await complete { reopened.open(locator, completion: $0) }
    XCTAssertEqual(URL(fileURLWithPath: opened.path).resolvingSymlinksInPath(), original.resolvingSymlinksInPath())
    XCTAssertEqual(opened.size, bytes.count)
    let read = try await complete { reopened.read(opened.lease, offset: 0, length: bytes.count, completion: $0) }
    XCTAssertEqual(read, bytes)
    let _: Void = try await complete { reopened.close(opened.lease, completion: $0) }
  }

  func testInPlaceSelectionReadsWithoutPersistingAReference() async throws {
    let files = FileManager.default
    let workspace = files.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    try files.createDirectory(at: workspace, withIntermediateDirectories: true)
    addTeardownBlock { try FileManager.default.removeItem(at: workspace) }
    let library = workspace.appendingPathComponent("Library", isDirectory: true)
    let original = workspace.appendingPathComponent("volume.cbz")
    let other = workspace.appendingPathComponent("other.cbz")
    let bytes = Data([1, 2, 3, 4])
    try bytes.write(to: original)
    try bytes.write(to: other)

    let inbox = ManjianLocalFilesInbox()
    let pickerLease = try XCTUnwrap(inbox.retain([original], canReference: true)?["lease"] as? String)
    let store = IPadOriginalFiles(libraryDirectory: library, container: workspace)
    let opened = try await openSelected(inbox, pickerLease, original, store)
    do {
      _ = try await openSelected(inbox, pickerLease, other, store)
      XCTFail("Opened a file outside the picker selection")
    } catch {
      XCTAssertEqual((error as? CocoaError)?.code, .fileReadNoPermission)
    }
    inbox.release(pickerLease)
    XCTAssertNil(inbox.selection(for: pickerLease))
    XCTAssertEqual(opened.size, bytes.count)
    let range = try await complete { store.read(opened.lease, offset: 1, length: 2, completion: $0) }
    XCTAssertEqual(range, Data([2, 3]))
    let _: Void = try await complete { store.close(opened.lease, completion: $0) }
    XCTAssertFalse(files.fileExists(atPath: library.path))
    XCTAssertEqual(try Data(contentsOf: original), bytes)
  }

  private func openSelected(_ inbox: ManjianLocalFilesInbox, _ lease: String, _ file: URL,
                            _ store: IPadOriginalFiles) async throws -> IPadOriginalFiles.OpenedFile {
    let selection = try XCTUnwrap(inbox.selection(for: lease))
    return try await complete { store.openSelection(path: file.path, selection: selection, completion: $0) }
  }

  private func complete<Value>(
    _ operation: (@escaping (Result<Value, Error>) -> Void) -> Void
  ) async throws -> Value {
    try await withCheckedThrowingContinuation { continuation in
      operation { continuation.resume(with: $0) }
    }
  }
}
