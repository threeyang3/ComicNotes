import XCTest

/// Flutter selects the export format. XCTest interacts with the presented
/// UIDocumentPicker, whose controls are outside Flutter's gesture binding.
final class FilesExportTests: XCTestCase {
  func testExportsNotesThroughFiles() {
    continueAfterFailure = false
    let app = XCUIApplication(bundleIdentifier: "com.manjian.preview.ipad")
    XCTAssertTrue(app.wait(for: .runningForeground, timeout: 30))

    let cancel = button(in: app, labels: ["Cancel", "取消"])
    XCTAssertTrue(cancel.waitForExistence(timeout: 30), app.debugDescription)
    cancel.tap()
    XCTAssertTrue(cancel.waitForNonExistence(timeout: 10))

    save(in: app)
    save(in: app)
  }

  private func button(in app: XCUIApplication, labels: [String]) -> XCUIElement {
    app.buttons.matching(NSPredicate(format: "label IN %@", labels)).firstMatch
  }

  private func save(in app: XCUIApplication) {
    let saveButton = app.buttons["DOCPicker.actionButton"]
    XCTAssertTrue(saveButton.waitForExistence(timeout: 30), app.debugDescription)
    let local = app.cells.matching(NSPredicate(
      format: "label IN %@", ["On My iPad", "我的iPad", "我的 iPad"]
    )).firstMatch
    if !local.isHittable {
      let sidebar = app.buttons["ToggleSideBar"]
      if sidebar.isHittable { sidebar.tap() }
    }
    XCTAssertTrue(local.waitForExistence(timeout: 10), app.debugDescription)
    local.tap()
    XCTAssertTrue(saveButton.isEnabled, app.debugDescription)
    saveButton.tap()
    XCTAssertTrue(saveButton.waitForNonExistence(timeout: 15), app.debugDescription)
  }
}
