import Foundation
import PDFKit
#if os(macOS)
import AppKit
import CoreGraphics
import CryptoKit
#endif

/// Local PDF reading and export use the same destination resolution.
public enum ManjianPDFOutline {
    public static func chapters(in document: PDFDocument) -> [[String: Any]] {
        guard let root = document.outlineRoot else { return [] }
        var visited = 0
        var result: [[String: Any]] = []
        func walk(_ item: PDFOutline, depth: Int) {
            guard depth <= 32, visited < 4096 else { return }
            for index in 0..<min(item.numberOfChildren, 4096 - visited) {
                guard visited < 4096, let child = item.child(at: index) else { break }
                visited += 1
                let target = child.destination ?? (child.action as? PDFActionGoTo)?.destination
                if let page = target?.page, let title = child.label, !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    let index = document.index(for: page)
                    if index >= 0 && index < document.pageCount {
                        result.append(["title": String(title.prefix(4096)), "page": index])
                    }
                }
                walk(child, depth: depth + 1)
            }
        }
        walk(root, depth: 1)
        return result
    }
}

#if os(macOS)
enum PDFCopyWriter {
    static func write(source: URL, destination: URL, pageCount: Int,
                      chapters: [CBZCopyWriter.Chapter],
                      checkCancellation: () throws -> Void) throws -> Bool {
        try checkCancellation()
        guard let original = PDFDocument(url: source), !original.isLocked, !original.isEncrypted,
              original.pageCount == pageCount,
              let before = CGPDFDocument(source as CFURL) else {
            throw EditorialFileError.rejected("PDF 已加密、无法读取或页数已变化，不能写入书签。")
        }
        if let catalog = before.catalog {
            var form: CGPDFDictionaryRef?
            if CGPDFDictionaryGetDictionary(catalog, "AcroForm", &form) ||
                CGPDFDictionaryGetDictionary(catalog, "Perms", &form) {
                throw EditorialFileError.rejected("带表单或签名的 PDF 不会重写，请保留原件。")
            }
        }
        for chapter in chapters {
            try checkCancellation()
            guard chapter.page >= 0, chapter.page < pageCount,
                  !chapter.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  !chapter.title.contains("\0"), chapter.title.count <= 4096 else {
                throw EditorialFileError.rejected("PDF 章节标题或起始页无效。")
            }
        }
        let incremental = try PDFIncrementalOutline.append(source: source,
            destination: destination, pageCount: pageCount, chapters: chapters, check: checkCancellation)
        if !incremental {
            let root = PDFOutline()
            for (index, chapter) in chapters.enumerated() {
                guard let page = original.page(at: chapter.page) else {
                    throw EditorialFileError.rejected("PDF 章节起始页不可读。")
                }
                let box = page.bounds(for: .cropBox)
                let item = PDFOutline()
                item.label = chapter.title
                item.destination = PDFDestination(page: page, at: NSPoint(x: box.minX, y: box.maxY))
                root.insertChild(item, at: index)
            }
            original.outlineRoot = root
            try checkCancellation()
            guard original.write(to: destination) else {
                throw EditorialFileError.rejected("无法生成带书签的 PDF 新副本。")
            }
        }
        try checkCancellation()
        guard let output = PDFDocument(url: destination), output.pageCount == pageCount,
              let after = CGPDFDocument(destination as CFURL), after.numberOfPages == pageCount else {
            throw EditorialFileError.rejected("PDF 新副本的页数回读不一致。")
        }
        let checked = ManjianPDFOutline.chapters(in: output)
        guard checked.count == chapters.count,
              zip(checked, chapters).allSatisfy({ item, chapter in
                  item["title"] as? String == chapter.title && item["page"] as? Int == chapter.page
              }) else {
            throw EditorialFileError.rejected("PDF 原生书签回读不一致。")
        }
        for index in 0..<pageCount {
            try checkCancellation()
            try autoreleasepool {
                guard let a = before.page(at: index + 1), let b = after.page(at: index + 1),
                      let sourcePage = original.page(at: index), let outputPage = output.page(at: index),
                      sourcePage.annotations.count == outputPage.annotations.count,
                      a.rotationAngle == b.rotationAngle,
                      [CGPDFBox.mediaBox, .cropBox, .bleedBox, .trimBox, .artBox]
                        .allSatisfy({ a.getBoxRect($0) == b.getBoxRect($0) }),
                      try pageStreams(a) == pageStreams(b),
                      try pixelDigest(a) == pixelDigest(b) else {
                    throw EditorialFileError.rejected("PDF 第 \(index + 1) 页的内容或页面属性变化，未导出。")
                }
            }
        }
        return incremental
    }

