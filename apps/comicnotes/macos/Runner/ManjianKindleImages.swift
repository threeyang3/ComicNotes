import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

// The EPUB writer controls page order and the aggregate byte budget. ImageIO
// decodes at the size needed for the crop and uses the system JPEG encoder.
enum ManjianKindleImages {
  struct Page {
    let data: Data
    let width: Int
    let height: Int
  }

  enum Failure: Error { case invalidImage, encodeFailed }
  private struct Region {
    var rect: CGRect
    var rotate = false
    var isOverview = false
  }

  static func render(_ data: Data, width: Int, height: Int, quality: Double, scale: Double,
                     rtl: Bool, spread: String, cover: String?, enhanceContrast: Bool) throws -> [Page] {
    guard width > 0, height > 0, (0...1).contains(quality), scale > 0, scale <= 1,
          let source = CGImageSourceCreateWithData(data as CFData, nil),
          let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
          let rawWidth = properties[kCGImagePropertyPixelWidth] as? Int,
          let rawHeight = properties[kCGImagePropertyPixelHeight] as? Int,
          rawWidth > 0, rawHeight > 0 else { throw Failure.invalidImage }
    let orientation = properties[kCGImagePropertyOrientation] as? Int ?? 1
    let swapped = (5...8).contains(orientation)
    let sourceWidth = CGFloat(swapped ? rawHeight : rawWidth)
    let sourceHeight = CGFloat(swapped ? rawWidth : rawHeight)
    let target = CGSize(width: max(1, (Double(width) * scale).rounded()),
                        height: max(1, (Double(height) * scale).rounded()))
    let full = CGRect(x: 0, y: 0, width: sourceWidth, height: sourceHeight)
    var regions = regions(for: full, target: target, rtl: rtl, spread: spread, cover: cover)

    let decodeScale = regions.map { region -> CGFloat in
      let w = region.rotate ? region.rect.height : region.rect.width
      let h = region.rotate ? region.rect.width : region.rect.height
      return min(target.width / w, target.height / h)
    }.max() ?? 1
    let longest = max(sourceWidth, sourceHeight)
    // Inspect the original cover edges before resampling; body pages can
    // use an ImageIO thumbnail when the device needs fewer pixels.
    let decodeSize = max(1, Int(min(longest, ceil(longest * (cover == nil ? decodeScale : 1)))))
    func thumbnail(maxPixels: Int) -> CGImage? {
      let options = [
        kCGImageSourceCreateThumbnailFromImageAlways: true,
        kCGImageSourceCreateThumbnailWithTransform: true,
        kCGImageSourceShouldCacheImmediately: true,
        kCGImageSourceThumbnailMaxPixelSize: maxPixels,
      ] as CFDictionary
      return CGImageSourceCreateThumbnailAtIndex(source, 0, options)
    }
    guard let decoded = thumbnail(maxPixels: decodeSize) else { throw Failure.invalidImage }
    if spread == "both", regions.count == 2,
       let preview = thumbnail(maxPixels: min(Int(longest), 560)),
       hasArtworkAcrossCenter(preview) {
      regions.append(Region(rect: full, rotate: true, isOverview: true))
    }

    return try regions.map { region in
      let sx = CGFloat(decoded.width) / sourceWidth
      let sy = CGFloat(decoded.height) / sourceHeight
      let x = (region.rect.minX * sx).rounded(), y = (region.rect.minY * sy).rounded()
      let right = (region.rect.maxX * sx).rounded(), bottom = (region.rect.maxY * sy).rounded()
      let rect = CGRect(x: x, y: y, width: max(1, right - x), height: max(1, bottom - y))
        .intersection(CGRect(x: 0, y: 0, width: decoded.width, height: decoded.height))
      guard var crop = decoded.cropping(to: rect) else { throw Failure.invalidImage }
      if sourceWidth / sourceHeight >= 1.75 && (cover == "smart" || cover == "fill") {
        crop = trimJacketMargin(crop, onLeft: rtl)
      }
      // The rotated copy is for viewing the composition. Give the readable
      // split pages most of the attachment budget.
      let pageTarget = region.isOverview
        ? CGSize(width: target.width * 0.75, height: target.height * 0.75) : target
      return try encode(crop, target: pageTarget, rotate: region.rotate, clockwise: rtl,
                        cover: cover, quality: quality, enhanceContrast: enhanceContrast && cover == nil)
    }
  }

