#if os(macOS)
import Foundation

/// Appends a new catalog revision and outline objects to a classic-xref PDF.
/// No page, content stream, or image object is serialized again.
enum PDFIncrementalOutline {
    private enum Unsupported: Error { case layout }

    private struct Ref: Hashable {
        let number: Int
        let generation: Int
        var text: String { "\(number) \(generation) R" }
    }

    private struct Entry {
        let offset: Int
        let generation: Int
        let inUse: Bool
    }

    private struct DictionaryView {
        let fields: [String: Range<Int>]
        let entries: [String: Range<Int>]
        let closing: Int
        let start: Int

        func replacing(in bytes: Data, fields changes: [String: String]) -> Data {
            var result = Data()
            var position = start
            for range in changes.keys.compactMap({ entries[$0] }).sorted(by: { $0.lowerBound < $1.lowerBound }) {
                result.append(bytes[position..<range.lowerBound])
                position = range.upperBound
            }
            result.append(bytes[position..<closing])
            for key in changes.keys.sorted() {
                result.append(Data("\n\(key) \(changes[key]!)".utf8))
            }
            result.append(Data("\n>>".utf8))
            return result
        }
    }

    /// Only tokens in the xref tables and the small dictionaries referenced by
    /// the trailer and page tree are read. Image streams are never parsed here.
    private struct Cursor {
        let bytes: Data
        var offset: Int
        var stop: Int
        init(_ bytes: Data, at offset: Int, limit: Int? = nil) {
            self.bytes = bytes
            self.offset = offset
            stop = min(bytes.count, limit ?? bytes.count)
        }
        private func white(_ byte: UInt8) -> Bool {
            byte == 0 || byte == 9 || byte == 10 || byte == 12 || byte == 13 || byte == 32
        }
        private func delimiter(_ byte: UInt8) -> Bool {
            white(byte) || [UInt8(40), 41, 60, 62, 91, 93, 123, 125, 47, 37].contains(byte)
        }
        private mutating func skip() {
            while offset < stop {
                if white(bytes[offset]) { offset += 1 }
                else if bytes[offset] == 37 {
                    while offset < stop && bytes[offset] != 10 && bytes[offset] != 13 { offset += 1 }
                } else { break }
            }
        }
        mutating func token() throws -> Range<Int> {
            skip()
            guard offset >= 0, offset < stop else { throw Unsupported.layout }
            let start = offset
            let first = bytes[offset]
            offset += 1
            switch first {
            case 40: // balanced literal string, with escaped parentheses
                var depth = 1
                while offset < stop && depth > 0 {
                    let byte = bytes[offset]
                    offset += 1
                    if byte == 92 { offset += 1 }
                    else if byte == 40 { depth += 1 }
                    else if byte == 41 { depth -= 1 }
                }
                guard depth == 0 else { throw Unsupported.layout }
            case 60:
                if offset < stop, bytes[offset] == 60 { offset += 1 }
                else {
                    while offset < stop && bytes[offset] != 62 { offset += 1 }
                    guard offset < stop else { throw Unsupported.layout }
                    offset += 1
                }
            case 62:
                if offset < stop, bytes[offset] == 62 { offset += 1 }
            case 91, 93, 41, 123, 125: break
            default:
                while offset < stop && !delimiter(bytes[offset]) { offset += 1 }
            }
            return start..<offset
        }
        func text(_ range: Range<Int>) -> String {
            String(decoding: bytes[range], as: UTF8.self)
        }
        mutating func word() throws -> String { text(try token()) }
        mutating func integer() throws -> Int {
            guard let number = Int(try word()), number >= 0 else { throw Unsupported.layout }
            return number
        }
        mutating func reference() throws -> Ref {
            let result = Ref(number: try integer(), generation: try integer())
            guard result.number > 0, result.generation <= 65535, try word() == "R" else { throw Unsupported.layout }
            return result
        }
        mutating func value(depth: Int) throws -> Range<Int> {
            guard depth < 48 else { throw Unsupported.layout }
            let first = try token()
            switch text(first) {
            case "<<":
                offset = first.lowerBound
                _ = try dictionary(depth: depth + 1)
            case "[":
                while true {
                    let next = try token()
                    if text(next) == "]" { break }
                    offset = next.lowerBound
                    _ = try value(depth: depth + 1)
                }
            case ">>", "]": throw Unsupported.layout
            default:
                if Int(text(first)) != nil {
                    let end = offset
                    if (try? integer()) == nil || (try? word()) != "R" { offset = end }
                }
            }
            return first.lowerBound..<offset
        }
        mutating func dictionary(depth: Int = 0) throws -> DictionaryView {
            let start = try token()
            guard text(start) == "<<", depth < 48 else { throw Unsupported.layout }
            var fields: [String: Range<Int>] = [:]
            var entries: [String: Range<Int>] = [:]
            while true {
                let keyRange = try token()
                let key = text(keyRange)
                if key == ">>" {
                    return DictionaryView(fields: fields, entries: entries, closing: keyRange.lowerBound, start: start.lowerBound)
                }
                guard key.hasPrefix("/"), fields.count < 4096, fields[key] == nil else { throw Unsupported.layout }
                let field = try value(depth: depth)
                fields[key] = field
                entries[key] = keyRange.lowerBound..<field.upperBound
            }
        }
    }

