import CoreGraphics
import Foundation
import ImageIO
import PDFKit
import UniformTypeIdentifiers
#if os(macOS)
import AppKit
import FlutterMacOS
#elseif os(iOS)
import Flutter
import UIKit
#endif

// Core Graphics asks for byte ranges on the PDF worker queue. Flutter remains
// free to service the asynchronous authenticated source on its main isolate.
private final class ManjianPDFRangeReader {
  let channel: FlutterMethodChannel
  let source: String
  let originalSize: Int64
  private var tail = Data()
  private var appendedTable = Data()
  var failed = false // accessed only on this document's serialized lane

  init(_ channel: FlutterMethodChannel, _ source: String, size: Int64) {
    self.channel = channel; self.source = source; self.originalSize = size
  }

  var size: Int64 { originalSize + Int64(appendedTable.count) }

  func prepareIndex() {
    let count = Int(min(originalSize, 65_536))
    guard let bytes = fetch(originalSize - Int64(count), count) else {
      failed = true
      return
    }
    tail = bytes
    appendedTable = PDFIncrementalOutline.remoteTableAppend(
      tail: bytes, fileSize: Int(originalSize), read: { offset, length in
        self.fetch(Int64(offset), length)
      }) ?? Data()
  }

  private func fetch(_ offset: Int64, _ count: Int) -> Data? {
    let response = ManjianPDFRangeResponse()
    DispatchQueue.main.async {
      self.channel.invokeMethod("readRange", arguments: ["source": self.source,
        "offset": offset, "count": count]) { value in
        response.lock.lock()
        response.bytes = (value as? FlutterStandardTypedData)?.data
        response.lock.unlock()
        response.ready.signal()
      }
    }
    guard response.ready.wait(timeout: .now() + 60) == .success else { return nil }
    response.lock.lock()
    defer { response.lock.unlock() }
    guard let data = response.bytes, data.count == count else { return nil }
    return data
  }

  func read(_ buffer: UnsafeMutableRawPointer, _ offset: Int64, _ count: Int) -> Int {
    guard !failed, count > 0, offset >= 0, offset < size else { return 0 }
    let target = buffer.assumingMemoryBound(to: UInt8.self)
    let wanted = Int(min(size - offset, Int64(count)))
    let tailStart = originalSize - Int64(tail.count)
    let remoteCount = Int(max(0, min(Int64(wanted), tailStart - offset)))
    if remoteCount > 0 {
      guard let data = fetch(offset, remoteCount) else { failed = true; return 0 }
      data.copyBytes(to: target, count: remoteCount)
    }
    var copied = remoteCount
    let tailOffset = offset + Int64(copied)
    if copied < wanted, tailOffset < originalSize {
      let start = Int(tailOffset - tailStart)
      let amount = min(wanted - copied, tail.count - start)
      tail.copyBytes(to: target.advanced(by: copied), from: start..<(start + amount))
      copied += amount
    }
    if copied < wanted {
      let start = Int(offset + Int64(copied) - originalSize)
      appendedTable.copyBytes(to: target.advanced(by: copied), from: start..<(start + wanted - copied))
    }
    return wanted
  }
  func provider(size: Int64) -> CGDataProvider? {
    var callbacks = CGDataProviderDirectCallbacks(version: 0,
      getBytePointer: nil, releaseBytePointer: nil,
      getBytesAtPosition: { info, buffer, offset, count in
        guard let info = info else { return 0 }
        return Unmanaged<ManjianPDFRangeReader>.fromOpaque(info).takeUnretainedValue()
          .read(buffer, offset, count)
      }, releaseInfo: { info in
        if let info = info { Unmanaged<ManjianPDFRangeReader>.fromOpaque(info).release() }
      })
    return CGDataProvider(directInfo: Unmanaged.passRetained(self).toOpaque(),
      size: size, callbacks: &callbacks)
  }
}
private final class ManjianPDFRangeResponse {
  let ready = DispatchSemaphore(value: 0)
  let lock = NSLock()
  var bytes: Data?
}