  private static func regions(for full: CGRect, target: CGSize, rtl: Bool,
                              spread: String, cover: String?) -> [Region] {
    let ratio = full.width / full.height
    if let cover {
      var rect = full
      if cover != "fit" && ratio >= 1.08 {
        let frontWidth = min(full.width, full.height * target.width / target.height)
        let edge: CGFloat
        switch cover {
        case "left": edge = 0
        case "right": edge = full.width - frontWidth
        default:
          if ratio >= 1.75 {
            // A dust jacket often has its spine in the middle and flaps on
            // either edge. Select a portrait panel next to the spine.
            let spine = full.midX + (rtl ? -1 : 1) * full.width * 0.022
            edge = rtl ? spine - frontWidth : spine
          } else {
            // For a front/back scan without flaps, the front is on the
            // opening side for the publication's reading direction.
            edge = rtl ? 0 : full.width - frontWidth
          }
        }
        rect = CGRect(x: max(0, min(edge, full.width - frontWidth)), y: 0,
                      width: frontWidth, height: full.height)
      }
      return [Region(rect: rect)]
    }
    guard ratio > 1.16 else { return [Region(rect: full)] }
    let whole = Region(rect: full, rotate: true)
    if spread == "rotate" || (spread != "split" && ratio >= 1.80) { return [whole] }
    let mid = floor(full.midX)
    let left = Region(rect: CGRect(x: 0, y: 0, width: mid, height: full.height))
    let right = Region(rect: CGRect(x: mid, y: 0, width: full.width - mid, height: full.height))
    return rtl ? [right, left] : [left, right]
  }

  // Most wide scans are independent pages. Look for matching tones along
  // the center, allowing for a narrow white strip introduced by scanning.
  private static func hasArtworkAcrossCenter(_ image: CGImage) -> Bool {
    let width = 480, height = 384
    let middle = width / 2
    let top = 12, bottom = height - top
    guard image.width >= 160, image.height >= 128,
          let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
            bytesPerRow: width, space: CGColorSpaceCreateDeviceGray(),
            bitmapInfo: CGImageAlphaInfo.none.rawValue),
          let pixels = context.data?.assumingMemoryBound(to: UInt8.self) else { return false }
    context.setFillColor(gray: 1, alpha: 1)
    let bounds = CGRect(x: 0, y: 0, width: width, height: height)
    context.fill(bounds)
    context.interpolationQuality = .high
    context.draw(image, in: bounds)

    func isWhiteColumn(_ x: Int) -> Bool {
      var white = 0
      for y in top..<bottom where pixels[y * width + x] >= 240 { white += 1 }
      return white * 10 >= (bottom - top) * 9
    }
    var leftEdge = middle, rightEdge = middle
    let gutter = (middle - 7...middle + 7)
      .sorted { abs($0 - middle) < abs($1 - middle) }.first(where: isWhiteColumn)
    if let gutter {
      leftEdge = gutter
      rightEdge = gutter + 1
      while leftEdge > middle - 18 && isWhiteColumn(leftEdge - 1) { leftEdge -= 1 }
      while rightEdge < middle + 19 && isWhiteColumn(rightEdge) { rightEdge += 1 }
      if rightEdge - leftEdge > 9 { return false }
    }

