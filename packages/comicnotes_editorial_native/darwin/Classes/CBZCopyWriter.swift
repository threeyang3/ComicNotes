#if os(macOS) || os(Linux)
// ComicNotes native editorial support. Only archive records/metadata are copied;
// no image decoder, Python runtime, external process, or archive extraction.
import Foundation
#if canImport(FoundationXML)
import FoundationXML
#endif
import zlib
#if os(Linux)
import Glibc
#else
import Darwin
#endif

/// ZIP32 copy-on-write. Local file records stay byte-for-byte identical. The
/// replacement ComicInfo is appended before a new central directory. Unsupported
/// ZIP64/encryption/multi-disk/ambiguous XML fail closed and can use a sidecar.
final class CBZCopyWriter {
    static let chunkSize = 512 * 1024
    static let metadataLimit = 1024 * 1024
    struct Chapter { let title: String; let page: Int }
    struct Report {
        let sourceBytes: UInt64
        let outputBytes: UInt64
        let entries: Int
        let preservedPrefixBytes: UInt64
    }
    private struct Entry {
        var central: Data
        let name: Data
        let flags: UInt16
        let method: UInt16
        let crc: UInt32
        let compressed: UInt32
        let uncompressed: UInt32
        let localOffset: UInt32
        var comicInfo: Bool { String(data: name, encoding: .utf8)?.lowercased() == "comicinfo.xml" }
    }
    private struct Archive {
        let entries: [Entry]
        let centralOffset: UInt64
        let end: Data
        let size: UInt64
    }

