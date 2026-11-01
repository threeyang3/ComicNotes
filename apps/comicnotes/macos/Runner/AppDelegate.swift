import Cocoa
import FlutterMacOS

@main
class AppDelegate: FlutterAppDelegate {
  @IBAction func importComic(_ sender: Any?) {
    guard let controller = NSApp.windows.compactMap({ $0.contentViewController as? FlutterViewController }).first else { return }
    FlutterMethodChannel(name: "comicnotes/menu", binaryMessenger: controller.engine.binaryMessenger)
      .invokeMethod("importComic", arguments: nil)
  }

  @IBAction func showManjianAbout(_ sender: Any?) {
    NSApp.orderFrontStandardAboutPanel(options: [
      .applicationName: "漫笺 Manjian",
      .credits: NSAttributedString(string: "ComicNotes · Comic Reading & Annotation\n阅读漫画，收藏灵感，记录思考。\nMac Internal Test")
    ])
  }

  override func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
    return true
  }

  override func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool {
    return true
  }
}
