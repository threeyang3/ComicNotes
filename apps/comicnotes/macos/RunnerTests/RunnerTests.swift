import Cocoa
import ImageIO
import UniformTypeIdentifiers
import XCTest
@testable import comicnotes

class RunnerTests: XCTestCase {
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