    static func write(source: URL, destination: URL, fields: [String: String?],
                      chapters: [Chapter]?, pageCount: Int,
                      cancelled: () -> Bool = { false }) throws -> Report {
        guard source.standardizedFileURL != destination.standardizedFileURL,
              source.pathExtension.lowercased() == "cbz", pageCount > 0, pageCount <= 1_000_000 else {
            throw EditorialFileError.rejected("请选择 CBZ 原件和不同的新副本位置。")
        }
        let fm = FileManager.default
        let before = try stamp(source)
        // Compare nanosecond timestamps and the opened inode, rather than a
        // formatted Date (which loses subsecond changes). Do not follow symlinks
        // if the path is replaced between the first check and opening it.
        let sourceDescriptor = source.path.withCString { open($0, O_RDONLY | O_NOFOLLOW | O_CLOEXEC) }
        guard sourceDescriptor >= 0 else { throw EditorialFileError.rejected("无法打开原件，或原件是符号链接。") }
        let input = FileHandle(fileDescriptor: sourceDescriptor, closeOnDealloc: true)
        defer { try? input.close() }
        guard try stamp(descriptor: sourceDescriptor) == before else {
            throw EditorialFileError.rejected("打开期间原文件已变化，请重新打开后再导出。")
        }
        let archive = try readArchive(input)
        let metadataEntries = archive.entries.filter(\.comicInfo)
        guard metadataEntries.count <= 1 else {
            throw EditorialFileError.rejected("有多个 ComicInfo.xml，不能确定应修改哪份；请导出侧车。")
        }
        var spans: [(UInt64, UInt64)] = []
        for entry in archive.entries {
            if cancelled() { throw EditorialFileError.cancelled }
            let span = try validateLocal(input, entry, limit: archive.centralOffset)
            spans.append(span)
        }
        spans.sort { $0.0 < $1.0 }
        for i in 1..<max(1, spans.count) where spans[i].0 < spans[i - 1].1 {
            throw EditorialFileError.rejected("ZIP 文件记录互相重叠；请保留原件并导出侧车。")
        }
        let existing = try metadataEntries.first.map { try readMetadata(input, $0) }
        let xml = try updateXML(existing, fields: fields, chapters: chapters, pageCount: pageCount)
        guard xml.count <= metadataLimit else { throw EditorialFileError.rejected("ComicInfo 超过 1 MiB。") }
        if let free = try? fm.attributesOfFileSystem(forPath: destination.deletingLastPathComponent().path)[.systemFreeSize] as? NSNumber,
           free.uint64Value < archive.size + UInt64(metadataLimit * 3) {
            throw EditorialFileError.rejected("临时空间不足；另存副本需要接近原文件大小的空间。")
        }
        let descriptor = destination.path.withCString { open($0, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, mode_t(0o600)) }
        guard descriptor >= 0 else { throw EditorialFileError.rejected("无法创建新副本，或目标已经存在。不会覆盖原文件。") }
        let output = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        var committed = false
        defer {
            try? output.close()
            if !committed { try? fm.removeItem(at: destination) }
        }
        var offset: UInt64 = 0
        while offset < archive.centralOffset {
            if cancelled() { throw EditorialFileError.cancelled }
            try autoreleasepool {
                let bytes = try read(input, at: offset, count: Int(min(UInt64(chunkSize), archive.centralOffset - offset)))
                try output.write(contentsOf: bytes)
                offset += UInt64(bytes.count)
            }
        }
        guard offset < UInt64(UInt32.max) else { throw EditorialFileError.rejected("ZIP64 写入尚未开放，请导出侧车。") }
        let replacement = makeMetadata(xml, offset: UInt32(offset))
        try output.write(contentsOf: replacement.local)
        try output.write(contentsOf: xml)
        offset += UInt64(replacement.local.count + xml.count)
        let directoryStart = offset
        var directory = Data()
        var replaced = false
        for entry in archive.entries {
            if entry.comicInfo {
                directory.append(replacement.central)
                replaced = true
            } else {
                directory.append(entry.central)
            }
        }
        if !replaced { directory.append(replacement.central) }
        let count = archive.entries.count + (replaced ? 0 : 1)
        guard count < Int(UInt16.max), directoryStart + UInt64(directory.count) + UInt64(archive.end.count) < UInt64(UInt32.max) else {
            throw EditorialFileError.rejected("输出需要 ZIP64；请导出侧车。")
        }
        try output.write(contentsOf: directory)
        var end = archive.end
        put16(&end, 8, UInt16(count)); put16(&end, 10, UInt16(count))
        put32(&end, 12, UInt32(directory.count)); put32(&end, 16, UInt32(directoryStart))
        try output.write(contentsOf: end)
        try output.synchronize()
        try output.close()
        // Independently reread the preserved prefix. A successful write syscall
        // alone is not sufficient proof that all original resource bytes survived.
        let verify = try FileHandle(forReadingFrom: destination)
        defer { try? verify.close() }
        offset = 0
        while offset < archive.centralOffset {
            if cancelled() { throw EditorialFileError.cancelled }
            try autoreleasepool {
                let n = Int(min(UInt64(chunkSize), archive.centralOffset - offset))
                guard try read(input, at: offset, count: n) == read(verify, at: offset, count: n) else {
                    throw EditorialFileError.rejected("原始资源字节验证失败；新副本已放弃。")
                }
                offset += UInt64(n)
            }
        }
        let checked = try readArchive(verify)
        guard checked.entries.count == count,
              checked.entries.filter(\.comicInfo).count == 1,
              try readMetadata(verify, checked.entries.first(where: \.comicInfo)!) == xml,
              try stamp(descriptor: sourceDescriptor) == before,
              try stamp(source) == before else {
            throw EditorialFileError.rejected("写入期间原文件变化，或副本验证失败；未采用新副本。")
        }
        if cancelled() { throw EditorialFileError.cancelled }
        committed = true
        return Report(sourceBytes: archive.size, outputBytes: checked.size,
                      entries: count, preservedPrefixBytes: archive.centralOffset)
    }

