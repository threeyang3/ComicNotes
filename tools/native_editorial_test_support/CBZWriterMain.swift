import Foundation
#if os(Linux)
import Glibc
#else
import Darwin
#endif

/// Portable developer test entry point, never bundled with the application.
@main
enum CBZWriterMain {
    static func main() {
        do {
            guard CommandLine.arguments.count == 4 else {
                throw EditorialFileError.rejected("usage: writer source destination edit.json")
            }
            let bytes = try Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[3]))
            guard bytes.count <= 8 * 1024 * 1024,
                  let raw = try JSONSerialization.jsonObject(with: bytes) as? [String: Any],
                  let count = raw["pageCount"] as? Int,
                  let changes = raw["fields"] as? [String: Any] else {
                throw EditorialFileError.rejected("invalid test input")
            }
            var fields: [String: String?] = [:]
            for (key, value) in changes {
                guard value is String || value is NSNull else { throw EditorialFileError.rejected("invalid field") }
                fields.updateValue(value as? String, forKey: key)
            }
            var chapters: [CBZCopyWriter.Chapter]?
            if let values = raw["chapters"] {
                guard let values = values as? [[String: Any]] else { throw EditorialFileError.rejected("invalid chapters") }
                chapters = try values.map {
                    guard let title = $0["title"] as? String, let page = $0["page"] as? Int else {
                        throw EditorialFileError.rejected("invalid chapter")
                    }
                    return .init(title: title, page: page)
                }
            }
            let cancelAfter = raw["cancelAfter"] as? Int
            let touchAtCheck = raw["touchAtCheck"] as? Int
            let source = URL(fileURLWithPath: CommandLine.arguments[1])
            let destination = URL(fileURLWithPath: CommandLine.arguments[2])
            let competeAtCheck = raw["competeAtCheck"] as? Int
            let originalDate = try FileManager.default.attributesOfItem(atPath: source.path)[.modificationDate] as? Date
            var checks = 0
            let cancelled = {
                defer { checks += 1 }
                if touchAtCheck == checks, let originalDate = originalDate {
                    try? FileManager.default.setAttributes([.modificationDate: originalDate.addingTimeInterval(0.0001)],
                        ofItemAtPath: source.path)
                }
                if competeAtCheck == checks {
                    try? Data("competing file".utf8).write(to: destination, options: .withoutOverwriting)
                }
                return cancelAfter.map { checks >= $0 } ?? false
            }
            if let sidecar = raw["sidecar"] as? String {
                try CBZCopyWriter.publishPair(source: source, destination: destination,
                    sidecar: Data(sidecar.utf8), cancelled: cancelled)
                FileHandle.standardOutput.write(Data("{\"published\":true}\n".utf8))
                return
            }
            if raw["publish"] as? Bool == true {
                try CBZCopyWriter.publish(source: source,
                    destination: URL(fileURLWithPath: CommandLine.arguments[2]), cancelled: cancelled)
                FileHandle.standardOutput.write(Data("{\"published\":true}\n".utf8))
                return
            }
            let report: CBZCopyWriter.Report
            if let updates = raw["epub"] as? [String: String] {
                report = try CBZCopyWriter.writeEPUB(
                    source: source, destination: destination,
                    updates: updates.mapValues { Data($0.utf8) }, cancelled: cancelled)
            } else {
                report = try CBZCopyWriter.write(
                    source: source, destination: destination,
                    fields: fields, chapters: chapters, pageCount: count,
                    cancelled: cancelled)
            }
            let result: [String: Any] = [
                "sourceBytes": report.sourceBytes, "outputBytes": report.outputBytes,
                "entries": report.entries, "preservedPrefixBytes": report.preservedPrefixBytes
            ]
            FileHandle.standardOutput.write(try JSONSerialization.data(withJSONObject: result))
            FileHandle.standardOutput.write(Data("\n".utf8))
        } catch {
            FileHandle.standardError.write(Data((error.localizedDescription + "\n").utf8))
            exit(1)
        }
    }
}
