import Cocoa
import FlutterMacOS
import ImageIO
import UniformTypeIdentifiers
import XCTest
@testable import comicnotes

class RunnerTests: XCTestCase {
  @MainActor
  func testLibraryWindowInitiallyFillsTheVisibleScreenWithoutFullscreen() throws {
    let window = try XCTUnwrap(NSApp.windows.compactMap { $0 as? MainFlutterWindow }.first)
    let screen = try XCTUnwrap(window.screen)
    let area = screen.visibleFrame
    XCTAssertFalse(window.styleMask.contains(.fullScreen))
    XCTAssertTrue(window.styleMask.contains(.resizable))
    XCTAssertEqual(window.frame.minX, area.minX, accuracy: 1)
    XCTAssertEqual(window.frame.minY, area.minY, accuracy: 1)
    XCTAssertEqual(window.frame.maxX, area.maxX, accuracy: 1)
    XCTAssertEqual(window.frame.maxY, area.maxY, accuracy: 1)
  }

  @MainActor
  func testLibraryFullscreenDetachesToolbarAndRestoresItWhenWindowed() {
    let window = MainFlutterWindow(
      contentRect: NSRect(x: 0, y: 0, width: 400, height: 300),
      styleMask: [.titled, .resizable, .fullSizeContentView], backing: .buffered, defer: false
    )
    window.isReleasedWhenClosed = false
    defer { window.close() }
    let toolbar = NSToolbar(identifier: "TestLibraryToolbar")
    window.toolbar = toolbar
    window.toolbarStyle = .unified
    let enter = Notification(name: NSWindow.willEnterFullScreenNotification, object: window)
    let entered = Notification(name: NSWindow.didEnterFullScreenNotification, object: window)
    let exited = Notification(name: NSWindow.didExitFullScreenNotification, object: window)
    let options: NSApplication.PresentationOptions = [.fullScreen, .autoHideDock, .autoHideMenuBar]
    XCTAssertEqual(window.window(window, willUseFullScreenPresentationOptions: options.union(.autoHideToolbar)), options)

    window.windowWillEnterFullScreen(enter)
    XCTAssertNil(window.toolbar)
    XCTAssertFalse(window.libraryWindowLayout.fullscreen)
    XCTAssertTrue(window.styleMask.contains(.fullSizeContentView))
    window.windowDidFailToEnterFullScreen(window)
    XCTAssertTrue(window.toolbar === toolbar)
    XCTAssertTrue(toolbar.isVisible)
    XCTAssertFalse(window.libraryWindowLayout.fullscreen)
    XCTAssertTrue(window.styleMask.contains(.fullSizeContentView))

    window.windowWillEnterFullScreen(enter)
    window.windowDidEnterFullScreen(entered)
    XCTAssertTrue(window.libraryWindowLayout.fullscreen)
    XCTAssertNil(window.toolbar)
    window.windowDidFailToExitFullScreen(window)
    XCTAssertTrue(window.libraryWindowLayout.fullscreen)
    XCTAssertNil(window.toolbar)
    XCTAssertTrue(window.styleMask.contains(.fullSizeContentView))
    window.windowDidExitFullScreen(exited)
    XCTAssertFalse(window.libraryWindowLayout.fullscreen)
    XCTAssertTrue(window.toolbar === toolbar)
    XCTAssertTrue(toolbar.isVisible)
    XCTAssertEqual(window.toolbarStyle, .unified)
    XCTAssertTrue(window.styleMask.contains(.fullSizeContentView))
  }