    /// Publish a validated staged file without exposing a partial destination.
    /// The temporary sibling is exclusively created; link() is the no-clobber
    /// commit boundary. Filesystems without hard-link support fail safely.
    static func publish(source: URL, destination: URL,
                        cancelled: () -> Bool = { false }) throws {
        let fm = FileManager.default
        let before = try stamp(source)
        guard source.standardizedFileURL != destination.standardizedFileURL,
              !fm.fileExists(atPath: destination.path) else {
            throw EditorialFileError.rejected("目标已存在，请选择新的文件名。")
        }
        let parent = destination.deletingLastPathComponent()
        if let free = try? fm.attributesOfFileSystem(forPath: parent.path)[.systemFreeSize] as? NSNumber,
           free.uint64Value < UInt64(before.size) + UInt64(chunkSize) {
            throw EditorialFileError.rejected("所选位置空间不足，未发布副本。")
        }
        let sourceDescriptor = source.path.withCString { open($0, O_RDONLY | O_NOFOLLOW | O_CLOEXEC) }
        guard sourceDescriptor >= 0 else { throw EditorialFileError.rejected("无法读取已验证的副本。") }
        let input = FileHandle(fileDescriptor: sourceDescriptor, closeOnDealloc: true)
        defer { try? input.close() }
        guard try stamp(descriptor: sourceDescriptor) == before else {
            throw EditorialFileError.rejected("暂存副本已变化，未发布。")
        }
        let temporary = parent.appendingPathComponent(".manjian-\(UUID().uuidString).tmp")
        let descriptor = temporary.path.withCString { open($0, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, mode_t(0o600)) }
        guard descriptor >= 0 else { throw EditorialFileError.rejected("无法在所选位置建立副本。") }
        let output = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        defer { try? output.close(); try? fm.removeItem(at: temporary) }
        var offset: UInt64 = 0
        while offset < UInt64(before.size) {
            if cancelled() { throw EditorialFileError.cancelled }
            try autoreleasepool {
                let bytes = try read(input, at: offset, count: Int(min(UInt64(chunkSize), UInt64(before.size) - offset)))
                try output.write(contentsOf: bytes)
                offset += UInt64(bytes.count)
            }
        }
        try output.synchronize()
        try output.close()
        let verification = try FileHandle(forReadingFrom: temporary)
        defer { try? verification.close() }
        offset = 0
        while offset < UInt64(before.size) {
            if cancelled() { throw EditorialFileError.cancelled }
            try autoreleasepool {
                let count = Int(min(UInt64(chunkSize), UInt64(before.size) - offset))
                guard try read(input, at: offset, count: count) == read(verification, at: offset, count: count) else {
                    throw EditorialFileError.rejected("发布副本的字节校验失败。")
                }
                offset += UInt64(count)
            }
        }
        guard try stamp(source) == before, try stamp(descriptor: sourceDescriptor) == before else {
            throw EditorialFileError.rejected("发布期间暂存副本变化，未发布。")
        }
        if cancelled() { throw EditorialFileError.cancelled }
        try fm.linkItem(at: temporary, to: destination)
    }

    /// Prepare both outputs privately on the target filesystem. The sidecar
    /// becomes visible first so a newly visible CBZ already has its companion.
    static func publishPair(source: URL, destination: URL, sidecar: Data,
                            cancelled: () -> Bool = { false }) throws {
        let fm = FileManager.default
        let companion = URL(fileURLWithPath: destination.path + ".mangatag.json")
        guard !fm.fileExists(atPath: destination.path), !fm.fileExists(atPath: companion.path) else {
            throw EditorialFileError.rejected("目标已有 CBZ 或侧车，请选择其他文件夹。")
        }
        let work = destination.deletingLastPathComponent()
            .appendingPathComponent(".manjian-pair-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: work, withIntermediateDirectories: false,
                               attributes: [.posixPermissions: 0o700])
        defer { try? fm.removeItem(at: work) }
        let comic = work.appendingPathComponent("book.cbz")
        let json = work.appendingPathComponent("companion.json")
        try publish(source: source, destination: comic, cancelled: cancelled)
        try sidecar.write(to: json, options: [.withoutOverwriting])
        let handle = try FileHandle(forWritingTo: json)
        defer { try? handle.close() }
        try handle.synchronize()
        guard try Data(contentsOf: json) == sidecar else {
            throw EditorialFileError.rejected("侧车回读校验失败。")
        }
        if cancelled() { throw EditorialFileError.cancelled }
        try fm.linkItem(at: json, to: companion)
        do {
            try fm.linkItem(at: comic, to: destination)
        } catch {
            // Remove only the companion published by this attempt.
            if let a = try? stamp(json), let b = try? stamp(companion),
               a.device == b.device, a.inode == b.inode {
                try fm.removeItem(at: companion)
            }
            throw error
        }
    }

