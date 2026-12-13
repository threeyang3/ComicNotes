import CoreGraphics
import Foundation

enum ManjianPDFMetadata {
    static let infoKeys = ["title": "Title", "author": "Author", "description": "Subject", "tags": "Keywords"]

    static func info(in document: CGPDFDocument) -> [String: String] {
        func text(_ dictionary: CGPDFDictionaryRef?, _ name: String) -> String? {
            var value: CGPDFStringRef?
            guard let dictionary, CGPDFDictionaryGetString(dictionary, name, &value),
                  let value, CGPDFStringGetLength(value) <= 65536,
                  let result = CGPDFStringCopyTextString(value) as String?,
                  result.utf16.count <= 16384 else { return nil }
            return result
        }
        var result = infoKeys.compactMapValues { text(document.info, $0) }
        result["language"] = text(document.catalog, "Lang")
        return result
    }

    static func read(_ document: CGPDFDocument) -> [String: String] {
        var result = info(in: document)
        #if os(macOS)
        // An unsupported XMP packet must not stop the user opening the book.
        if let packet = try? PDFXMP(document) {
            result.merge(packet.values()) { native, _ in native }
        }
        #endif
        return result.filter { !$0.value.isEmpty && $0.value.utf16.count <= 16384 }
    }
}

#if os(macOS)
/// The app sends a patch. Omitted values must survive unchanged, while
/// explicit nulls clear both the Info dictionary and the matching XMP fields.
struct PDFMetadataEdit {
    let changes: [String: String]
    let info: [String: String]
    let xmp: Data?

    init(_ fields: [String: Any], source: CGPDFDocument) throws {
        var changes: [String: String] = [:]
        var info: [String: String] = [:]
        for (key, raw) in fields {
            guard ManjianPDFMetadata.infoKeys[key] != nil || key == "language" || key == "publisher",
                  raw is String || raw is NSNull else {
                throw EditorialFileError.rejected("PDF 资料字段或类型无效。")
            }
            let value = raw as? String ?? ""
            guard value.utf16.count <= 16384, value.unicodeScalars.allSatisfy({
                ($0.value >= 32 && $0.value != 65534 && $0.value != 65535) || [9, 10, 13].contains($0.value)
            }) else { throw EditorialFileError.rejected("PDF 资料包含无效字符或过长内容。") }
            changes[key] = value
            if let name = ManjianPDFMetadata.infoKeys[key] { info["/" + name] = value }
        }
        self.info = info
        self.changes = changes
        if changes.isEmpty {
            xmp = nil
        } else {
            let packet = try PDFXMP(source)
            // A newly created packet also describes the pre-existing Info values.
            var patch = packet.isNew ? ManjianPDFMetadata.info(in: source) : [:]
            patch.merge(changes) { _, new in new }
            xmp = try packet.applying(patch)
        }
    }

    func verify(_ document: CGPDFDocument) throws {
        guard !changes.isEmpty else { return }
        let info = ManjianPDFMetadata.info(in: document)
        let packet = try PDFXMP(document)
        let xmp = packet.values()
        for (key, value) in changes {
            guard !packet.isNew, (xmp[key] ?? "") == value,
                  key == "publisher" || (info[key] ?? "") == value else {
                throw EditorialFileError.rejected("PDF 出版资料回读不一致，未导出。")
            }
        }
    }
}

/// Edits only the document subject and retains other RDF subjects, properties
/// and localized title/description alternatives. Never load external entities.
private struct PDFXMP {
    private static let limit = 2 * 1024 * 1024
    private static let rdf = "http://www.w3.org/1999/02/22-rdf-syntax-ns#"
    private static let dc = "http://purl.org/dc/elements/1.1/"
    private static let pdf = "http://ns.adobe.com/pdf/1.3/"
    private static let fields = [
        "title": ("title", "Alt"), "description": ("description", "Alt"),
        "author": ("creator", "Seq"), "publisher": ("publisher", "Bag"),
        "language": ("language", "Bag"), "tags": ("Keywords", ""),
    ]
    private static let invalid = EditorialFileError.rejected("PDF 的 XMP 资料损坏、过大或结构不支持，无法安全更新。")
    private let xml: XMLDocument
    private let rdfRoot: XMLElement
    let isNew: Bool

