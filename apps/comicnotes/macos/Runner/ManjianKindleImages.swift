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

  enum Failure: Error { case invalidImage, encodeFailed, byteLimit }
  private struct Region {
    var rect: CGRect
    var rotate = false
  }

  static func render(_ data: Data, width: Int, height: Int, byteLimit: Int,
                     rtl: Bool, spread: String, cover: String?) throws -> [Page] {
    guard width > 0, height > 0, byteLimit > 0,
          let source = CGImageSourceCreateWithData(data as CFData, nil),
          let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
          let rawWidth = properties[kCGImagePropertyPixelWidth] as? Int,
          let rawHeight = properties[kCGImagePropertyPixelHeight] as? Int,
          rawWidth > 0, rawHeight > 0 else { throw Failure.invalidImage }
    let orientation = properties[kCGImagePropertyOrientation] as? Int ?? 1
    let swapped = (5...8).contains(orientation)
    let sourceWidth = CGFloat(swapped ? rawHeight : rawWidth)
    let sourceHeight = CGFloat(swapped ? rawWidth : rawHeight)
    let target = CGSize(width: width, height: height)
    let full = CGRect(x: 0, y: 0, width: sourceWidth, height: sourceHeight)
    let regions = regions(for: full, target: target, rtl: rtl, spread: spread, cover: cover)

    let decodeScale = regions.map { region -> CGFloat in
      let w = region.rotate ? region.rect.height : region.rect.width
      let h = region.rotate ? region.rect.width : region.rect.height
      return min(target.width / w, target.height / h)
    }.max() ?? 1
    let longest = max(sourceWidth, sourceHeight)
    let decodeSize = max(1, Int(min(longest, ceil(longest * decodeScale))))
    let options = [
      kCGImageSourceCreateThumbnailFromImageAlways: true,
      kCGImageSourceCreateThumbnailWithTransform: true,
      kCGImageSourceShouldCacheImmediately: true,
      kCGImageSourceThumbnailMaxPixelSize: decodeSize,
    ] as CFDictionary
    guard let decoded = CGImageSourceCreateThumbnailAtIndex(source, 0, options) else {
      throw Failure.invalidImage
    }

    var remaining = byteLimit
    var pages: [Page] = []
    for (index, region) in regions.enumerated() {
      let sx = CGFloat(decoded.width) / sourceWidth
      let sy = CGFloat(decoded.height) / sourceHeight
      let x = (region.rect.minX * sx).rounded(), y = (region.rect.minY * sy).rounded()
      let right = (region.rect.maxX * sx).rounded(), bottom = (region.rect.maxY * sy).rounded()
      let rect = CGRect(x: x, y: y, width: max(1, right - x), height: max(1, bottom - y))
        .intersection(CGRect(x: 0, y: 0, width: decoded.width, height: decoded.height))
      guard let crop = decoded.cropping(to: rect) else { throw Failure.invalidImage }
      let page = try encode(crop, target: target, rotate: region.rotate, clockwise: rtl,
                            cover: cover != nil, byteLimit: remaining / (regions.count - index))
      pages.append(page)
      remaining -= page.data.count
    }
    return pages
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
      if cover == "fill" {
        let width = min(rect.width, rect.height * target.width / target.height)
        let height = min(rect.height, rect.width * target.height / target.width)
        rect = CGRect(x: rect.midX - width / 2, y: rect.midY - height / 2,
                      width: width, height: height)
      }
      return [Region(rect: rect)]
    }
    guard ratio > 1.16 else { return [Region(rect: full)] }
    if spread == "rotate" || (spread == "automatic" && ratio >= 1.80) {
      return [Region(rect: full, rotate: true)]
    }
    let mid = floor(full.midX)
    let left = Region(rect: CGRect(x: 0, y: 0, width: mid, height: full.height))
    let right = Region(rect: CGRect(x: mid, y: 0, width: full.width - mid, height: full.height))
    return rtl ? [right, left] : [left, right]
  }

  private static func encode(_ image: CGImage, target: CGSize, rotate: Bool, clockwise: Bool,
                             cover: Bool, byteLimit: Int) throws -> Page {
    let w = CGFloat(rotate ? image.height : image.width)
    let h = CGFloat(rotate ? image.width : image.height)
    let fit = min(target.width / w, target.height / h)
    var shrink: CGFloat = 1
    let qualities: [CGFloat] = [0.85, 0.70, 0.59, 0.47, 0.37]
    for attempt in qualities.indices {
      let bound = cover
        ? CGSize(width: max(1, floor(target.width * shrink)), height: max(1, floor(target.height * shrink)))
        : CGSize(width: max(1, floor(w * min(fit, 1) * shrink)), height: max(1, floor(h * min(fit, 1) * shrink)))
      let drawScale = min(bound.width / w, bound.height / h, cover ? .infinity : 1)
      guard let context = CGContext(data: nil, width: Int(bound.width), height: Int(bound.height),
        bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
        bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { throw Failure.encodeFailed }
      context.setFillColor(gray: 1, alpha: 1)
      context.fill(CGRect(origin: .zero, size: bound))
      context.interpolationQuality = .high
      context.translateBy(x: bound.width / 2, y: bound.height / 2)
      if rotate { context.rotate(by: clockwise ? -.pi / 2 : .pi / 2) }
      let drawWidth = CGFloat(image.width) * drawScale
      let drawHeight = CGFloat(image.height) * drawScale
      context.draw(image, in: CGRect(x: -drawWidth / 2, y: -drawHeight / 2,
                                    width: drawWidth, height: drawHeight))
      guard let rendered = context.makeImage() else { throw Failure.encodeFailed }
      let data = NSMutableData()
      guard let output = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else {
        throw Failure.encodeFailed
      }
      CGImageDestinationAddImage(output, rendered,
        [kCGImageDestinationLossyCompressionQuality: qualities[attempt]] as CFDictionary)
      guard CGImageDestinationFinalize(output) else { throw Failure.encodeFailed }
      if data.length <= byteLimit {
        return Page(data: data as Data, width: Int(bound.width), height: Int(bound.height))
      }
      // Estimate a smaller target from the actual JPEG, and retry from the
      // same crop rather than decoding and transforming the source again.
      if attempt >= (cover ? 3 : 1) {
        shrink *= max(0.30, min(0.86, sqrt(CGFloat(byteLimit) / CGFloat(data.length)) * 0.92))
      }
    }
    throw Failure.byteLimit
  }
}