  @MainActor
  func testLibraryFullscreenTopInsetFollowsNativeTitlebarReveal() {
    let window = LibraryFullscreenTestWindow(
      contentRect: NSRect(x: 50, y: 50, width: 400, height: 300),
      styleMask: [.titled, .resizable, .fullSizeContentView], backing: .buffered, defer: false
    )
    let contentView = window.contentView!
    let contentFrame = window.convertToScreen(contentView.convert(contentView.bounds, to: nil))
    let titlebar = NSWindow(
      contentRect: NSRect(x: contentFrame.minX, y: contentFrame.maxY - 32, width: 400, height: 32),
      styleMask: .borderless, backing: .buffered, defer: false
    )
    window.isReleasedWhenClosed = false
    titlebar.isReleasedWhenClosed = false
    defer { titlebar.close(); window.close() }
    let button = NSButton()
    titlebar.contentView?.addSubview(button)
    window.fullscreenCloseButton = button
    titlebar.alphaValue = 0

    window.windowDidEnterFullScreen(Notification(name: NSWindow.didEnterFullScreenNotification, object: window))
    XCTAssertEqual(window.libraryWindowLayout.topInset, 0)
    titlebar.alphaValue = 0.25
    XCTAssertEqual(window.libraryWindowLayout.topInset, 32)
    titlebar.setFrameOrigin(NSPoint(x: contentFrame.minX, y: contentFrame.maxY - 20))
    NotificationCenter.default.post(name: NSWindow.didMoveNotification, object: titlebar)
    XCTAssertEqual(window.libraryWindowLayout.topInset, 20)
    titlebar.alphaValue = 0
    XCTAssertEqual(window.libraryWindowLayout.topInset, 0)

    titlebar.alphaValue = 1
    XCTAssertEqual(window.libraryWindowLayout.topInset, 20)
    window.windowDidExitFullScreen(Notification(name: NSWindow.didExitFullScreenNotification, object: window))
    XCTAssertEqual(window.libraryWindowLayout.topInset, 0)
    titlebar.alphaValue = 0.25
    XCTAssertEqual(window.libraryWindowLayout.topInset, 0)
  }