    init(_ source: CGPDFDocument) throws {
        guard let catalog = source.catalog else { throw Self.invalid }
        var object: CGPDFObjectRef?
        var stream: CGPDFStreamRef?
        let data: Data
        if CGPDFDictionaryGetObject(catalog, "Metadata", &object) {
            isNew = false
            var length: CGPDFInteger = 0
            guard CGPDFDictionaryGetStream(catalog, "Metadata", &stream), let stream,
                  let dictionary = CGPDFStreamGetDictionary(stream),
                  CGPDFDictionaryGetInteger(dictionary, "Length", &length),
                  length > 0, length <= Self.limit else { throw Self.invalid }
            if CGPDFDictionaryGetObject(dictionary, "Filter", &object) {
                var filter: UnsafePointer<CChar>?
                guard length <= 16384, CGPDFDictionaryGetName(dictionary, "Filter", &filter),
                      let filter, String(cString: filter) == "FlateDecode" else { throw Self.invalid }
            }
            var kind = CGPDFDataFormat.raw
            guard let bytes = CGPDFStreamCopyData(stream, &kind), kind == .raw,
                  CFDataGetLength(bytes) <= Self.limit else { throw Self.invalid }
            data = bytes as Data
        } else {
            isNew = true
            data = Data("""
            <x:xmpmeta xmlns:x="adobe:ns:meta/">
              <rdf:RDF xmlns:rdf="\(Self.rdf)"/>
            </x:xmpmeta>
            """.utf8)
        }
        // XMLDocument may recover broken XML by dropping nodes. Require a
        // strict parse before using the editable tree for an export.
        let parser = XMLParser(data: data)
        parser.shouldResolveExternalEntities = false
        guard let text = String(data: data, encoding: .utf8), !text.contains("\0"),
              !text.contains("<!DOCTYPE"), !text.contains("<!ENTITY"),
              parser.parse(), parser.parserError == nil,
              let document = try? XMLDocument(xmlString: text, options: [.nodeLoadExternalEntitiesNever, .nodePreserveWhitespace]),
              document.dtd == nil, let root = document.rootElement() else { throw Self.invalid }
        xml = document
        if root.localName == "RDF" && root.uri == Self.rdf {
            rdfRoot = root
        } else {
            let roots = root.elements(forLocalName: "RDF", uri: Self.rdf)
            guard roots.count == 1 else { throw Self.invalid }
            rdfRoot = roots[0]
        }
    }

    private var descriptions: [XMLElement] {
        rdfRoot.elements(forLocalName: "Description", uri: Self.rdf).filter {
            ($0.attribute(forLocalName: "about", uri: Self.rdf)?.stringValue ?? "").isEmpty
        }
    }

    private func properties(_ name: String, uri: String) -> [XMLNode] {
        descriptions.flatMap { element in
            var nodes: [XMLNode] = element.elements(forLocalName: name, uri: uri)
            if let attribute = element.attribute(forLocalName: name, uri: uri) { nodes.append(attribute) }
            return nodes
        }
    }

    private func items(_ nodes: [XMLNode], group: String) -> [XMLElement] {
        nodes.compactMap { $0 as? XMLElement }
            .flatMap { $0.elements(forLocalName: group, uri: Self.rdf) }
            .flatMap { $0.elements(forLocalName: "li", uri: Self.rdf) }
    }

    func values() -> [String: String] {
        var result: [String: String] = [:]
        for (key, (name, group)) in Self.fields {
            let nodes = properties(name, uri: key == "tags" ? Self.pdf : Self.dc)
            let entries = items(nodes, group: group)
            if key == "tags" && nodes.isEmpty {
                let subjects = items(properties("subject", uri: Self.dc), group: "Bag")
                result[key] = subjects.compactMap(\.stringValue).joined(separator: "; ")
            } else if entries.isEmpty {
                result[key] = nodes.first?.stringValue
            } else if group == "Alt" {
                result[key] = (entries.first { $0.attribute(forName: "xml:lang")?.stringValue == "x-default" }
                               ?? entries.first)?.stringValue
            } else {
                result[key] = entries.compactMap(\.stringValue).joined(separator: "; ")
            }
        }
        return result
    }

    func applying(_ changes: [String: String]) throws -> Data {
        let output = try XMLElement(xmlString: """
        <rdf:Description xmlns:rdf="\(Self.rdf)" xmlns:dc="\(Self.dc)" xmlns:pdf="\(Self.pdf)" rdf:about=""/>
        """)
        for key in changes.keys.sorted() {
            guard let (name, group) = Self.fields[key], let value = changes[key] else { throw Self.invalid }
            let old = properties(name, uri: key == "tags" ? Self.pdf : Self.dc)
            let alternatives = group == "Alt" ? items(old, group: group).filter {
                guard let language = $0.attribute(forName: "xml:lang")?.stringValue else { return false }
                return language != "x-default"
            } : []
            let subjects = key == "tags" ? properties("subject", uri: Self.dc) : []
            for node in old + subjects { node.detach() }
            guard !value.isEmpty else { continue }
            if key == "tags" {
                output.addChild(XMLElement(name: "pdf:Keywords", stringValue: value))
                if subjects.isEmpty { continue }
            }
            let field = XMLElement(name: "dc:" + (key == "tags" ? "subject" : name))
            let list = XMLElement(name: "rdf:" + (key == "tags" ? "Bag" : group))
            let entry = XMLElement(name: "rdf:li", stringValue: value)
            if group == "Alt" {
                entry.addAttribute(XMLNode.attribute(withName: "xml:lang", stringValue: "x-default") as! XMLNode)
            }
            list.addChild(entry)
            for alternative in alternatives {
                alternative.detach()
                list.addChild(alternative)
            }
            field.addChild(list)
            output.addChild(field)
        }
        if output.childCount > 0 { rdfRoot.addChild(output) }
        xml.characterEncoding = "UTF-8"
        let data = xml.xmlData(options: [.nodeCompactEmptyElement])
        guard data.count <= Self.limit else { throw Self.invalid }
        return data
    }
}
#endif
