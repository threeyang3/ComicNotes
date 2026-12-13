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
        func walk(_ item: PDFOutline, depth: Int, parent: String?) {
            guard depth <= 32, visited < 4096 else { return }
            for index in 0..<min(item.numberOfChildren, 4096 - visited) {
                guard visited < 4096, let child = item.child(at: index) else { break }
                visited += 1
                var ancestor = parent
                let target = child.destination ?? (child.action as? PDFActionGoTo)?.destination
                if let page = target?.page, let title = child.label, !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    let index = document.index(for: page)
                    if index >= 0 && index < document.pageCount {
                        let id = "pdf-\(result.count)"
                        var data: [String: Any] = ["title": String(title.prefix(4096)), "page": index, "id": id]
                        data["parent"] = parent
                        result.append(data)
                        ancestor = id
                    }
                }
                walk(child, depth: depth + 1, parent: ancestor)
            }
        }
        walk(root, depth: 1, parent: nil)
        return result
    }
}

#if os(macOS)
enum PDFCopyWriter {
    static func write(source: URL, destination: URL, pageCount: Int,
                      chapters: [[String: Any]]?, fields: [String: Any] = [:],
                      checkCancellation: () throws -> Void) throws -> Bool {
        try checkCancellation()
        guard pageCount > 0, pageCount <= 1_000_000,
              chapters != nil || !fields.isEmpty,
              !FileManager.default.fileExists(atPath: destination.path),
              let original = PDFDocument(url: source), !original.isLocked, !original.isEncrypted,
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
        var plan = try chapters.map { try PDFOutlinePlan($0, pageCount: pageCount) }
        var originalPlan = try PDFOutlinePlan(ManjianPDFOutline.chapters(in: original), pageCount: pageCount)
        if plan != nil {
            try originalPlan.readDestinations(in: before)
            plan?.preserveDestinations(from: originalPlan)
        }
        let metadata = try PDFMetadataEdit(fields, source: before)
        let incremental = try PDFIncrementalOutline.append(source: source,
            destination: destination, pageCount: pageCount, plan: plan, metadata: metadata, check: checkCancellation)
        if !incremental {
            // PDFKit rewrites the file and cannot preserve arbitrary XMP. Use
            // its checked fallback only when editing bookmarks alone.
            guard fields.isEmpty, let plan, plan.nodes.allSatisfy({ $0.destination == "/Fit" }) else {
                throw EditorialFileError.rejected("此 PDF 的索引结构不支持安全保留页内位置或更新出版资料，请导出兼容侧车。")
            }
            let root = PDFOutline()
            var items: [PDFOutline] = []
            for node in plan.nodes {
                try checkCancellation()
                guard let page = original.page(at: node.entry.page) else {
                    throw EditorialFileError.rejected("PDF 章节起始页不可读。")
                }
                let box = page.bounds(for: .cropBox)
                let item = PDFOutline()
                item.label = node.entry.title
                item.destination = PDFDestination(page: page, at: NSPoint(x: box.minX, y: box.maxY))
                let parent = node.entry.parent.map { items[$0] } ?? root
                parent.insertChild(item, at: parent.numberOfChildren)
                item.isOpen = true
                items.append(item)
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
        try metadata.verify(after)
        let expected = plan ?? originalPlan
        var checked = try PDFOutlinePlan(ManjianPDFOutline.chapters(in: output), pageCount: pageCount)
        guard checked.nodes.map(\.entry) == expected.nodes.map(\.entry) else {
            throw EditorialFileError.rejected("PDF 原生书签或层级回读不一致。")
        }
        if incremental, let plan {
            try checked.readDestinations(in: after)
            guard checked.nodes.map(\.destination) == plan.nodes.map(\.destination) else {
                throw EditorialFileError.rejected("PDF 书签页内位置回读不一致。")
            }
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
