#if os(macOS)
import CoreGraphics
import Foundation

/// A single canonical traversal for the incremental writer, PDFKit fallback
/// and the independent read-back. The UI may move a child before its parent.
struct PDFOutlinePlan {
    struct Entry: Equatable {
        let title: String
        let page: Int
        let parent: Int? // Index in preorder, nil for a top-level entry.
    }

    struct Node {
        let entry: Entry
        let id: String
        var previous: Int?
        var next: Int?
        var first: Int?
        var last: Int?
        var descendants = 0
        var destination = "/Fit"
    }

    private(set) var nodes: [Node]
    let lastRoot: Int?

    init(_ raw: [[String: Any]], pageCount: Int) throws {
        let invalid = EditorialFileError.rejected("PDF 章节标题、起始页或层级无效。")
        guard raw.count <= 4096 else { throw invalid }
        var ids = Set<String>()
        var children: [String: [String]] = [:]
        var values: [String: (String, Int)] = [:]
        for (index, item) in raw.enumerated() {
            guard let title = item["title"] as? String, let page = item["page"] as? Int,
                  page >= 0, page < pageCount, !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  !title.contains("\0"), title.utf16.count <= 4096,
                  item["id"] == nil || item["id"] is String,
                  item["parent"] == nil || item["parent"] is String || item["parent"] is NSNull
            else { throw invalid }
            let id = item["id"] as? String ?? "entry-\(index)"
            let parent = item["parent"] as? String
            guard !id.isEmpty, id.utf8.count <= 512, ids.insert(id).inserted,
                  parent != "", parent != id else { throw invalid }
            values[id] = (title, page)
            children[parent ?? "", default: []].append(id)
        }
        var items: [Node] = []
        func visit(_ key: String, parent: Int?, depth: Int) throws -> Int? {
            guard let group = children[key] else { return nil }
            guard depth <= 32 else { throw invalid }
            var previous: Int?
            for id in group {
                guard let (title, page) = values[id] else { throw invalid }
                let index = items.count
                if let previous { items[previous].next = index }
                items.append(Node(entry: Entry(title: title, page: page, parent: parent),
                                  id: id, previous: previous))
                if let last = try visit(id, parent: index, depth: depth + 1) {
                    items[index].first = index + 1
                    items[index].last = last
                    items[index].descendants = items.count - index - 1
                }
                previous = index
            }
            return previous
        }
        lastRoot = try visit("", parent: nil, depth: 1)
        guard items.count == raw.count else { throw invalid } // Cycle or orphan.
        nodes = items
    }

    // Collect typed PDF destinations in the same preorder used by PDFKit.
    // Never interpolate PDF text, actions or an untrusted sidecar into a PDF.
    mutating func readDestinations(in document: CGPDFDocument) throws {
        let unsupported = EditorialFileError.rejected("此 PDF 含无法核验的书签动作、嵌套层级或页内位置，请改用兼容侧车。")
        guard let catalog = document.catalog else { throw unsupported }
        func dictionary(_ item: CGPDFDictionaryRef, _ key: String) -> CGPDFDictionaryRef? {
            var value: CGPDFDictionaryRef?
            return CGPDFDictionaryGetDictionary(item, key, &value) ? value : nil
        }
        guard let root = dictionary(catalog, "Outlines") else {
            if !nodes.isEmpty { throw unsupported }
            return
        }
        let arity = ["Fit": 0, "FitB": 0, "FitH": 1, "FitBH": 1,
                     "FitV": 1, "FitBV": 1, "XYZ": 3, "FitR": 4]
        var index = 0
        func visit(_ group: CGPDFDictionaryRef, parent: Int?) throws {
            var next = dictionary(group, "First")
            while let item = next {
                let current = index
                guard current < nodes.count, nodes[current].entry.parent == parent else { throw unsupported }
                var destination: CGPDFArrayRef?
                if let action = dictionary(item, "A") {
                    var op: UnsafePointer<CChar>?
                    var chained: CGPDFObjectRef?
                    guard CGPDFDictionaryGetName(action, "S", &op), let op, String(cString: op) == "GoTo",
                          !CGPDFDictionaryGetObject(action, "Next", &chained),
                          CGPDFDictionaryGetArray(action, "D", &destination) else { throw unsupported }
                } else {
                    CGPDFDictionaryGetArray(item, "Dest", &destination)
                }
                var name: UnsafePointer<CChar>?
                guard let destination, CGPDFArrayGetName(destination, 1, &name), let name,
                      let count = arity[String(cString: name)],
                      CGPDFArrayGetCount(destination) == 2 + count else { throw unsupported }
                var tokens = ["/" + String(cString: name)]
                for i in 2..<(2 + count) {
                    var number: CGPDFReal = 0
                    var obj: CGPDFObjectRef?
                    if CGPDFArrayGetNumber(destination, i, &number), number.isFinite, abs(number) < 1e10 {
                        let decimal = NSDecimalNumber(value: Double(number)).stringValue
                        guard !decimal.lowercased().contains("e") else { throw unsupported }
                        tokens.append(decimal)
                    } else if CGPDFArrayGetObject(destination, i, &obj), let obj, CGPDFObjectGetType(obj) == .null {
                        tokens.append("null")
                    } else { throw unsupported }
                }
                nodes[current].destination = tokens.joined(separator: " ")
                index += 1
                try visit(item, parent: current)
                next = dictionary(item, "Next")
            }
        }
        try visit(root, parent: nil)
        guard index == nodes.count else { throw unsupported }
    }

    mutating func preserveDestinations(from original: PDFOutlinePlan) {
        let byID = Dictionary(uniqueKeysWithValues: original.nodes.map { ($0.id, $0) })
        for index in nodes.indices {
            if let old = byID[nodes[index].id], old.entry.page == nodes[index].entry.page {
                nodes[index].destination = old.destination
            }
        }
    }
}
#endif
