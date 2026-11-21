// Apple-framework-only OCR. Design reference: MangaTag vision_ocr.swift at
// db85c44289dcdde2153a96256fd5950fd7bb951f (Apache-2.0); see
// ../Resources/MangaTag-NOTICE.txt and ../Resources/MangaTag-LICENSE.txt.
import Foundation
import Vision
import ImageIO
import CoreGraphics

final class EditorialCancellation {
    private let lock = NSLock()
    private var value = false
    private var cancellationHandler: (() -> Void)?

    func cancel() {
        lock.lock()
        value = true
        let handler = cancellationHandler
        cancellationHandler = nil
        lock.unlock()
        // A native cancellation callback may itself inspect this token.
        // Invoke it outside the lock, and only once for an installed handler.
        handler?()
    }

    /// The worker binds its request after the platform task has been accepted.
    /// Cancellation before that bind is delivered immediately; clearing the
    /// handler when the worker finishes releases its reference to the request.
    func setCancellationHandler(_ handler: (() -> Void)?) {
        lock.lock()
        let alreadyCancelled = value
        cancellationHandler = alreadyCancelled ? nil : handler
        lock.unlock()
        if alreadyCancelled { handler?() }
    }

    var isCancelled: Bool { lock.lock(); defer { lock.unlock() }; return value }
    func check() throws { if isCancelled { throw EditorialFileError.cancelled } }
}

@available(macOS 12.0, iOS 15.0, *)
enum VisionTextService {
    static let maximumEncodedBytes = 32 * 1024 * 1024
    static let configurationVersion = 2
    static let maximumPageEdge = 2400
    static let maximumRegionEdge = 4096
    static func capabilities() throws -> [String: Any] {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = false
        return ["version": 1, "available": true, "engine": "apple-vision",
                "onDevice": true, "revision": request.revision,
                "languages": try request.supportedRecognitionLanguages(),
                "maximumInputBytes": maximumEncodedBytes, "maximumEdge": maximumPageEdge,
                "configurationVersion": configurationVersion, "maximumRegionEdge": maximumRegionEdge]
    }