    /// Returns false for an unsupported cross-reference layout; the caller can
    /// try a verified system copy instead. I/O or cancellation errors propagate.
    static func append(source: URL, destination: URL, pageCount: Int,
                       chapters: [CBZCopyWriter.Chapter], check: () throws -> Void) throws -> Bool {
        let bytes = try Data(contentsOf: source, options: .mappedIfSafe)
        let revision: Data
        do { revision = try makeRevision(bytes, pageCount: pageCount, chapters: chapters, check: check) }
        catch Unsupported.layout { return false }
        try check()
        let fm = FileManager.default
        try fm.copyItem(at: source, to: destination)
        try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: destination.path)
        let output = try FileHandle(forWritingTo: destination)
        defer { try? output.close() }
        guard try output.seekToEnd() == UInt64(bytes.count) else {
            throw EditorialFileError.rejected("PDF 原件在建立副本期间发生变化。")
        }
        try check()
        try output.write(contentsOf: revision)
        try output.synchronize()
        return true
    }

    private static func makeRevision(_ bytes: Data, pageCount: Int,
        chapters: [CBZCopyWriter.Chapter], check: () throws -> Void) throws -> Data {
        guard bytes.count < 9_999_999_000,
              let marker = bytes.range(of: Data("startxref".utf8), options: .backwards,
                  in: max(0, bytes.count - 65_536)..<bytes.count) else { throw Unsupported.layout }
        var end = Cursor(bytes, at: marker.upperBound)
        let newest = try end.integer()
        var offset = newest
        var seen = Set<Int>()
        var xref: [Int: Entry] = [:]
        var trailers: [DictionaryView] = []
        for _ in 0..<32 {
            try check()
            guard offset > 0, offset < bytes.count, seen.insert(offset).inserted else { throw Unsupported.layout }
            var cursor = Cursor(bytes, at: offset, limit: offset + 32 * 1024 * 1024)
            guard try cursor.word() == "xref" else { throw Unsupported.layout }
            while true {
                let heading = try cursor.word()
                if heading == "trailer" { break }
                guard let start = Int(heading), start >= 0, start <= 2_000_000 else { throw Unsupported.layout }
                let count = try cursor.integer()
                guard count > 0, count <= 2_000_000 - start else { throw Unsupported.layout }
                for i in start..<(start + count) {
                    let location = try cursor.integer()
                    let generation = try cursor.integer()
                    let status = try cursor.word()
                    guard status == "n" || status == "f", generation <= 65535 else { throw Unsupported.layout }
                    if xref[i] == nil { xref[i] = Entry(offset: location, generation: generation, inUse: status == "n") }
                }
            }
            let trailer = try cursor.dictionary()
            guard trailer.fields["/XRefStm"] == nil, trailer.fields["/Encrypt"] == nil else { throw Unsupported.layout }
            trailers.append(trailer)
            guard let previous = trailer.fields["/Prev"] else { break }
            var value = Cursor(bytes, at: previous.lowerBound, limit: previous.upperBound)
            offset = try value.integer()
        }
        guard let latest = trailers.first, trailers.last?.fields["/Prev"] == nil else { throw Unsupported.layout }
        func reference(_ range: Range<Int>?) throws -> Ref {
            guard let range else { throw Unsupported.layout }
            var cursor = Cursor(bytes, at: range.lowerBound, limit: range.upperBound)
            return try cursor.reference()
        }
        func object(_ ref: Ref) throws -> DictionaryView {
            guard let entry = xref[ref.number], entry.inUse, entry.generation == ref.generation,
                  entry.offset > 0, entry.offset < newest else { throw Unsupported.layout }
            var cursor = Cursor(bytes, at: entry.offset, limit: entry.offset + 2 * 1024 * 1024)
            guard try cursor.integer() == ref.number, try cursor.integer() == ref.generation,
                  try cursor.word() == "obj" else { throw Unsupported.layout }
            return try cursor.dictionary()
        }
        let root = try reference(trailers.compactMap { $0.fields["/Root"] }.first)
        let catalog = try object(root)
        var pages: [Ref] = []
        var nodes = Set<Ref>()
        func walk(_ ref: Ref, depth: Int) throws {
            try check()
            guard depth <= 64, nodes.count < pageCount * 4 + 64,
                  nodes.insert(ref).inserted else { throw Unsupported.layout }
            let node = try object(ref)
            guard let type = node.fields["/Type"] else { throw Unsupported.layout }
            switch String(decoding: bytes[type], as: UTF8.self) {
            case "/Page":
                guard pages.count < pageCount else { throw Unsupported.layout }
                pages.append(ref)
            case "/Pages":
                guard let kids = node.fields["/Kids"] else { throw Unsupported.layout }
                var cursor = Cursor(bytes, at: kids.lowerBound, limit: kids.upperBound)
                guard try cursor.word() == "[" else { throw Unsupported.layout }
                while true {
                    let next = try cursor.token()
                    if cursor.text(next) == "]" { break }
                    cursor.offset = next.lowerBound
                    try walk(try cursor.reference(), depth: depth + 1)
                }
            default: throw Unsupported.layout
            }
        }
        try walk(try reference(catalog.fields["/Pages"]), depth: 0)
        guard pages.count == pageCount else { throw Unsupported.layout }

        var outline = (xref.keys.max() ?? 0) + 1
        for trailer in trailers {
            if let size = trailer.fields["/Size"] {
                var value = Cursor(bytes, at: size.lowerBound, limit: size.upperBound)
                outline = max(outline, try value.integer())
            }
        }
        guard outline <= 2_000_000 - chapters.count else { throw Unsupported.layout }
        var revision = Data("\n".utf8)
        func add(_ value: String) { revision.append(Data(value.utf8)) }
        var offsets: [(Int, Int, Int)] = []
        func begin(_ number: Int, generation: Int = 0) {
            offsets.append((number, bytes.count + revision.count, generation))
            add("\(number) \(generation) obj\n")
        }
        begin(root.number, generation: root.generation)
        revision.append(catalog.replacing(in: bytes, fields: ["/Outlines": "\(outline) 0 R"]))
        add("\nendobj\n")
        begin(outline)
        if chapters.isEmpty { add("<< /Type /Outlines /Count 0 >>\nendobj\n") }
        else {
            add("<< /Type /Outlines /First \(outline + 1) 0 R /Last \(outline + chapters.count) 0 R /Count \(chapters.count) >>\nendobj\n")
        }
        for (index, chapter) in chapters.enumerated() {
            let number = outline + index + 1
            let title = chapter.title.utf16.map { String(format: "%04X", Int($0)) }.joined()
            begin(number)
            add("<< /Title <FEFF\(title)> /Parent \(outline) 0 R /Dest [\(pages[chapter.page].text) /Fit]")
            if index > 0 { add(" /Prev \(number - 1) 0 R") }
            if index + 1 < chapters.count { add(" /Next \(number + 1) 0 R") }
            add(" >>\nendobj\n")
        }
        let newXref = bytes.count + revision.count
        guard newXref < 10_000_000_000 else { throw Unsupported.layout }
        add("xref\n\(root.number) 1\n")
        add(String(format: "%010lld %05d n \n", Int64(offsets[0].1), offsets[0].2))
        add("\(outline) \(chapters.count + 1)\n")
        for (_, position, _) in offsets.dropFirst() { add(String(format: "%010lld 00000 n \n", Int64(position))) }
        add("trailer\n")
        var fields = ["/Size": "\(outline + chapters.count + 1)", "/Root": root.text, "/Prev": "\(newest)"]
        for key in ["/Info", "/ID"] where latest.fields[key] == nil {
            if let inherited = trailers.compactMap({ $0.fields[key] }).first {
                fields[key] = String(decoding: bytes[inherited], as: UTF8.self)
            }
        }
        revision.append(latest.replacing(in: bytes, fields: fields))
        add("\nstartxref\n\(newXref)\n%%EOF\n")
        return revision
    }
}
#endif
