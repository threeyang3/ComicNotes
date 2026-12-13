import CoreGraphics
import Foundation
import PDFKit

/// Standalone, synthetic PDFs. No application launch or persistent library.
@main
struct PDFWriterTests {
    static let originalPacket = """
    <x:xmpmeta xmlns:x="adobe:ns:meta/">
      <r:RDF xmlns:r="http://www.w3.org/1999/02/22-rdf-syntax-ns#"
             xmlns:d="http://purl.org/dc/elements/1.1/" xmlns:custom="urn:test:custom">
        <r:Description r:about="" d:publisher="old" custom:value="keep-me">
          <d:title><r:Alt><r:li xml:lang="x-default">old</r:li><r:li xml:lang="fr">Titre</r:li></r:Alt></d:title>
          <d:subject><r:Bag><r:li>old</r:li></r:Bag></d:subject>
        </r:Description>
        <r:Description r:about="other" d:publisher="untouched"/>
      </r:RDF>
    </x:xmpmeta>
    """

    static func fixture(stream: Bool, xmp: String? = nil, catalog: String = "", positions: Bool = false) -> Data {
        var data = Data("%PDF-1.7\n".utf8)
        func append(_ value: String) { data.append(Data(value.utf8)) }
        let packetRef = positions ? " /Outlines 7 0 R" : (xmp == nil ? "" : " /Metadata 7 0 R")
        var objects = [
            "<< /Type /Catalog /Pages 2 0 R\(packetRef) \(catalog) >>",
            "<< /Type /Pages /Kids [3 0 R 4 0 R] /Count 2 >>",
            "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 144 144] /Resources << >> /Contents 5 0 R >>",
            "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 144 144] /Resources << >> /Contents 5 0 R >>",
            "<< /Length 21 >>\nstream\n0.4 g 1 2 10 20 re f\nendstream",
            "<< /Title (Old) /Producer (Keep) /Author (Previous) /Custom (retained) >>",
        ]
        if positions {
            objects += [
                "<< /Type /Outlines /First 8 0 R /Last 9 0 R /Count 2 >>",
                "<< /Parent 7 0 R /Title (First) /Dest [3 0 R /XYZ null 100.5 1.25] /Next 9 0 R >>",
                "<< /Parent 7 0 R /Title (Second) /Prev 8 0 R /A << /S /GoTo /D [4 0 R /FitH 65] >> >>",
            ]
        } else if let xmp {
            objects.append("<< /Type /Metadata /Subtype /XML /Length \(xmp.utf8.count) >>\nstream\n\(xmp)\nendstream")
        }
        var offsets: [Int] = []
        for (index, object) in objects.enumerated() {
            offsets.append(data.count)
            append("\(index + 1) 0 obj\n\(object)\nendobj\n")
        }
        let xref = data.count
        let trailer = "/Root 1 0 R /Info 6 0 R /ID [<DEADBEEF> <CAFEBABE>]"
        if stream {
            offsets.append(xref)
            let count = offsets.count + 1
            append("\(count - 1) 0 obj\n<< /Type /XRef /Size \(count) /W [1 4 2] \(trailer) /Length \(7 * count) >>\nstream\n")
            data.append(contentsOf: [0, 0, 0, 0, 0, 255, 255])
            for position in offsets {
                data.append(1)
                for shift in [24, 16, 8, 0] { data.append(UInt8(truncatingIfNeeded: position >> shift)) }
                data.append(contentsOf: [0, 0])
            }
            append("\nendstream\nendobj\n")
        } else {
            append("xref\n0 \(objects.count + 1)\n0000000000 65535 f \n")
            for position in offsets { append(String(format: "%010d 00000 n \n", position)) }
            append("trailer\n<< /Size \(objects.count + 1) \(trailer) >>\n")
        }
        append("startxref\n\(xref)\n%%EOF\n")
        return data
    }

    static func expect(_ value: Bool, _ message: String) throws {
        if !value { throw EditorialFileError.rejected("FAILED: " + message) }
    }

    static func expectRejection(_ body: () throws -> Void) throws {
        do { try body() } catch EditorialFileError.rejected { return }
        throw EditorialFileError.rejected("FAILED: should have been rejected")
    }