  @MainActor
  func testNativeServiceSearchReturnsToTheSameResultsAfterConfiguration() throws {
    let messenger = SettingsTestMessenger()
    let channel = FlutterMethodChannel(name: "comicnotes/settings", binaryMessenger: messenger)
    var libraryPresentations = 0
    let settings = ManjianSettingsWindow(channel: channel) { libraryPresentations += 1 }
    defer { settings.close() }

    let reading: [[String: Any]] = [
      ["id": "deeplSettings", "title": "DeepL 翻译", "kind": "action",
       "button": "配置 DeepL…", "opensLibraryDialog": true],
      ["id": "aiTranslationSettings", "title": "AI 翻译与讲解", "detail": "DeepSeek",
       "kind": "action", "button": "配置 AI 服务…", "opensLibraryDialog": true],
    ]
    let accounts: [[String: Any]] = [
      ["id": "opdsConnections", "title": "OPDS 在线书库", "kind": "action",
       "button": "管理连接…", "opensLibraryDialog": true],
    ]
    settings.show([
      "initialCategory": "general",
      "actions": ["deeplSettings": true, "aiTranslationSettings": true, "opdsConnections": true],
      "sections": [
        ["category": "reading", "title": "翻译与日文阅读辅助", "items": reading],
        ["category": "accounts", "title": "连接服务", "items": accounts],
      ],
    ])

    func descendants(_ view: NSView) -> [NSView] {
      [view] + view.subviews.flatMap(descendants)
    }
    let window = try XCTUnwrap(settings.visibleWindow)
    let content = try XCTUnwrap(window.contentView)
    let search = try XCTUnwrap(descendants(content).compactMap { $0 as? NSSearchField }.first)

    for (term, id) in [("deepl", "deeplSettings"), ("deepseek", "aiTranslationSettings"),
                       ("opds", "opdsConnections")] {
      search.stringValue = term
      settings.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: search))
      let action = try XCTUnwrap(descendants(content).compactMap { $0 as? NSButton }
        .first { $0.identifier?.rawValue == id })
      XCTAssertTrue(action.isEnabled)
      action.performClick(nil)
      XCTAssertNil(settings.visibleWindow)
      XCTAssertEqual(messenger.lastAction, id)
      let reply = try XCTUnwrap(messenger.reply)
      messenger.reply = nil
      reply(FlutterStandardMethodCodec.sharedInstance().encodeSuccessEnvelope(nil))
      XCTAssertTrue(settings.visibleWindow === window)
      XCTAssertEqual(search.stringValue, term)
      XCTAssertTrue(action.window === window)
    }
    XCTAssertEqual(libraryPresentations, 3)
  }

  func testReaderSwipeKeepsPhysicalDirectionAcrossScrollSettings() {
    for inverted in [true, false] {
      let sign: CGFloat = inverted ? 1 : -1
      for movement in [CGPoint(x: 48, y: 3), CGPoint(x: 3, y: 48)] {
        var swipe = ManjianReaderSwipe()
        func record(_ phase: NSEvent.Phase, fraction: CGFloat = 0) -> ManjianReaderSwipe.Step? {
          let delta = CGPoint(x: movement.x * fraction * sign, y: movement.y * fraction * sign)
          return swipe.record(phase: phase, momentum: [], precise: true, inverted: inverted, delta: delta)
        }
        XCTAssertNil(record(.mayBegin))
        XCTAssertEqual(record(.began, fraction: 0.5), .began(CGPoint(x: movement.x / 2, y: movement.y / 2), trackpadContact: true))
        XCTAssertEqual(record(.changed, fraction: 0.5), .changed(movement))
        XCTAssertEqual(record(.changed, fraction: 1), .changed(CGPoint(x: 2 * movement.x, y: 2 * movement.y)))
        XCTAssertEqual(record(.ended, fraction: 1), .ended(CGPoint(x: 3 * movement.x, y: 3 * movement.y)))
        XCTAssertNil(record(.ended))
      }
    }
  }

  func testReaderSwipePagesPreciseMouseAndIgnoresMomentumAndCoarseWheel() {
    var swipe = ManjianReaderSwipe()
    func record(_ phase: NSEvent.Phase, x: CGFloat = 0, y: CGFloat = 0,
                precise: Bool = true, inverted: Bool = true,
                momentum: NSEvent.Phase = []) -> ManjianReaderSwipe.Step? {
      swipe.record(phase: phase, momentum: momentum, precise: precise, inverted: inverted, delta: CGPoint(x: x, y: y))
    }
    // Magic Mouse starts without mayBegin and uses the same signed deltas as Flutter.
    XCTAssertEqual(record(.began, x: 25, inverted: false), .began(CGPoint(x: 25, y: 0), trackpadContact: false))
    XCTAssertEqual(record(.changed, x: 50, inverted: false), .changed(CGPoint(x: 75, y: 0)))
    XCTAssertEqual(record(.ended, x: 25, inverted: false), .ended(CGPoint(x: 100, y: 0)))
    XCTAssertNil(record(.ended))
    // A fast begin/end sequence can have no changed event at all.
    XCTAssertEqual(record(.began, x: 40), .began(CGPoint(x: 40, y: 0), trackpadContact: false))
    XCTAssertEqual(record(.ended, x: 45), .ended(CGPoint(x: 85, y: 0)))

    XCTAssertNil(record(.mayBegin))
    XCTAssertNil(record(.began, precise: false))
    XCTAssertNil(record(.changed, x: 150, precise: false))
    XCTAssertNil(record(.ended, precise: false))

    XCTAssertNil(record(.mayBegin))
    XCTAssertEqual(record(.began), .began(.zero, trackpadContact: true))
    XCTAssertEqual(record(.changed, x: 50), .changed(CGPoint(x: 50, y: 0)))
    XCTAssertNil(record([], x: 150, momentum: .changed))
    XCTAssertEqual(record(.ended), .ended(CGPoint(x: 50, y: 0)))
    XCTAssertNil(record(.ended))

    XCTAssertNil(record(.mayBegin))
    XCTAssertEqual(record(.began), .began(.zero, trackpadContact: true))
    XCTAssertEqual(record(.changed, y: 120), .changed(CGPoint(x: 0, y: 120)))
    XCTAssertEqual(record(.cancelled), .cancelled)
    XCTAssertNil(record(.ended))
  }

  func testReaderSwipeReportsBothAxesWhenDominantDirectionChanges() {
    var swipe = ManjianReaderSwipe()
    func record(_ phase: NSEvent.Phase, x: CGFloat = 0, y: CGFloat = 0) -> ManjianReaderSwipe.Step? {
      swipe.record(phase: phase, momentum: [], precise: true, inverted: true, delta: CGPoint(x: x, y: y))
    }
    XCTAssertNil(record(.mayBegin))
    XCTAssertEqual(record(.began), .began(.zero, trackpadContact: true))
    // The reader can reject paging and accept a return only after it sees the full vector.
    XCTAssertEqual(record(.changed, x: 28, y: 9), .changed(CGPoint(x: 28, y: 9)))
    XCTAssertEqual(record(.changed, x: 3, y: 48), .changed(CGPoint(x: 31, y: 57)))
    XCTAssertEqual(record(.changed, x: 2, y: 40), .changed(CGPoint(x: 33, y: 97)))
    XCTAssertEqual(record(.ended, x: -4, y: 5), .ended(CGPoint(x: 29, y: 102)))
    XCTAssertNil(record(.ended))
  }

  func testReaderSwipeReportsShortAndReversedReleases() {
    var swipe = ManjianReaderSwipe()
    func record(_ phase: NSEvent.Phase, x: CGFloat = 0) -> ManjianReaderSwipe.Step? {
      swipe.record(phase: phase, momentum: [], precise: true, inverted: true, delta: CGPoint(x: x, y: 0))
    }
    XCTAssertNil(record(.mayBegin))
    XCTAssertEqual(record(.began, x: 4), .began(CGPoint(x: 4, y: 0), trackpadContact: true))
    XCTAssertEqual(record(.ended, x: 5), .ended(CGPoint(x: 9, y: 0)))
    XCTAssertNil(record(.ended))

    XCTAssertNil(record(.mayBegin))
    XCTAssertEqual(record(.began), .began(.zero, trackpadContact: true))
    XCTAssertEqual(record(.changed, x: 120), .changed(CGPoint(x: 120, y: 0)))
    XCTAssertEqual(record(.changed, x: -142), .changed(CGPoint(x: -22, y: 0)))
    XCTAssertEqual(record(.ended, x: 12), .ended(CGPoint(x: -10, y: 0)))
    XCTAssertNil(record(.ended))
  }

  func testReaderSwipeResetCancelsOneActiveGestureAndAllowsANewContact() {
    var swipe = ManjianReaderSwipe()
    func record(_ phase: NSEvent.Phase) -> ManjianReaderSwipe.Step? {
      swipe.record(phase: phase, momentum: [], precise: true, inverted: true, delta: .zero)
    }
    XCTAssertNil(record(.mayBegin))
    XCTAssertEqual(record(.began), .began(.zero, trackpadContact: true))
    XCTAssertEqual(swipe.cancel(), .cancelled)
    XCTAssertNil(swipe.cancel())
    XCTAssertNil(record(.ended))

    XCTAssertNil(record(.mayBegin))
    XCTAssertEqual(record(.began), .began(.zero, trackpadContact: true))
    XCTAssertEqual(record(.mayBegin), .cancelled)
    XCTAssertEqual(record(.began), .began(.zero, trackpadContact: true))
    XCTAssertEqual(record(.ended), .ended(.zero))
  }

  func testKindleSpreadKeepsIndependentPagesWithoutAnOverview() throws {
    // The panel rows are aligned on both pages. A white gutter or a large
    // tonal jump between the panels still indicates independent pages.
    for scan in [
      try scanWithPanelRows(gutter: 30, rightInkOffset: 0),
      try scanWithPanelRows(gutter: 6, rightInkOffset: 68),
    ] {
      let pages = try renderSpread(scan, mode: "both", rightToLeft: true)
      let split = try renderSpread(scan, mode: "automatic", rightToLeft: true)
      XCTAssertEqual(pages.count, 2)
      XCTAssertEqual(pages.map(\.data), split.map(\.data))
    }
  }

  func testKindleSpreadKeepsAContinuousCompositionAcrossTheScanSeam() throws {
    let scan = try scanWithPanelRows(gutter: 6, rightInkOffset: 0)
    for rightToLeft in [true, false] {
      let pages = try renderSpread(scan, mode: "both", rightToLeft: rightToLeft)
      let split = try renderSpread(scan, mode: "automatic", rightToLeft: rightToLeft)
      XCTAssertEqual(pages.count, 3)
      XCTAssertEqual(pages.prefix(2).map(\.data), split.map(\.data))
      let overview = try XCTUnwrap(pages.last)
      XCTAssertEqual(overview.width, 480)
      XCTAssertEqual(overview.height, 640)
    }
  }

  private func renderSpread(_ data: Data, mode: String, rightToLeft: Bool) throws
    -> [ManjianKindleImages.Page] {
    try ManjianKindleImages.render(data, width: 1072, height: 1448, quality: 0.85,
      scale: 1, rtl: rightToLeft, spread: mode, cover: nil, enhanceContrast: false)
  }

  private func scanWithPanelRows(gutter: Int, rightInkOffset: Int) throws -> Data {
    let width = 640, height = 480, middle = width / 2
    let context = try XCTUnwrap(CGContext(data: nil, width: width, height: height,
      bitsPerComponent: 8, bytesPerRow: width, space: CGColorSpaceCreateDeviceGray(),
      bitmapInfo: CGImageAlphaInfo.none.rawValue))
    context.setFillColor(gray: 1, alpha: 1)
    context.fill(CGRect(x: 0, y: 0, width: width, height: height))
    for (y, tone) in [(36, 36), (185, 99), (330, 58)] {
      context.setFillColor(gray: CGFloat(tone) / 255, alpha: 1)
      context.fill(CGRect(x: 16, y: y, width: middle - gutter / 2 - 16, height: 120))
      context.setFillColor(gray: CGFloat(tone + rightInkOffset) / 255, alpha: 1)
      context.fill(CGRect(x: middle + gutter / 2, y: y,
        width: middle - gutter / 2 - 16, height: 120))
    }
    let data = NSMutableData()
    let destination = try XCTUnwrap(CGImageDestinationCreateWithData(
      data, UTType.png.identifier as CFString, 1, nil))
    CGImageDestinationAddImage(destination, try XCTUnwrap(context.makeImage()), nil)
    XCTAssertTrue(CGImageDestinationFinalize(destination))
    return data as Data
  }
}