// PDFKit access is serialized per document, including release while rendering.
final class ComicNotesPDFService {
  private enum Document {
    case local(PDFDocument)
    case streamed(CGPDFDocument, ManjianPDFRangeReader)
  }

  private let queue = ComicNotesPDFWorkQueue()
  private let lock = NSLock()
  private var documents: [String: Document] = [:]
  private let channel: FlutterMethodChannel
  private init(channel: FlutterMethodChannel) { self.channel = channel }

  static func register(with messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(name: "comicnotes/pdf", binaryMessenger: messenger)
    let service = ComicNotesPDFService(channel: channel)
    channel.setMethodCallHandler { call, result in service.handle(call, result: result) }
  }

  func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    let args = call.arguments as? [String: Any] ?? [:]
    func reply(_ value: Any) {
      DispatchQueue.main.async { result(value) }
    }
    let lane = args["handle"] as? String
    if call.method == "cancelPending", let lane {
      queue.cancelWaiting(lane: lane) { reply(true) }
      return
    }
    let streaming: Bool
    if call.method == "openRemote" {
      streaming = true
    } else if call.method == "render", let lane, case .streamed = lookup(lane) {
      streaming = true
    } else {
      streaming = false
    }
    let discard: (() -> Void)? = call.method == "render" ? {
      reply(FlutterError(code: "cancelled", message: "PDF 页面请求已取消。", details: nil))
    } : nil
    queue.submit(lane: lane ?? UUID().uuidString, streaming: streaming, discard: discard) {
      let value: Any = autoreleasepool {
        self.execute(call)
      }
      reply(value)
    }
  }

  private func lookup(_ handle: String) -> Document? {
    lock.lock()
    defer { lock.unlock() }
    return documents[handle]
  }

  private func set(_ document: Document?, handle: String) {
    lock.lock()
    documents[handle] = document
    lock.unlock()
  }

  private func execute(_ call: FlutterMethodCall) -> Any {
    let args = call.arguments as? [String: Any] ?? [:]
    if call.method == "openRemote" {
      guard let source = args["source"] as? String, let size = args["size"] as? Int64,
        size > 0 else {
        return FlutterError(code: "invalid_pdf", message: "PDF 数据源无效。", details: nil)
      }
      let reader = ManjianPDFRangeReader(channel, source, size: size)
      reader.prepareIndex()
      guard !reader.failed, let provider = reader.provider(size: reader.size),
        let document = CGPDFDocument(provider), !reader.failed else {
        return FlutterError(code: "invalid_pdf", message: "无法读取远程 PDF，请检查网络后重试。", details: nil)
      }
      guard document.isUnlocked, document.numberOfPages > 0, !reader.failed else {
        return FlutterError(code: "invalid_pdf", message: "PDF 已加密、为空或读取失败。", details: nil)
      }
      let handle = UUID().uuidString
      set(.streamed(document, reader), handle: handle)
      return ["handle": handle, "pageCount": document.numberOfPages]
    }
    if call.method == "open" {
      guard let path = args["path"] as? String,
        let document = PDFDocument(url: URL(fileURLWithPath: path)) else {
        return FlutterError(code: "invalid_pdf", message: "无法打开 PDF，文件可能已损坏。", details: nil)
      }
      guard !document.isLocked else {
        return FlutterError(code: "locked_pdf", message: "暂不支持需要密码的 PDF，请先解锁后导入。", details: nil)
      }
      guard document.pageCount > 0 else {
        return FlutterError(code: "empty_pdf", message: "PDF 没有可阅读页面。", details: nil)
      }
      let handle = UUID().uuidString
      set(.local(document), handle: handle)
      return ["handle": handle, "pageCount": document.pageCount,
              "chapters": ManjianPDFOutline.chapters(in: document),
              "metadata": document.documentRef.map(ManjianPDFMetadata.read) ?? [:]]
    }
    guard let handle = args["handle"] as? String else {
      return FlutterError(code: "invalid_handle", message: "PDF 未打开。", details: nil)
    }
    if call.method == "close" {
      set(nil, handle: handle)
      return true
    }
    let opened = lookup(handle)
    if call.method == "render", case .streamed(let document, let reader) = opened {
      guard !reader.failed, let index = args["index"] as? Int,
        index >= 0, index < document.numberOfPages,
        let page = document.page(at: index + 1) else {
        return FlutterError(code: "invalid_page", message: "PDF 页面不可用，请重新打开。", details: nil)
      }
      let box = page.getBoxRect(.cropBox).intersection(page.getBoxRect(.mediaBox))
      let rotated = abs(page.rotationAngle) % 180 == 90
      let width = rotated ? box.height : box.width
      let height = rotated ? box.width : box.height
      guard width.isFinite, height.isFinite, width > 0, height > 0 else {
        return FlutterError(code: "invalid_page", message: "PDF 页面尺寸无效。", details: nil)
      }
      let scale = 2048 / max(width, height)
      let w = max(1, Int(width * scale)), h = max(1, Int(height * scale))
      guard let context = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8,
        bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
        return FlutterError(code: "render_failed", message: "无法创建 PDF 画布。", details: nil)
      }
      let rect = CGRect(x: 0, y: 0, width: w, height: h)
      context.setFillColor(gray: 1, alpha: 1)
      context.fill(rect)
      // Core Graphics centers small pages but does not enlarge them. Apply
      // fit explicitly, while its page transform handles the box and rotation.
      let fit = min(CGFloat(w) / width, CGFloat(h) / height)
      context.scaleBy(x: fit, y: fit)
      let viewport = CGRect(x: 0, y: 0, width: CGFloat(w) / fit, height: CGFloat(h) / fit)
      context.concatenate(page.getDrawingTransform(.cropBox, rect: viewport, rotate: 0, preserveAspectRatio: true))
      context.clip(to: box)
      context.drawPDFPage(page)
      guard !reader.failed, let image = context.makeImage(),
        let png = Self.encodePNG(image) else {
        return FlutterError(code: "range_failed", message: "PDF 页面读取失败，请检查网络并重新打开。", details: nil)
      }
      return FlutterStandardTypedData(bytes: png)
    }
    guard call.method == "render", case .local(let document) = opened,
      let index = args["index"] as? Int, index >= 0, index < document.pageCount,
      let page = document.page(at: index) else {
      return FlutterError(code: "invalid_page", message: "PDF 页面不可用。", details: nil)
    }
    let bounds = page.bounds(for: .cropBox)
    guard bounds.width > 0, bounds.height > 0 else {
      return FlutterError(code: "invalid_page", message: "PDF 页面尺寸无效。", details: nil)
    }
    // The bounding size limits memory for long pages and respects page rotation.
    let image = page.thumbnail(of: CGSize(width: 2048, height: 2048), for: .cropBox)
    #if os(macOS)
    let png = image.tiffRepresentation.flatMap {
      NSBitmapImageRep(data: $0)?.representation(using: .png, properties: [:])
    }
    #else
    let png = image.pngData()
    #endif
    guard let png else {
      return FlutterError(code: "render_failed", message: "无法渲染 PDF 页面。", details: nil)
    }
    return FlutterStandardTypedData(bytes: png)
  }

  private static func encodePNG(_ image: CGImage) -> Data? {
    let data = NSMutableData()
    guard let destination = CGImageDestinationCreateWithData(
      data, UTType.png.identifier as CFString, 1, nil
    ) else { return nil }
    CGImageDestinationAddImage(destination, image, nil)
    guard CGImageDestinationFinalize(destination) else { return nil }
    return data as Data
  }
}
