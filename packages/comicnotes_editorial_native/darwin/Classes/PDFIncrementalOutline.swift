import Foundation
import zlib

/// Appends a new catalog revision and outline objects to a PDF.
/// No page, content stream, or image object is serialized again.
public enum PDFIncrementalOutline {
    private enum Unsupported: Error { case layout }
    private static let objectLimit = 2_000_000
    private static let xrefByteLimit = 32 * 1024 * 1024

    private struct Ref: Hashable {
        let number: Int
        let generation: Int
        var text: String { "\(number) \(generation) R" }
    }

    private struct Entry {
        let offset: Int
        let generation: Int
        let inUse: Bool
        var compressed = false
    }

    private struct XrefSection {
        let reference: Ref
        let trailer: DictionaryView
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
            for key in changes.keys.sorted() where changes[key] != "" {
                result.append(Data("\n\(key) \(changes[key]!)".utf8))
            }
            result.append(Data("\n>>".utf8))
            return result
        }
    }

    /// Reads cross-reference data and small dictionaries in the page tree.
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
        mutating func integers() throws -> [Int] {
            guard try word() == "[" else { throw Unsupported.layout }
            var values: [Int] = []
            while true {
                let value = try word()
                if value == "]" { return values }
                guard let number = Int(value), number >= 0, values.count < objectLimit else {
                    throw Unsupported.layout
                }
                values.append(number)
            }
        }
        mutating func stream(length: Int) throws -> Data {
            guard try word() == "stream", offset < stop else { throw Unsupported.layout }
            if bytes[offset] == 13 { offset += 1 }
            guard offset < stop, bytes[offset] == 10 else { throw Unsupported.layout }
            offset += 1
            guard length <= stop - offset else { throw Unsupported.layout }
            let data = Data(bytes[offset..<(offset + length)])
            offset += length
            guard try word() == "endstream", try word() == "endobj" else { throw Unsupported.layout }
            return data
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

    private static func readTable(_ cursor: inout Cursor, entries: inout [Int: Entry],
                                  check: () throws -> Void) throws -> DictionaryView {
        while true {
            let heading = try cursor.word()
            if heading == "trailer" { return try cursor.dictionary() }
            guard let start = Int(heading), start >= 0, start < objectLimit else { throw Unsupported.layout }
            let count = try cursor.integer()
            guard count > 0, count <= objectLimit - start else { throw Unsupported.layout }
            for index in start..<(start + count) {
                if index % 4096 == 0 { try check() }
                let location = try cursor.integer()
                let generation = try cursor.integer()
                let status = try cursor.word()
                guard status == "n" || status == "f" else { throw Unsupported.layout }
                // Some producers write 65536 on the permanently free object
                // zero. It can never be referenced or reallocated.
                let freeZero = index == 0 && status == "f" && generation == 65536
                guard generation <= 65535 || freeZero else { throw Unsupported.layout }
                if entries[index] == nil {
                    entries[index] = Entry(offset: location, generation: min(generation, 65535),
                                           inUse: status == "n")
                }
            }
        }
    }

    private static func readXrefStream(_ cursor: inout Cursor, entries: inout [Int: Entry],
                                       fileSize: Int, maxDecodedBytes: Int = xrefByteLimit,
                                       check: () throws -> Void) throws -> XrefSection {
        let ref = Ref(number: try cursor.integer(), generation: try cursor.integer())
        guard ref.number > 0, ref.number < objectLimit, ref.generation <= 65535,
              try cursor.word() == "obj" else { throw Unsupported.layout }
        let trailer = try cursor.dictionary()
        func value(_ name: String) throws -> Cursor {
            guard let range = trailer.fields[name] else { throw Unsupported.layout }
            return Cursor(cursor.bytes, at: range.lowerBound, limit: range.upperBound)
        }
        var type = try value("/Type")
        var sizeValue = try value("/Size")
        var widthValue = try value("/W")
        var lengthValue = try value("/Length")
        let size = try sizeValue.integer()
        let widths = try widthValue.integers()
        let length = try lengthValue.integer()
        guard try type.word() == "/XRef", size > 0, size <= objectLimit,
              widths.count == 3, widths.allSatisfy({ $0 <= 8 }),
              length <= xrefByteLimit, trailer.fields["/DecodeParms"] == nil else { throw Unsupported.layout }
        let rowWidth = widths.reduce(0, +)
        var index = trailer.fields["/Index"] == nil ? nil : try value("/Index")
        let spans = try index?.integers() ?? [0, size]
        guard rowWidth > 0, !spans.isEmpty, spans.count.isMultiple(of: 2) else { throw Unsupported.layout }
        var rowCount = 0
        var previousEnd = 0
        for pair in stride(from: 0, to: spans.count, by: 2) {
            let start = spans[pair], count = spans[pair + 1]
            guard start >= previousEnd, start <= size, count > 0, count <= size - start else {
                throw Unsupported.layout
            }
            previousEnd = start + count
            rowCount += count
        }
        let expectedBytes = rowCount * rowWidth
        guard expectedBytes <= maxDecodedBytes else { throw Unsupported.layout }
        let encoded = try cursor.stream(length: length)
        let rows: Data
        if trailer.fields["/Filter"] != nil {
            var filter = try value("/Filter")
            guard try filter.word() == "/FlateDecode" else { throw Unsupported.layout }
            rows = try inflateXref(encoded, expectedBytes: expectedBytes)
        } else {
            rows = encoded
        }
        guard rows.count == expectedBytes else { throw Unsupported.layout }
        var position = 0
        func unsigned(_ width: Int) -> UInt64 {
            var value: UInt64 = 0
            for _ in 0..<width {
                value = (value << 8) | UInt64(rows[position])
                position += 1
            }
            return value
        }
        for pair in stride(from: 0, to: spans.count, by: 2) {
            let start = spans[pair]
            for number in start..<(start + spans[pair + 1]) {
                if number % 4096 == 0 { try check() }
                let kind = widths[0] == 0 ? 1 : unsigned(widths[0])
                let location = unsigned(widths[1])
                let third = unsigned(widths[2])
                guard kind <= 2 else { throw Unsupported.layout }
                if entries[number] != nil { continue }
                if kind == 2 {
                    // A compressed entry shadows any older direct entry.
                    entries[number] = Entry(offset: 0, generation: 0, inUse: false, compressed: true)
                    continue
                }
                let limit = kind == 0 ? UInt64(objectLimit) : UInt64(fileSize)
                guard location < limit, third <= 65535 else { throw Unsupported.layout }
                entries[number] = Entry(offset: Int(location), generation: Int(third), inUse: kind == 1)
            }
        }
        return XrefSection(reference: ref, trailer: trailer)
    }

    private static func inflateXref(_ encoded: Data, expectedBytes: Int) throws -> Data {
        var stream = z_stream()
        guard inflateInit_(&stream, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size)) == Z_OK else {
            throw Unsupported.layout
        }
        defer { inflateEnd(&stream) }
        var rows = Data(count: expectedBytes + 1)
        let status = encoded.withUnsafeBytes { input in
            rows.withUnsafeMutableBytes { output in
                stream.next_in = UnsafeMutablePointer(mutating: input.bindMemory(to: Bytef.self).baseAddress)
                stream.avail_in = uInt(input.count)
                stream.next_out = output.bindMemory(to: Bytef.self).baseAddress
                stream.avail_out = uInt(output.count)
                return inflate(&stream, Z_FINISH)
            }
        }
        guard status == Z_STREAM_END, stream.total_out == expectedBytes, stream.total_in == encoded.count else {
            throw Unsupported.layout
        }
        rows.removeLast()
        return rows
    }

    /// Build an equivalent terminal table for an incremental stream over a
    /// classic table. This is a virtual append for Core Graphics only. The
    /// original bytes, object offsets and incremental metadata stay intact.
    public static func remoteTableAppend(tail: Data, fileSize: Int,
                                         read: (Int, Int) -> Data?) -> Data? {
        try? makeRemoteTableAppend(tail: tail, fileSize: fileSize, read: read)
    }

    private static func makeRemoteTableAppend(tail: Data, fileSize: Int,
                                              read: (Int, Int) -> Data?) throws -> Data {
        let tailOffset = fileSize - tail.count
        guard tailOffset >= 0, fileSize < 9_999_999_000,
              let last = tail.range(of: Data("startxref".utf8), options: .backwards),
              let eof = tail.range(of: Data("%%EOF".utf8), options: .backwards),
              eof.lowerBound > last.upperBound,
              tail[eof.upperBound...].allSatisfy({ $0 == 10 || $0 == 13 || $0 == 32 || $0 == 9 })
        else { throw Unsupported.layout }
        var end = Cursor(tail, at: last.upperBound, limit: eof.lowerBound)
        let offset = try end.integer()
        guard (try? end.word()) == nil, offset >= tailOffset,
              offset < tailOffset + last.lowerBound else { throw Unsupported.layout }
        var stream = Cursor(tail, at: offset - tailOffset, limit: last.lowerBound)
        // A normal terminal table (or an unsupported stream) needs no append.
        var entries: [Int: Entry] = [:]
        let section = try readXrefStream(&stream, entries: &entries, fileSize: fileSize,
                                         maxDecodedBytes: 1024 * 1024, check: {})
        let trailer = section.trailer
        let streamRef = section.reference.number
        let generation = section.reference.generation
        guard trailer.fields["/XRefStm"] == nil, trailer.fields["/Encrypt"] == nil,
              let previousField = trailer.fields["/Prev"],
              let sizeField = trailer.fields["/Size"],
              entries.values.allSatisfy({ !$0.compressed })
        else { throw Unsupported.layout }
        var previousValue = Cursor(tail, at: previousField.lowerBound, limit: previousField.upperBound)
        var sizeValue = Cursor(tail, at: sizeField.lowerBound, limit: sizeField.upperBound)
        let previous = try previousValue.integer()
        let size = try sizeValue.integer()
        guard previous > 0, previous <= offset - 5, streamRef < size,
              entries.values.allSatisfy({ !$0.inUse || $0.offset > 0 && $0.offset <= offset })
        else { throw Unsupported.layout }
        let classic: Data?
        if previous >= tailOffset {
            classic = Data(tail[(previous - tailOffset)..<(previous - tailOffset + 5)])
        } else {
            classic = read(previous, 5)
        }
        guard let classic, classic.prefix(4) == Data("xref".utf8),
              let separator = classic.last, [9, 10, 12, 13, 32].contains(separator)
        else { throw Unsupported.layout }
        if let current = entries[streamRef] {
            guard current.inUse, current.offset == offset, current.generation == generation else {
                throw Unsupported.layout
            }
        }
        entries[streamRef] = Entry(offset: offset, generation: generation, inUse: true)

        var result = Data("\nxref\n".utf8)
        let ids = entries.keys.sorted()
        var start = 0
        while start < ids.count {
            var end = start + 1
            while end < ids.count && ids[end] == ids[end - 1] + 1 { end += 1 }
            result.append(Data("\(ids[start]) \(end - start)\n".utf8))
            for id in ids[start..<end] {
                let entry = entries[id]!
                result.append(Data(String(format: "%010lld %05d %@ \n",
                    Int64(entry.offset), entry.generation, entry.inUse ? "n" : "f").utf8))
            }
            start = end
        }
        result.append(Data("trailer\n<<".utf8))
        let streamKeys: Set<String> = ["/Type", "/W", "/Index", "/Length", "/Filter", "/DecodeParms"]
        for (key, entry) in trailer.entries.sorted(by: { $0.value.lowerBound < $1.value.lowerBound })
            where !streamKeys.contains(key) {
            result.append(10)
            result.append(tail[entry])
        }
        result.append(Data("\n>>\nstartxref\n\(fileSize + 1)\n%%EOF\n".utf8))
        return result
    }

    /// Returns false for an unsupported cross-reference layout; the caller can
    /// try a verified system copy instead. I/O or cancellation errors propagate.
    #if os(macOS)
    static func append(source: URL, destination: URL, pageCount: Int,
                       plan: PDFOutlinePlan?, metadata: PDFMetadataEdit, check: () throws -> Void) throws -> Bool {
        let bytes = try Data(contentsOf: source, options: .mappedIfSafe)
        let revision: Data
        do { revision = try makeRevision(bytes, pageCount: pageCount, plan: plan, metadata: metadata, check: check) }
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
        plan: PDFOutlinePlan?, metadata: PDFMetadataEdit, check: () throws -> Void) throws -> Data {
        guard bytes.count < 9_999_999_000,
              let marker = bytes.range(of: Data("startxref".utf8), options: .backwards,
                  in: max(0, bytes.count - 65_536)..<bytes.count) else { throw Unsupported.layout }
        var end = Cursor(bytes, at: marker.upperBound)
        let newest = try end.integer()
        var offset = newest
        var seen = Set<Int>()
        var xref: [Int: Entry] = [:]
        var trailers: [DictionaryView] = []
        var latestUsesStream = false
        for _ in 0..<32 {
            try check()
            guard offset > 0, offset < bytes.count, seen.insert(offset).inserted else { throw Unsupported.layout }
            var cursor = Cursor(bytes, at: offset, limit: offset + xrefByteLimit)
            let usesStream = try cursor.word() != "xref"
            let trailer: DictionaryView
            if usesStream {
                cursor.offset = offset
                trailer = try readXrefStream(&cursor, entries: &xref, fileSize: bytes.count, check: check).trailer
            } else {
                trailer = try readTable(&cursor, entries: &xref, check: check)
            }
            if trailers.isEmpty { latestUsesStream = usesStream }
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
        if let plan, !plan.nodes.isEmpty {
            try walk(try reference(catalog.fields["/Pages"]), depth: 0)
            guard pages.count == pageCount else { throw Unsupported.layout }
        }

        var firstNew = (xref.keys.max() ?? 0) + 1
        for trailer in trailers {
            if let size = trailer.fields["/Size"] {
                var value = Cursor(bytes, at: size.lowerBound, limit: size.upperBound)
                firstNew = max(firstNew, try value.integer())
            }
        }
        let outlineObjects = plan.map { $0.nodes.count + 1 } ?? 0
        let additions = outlineObjects + (metadata.info.isEmpty ? 0 : 1) + (metadata.xmp == nil ? 0 : 1)
        guard additions > 0, firstNew < objectLimit - additions else { throw Unsupported.layout }
        let finalObject = firstNew + additions - (latestUsesStream ? 0 : 1)
        let infoNumber = firstNew + outlineObjects
        let xmpNumber = infoNumber + (metadata.info.isEmpty ? 0 : 1)
        var revision = Data("\n".utf8)
        func add(_ value: String) { revision.append(Data(value.utf8)) }
        var offsets: [(Int, Int, Int)] = []
        func begin(_ number: Int, generation: Int = 0) {
            offsets.append((number, bytes.count + revision.count, generation))
            add("\(number) \(generation) obj\n")
        }
        func pdfString(_ text: String) -> String {
            let hex = Array("0123456789ABCDEF".utf8)
            var bytes = Array("<FEFF".utf8)
            for unit in text.utf16 {
                for shift in [12, 8, 4, 0] { bytes.append(hex[Int(unit >> shift) & 15]) }
            }
            bytes.append(62)
            return String(decoding: bytes, as: UTF8.self)
        }
        var changes: [String: String] = [:]
        if plan != nil { changes["/Outlines"] = "\(firstNew) 0 R" }
        if metadata.xmp != nil { changes["/Metadata"] = "\(xmpNumber) 0 R" }
        if let language = metadata.changes["language"] {
            changes["/Lang"] = language.isEmpty ? "" : pdfString(language)
        }
        begin(root.number, generation: root.generation)
        revision.append(catalog.replacing(in: bytes, fields: changes))
        add("\nendobj\n")
        if let plan {
            func outlineRef(_ index: Int) -> String { "\(firstNew + 1 + index) 0 R" }
            begin(firstNew)
            add("<< /Type /Outlines /Count \(plan.nodes.count)")
            if let last = plan.lastRoot {
                add(" /First \(outlineRef(0)) /Last \(outlineRef(last))")
            }
            add(" >>\nendobj\n")
            for (index, node) in plan.nodes.enumerated() {
                try check()
                let entry = node.entry
                begin(firstNew + 1 + index)
                let parent = entry.parent.map(outlineRef) ?? "\(firstNew) 0 R"
                add("<< /Title \(pdfString(entry.title)) /Parent \(parent) /Dest [\(pages[entry.page].text) \(node.destination)]")
                if let previous = node.previous { add(" /Prev \(outlineRef(previous))") }
                if let next = node.next { add(" /Next \(outlineRef(next))") }
                if let first = node.first, let last = node.last {
                    add(" /First \(outlineRef(first)) /Last \(outlineRef(last)) /Count \(node.descendants)")
                }
                add(" >>\nendobj\n")
            }
        }
        if !metadata.info.isEmpty {
            begin(infoNumber)
            let replacements = metadata.info.mapValues(pdfString)
            if let original = trailers.compactMap({ $0.fields["/Info"] }).first {
                let info = try object(reference(original))
                revision.append(info.replacing(in: bytes, fields: replacements))
            } else {
                add("<<")
                for key in replacements.keys.sorted() { add(" \(key) \(replacements[key]!)") }
                add(" >>")
            }
            add("\nendobj\n")
        }
        if let xmp = metadata.xmp {
            begin(xmpNumber)
            add("<< /Type /Metadata /Subtype /XML /Length \(xmp.count) >>\nstream\n")
            revision.append(xmp)
            add("\nendstream\nendobj\n")
        }
        let newXref = bytes.count + revision.count
        guard newXref < 10_000_000_000 else { throw Unsupported.layout }
        if latestUsesStream {
            begin(finalObject)
            // Emit the same index format as the latest revision, with an
            // explicit entry for the new stream and a link to the old index.
            var rows = Data()
            for (_, position, generation) in offsets {
                rows.append(1)
                for shift in [32, 24, 16, 8, 0] {
                    rows.append(UInt8(truncatingIfNeeded: position >> shift))
                }
                rows.append(UInt8(truncatingIfNeeded: generation >> 8))
                rows.append(UInt8(truncatingIfNeeded: generation))
            }
            add("<< /Type /XRef /W [1 5 2] /Index [\(root.number) 1 \(firstNew) \(additions + 1)]")
            add("\n/Size \(finalObject + 1) /Root \(root.text) /Prev \(newest) /Length \(rows.count)")
            if !metadata.info.isEmpty { add("\n/Info \(infoNumber) 0 R") }
            for key in ["/Info", "/ID"] where key != "/Info" || metadata.info.isEmpty {
                if let inherited = trailers.compactMap({ $0.fields[key] }).first {
                    add("\n\(key) ")
                    revision.append(bytes[inherited])
                }
            }
            add("\n>>\nstream\n")
            revision.append(rows)
            add("\nendstream\nendobj\nstartxref\n\(newXref)\n%%EOF\n")
            return revision
        }
        add("xref\n\(root.number) 1\n")
        add(String(format: "%010lld %05d n \n", Int64(offsets[0].1), offsets[0].2))
        add("\(firstNew) \(additions)\n")
        for (_, position, _) in offsets.dropFirst() { add(String(format: "%010lld 00000 n \n", Int64(position))) }
        add("trailer\n")
        var fields = ["/Size": "\(finalObject + 1)", "/Root": root.text, "/Prev": "\(newest)"]
        if !metadata.info.isEmpty { fields["/Info"] = "\(infoNumber) 0 R" }
        for key in ["/Info", "/ID"] where fields[key] == nil && latest.fields[key] == nil {
            if let inherited = trailers.compactMap({ $0.fields[key] }).first {
                fields[key] = String(decoding: bytes[inherited], as: UTF8.self)
            }
        }
        revision.append(latest.replacing(in: bytes, fields: fields))
        add("\nstartxref\n\(newXref)\n%%EOF\n")
        return revision
    }
    #endif
}