    let stripWidth = 4, bandHeight = 5
    var left: [Double] = [], right: [Double] = []
    for y in stride(from: top, to: bottom, by: bandHeight) {
      func mean(at start: Int) -> Double {
        var sum = 0
        for row in y..<(y + bandHeight) {
          for x in start..<(start + stripWidth) { sum += Int(pixels[row * width + x]) }
        }
        return Double(sum) / Double(stripWidth * bandHeight)
      }
      left.append(mean(at: leftEdge - stripWidth))
      right.append(mean(at: rightEdge))
    }
    let count = Double(left.count)
    let leftMean = left.reduce(0, +) / count
    let rightMean = right.reduce(0, +) / count
    var covariance = 0.0, leftVariance = 0.0, rightVariance = 0.0
    var inkBands = 0
    var matchingInkBands = 0
    for (a, b) in zip(left, right) {
      let da = a - leftMean, db = b - rightMean
      covariance += da * db
      leftVariance += da * da
      rightVariance += db * db
      if a < 221 && b < 221 {
        inkBands += 1
        if abs(a - b) <= 42 { matchingInkBands += 1 }
      }
    }
    // Require artwork on both sides, tone variation, and strong agreement.
    // Ambiguous images keep the ordinary two-page output.
    guard Double(inkBands) >= count * 0.30,
          matchingInkBands * 2 >= inkBands,
          leftVariance >= count * 400, rightVariance >= count * 400 else { return false }
    return covariance / sqrt(leftVariance * rightVariance) >= 0.76
  }

  // A wide scan can include part of a white flap next to the colored front.
  // Scan across the edge furthest from the spine and only remove a short,
  // continuous strip when we can see the transition into the front panel.
  private static func trimJacketMargin(_ image: CGImage, onLeft: Bool) -> CGImage {
    let width = min(image.width, 512), height = min(image.height, 192)
    let gray = CGColorSpaceCreateDeviceGray()
    guard width >= 32, height >= 32,
          let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
            bytesPerRow: 0, space: gray, bitmapInfo: CGImageAlphaInfo.none.rawValue),
          let data = context.data?.assumingMemoryBound(to: UInt8.self) else { return image }
    context.setFillColor(gray: 1, alpha: 1)
    context.fill(CGRect(x: 0, y: 0, width: width, height: height))
    context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
    let stride = context.bytesPerRow
    let rows = (height / 20)..<(height - height / 20)
    func isWhite(_ offset: Int) -> Bool {
      let x = onLeft ? offset : width - 1 - offset
      return rows.filter { data[$0 * stride + x] >= 242 }.count * 100 >= rows.count * 94
    }
    let maximum = width * 12 / 100
    var edge = 0
    while edge < maximum && isWhite(edge) { edge += 1 }
    guard edge >= 2, edge < maximum,
          (edge..<(edge + 3)).allSatisfy({ !isWhite($0) }) else { return image }
    let cut = Int((Double(edge) * Double(image.width) / Double(width)).rounded(.up))
    return image.cropping(to: CGRect(x: onLeft ? cut : 0, y: 0,
      width: image.width - cut, height: image.height)) ?? image
  }

  private static func deepenFadedInk(in context: CGContext) {
    guard let pixels = context.data?.assumingMemoryBound(to: UInt8.self) else { return }
    let stride = context.bytesPerRow
    var histogram = [Int](repeating: 0, count: 256)
    var sampled = 0, colored = 0
    for y in Swift.stride(from: 0, to: context.height, by: 4) {
      // Stagger columns to avoid repeatedly hitting the same part of a screen tone.
      for x in Swift.stride(from: (y / 4) % 4, to: context.width, by: 4) {
        let offset = y * stride + x * 4
        let r = Int(pixels[offset]), g = Int(pixels[offset + 1]), b = Int(pixels[offset + 2])
        if max(r, g, b) - min(r, g, b) > 12 { colored += 1 }
        histogram[g] += 1
        sampled += 1
      }
    }
    // Only adjust neutral pages with bright paper and a raised black point.
    guard sampled >= 200, colored * 200 < sampled,
          histogram[235...].reduce(0, +) * 20 >= sampled else { return }
    let darkRank = max(1, sampled / 80)
    var runningCount = 0
    guard let blackPoint = histogram.firstIndex(where: { count in
      runningCount += count
      return runningCount >= darkRank
    }), (32...100).contains(blackPoint) else { return }

    // A bounded curve deepens ink while keeping paper white and retaining
    // steps in the screentones. Full autocontrast can clip faint artwork.
    let strength = min(16, (blackPoint - 20) * 2 / 3)
    let curve: [UInt8] = (0...255).map { level in
      let weight = min(Double(level) / 64, max(0, Double(224 - level) / 160))
      return UInt8(level - Int((Double(strength) * weight).rounded()))
    }
    for y in 0..<context.height {
      let row = pixels + y * stride
      for x in 0..<context.width {
        let pixel = row + x * 4
        pixel[0] = curve[Int(pixel[0])]
        pixel[1] = curve[Int(pixel[1])]
        pixel[2] = curve[Int(pixel[2])]
      }
    }
  }

  private static func encode(_ image: CGImage, target: CGSize, rotate: Bool, clockwise: Bool,
                             cover: String?, quality: Double, enhanceContrast: Bool) throws -> Page {
    let w = CGFloat(rotate ? image.height : image.width)
    let h = CGFloat(rotate ? image.width : image.height)
    let fit = min(target.width / w, target.height / h)
    let drawScale = cover == "fill" ? max(target.width / w, target.height / h)
      : cover == nil ? min(fit, 1) : fit
    // The smart cover viewport follows the front panel, without a white
    // canvas baked into the JPEG. "Fill" can crop and "fit" keeps the scan.
    let bound = cover == nil || cover == "smart"
      ? CGSize(width: max(1, (w * drawScale).rounded()), height: max(1, (h * drawScale).rounded()))
      : target
    guard let context = CGContext(data: nil, width: Int(bound.width), height: Int(bound.height),
      bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { throw Failure.encodeFailed }
    context.setFillColor(gray: 1, alpha: 1)
    context.fill(CGRect(origin: .zero, size: bound))
    context.interpolationQuality = .high
    context.translateBy(x: bound.width / 2, y: bound.height / 2)
    if rotate { context.rotate(by: clockwise ? -.pi / 2 : .pi / 2) }
    let useImageBounds = cover == nil || cover == "smart"
    let drawWidth = useImageBounds ? (rotate ? bound.height : bound.width) : CGFloat(image.width) * drawScale
    let drawHeight = useImageBounds ? (rotate ? bound.width : bound.height) : CGFloat(image.height) * drawScale
    context.draw(image, in: CGRect(x: -drawWidth / 2, y: -drawHeight / 2,
                                  width: drawWidth, height: drawHeight))
    if enhanceContrast { deepenFadedInk(in: context) }
    guard let rendered = context.makeImage() else { throw Failure.encodeFailed }
    let data = NSMutableData()
    guard let output = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else {
      throw Failure.encodeFailed
    }
    CGImageDestinationAddImage(output, rendered,
      [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
    guard CGImageDestinationFinalize(output) else { throw Failure.encodeFailed }
    return Page(data: data as Data, width: Int(bound.width), height: Int(bound.height))
  }
}