    private struct StreamSignature: Equatable {
        let kind: CGPDFDataFormat
        let digest: SHA256.Digest
    }

    private static func signature(_ stream: CGPDFStreamRef) throws -> StreamSignature {
        var kind = CGPDFDataFormat.raw
        guard let data = CGPDFStreamCopyData(stream, &kind) else {
            throw EditorialFileError.rejected("无法核验 PDF 页面内容流。")
        }
        return StreamSignature(kind: kind, digest: SHA256.hash(data: data as Data))
    }

    private struct PageStreams: Equatable {
        var content: [StreamSignature] = []
        var objects: [String: StreamSignature] = [:]
    }

    private final class StreamEntries {
        var values: [String: CGPDFStreamRef] = [:]
    }

    private static func pageStreams(_ page: CGPDFPage) throws -> PageStreams {
        var result = PageStreams()
        guard let dictionary = page.dictionary else {
            throw EditorialFileError.rejected("无法读取 PDF 页面字典。")
        }
        var stream: CGPDFStreamRef?
        var array: CGPDFArrayRef?
        if CGPDFDictionaryGetStream(dictionary, "Contents", &stream), let stream {
            result.content.append(try signature(stream))
        } else if CGPDFDictionaryGetArray(dictionary, "Contents", &array), let array {
            for index in 0..<CGPDFArrayGetCount(array) {
                var part: CGPDFStreamRef?
                guard CGPDFArrayGetStream(array, index, &part), let part else {
                    throw EditorialFileError.rejected("PDF 页面内容流无效。")
                }
                result.content.append(try signature(part))
            }
        }
        var resources: CGPDFDictionaryRef?
        var node = dictionary
        for _ in 0..<32 {
            if CGPDFDictionaryGetDictionary(node, "Resources", &resources) { break }
            var parent: CGPDFDictionaryRef?
            guard CGPDFDictionaryGetDictionary(node, "Parent", &parent), let parent else { break }
            node = parent
        }
        var objects: CGPDFDictionaryRef?
        if let resources, CGPDFDictionaryGetDictionary(resources, "XObject", &objects), let objects {
            let entries = StreamEntries()
            CGPDFDictionaryApplyFunction(objects, { key, object, context in
                guard let context else { return }
                var stream: CGPDFStreamRef?
                if CGPDFObjectGetValue(object, .stream, &stream), let stream {
                    Unmanaged<StreamEntries>.fromOpaque(context).takeUnretainedValue()
                        .values[String(cString: key)] = stream
                }
            }, Unmanaged.passUnretained(entries).toOpaque())
            for (name, value) in entries.values {
                result.objects[name] = try signature(value)
            }
        }
        return result
    }

    private static func pixelDigest(_ page: CGPDFPage) throws -> SHA256.Digest {
        // Independent bounded render catches changes outside the content and
        // XObject streams, e.g. inherited colour spaces or resource bindings.
        let edge = 384
        guard let context = CGContext(data: nil, width: edge, height: edge, bitsPerComponent: 8,
            bytesPerRow: edge * 4, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let bytes = context.data else {
            throw EditorialFileError.rejected("无法核验 PDF 页面预览。")
        }
        let canvas = CGRect(x: 0, y: 0, width: edge, height: edge)
        context.setFillColor(NSColor.white.cgColor)
        context.fill(canvas)
        context.concatenate(page.getDrawingTransform(.cropBox, rect: canvas, rotate: 0, preserveAspectRatio: true))
        context.drawPDFPage(page)
        context.flush()
        return SHA256.hash(data: Data(bytes: bytes, count: edge * edge * 4))
    }
}
#endif