    private struct FileStamp: Equatable {
        let device: UInt64, inode: UInt64
        let size: Int64, modifiedSeconds: Int64, modifiedNanos: Int64
        let changedSeconds: Int64, changedNanos: Int64
    }
    private static func stamp(_ url: URL) throws -> FileStamp {
        var attributes = stat()
        guard url.path.withCString({ lstat($0, &attributes) }) == 0 else {
            throw EditorialFileError.rejected("无法核验原文件身份。")
        }
        return try stamp(attributes)
    }
    private static func stamp(descriptor: Int32) throws -> FileStamp {
        var attributes = stat()
        guard fstat(descriptor, &attributes) == 0 else {
            throw EditorialFileError.rejected("无法核验打开的原文件身份。")
        }
        return try stamp(attributes)
    }
    private static func stamp(_ attributes: stat) throws -> FileStamp {
        guard (attributes.st_mode & mode_t(S_IFMT)) == mode_t(S_IFREG), attributes.st_size >= 0 else {
            throw EditorialFileError.rejected("仅处理普通本地文件，不跟随符号链接。")
        }
        #if os(Linux)
        let modified = attributes.st_mtim, changed = attributes.st_ctim
        #else
        let modified = attributes.st_mtimespec, changed = attributes.st_ctimespec
        #endif
        return FileStamp(device: UInt64(attributes.st_dev), inode: UInt64(attributes.st_ino),
            size: Int64(attributes.st_size), modifiedSeconds: Int64(modified.tv_sec),
            modifiedNanos: Int64(modified.tv_nsec), changedSeconds: Int64(changed.tv_sec),
            changedNanos: Int64(changed.tv_nsec))
    }
    private static func readArchive(_ handle: FileHandle) throws -> Archive {
        let size = try handle.seekToEnd()
        guard size >= 22, size < UInt64(UInt32.max) else {
            throw EditorialFileError.rejected("空归档或 ZIP64 暂不支持原生写回；请导出侧车。")
        }
        let tailCount = Int(min(size, 65557))
        let tail = try read(handle, at: size - UInt64(tailCount), count: tailCount)
        var endIndex: Int?
        for index in stride(from: tail.count - 22, through: 0, by: -1) {
            if u32(tail, index) == 0x06054b50 && index + 22 + Int(u16(tail, index + 20)) == tail.count {
                endIndex = index; break
            }
        }
        guard let index = endIndex else { throw EditorialFileError.rejected("缺少有效 ZIP 结束记录。") }
        let end = Data(tail[index...])
        let count = Int(u16(end, 10)), directorySize = Int(u32(end, 12)), start = UInt64(u32(end, 16))
        let endOffset = size - UInt64(tailCount) + UInt64(index)
        guard u16(end, 4) == 0, u16(end, 6) == 0, u16(end, 8) == u16(end, 10),
              count > 0, count < Int(UInt16.max), directorySize <= 64 * 1024 * 1024,
              start + UInt64(directorySize) == endOffset else {
            throw EditorialFileError.rejected("多磁盘、ZIP64 或带特殊目录尾部的归档只支持侧车导出。")
        }
        let directory = try read(handle, at: start, count: directorySize)
        var entries: [Entry] = [], cursor = 0
        var names = Set<Data>()
        for _ in 0..<count {
            guard cursor + 46 <= directory.count, u32(directory, cursor) == 0x02014b50 else {
                throw EditorialFileError.rejected("ZIP 中央目录损坏。")
            }
            let nameSize = Int(u16(directory, cursor + 28))
            let extraSize = Int(u16(directory, cursor + 30)), commentSize = Int(u16(directory, cursor + 32))
            let length = 46 + nameSize + extraSize + commentSize
            guard nameSize > 0, cursor + length <= directory.count else { throw EditorialFileError.rejected("ZIP 目录长度错误。") }
            let central = Data(directory[cursor..<cursor + length])
            let name = Data(central[46..<46 + nameSize])
            guard names.insert(name).inserted else {
                throw EditorialFileError.rejected("归档有重复资源路径，无法安全确认页面身份。")
            }
            try validateExtra(Data(central[(46 + nameSize)..<(46 + nameSize + extraSize)]))
            let flags = u16(central, 8), method = u16(central, 10)
            guard flags & 0x2041 == 0, method == 0 || method == 8,
                  u16(central, 34) == 0, u32(central, 20) != UInt32.max,
                  u32(central, 24) != UInt32.max, u32(central, 42) != UInt32.max,
                  !name.contains(0), (u32(central, 38) >> 16) & 0xf000 != 0xa000 else {
                throw EditorialFileError.rejected("加密、符号链接或特殊压缩方式不支持原生写回。")
            }
            entries.append(Entry(central: central, name: name, flags: flags, method: method,
                                 crc: u32(central, 16), compressed: u32(central, 20),
                                 uncompressed: u32(central, 24), localOffset: u32(central, 42)))
            cursor += length
        }
        guard cursor == directory.count else { throw EditorialFileError.rejected("中央目录包含未识别尾部。") }
        return Archive(entries: entries, centralOffset: start, end: end, size: size)
    }
    private static func validateLocal(_ input: FileHandle, _ entry: Entry, limit: UInt64) throws -> (UInt64, UInt64) {
        let start = UInt64(entry.localOffset)
        let header = try read(input, at: start, count: 30)
        let nameSize = Int(u16(header, 26)), extraSize = Int(u16(header, 28))
        let dataStart = start + 30 + UInt64(nameSize + extraSize)
        guard u32(header, 0) == 0x04034b50, u16(header, 6) == entry.flags,
              u16(header, 8) == entry.method,
              dataStart + UInt64(entry.compressed) <= limit,
              try read(input, at: start + 30, count: nameSize) == entry.name else {
            throw EditorialFileError.rejected("ZIP 本地记录与中央目录不一致。")
        }
        if entry.flags & 8 == 0 {
            guard u32(header, 14) == entry.crc, u32(header, 18) == entry.compressed,
                  u32(header, 22) == entry.uncompressed else {
                throw EditorialFileError.rejected("ZIP 长度或校验记录不一致。")
            }
        }
        try validateExtra(try read(input, at: start + 30 + UInt64(nameSize), count: extraSize))
        let dataEnd = dataStart + UInt64(entry.compressed)
        if entry.flags & 8 != 0 {
            guard dataEnd + 12 <= limit else { throw EditorialFileError.rejected("ZIP 数据描述符不完整。") }
            let descriptor = try read(input, at: dataEnd, count: 12)
            // An unsigned descriptor can have a CRC equal to the signature;
            // validate its values before interpreting a possible 16-byte form.
            if u32(descriptor, 0) == entry.crc && u32(descriptor, 4) == entry.compressed &&
                u32(descriptor, 8) == entry.uncompressed { return (start, dataEnd + 12) }
            guard u32(descriptor, 0) == 0x08074b50, dataEnd + 16 <= limit else {
                throw EditorialFileError.rejected("ZIP 数据描述符与中央目录不一致。")
            }
            let signed = try read(input, at: dataEnd, count: 16)
            guard u32(signed, 4) == entry.crc, u32(signed, 8) == entry.compressed,
                  u32(signed, 12) == entry.uncompressed else {
                throw EditorialFileError.rejected("ZIP 数据描述符与中央目录不一致。")
            }
            return (start, dataEnd + 16)
        }
        return (start, dataEnd)
    }
    private static func validateExtra(_ bytes: Data) throws {
        var offset = 0
        while offset < bytes.count {
            guard offset + 4 <= bytes.count else { throw EditorialFileError.rejected("ZIP 扩展字段不完整。") }
            let identifier = u16(bytes, offset), size = Int(u16(bytes, offset + 2))
            guard identifier != 0x0001, offset + 4 + size <= bytes.count else {
                throw EditorialFileError.rejected("ZIP64 或损坏的扩展字段只支持侧车导出。")
            }
            offset += 4 + size
        }
    }
    private static func readMetadata(_ input: FileHandle, _ entry: Entry) throws -> Data {
        guard entry.uncompressed <= metadataLimit, entry.compressed <= metadataLimit else {
            throw EditorialFileError.rejected("ComicInfo 过大；请导出侧车。")
        }
        let header = try read(input, at: UInt64(entry.localOffset), count: 30)
        let offset = UInt64(entry.localOffset) + 30 + UInt64(u16(header, 26)) + UInt64(u16(header, 28))
        let bytes = try read(input, at: offset, count: Int(entry.compressed))
        let decoded: Data
        if entry.method == 0 { decoded = bytes }
        else {
            var stream = z_stream()
            guard inflateInit2_(&stream, -MAX_WBITS, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size)) == Z_OK else {
                throw EditorialFileError.rejected("无法初始化元数据解压。")
            }
            defer { inflateEnd(&stream) }
            var output = Data(count: Int(entry.uncompressed) + 1)
            let result: Int32 = bytes.withUnsafeBytes { raw in
                output.withUnsafeMutableBytes { target in
                    stream.next_in = UnsafeMutablePointer<Bytef>(mutating: raw.bindMemory(to: Bytef.self).baseAddress)
                    stream.avail_in = uInt(bytes.count)
                    stream.next_out = target.bindMemory(to: Bytef.self).baseAddress
                    stream.avail_out = uInt(target.count)
                    return inflate(&stream, Z_FINISH)
                }
            }
            guard result == Z_STREAM_END, stream.total_out == entry.uncompressed,
                  stream.total_in == entry.compressed else {
                throw EditorialFileError.rejected("ComicInfo 解压尺寸或数据不正确。")
            }
            decoded = Data(output.prefix(Int(entry.uncompressed)))
        }
        guard decoded.count == entry.uncompressed, checksum(decoded) == entry.crc else {
            throw EditorialFileError.rejected("ComicInfo 校验失败。")
        }
        return decoded
    }
    static func updateXML(_ bytes: Data?, fields: [String: String?], chapters: [Chapter]?, pageCount: Int) throws -> Data {
        let allowed = Set(["Title", "Series", "Number", "Writer", "Penciller", "Publisher", "Summary", "GTIN", "Web", "LanguageISO", "Manga", "Year", "Month", "Day"])
        guard pageCount > 0, pageCount <= 1_000_000,
              fields.keys.allSatisfy(allowed.contains), fields.count <= allowed.count,
              fields.values.allSatisfy({ ($0?.utf8.count ?? 0) <= 65536 && ($0.map(validXMLText) ?? true) }) else {
            throw EditorialFileError.rejected("无效 ComicInfo 字段。")
        }
        let document: XMLDocument
        if let bytes = bytes {
            guard bytes.count <= metadataLimit, let text = String(data: bytes, encoding: .utf8),
                  !text.uppercased().contains("<!DOCTYPE"), !text.uppercased().contains("<!ENTITY") else {
                throw EditorialFileError.rejected("不重写非 UTF-8 或带 DTD/实体声明的 ComicInfo。")
            }
            // XMLDocument can recover malformed input on some Foundation builds.
            // A strict parser pass is required before preserving/editing the tree.
            let validation = XMLParser(data: bytes)
            validation.shouldResolveExternalEntities = false
            guard validation.parse(), validation.parserError == nil else {
                throw EditorialFileError.rejected("ComicInfo XML 已损坏，不进行自动修复；请导出侧车。")
            }
            document = try XMLDocument(data: bytes, options: [])
        } else { document = XMLDocument(rootElement: XMLElement(name: "ComicInfo")) }
        guard let root = document.rootElement(), root.name == "ComicInfo", root.uri == nil || root.uri == "" else {
            throw EditorialFileError.rejected("无效或带自定义命名空间的 ComicInfo 根节点。")
        }
        for key in fields.keys.sorted() {
            let nodes = root.elements(forName: key)
            guard nodes.count <= 1 else { throw EditorialFileError.rejected("ComicInfo 的 \(key) 存在重复节点。") }
            if let value = fields[key] ?? nil {
                if let node = nodes.first { node.stringValue = value }
                else { root.addChild(XMLElement(name: key, stringValue: value)) }
            } else { nodes.first?.detach() }
        }
        if let chapters = chapters {
            guard chapters.count <= 4096, Set(chapters.map(\.page)).count == chapters.count,
                  chapters.allSatisfy({ $0.page >= 0 && $0.page < pageCount && !$0.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && $0.title.utf8.count <= 4096 && validXMLText($0.title) }) else {
                throw EditorialFileError.rejected("章节位置无效，或同一页有多个章节；请使用完整 JSON 侧车。")
            }
            let containers = root.elements(forName: "Pages")
            guard containers.count <= 1 else { throw EditorialFileError.rejected("ComicInfo 有多个 Pages 节点。") }
            let pages = containers.first ?? XMLElement(name: "Pages")
            if containers.isEmpty { root.addChild(pages) }
            var indexed: [Int: XMLElement] = [:]
            for page in pages.elements(forName: "Page") {
                guard let raw = page.attribute(forName: "Image")?.stringValue, let index = Int(raw),
                      index >= 0, index < pageCount, indexed[index] == nil else {
                    throw EditorialFileError.rejected("已有 Page 索引无效或重复，不进行猜测重排。")
                }
                indexed[index] = page
                page.removeAttribute(forName: "Bookmark")
            }
            for chapter in chapters {
                let node: XMLElement
                if let existing = indexed[chapter.page] { node = existing }
                else {
                    node = XMLElement(name: "Page")
                    node.addAttribute(XMLNode.attribute(withName: "Image", stringValue: String(chapter.page)) as! XMLNode)
                    pages.addChild(node); indexed[chapter.page] = node
                }
                node.addAttribute(XMLNode.attribute(withName: "Bookmark", stringValue: chapter.title) as! XMLNode)
            }
        }
        return document.xmlData(options: [.nodePrettyPrint])
    }
    private static func validXMLText(_ text: String) -> Bool {
        text.unicodeScalars.allSatisfy { scalar in
            let value = scalar.value
            return value == 9 || value == 10 || value == 13 ||
                (0x20...0xD7FF).contains(value) || (0xE000...0xFFFD).contains(value) ||
                (0x10000...0x10FFFF).contains(value)
        }
    }
    private static func makeMetadata(_ xml: Data, offset: UInt32) -> (local: Data, central: Data) {
        let name = Data("ComicInfo.xml".utf8), crc = checksum(xml), size = UInt32(xml.count)
        var local = Data(repeating: 0, count: 30)
        put32(&local, 0, 0x04034b50); put16(&local, 4, 20); put16(&local, 6, 0x800)
        put16(&local, 12, 0x21); put32(&local, 14, crc); put32(&local, 18, size); put32(&local, 22, size)
        put16(&local, 26, UInt16(name.count)); local.append(name)
        var central = Data(repeating: 0, count: 46)
        put32(&central, 0, 0x02014b50); put16(&central, 4, 20); put16(&central, 6, 20)
        put16(&central, 8, 0x800); put16(&central, 14, 0x21)
        put32(&central, 16, crc); put32(&central, 20, size); put32(&central, 24, size)
        put16(&central, 28, UInt16(name.count)); put32(&central, 42, offset); central.append(name)
        return (local, central)
    }
    private static func checksum(_ data: Data) -> UInt32 {
        data.withUnsafeBytes { UInt32(crc32(0, $0.bindMemory(to: Bytef.self).baseAddress, uInt(data.count))) }
    }
    private static func read(_ file: FileHandle, at offset: UInt64, count: Int) throws -> Data {
        guard count >= 0 else { throw EditorialFileError.rejected("无效读取长度。") }
        try file.seek(toOffset: offset)
        var result = Data(); result.reserveCapacity(count)
        while result.count < count {
            guard let part = try file.read(upToCount: count - result.count), !part.isEmpty else {
                throw EditorialFileError.rejected("读取到不完整文件。")
            }
            result.append(part)
        }
        return result
    }
    private static func u16(_ data: Data, _ n: Int) -> UInt16 {
        UInt16(data[n]) | UInt16(data[n + 1]) << 8
    }
    private static func u32(_ data: Data, _ n: Int) -> UInt32 {
        UInt32(u16(data, n)) | UInt32(u16(data, n + 2)) << 16
    }
    private static func put16(_ data: inout Data, _ n: Int, _ v: UInt16) {
        data[n] = UInt8(truncatingIfNeeded: v); data[n + 1] = UInt8(truncatingIfNeeded: v >> 8)
    }
    private static func put32(_ data: inout Data, _ n: Int, _ v: UInt32) {
        put16(&data, n, UInt16(truncatingIfNeeded: v)); put16(&data, n + 2, UInt16(truncatingIfNeeded: v >> 16))
    }
}

#endif
