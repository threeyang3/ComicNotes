import Foundation
import CryptoKit
#if os(macOS)
import Cocoa
import FlutterMacOS
#elseif os(iOS)
import UIKit
import Flutter
#endif

/// Registered by Flutter's ordinary generated registrant on both Apple targets.
/// Registration creates no Vision request and starts no task or child process.
public final class ComicNotesEditorialPlugin: NSObject, FlutterPlugin {
    private let queue = DispatchQueue(label: "comicnotes.editorial", qos: .utility)
    private var active: (id: String, cancellation: EditorialCancellation)?
    private var staged: [String: URL] = [:]
    private var pendingDiscards = Set<String>()
    private var exporting = false
    private var cancelPresentedUI: (() -> Void)?

    deinit {
        active?.cancellation.cancel()
        let directories = staged.values.map { $0.deletingLastPathComponent() }
        queue.async { for directory in directories { try? FileManager.default.removeItem(at: directory) } }
    }

    public static func register(with registrar: FlutterPluginRegistrar) {
        #if os(macOS)
        let messenger = registrar.messenger
        #else
        let messenger = registrar.messenger()
        #endif
        let channel = FlutterMethodChannel(name: "comicnotes/editorial", binaryMessenger: messenger)
        let instance = ComicNotesEditorialPlugin()
        registrar.addMethodCallDelegate(instance, channel: channel)
        ComicNotesPDFService.register(with: messenger)
        ComicNotesTranslationService.register(with: registrar)
        registrar.register(ComicNotesEpubViewFactory(messenger: messenger), withId: "comicnotes/epub-view")
    }