private final class LibraryFullscreenTestWindow: MainFlutterWindow {
  weak var fullscreenCloseButton: NSButton?

  override func standardWindowButton(_ button: NSWindow.ButtonType) -> NSButton? {
    if button == .closeButton, let fullscreenCloseButton { return fullscreenCloseButton }
    return super.standardWindowButton(button)
  }
}

private final class SettingsTestMessenger: NSObject, FlutterBinaryMessenger {
  var lastAction: String?
  var reply: FlutterBinaryReply?

  func send(onChannel channel: String, message: Data?) {
    send(onChannel: channel, message: message, binaryReply: nil)
  }

  func send(onChannel channel: String, message: Data?, binaryReply callback: FlutterBinaryReply?) {
    guard let message else { return }
    let codec = FlutterStandardMethodCodec.sharedInstance()
    let call = codec.decodeMethodCall(message)
    if call.method == "action" {
      lastAction = (call.arguments as? [String: String])?["id"]
      reply = callback
    } else {
      callback?(codec.encodeSuccessEnvelope(nil))
    }
  }

  func setMessageHandlerOnChannel(
    _ channel: String, binaryMessageHandler handler: FlutterBinaryMessageHandler?
  ) -> FlutterBinaryMessengerConnection { 0 }

  func cleanUpConnection(_ connection: FlutterBinaryMessengerConnection) {}
}