    /// region is measured in the EXIF-upright, user-rotated preview. Returned
    /// boxes are normalized in that same full preview, NOT permanent note anchors.
    static func recognize(data: Data, language: String, turns: Int, region: [Double],
                          requestId: String, cancellation: EditorialCancellation) throws -> [String: Any] {
        try cancellation.check()
        guard !data.isEmpty, data.count <= maximumEncodedBytes, (0...3).contains(turns),
              region.count == 4, region.allSatisfy({ $0.isFinite }),
              region[0] >= 0, region[1] >= 0, region[2] > 0, region[3] > 0,
              region[0] + region[2] <= 1.000001, region[1] + region[3] <= 1.000001 else {
            throw EditorialFileError.rejected("OCR 图片超过 32 MiB，或选区无效。")
        }
        return try autoreleasepool {
            let request = VNRecognizeTextRequest()
            cancellation.setCancellationHandler { request.cancel() }
            defer { cancellation.setCancellationHandler(nil) }
            try cancellation.check()
            request.recognitionLevel = .accurate
            request.usesLanguageCorrection = false
            let supported = try request.supportedRecognitionLanguages()
            guard supported.contains(language) else {
                throw EditorialFileError.rejected("当前系统不支持所选识别语言；请显式选择列表中的语言。")
            }
            // One supported language per request avoids silently substituting an
            // unsupported Japanese/Chinese combination on older Vision revisions.
            request.recognitionLanguages = [language]
            guard let source = CGImageSourceCreateWithData(data as CFData,
                [kCGImageSourceShouldCache: false] as CFDictionary),
                let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
                let width = (properties[kCGImagePropertyPixelWidth] as? NSNumber)?.doubleValue,
                let height = (properties[kCGImagePropertyPixelHeight] as? NSNumber)?.doubleValue,
                width > 0, height > 0, width <= 65536, height <= 65536, width * height <= 64 * 1024 * 1024 else {
                throw EditorialFileError.rejected("图片不可识别或原始像素超过 OCR 安全上限；没有启动识别。")
            }
            // Preserve more original detail for a small selection. Ask ImageIO
            // for a bounded thumbnail instead of a full-resolution CGImage.
            // Full-page requests retain the previous 2400 edge. ROI thumbnails
            // are bounded at 4096 (16 Mi pixels per thumbnail/rotation buffer).
            let orientation = (properties[kCGImagePropertyOrientation] as? NSNumber)?.intValue ?? 1
            let exifSwapsAxes = (5...8).contains(orientation)
            let swapsAxes = exifSwapsAxes != (turns % 2 == 1)
            let displayedWidth = swapsAxes ? height : width
            let displayedHeight = swapsAxes ? width : height
            let selectedFraction = max(region[2] * displayedWidth, region[3] * displayedHeight)
                / max(displayedWidth, displayedHeight)
            let thumbnailEdge = min(maximumRegionEdge,
                Int(ceil(Double(maximumPageEdge) / max(selectedFraction, 0.001))))
            guard let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceThumbnailMaxPixelSize: thumbnailEdge,
                    kCGImageSourceShouldCacheImmediately: true
                ] as CFDictionary) else {
                throw EditorialFileError.rejected("图片不可识别或原始像素超过 OCR 安全上限；没有启动识别。")
            }
            try cancellation.check()
            let upright = try rotated(thumbnail, turns: turns)
            let fullW = CGFloat(upright.width), fullH = CGFloat(upright.height)
            let x0 = floor(CGFloat(region[0]) * fullW), y0 = floor(CGFloat(region[1]) * fullH)
            let x1 = min(fullW, ceil(CGFloat(region[0] + region[2]) * fullW))
            let y1 = min(fullH, ceil(CGFloat(region[1] + region[3]) * fullH))
            let rect = CGRect(x: x0, y: y0, width: x1 - x0, height: y1 - y0)
            guard rect.width >= 2, rect.height >= 2, let crop = upright.cropping(to: rect) else {
                throw EditorialFileError.rejected("选区太小，请重新选择。")
            }
            try VNImageRequestHandler(cgImage: crop, options: [:]).perform([request])
            try cancellation.check()
            let displayedRegion = CGRect(x: rect.minX / fullW, y: rect.minY / fullH,
                width: rect.width / fullW, height: rect.height / fullH)
            let lines: [[String: Any]] = (request.results ?? []).prefix(4096).compactMap { observation in
                guard let best = observation.topCandidates(1).first else { return nil }
                let box = observation.boundingBox
                let full = CGRect(x: (rect.minX + box.minX * rect.width) / fullW,
                    y: (rect.minY + (1 - box.maxY) * rect.height) / fullH,
                    width: box.width * rect.width / fullW, height: box.height * rect.height / fullH)
                    .intersection(displayedRegion)
                // Vision can return a box slightly beyond the image edge.
                // Clip the geometry rather than rejecting all recognized rows.
                guard !full.isNull, !full.isEmpty,
                      [full.minX, full.minY, full.width, full.height].allSatisfy({ $0.isFinite }) else { return nil }
                return ["text": String(best.string.prefix(4096)), "confidence": Double(best.confidence),
                        "box": [Double(full.minX), Double(full.minY), Double(full.width), Double(full.height)]]
            }
            return ["version": 1, "engine": "apple-vision", "requestId": requestId,
                    "revision": request.revision, "configurationVersion": configurationVersion,
                    "languages": [language],
                    "coordinateSpace": "normalized-top-left-displayed-page",
                    "quarterTurns": turns, "pixelWidth": upright.width, "pixelHeight": upright.height,
                    "region": [Double(displayedRegion.minX), Double(displayedRegion.minY), Double(displayedRegion.width), Double(displayedRegion.height)],
                    "lines": lines]
        }
    }
    private static func rotated(_ image: CGImage, turns: Int) throws -> CGImage {
        if turns == 0 { return image }
        let odd = turns % 2 == 1
        let width = odd ? image.height : image.width, height = odd ? image.width : image.height
        guard let color = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                bytesPerRow: width * 4, space: color, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            throw EditorialFileError.rejected("无法建立有界 OCR 预览。")
        }
        context.translateBy(x: CGFloat(width) / 2, y: CGFloat(height) / 2)
        context.rotate(by: -CGFloat(turns) * .pi / 2)
        context.draw(image, in: CGRect(x: -CGFloat(image.width) / 2, y: -CGFloat(image.height) / 2,
                                      width: CGFloat(image.width), height: CGFloat(image.height)))
        guard let output = context.makeImage() else { throw EditorialFileError.rejected("无法旋转 OCR 预览。") }
        return output
    }
}