    public func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
        let args = call.arguments as? [String: Any] ?? [:]
        switch call.method {
        case "installationId":
            // Device-local identity is deliberately outside the backed-up SQLite
            // file. Restoring a library on another device must not clone its clock.
            let scope = String((args["namespace"] as? String ?? "").prefix(4096))
            let suffix = SHA256.hash(data: Data(scope.utf8)).map { String(format: "%02x", $0) }.joined()
            let key = "comicnotes.editorial.installation.v1.\(suffix)"
            let defaults = UserDefaults.standard
            let id = defaults.string(forKey: key) ?? UUID().uuidString.lowercased()
            defaults.set(id, forKey: key)
            result(id)
        case "capabilities":
            var base: [String: Any] = ["version": 1, "available": false, "languages": [String](), "cbzCopy": false, "pdfCopy": false, "epubCopy": false]
            #if os(macOS)
            base["cbzCopy"] = true
            base["pdfCopy"] = true
            base["epubCopy"] = true
            #endif
            guard #available(macOS 12.0, iOS 15.0, *) else { result(base); return }
            queue.async {
                do {
                    var capabilities = try VisionTextService.capabilities()
                    capabilities["cbzCopy"] = base["cbzCopy"]
                    capabilities["pdfCopy"] = base["pdfCopy"]
                    capabilities["epubCopy"] = base["epubCopy"]
                    DispatchQueue.main.async { result(capabilities) }
                } catch { DispatchQueue.main.async { result(Self.failure(error)) } }
            }
        case "cancel":
            if let id = args["requestId"] as? String, active?.id == id {
                active?.cancellation.cancel()
                cancelPresentedUI?()
            }
            result(nil)
        case "recognize":
            guard #available(macOS 12.0, iOS 15.0, *),
                  let bytes = (args["bytes"] as? FlutterStandardTypedData)?.data,
                  bytes.count <= VisionTextService.maximumEncodedBytes,
                  let language = args["language"] as? String,
                  let turns = args["quarterTurns"] as? Int,
                  let rawRegion = args["region"] as? [NSNumber] else {
                result(Self.failure(EditorialFileError.rejected("当前系统或 OCR 输入不受支持。"))); return
            }
            run(args, result: result) { id, cancellation in
                try VisionTextService.recognize(data: bytes, language: language, turns: turns,
                    region: rawRegion.map(\.doubleValue), requestId: id, cancellation: cancellation)
            }
        case "stageCBZ":
            #if os(macOS)
            guard let path = args["source"] as? String, let count = args["pageCount"] as? Int,
                  let changes = args["fields"] as? [String: Any], staged.isEmpty, !exporting else {
                result(Self.failure(EditorialFileError.rejected("请先完成或放弃当前导出副本。"))); return
            }
            var fields: [String: String?] = [:]
            for (key, value) in changes {
                guard value is String || value is NSNull else {
                    result(Self.failure(EditorialFileError.rejected("元数据类型无效。"))); return
                }
                fields.updateValue(value as? String, forKey: key)
            }
            var chapters: [CBZCopyWriter.Chapter]?
            if let raw = args["chapters"] {
                guard let values = raw as? [[String: Any]], values.count <= 4096 else {
                    result(Self.failure(EditorialFileError.rejected("章节数据无效。"))); return
                }
                chapters = []
                for value in values {
                    guard let title = value["title"] as? String, let page = value["page"] as? Int else {
                        result(Self.failure(EditorialFileError.rejected("章节数据无效。"))); return
                    }
                    chapters!.append(.init(title: title, page: page))
                }
            }
            run(args, result: { value in
                if let map = value as? [String: Any], let token = map["token"] as? String, let path = map["path"] as? String {
                    self.staged[token] = URL(fileURLWithPath: path)
                }
                result(value)
            }) { id, cancellation in
                let directory = FileManager.default.temporaryDirectory.appendingPathComponent("manjian-export-\(UUID().uuidString)", isDirectory: true)
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false,
                                                       attributes: [.posixPermissions: 0o700])
                let destination = directory.appendingPathComponent("edited.cbz")
                do {
                    let report = try CBZCopyWriter.write(source: URL(fileURLWithPath: path), destination: destination,
                        fields: fields, chapters: chapters, pageCount: count, cancelled: { cancellation.isCancelled })
                    return ["token": id, "path": destination.path, "sourceBytes": report.sourceBytes,
                            "outputBytes": report.outputBytes, "preservedPrefixBytes": report.preservedPrefixBytes]
                } catch { try? FileManager.default.removeItem(at: directory); throw error }
            }
            #else
            result(Self.failure(EditorialFileError.rejected("iPad 当前只提供库内编辑和 JSON 侧车导出。")))
            #endif
        case "stagePDF", "stageEPUB":
            #if os(macOS)
            let epub = call.method == "stageEPUB"
            let format = epub ? "epub" : "pdf"
            guard let path = args["source"] as? String,
                  let expected = args["sha256"] as? String, expected.count == 64,
                  staged.isEmpty, !exporting else {
                result(Self.failure(EditorialFileError.rejected("文件、摘要或导出状态无效。"))); return
            }
            let count = args["pageCount"] as? Int ?? 0
            let updates = (args["updates"] as? [String: FlutterStandardTypedData] ?? [:]).mapValues { $0.data }
            let chapters = args["chapters"] as? [[String: Any]]
            let fields = args["fields"] as? [String: Any] ?? [:]
            let validPDF = count > 0 && count <= 1_000_000 &&
                (args["chapters"] == nil || chapters != nil) && (chapters?.count ?? 0) <= 4096 &&
                (args["fields"] == nil || args["fields"] is [String: Any]) &&
                (chapters != nil || !fields.isEmpty)
            guard epub ? !updates.isEmpty : validPDF else {
                result(Self.failure(EditorialFileError.rejected("章节资料无效。"))); return
            }
            run(args, result: { value in
                if let map = value as? [String: Any], let token = map["token"] as? String, let path = map["path"] as? String {
                    self.staged[token] = URL(fileURLWithPath: path)
                }
                result(value)
            }) { id, cancellation in
                let source = URL(fileURLWithPath: path)
                guard try Self.digest(source, cancellation: cancellation) == expected else {
                    throw EditorialFileError.rejected("文件与本次审核的原件不一致。")
                }
                let directory = FileManager.default.temporaryDirectory.appendingPathComponent("manjian-export-\(UUID().uuidString)", isDirectory: true)
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false,
                                                       attributes: [.posixPermissions: 0o700])
                let destination = directory.appendingPathComponent("edited.\(format)")
                do {
                    let key: Set<URLResourceKey> = [.fileSizeKey]
                    let sourceSize = try source.resourceValues(forKeys: key).fileSize ?? 0
                    let preserved: UInt64
                    if epub {
                        preserved = try CBZCopyWriter.writeEPUB(source: source, destination: destination,
                            updates: updates, cancelled: { cancellation.isCancelled }).preservedPrefixBytes
                    } else {
                        let appended = try PDFCopyWriter.write(source: source, destination: destination, pageCount: count,
                            chapters: chapters, fields: fields, checkCancellation: cancellation.check)
                        preserved = appended ? UInt64(sourceSize) : 0
                    }
                    guard try Self.digest(source, cancellation: cancellation) == expected else {
                        throw EditorialFileError.rejected("核验期间原件变化，未导出。")
                    }
                    return ["token": id, "path": destination.path, "sourceBytes": sourceSize,
                            "outputBytes": try destination.resourceValues(forKeys: key).fileSize ?? 0,
                            "preservedPrefixBytes": preserved]
                } catch { try? FileManager.default.removeItem(at: directory); throw error }
            }
            #else
            result(FlutterMethodNotImplemented)
            #endif
        case "fileDigest":
            guard let path = args["path"] as? String else { result(FlutterMethodNotImplemented); return }
            run(args, result: result) { _, cancellation in
                try Self.digest(URL(fileURLWithPath: path), cancellation: cancellation)
            }
        case "discard":
            if let token = args["token"] as? String, staged[token] != nil {
                pendingDiscards.insert(token)
                if !exporting { flushDiscards() }
            }
            result(nil)
        case "publishCBZ":
            #if os(macOS)
            guard let token = args["token"] as? String, let source = staged[token], !exporting else {
                result(Self.failure(EditorialFileError.rejected("导出副本已失效。"))); return
            }
            atDestination(args, name: args["name"] as? String ?? "edited.cbz", extension: "cbz", result: { value in
                if let map = value as? [String: Any], let path = map["publishedPath"] as? String {
                    self.staged.removeValue(forKey: token)
                    self.queue.async { try? FileManager.default.removeItem(at: source.deletingLastPathComponent()) }
                    result(path)
                } else {
                    result(value)
                }
            }) { destination, cancellation in
                try CBZCopyWriter.publish(source: source, destination: destination,
                    cancelled: { cancellation.isCancelled })
                return ["publishedPath": destination.path]
            }
            #else
            result(FlutterMethodNotImplemented)
            #endif
        case "publishCBZPair", "publishPDFPair", "publishEPUBPair":
            #if os(macOS)
            let format = ["publishPDFPair": "pdf", "publishEPUBPair": "epub"][call.method] ?? "cbz"
            guard let token = args["token"] as? String, let source = staged[token],
                  source.pathExtension == format,
                  let folder = args["directory"] as? String, folder.hasPrefix("/"), !folder.contains("\0"),
                  let name = args["name"] as? String,
                  Self.safeName(name, fallback: "") == name,
                  name.lowercased().hasSuffix(".\(format)"), name.utf8.count <= 235,
                  let text = args["sidecar"] as? String, text.utf8.count <= 1024 * 1024 else {
                result(Self.failure(EditorialFileError.rejected("导出副本、文件名或侧车无效。"))); return
            }
            let directory = URL(fileURLWithPath: folder, isDirectory: true)
            let destination = directory.appendingPathComponent(name)
            run(args, result: { value in
                if let map = value as? [String: Any], let path = map["publishedPair"] as? String {
                    result(path)
                } else { result(value) }
            }) { _, cancellation in
                let data = Data(text.utf8)
                guard let sidecar = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                      sidecar["version"] as? Int == 1, sidecar["format"] as? String == format,
                      let hash = sidecar["sha256"] as? String,
                      hash == (try Self.digest(source, cancellation: cancellation)) else {
                    throw EditorialFileError.rejected("侧车与新文件的摘要不一致，未导出。")
                }
                try CBZCopyWriter.publishPair(source: source, destination: destination,
                    sidecar: data, cancelled: { cancellation.isCancelled })
                return ["publishedPair": destination.path]
            }
            #else
            result(FlutterMethodNotImplemented)
            #endif
        case "exportJSON":
            guard let text = args["text"] as? String, text.utf8.count <= 8 * 1024 * 1024,
                  !exporting, active == nil else { result(Self.failure(EditorialFileError.rejected("导出内容过大或另一任务尚未结束。"))); return }
            let name = Self.safeName(args["name"] as? String, fallback: "chapters.json")
            #if os(macOS)
            atDestination(args, name: name, extension: "json", result: { value in
                if let map = value as? [String: Any], let path = map["publishedPath"] as? String { result(path) }
                else { result(value) }
            }) { destination, cancellation in
                let directory = FileManager.default.temporaryDirectory.appendingPathComponent("manjian-json-\(UUID().uuidString)", isDirectory: true)
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false,
                                                       attributes: [.posixPermissions: 0o700])
                defer { try? FileManager.default.removeItem(at: directory) }
                let source = directory.appendingPathComponent("chapters.json")
                try Data(text.utf8).write(to: source, options: [.withoutOverwriting])
                try CBZCopyWriter.publish(source: source, destination: destination,
                    cancelled: { cancellation.isCancelled })
                return ["publishedPath": destination.path]
            }
            #else
            guard let presenter = Self.presenter() else { result(Self.failure(EditorialFileError.rejected("当前没有可用窗口。"))); return }
            guard let task = begin(args, result: result) else { return }
            exporting = true
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent("manjian-json-\(UUID().uuidString)", isDirectory: true)
            do {
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false,
                                                       attributes: [.posixPermissions: 0o700])
                let file = directory.appendingPathComponent(name)
                try Data(text.utf8).write(to: file, options: [.withoutOverwriting])
                let share = UIActivityViewController(activityItems: [file], applicationActivities: nil)
                share.popoverPresentationController?.sourceView = presenter.view
                share.popoverPresentationController?.sourceRect = CGRect(x: presenter.view.bounds.midX, y: presenter.view.bounds.midY, width: 1, height: 1)
                var finished = false
                let finish: (Bool, Error?) -> Void = { completed, error in
                    guard !finished else { return }; finished = true
                    try? FileManager.default.removeItem(at: directory)
                    self.exporting = false; self.active = nil; self.cancelPresentedUI = nil
                    self.flushDiscards()
                    if task.cancellation.isCancelled { result(Self.failure(EditorialFileError.cancelled)) }
                    else if let error = error { result(Self.failure(error)) }
                    else { result(completed ? "shared" : nil) }
                }
                share.completionWithItemsHandler = { _, completed, _, error in finish(completed, error) }
                cancelPresentedUI = { [weak share] in share?.dismiss(animated: true) { finish(false, nil) } }
                presenter.present(share, animated: true)
            } catch { self.exporting = false; self.active = nil; try? FileManager.default.removeItem(at: directory); result(Self.failure(error)) }
            #endif
        default: result(FlutterMethodNotImplemented)
        }
    }

    private func run(_ args: [String: Any], result: @escaping FlutterResult,
                     work: @escaping (String, EditorialCancellation) throws -> Any) {
        guard let task = begin(args, result: result) else { return }
        execute(task.id, cancellation: task.cancellation, result: result, work: work)
    }
    private func begin(_ args: [String: Any], result: @escaping FlutterResult)
        -> (id: String, cancellation: EditorialCancellation)? {
        guard let id = args["requestId"] as? String, !id.isEmpty, id.count <= 128 else {
            result(Self.failure(EditorialFileError.rejected("请求标识无效。"))); return nil
        }
        guard active == nil, !exporting else {
            result(FlutterError(code: "busy", message: "上一任务仍在释放资源，请稍后重试。", details: nil)); return nil
        }
        let cancellation = EditorialCancellation()
        active = (id, cancellation)
        return (id, cancellation)
    }
    private func execute(_ id: String, cancellation: EditorialCancellation,
                         result: @escaping FlutterResult,
                         work: @escaping (String, EditorialCancellation) throws -> Any) {
        queue.async {
            let outcome: Any
            do { try cancellation.check(); outcome = try work(id, cancellation) }
            catch { outcome = Self.failure(error) }
            DispatchQueue.main.async {
                self.active = nil
                // If a CBZ completed between cancellation and delivery, remove it
                // here; no caller can adopt a cancelled, untracked temporary file.
                if cancellation.isCancelled, (outcome as? [String: Any])?["publishedPair"] == nil {
                    if let map = outcome as? [String: Any], let path = map["path"] as? String {
                        try? FileManager.default.removeItem(at: URL(fileURLWithPath: path).deletingLastPathComponent())
                    }
                    if let map = outcome as? [String: Any], let path = map["publishedPath"] as? String {
                        try? FileManager.default.removeItem(at: URL(fileURLWithPath: path))
                    }
                    result(Self.failure(EditorialFileError.cancelled))
                } else { result(outcome) }
            }
        }
    }
    private static func failure(_ error: Error) -> FlutterError {
        let code: String
        switch error { case EditorialFileError.cancelled: code = "cancelled"; default: code = "editorial" }
        return FlutterError(code: code, message: error.localizedDescription, details: nil)
    }
    private static func digest(_ source: URL, cancellation: EditorialCancellation) throws -> String {
        let file = try FileHandle(forReadingFrom: source)
        defer { try? file.close() }
        var hash = SHA256()
        while let chunk = try file.read(upToCount: 512 * 1024), !chunk.isEmpty {
            try cancellation.check(); hash.update(data: chunk)
        }
        return hash.finalize().map { String(format: "%02x", $0) }.joined()
    }
    private func flushDiscards() {
        let files = pendingDiscards.compactMap { staged.removeValue(forKey: $0) }
        pendingDiscards.removeAll()
        queue.async { for file in files { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) } }
    }
    #if os(macOS)
    private func atDestination(_ args: [String: Any], name: String, extension ext: String,
                               result: @escaping FlutterResult,
                               work: @escaping (URL, EditorialCancellation) throws -> Any) {
        guard let task = begin(args, result: result) else { return }
        exporting = true
        chooseDestination(name: Self.safeName(name, fallback: "edited.\(ext)"), extension: ext,
                          title: args["panelTitle"] as? String) { destination in
            self.cancelPresentedUI = nil
            guard let destination = destination, !task.cancellation.isCancelled else {
                self.active = nil; self.exporting = false
                self.flushDiscards()
                result(task.cancellation.isCancelled ? Self.failure(EditorialFileError.cancelled) : nil)
                return
            }
            self.execute(task.id, cancellation: task.cancellation, result: { value in
                self.exporting = false; self.flushDiscards(); result(value)
            }) { _, cancellation in
                let access = destination.startAccessingSecurityScopedResource()
                defer { if access { destination.stopAccessingSecurityScopedResource() } }
                return try work(destination, cancellation)
            }
        }
    }
    private func chooseDestination(name: String, extension ext: String, title: String?,
                                   completion: @escaping (URL?) -> Void) {
        let panel = NSSavePanel()
        panel.title = title ?? "另存新副本（不会覆盖原文件）"
        panel.nameFieldStringValue = name
        panel.allowedFileTypes = [ext]
        panel.canCreateDirectories = true
        cancelPresentedUI = { [weak panel] in panel?.cancel(nil) }
        panel.begin { response in completion(response == .OK ? panel.url : nil) }
    }
    #else
    private static func presenter() -> UIViewController? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        var view = scenes.filter { $0.activationState == .foregroundActive }
            .flatMap(\.windows).first(where: \.isKeyWindow)?.rootViewController
        while let presented = view?.presentedViewController { view = presented }
        return view
    }
    #endif
    private static func safeName(_ proposed: String?, fallback: String) -> String {
        guard let name = proposed?.components(separatedBy: "/").last,
              !name.isEmpty, name != ".", name != "..", !name.contains("\0"),
              name.utf8.count <= 240 else { return fallback }
        return name
    }
}