    static func test(_ folder: URL, stream: Bool) throws {
        let source = folder.appendingPathComponent("original.pdf")
        let target = folder.appendingPathComponent("new.pdf")
        let revised = folder.appendingPathComponent("revised.pdf")
        let cleared = folder.appendingPathComponent("cleared.pdf")
        let original = fixture(stream: stream, xmp: stream ? nil : originalPacket)
        try original.write(to: source)
        let chapters: [[String: Any]] = [
            ["title": "第一章", "id": "a", "page": 0, "parent": "book"],
            ["title": "书 📖", "id": "book", "page": 0],
            ["title": "补遗", "id": "appendix", "page": 1],
            ["title": "小节", "id": "child", "parent": "a", "page": 1],
            ["title": "第二章", "id": "b", "parent": "book", "page": 1],
        ]
        let patch: [String: String] = [
            "title": "卷一 <标题> & 📘", "author": "新作者", "publisher": "出版社",
            "description": "简介\n第二行", "tags": "测试,漫画", "language": "zh-Hant",
        ]
        let incremental = try PDFCopyWriter.write(source: source, destination: target, pageCount: 2,
                                                 chapters: chapters, fields: patch, checkCancellation: {})
        let output = try Data(contentsOf: target)
        try expect(incremental && output.starts(with: original), "source prefix changed")
        try expect(try Data(contentsOf: source) == original, "source changed")
        let document = CGPDFDocument(target as CFURL)!
        try expect(ManjianPDFMetadata.read(document) == patch, "metadata not restored")
        var custom: CGPDFStringRef?
        try expect(CGPDFDictionaryGetString(document.info!, "Custom", &custom) &&
                   CGPDFStringCopyTextString(custom!) as String? == "retained", "unrelated Info lost")
        if !stream {
            let suffix = String(decoding: output.dropFirst(original.count), as: UTF8.self)
            try expect(suffix.contains("keep-me") && suffix.contains("Titre") && suffix.contains("untouched"),
                       "unrelated RDF or alternate-language title lost")
        }
        let entries = ManjianPDFOutline.chapters(in: PDFDocument(url: target)!)
        try expect(entries.compactMap { $0["title"] as? String } == ["书 📖", "第一章", "小节", "第二章", "补遗"],
                   "unexpected traversal")
        try expect(entries.map { $0["parent"] as? String } == [nil, "pdf-0", "pdf-1", "pdf-0", nil],
                   "unexpected parent links")
        let metadataOnly = try PDFCopyWriter.write(source: target, destination: revised, pageCount: 2,
            chapters: nil, fields: ["language": NSNull(), "author": NSNull(), "publisher": "改版"], checkCancellation: {})
        let revisedInfo = ManjianPDFMetadata.read(CGPDFDocument(revised as CFURL)!)
        try expect(metadataOnly && revisedInfo["author"] == nil && revisedInfo["language"] == nil &&
                   revisedInfo["publisher"] == "改版" && revisedInfo["title"] == patch["title"], "patch or clear failed")
        try expect(ManjianPDFOutline.chapters(in: PDFDocument(url: revised)!).count == 5,
                   "metadata-only export erased bookmarks")
        _ = try PDFCopyWriter.write(source: revised, destination: cleared, pageCount: 2,
                                    chapters: [], checkCancellation: {})
        try expect(ManjianPDFOutline.chapters(in: PDFDocument(url: cleared)!).isEmpty, "clear failed")
        try expect(ManjianPDFMetadata.read(CGPDFDocument(cleared as CFURL)!) == revisedInfo, "Info changed")
        try expectRejection {
            _ = try PDFCopyWriter.write(source: source, destination: target, pageCount: 2,
                                        chapters: [], checkCancellation: {})
        }
        try expect(try Data(contentsOf: target) == output, "existing target replaced")
    }

    static func positions(_ folder: URL) throws {
        let source = folder.appendingPathComponent("positions.pdf")
        let target = folder.appendingPathComponent("renamed.pdf")
        try fixture(stream: false, positions: true).write(to: source)
        let chapters: [[String: Any]] = [
            ["id": "pdf-1", "title": "新标题", "page": 1],
            ["id": "pdf-0", "title": "新子标题", "page": 0, "parent": "pdf-1"],
        ]
        _ = try PDFCopyWriter.write(source: source, destination: target, pageCount: 2,
                                    chapters: chapters, checkCancellation: {})
        let original = try Data(contentsOf: source)
        let added = String(decoding: try Data(contentsOf: target).dropFirst(original.count), as: UTF8.self)
        try expect(added.contains("/Dest [3 0 R /XYZ null 100.5 1.25]") &&
                   added.contains("/Dest [4 0 R /FitH 65]"), "page positions were not retained")
    }

    static func negativeTests(_ folder: URL) throws {
        for invalid in [
            [["title": "orphan", "page": 1, "parent": "missing"]],
            [["title": "self", "page": 1, "id": "a", "parent": "a"]],
            [["title": "a", "page": 1, "id": "a", "parent": "b"],
             ["title": "b", "page": 0, "id": "b", "parent": "a"]],
            [["title": "a", "page": 1, "id": "z"], ["title": "b", "page": 0, "id": "z"]],
            [["title": "past end", "page": 2]],
        ] as [[[String: Any]]] {
            try expectRejection { _ = try PDFOutlinePlan(invalid, pageCount: 2) }
        }
        let chain: [[String: Any]] = (0..<33).map { i in
            var item: [String: Any] = ["title": "nested", "page": 0, "id": String(i)]
            if i > 0 { item["parent"] = String(i - 1) }
            return item
        }
        try expectRejection { _ = try PDFOutlinePlan(chain, pageCount: 2) }
        for (index, data) in [
            fixture(stream: false, xmp: "<!DOCTYPE x><x/>"),
            fixture(stream: false, xmp: "<x><unclosed></x>"),
            fixture(stream: false, catalog: "/AcroForm << /Fields [] >>"),
            fixture(stream: false, catalog: "/Perms << >>"),
        ].enumerated() {
            let source = folder.appendingPathComponent("reject-\(index).pdf")
            let target = folder.appendingPathComponent("should-not-exist.pdf")
            try data.write(to: source)
            try expectRejection {
                _ = try PDFCopyWriter.write(source: source, destination: target, pageCount: 2,
                                            chapters: nil, fields: ["title": "bad"], checkCancellation: {})
            }
            try expect(!FileManager.default.fileExists(atPath: target.path), "rejected candidate left behind")
        }
    }

    static func main() {
        do {
            let workspace = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
            for stream in [false, true] {
                let folder = workspace.appendingPathComponent(stream ? "stream" : "classic")
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
                try autoreleasepool { try test(folder, stream: stream) }
            }
            try autoreleasepool { try positions(workspace) }
            try autoreleasepool { try negativeTests(workspace) }
            print("PDF metadata, nested bookmarks, read-back, preservation, rejection tests passed.")
        } catch {
            FileHandle.standardError.write(Data((error.localizedDescription + "\n").utf8))
            exit(1)
        }
    }
}
