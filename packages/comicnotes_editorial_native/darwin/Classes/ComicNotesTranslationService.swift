import Foundation
#if os(macOS)
import AppKit
import FlutterMacOS
private typealias TranslationParentController = NSViewController
#elseif os(iOS)
import Flutter
import UIKit
private typealias TranslationParentController = UIViewController
#endif

// TranslationSession was added in the Xcode 16 SDK. The compiler guard also
// permits SDKs which only contain the older translationPresentation API.
#if canImport(Translation) && compiler(>=6.0)
import SwiftUI
import Translation
#endif

@MainActor
private protocol TranslationCancellable: AnyObject {
    var id: String { get }
    func cancel()
}

/// The channel is registered without probing languages, loading models, or
/// creating a native view. Each explicit operation owns a short-lived host in
/// the Flutter registrar's own window, never a process-wide key-window lookup.
@MainActor
final class ComicNotesTranslationService {
    private let parentController: () -> TranslationParentController?
    private var active: TranslationCancellable?

    private init(parentController: @escaping () -> TranslationParentController?) {
        self.parentController = parentController
    }

    nonisolated static func register(with registrar: FlutterPluginRegistrar) {
        Task { @MainActor in
            #if os(macOS)
            let messenger = registrar.messenger
            #else
            let messenger = registrar.messenger()
            #endif
            let channel = FlutterMethodChannel(name: "comicnotes/translation", binaryMessenger: messenger)
            let service = ComicNotesTranslationService(parentController: { [weak registrar] in
                registrar?.viewController
            })
            channel.setMethodCallHandler { call, result in
                Task { @MainActor in service.handle(call, result: result) }
            }
        }
    }

    private func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
        let args = call.arguments as? [String: Any] ?? [:]
        if call.method == "cancel" {
            if let id = args["requestId"] as? String, active?.id == id {
                active?.cancel()
            }
            result(nil)
            return
        }
        guard ["availability", "prepare", "translate"].contains(call.method) else {
            result(FlutterMethodNotImplemented)
            return
        }
        guard let source = args["sourceLanguage"] as? String,
              let target = args["targetLanguage"] as? String,
              Self.validLanguage(source), Self.validLanguage(target) else {
            result(Self.error("invalid_input", "系统翻译语言标识无效。"))
            return
        }

        #if canImport(Translation) && compiler(>=6.0)
        #if !targetEnvironment(simulator)
        if #available(macOS 15.0, iOS 18.0, *) {
            handleAvailable(call.method, args: args, source: source, target: target, result: result)
            return
        }
        #endif
        #endif
        let message = "系统翻译需要 macOS 15 或真实 iPad 的 iPadOS 18 及以上版本。"
        if call.method == "availability" {
            result(Self.availability(source, target, status: "unsupported", message: message))
        } else {
            result(Self.error("unsupported", message))
        }
    }

    #if canImport(Translation) && compiler(>=6.0)
    @available(macOS 15.0, iOS 18.0, *)
    private func handleAvailable(_ method: String, args: [String: Any], source: String,
                                 target: String, result: @escaping FlutterResult) {
        if method == "availability" {
            Task { @MainActor in
                let status = await LanguageAvailability().status(
                    from: Locale.Language(identifier: source), to: Locale.Language(identifier: target))
                result(Self.availability(source, target, status: Self.statusName(status),
                                         message: Self.statusMessage(status)))
            }
            return
        }
        guard active == nil else {
            result(Self.error("busy", "请先取消或完成当前系统翻译。"))
            return
        }
        guard let id = args["requestId"] as? String, Self.validId(id) else {
            result(Self.error("invalid_input", "系统翻译请求标识无效。"))
            return
        }
        var items: [(id: String, text: String)] = []
        if method == "translate" {
            guard let rows = args["items"] as? [[String: Any]], !rows.isEmpty, rows.count <= 128 else {
                result(Self.error("invalid_input", "系统翻译条目数量超出限制。"))
                return
            }
            var identifiers = Set<String>()
            var length = 0
            for row in rows {
                guard let key = row["id"] as? String, Self.validId(key),
                      identifiers.insert(key).inserted, let text = row["text"] as? String,
                      !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                      text.utf16.count <= 8192 else {
                    result(Self.error("invalid_input", "系统翻译条目重复或文字无效。"))
                    return
                }
                length += text.utf16.count
                guard length <= 32768 else {
                    result(Self.error("invalid_input", "系统翻译文字超出限制。"))
                    return
                }
                items.append((key, text))
            }
        }
        let operation = TranslationOperation(id: id, source: source, target: target, items: items,
                                             preparing: method == "prepare") { [weak self] value in
            if self?.active?.id == id { self?.active = nil }
            result(value)
        }
        active = operation
        operation.begin(parentController: parentController)
    }

    @available(macOS 15.0, iOS 18.0, *)
    private static func statusName(_ status: LanguageAvailability.Status) -> String {
        switch status {
        case .installed: return "installed"
        case .supported: return "supported"
        case .unsupported: return "unsupported"
        @unknown default: return "unsupported"
        }
    }

    @available(macOS 15.0, iOS 18.0, *)
    private static func statusMessage(_ status: LanguageAvailability.Status) -> String {
        switch status {
        case .installed: return "语言资源已就绪，在本机翻译。"
        case .supported: return "请先准备系统语言资源；下载由系统确认。"
        case .unsupported: return "此设备的系统翻译不支持所选语言组合。"
        @unknown default: return "暂时无法使用此系统翻译语言组合。"
        }
    }
    #endif

    private static func availability(_ source: String, _ target: String, status: String,
                                     message: String) -> [String: Any] {
        ["version": 1, "engine": "apple-translation", "sourceLanguage": source,
         "targetLanguage": target, "status": status, "message": message]
    }

    fileprivate static func error(_ code: String, _ message: String) -> FlutterError {
        FlutterError(code: code, message: message, details: nil)
    }

    private static func validId(_ value: String) -> Bool {
        !value.isEmpty && value.utf16.count <= 128 && !value.contains("\0")
    }

    private static func validLanguage(_ value: String) -> Bool {
        value.range(of: "^[A-Za-z]{2,3}(-[A-Za-z0-9]{2,8}){0,3}$", options: .regularExpression) != nil
    }
}

#if canImport(Translation) && compiler(>=6.0)
@available(macOS 15.0, iOS 18.0, *)
@MainActor
private final class TranslationOperation: ObservableObject, TranslationCancellable {
    let id: String
    private let source: String
    private let target: String
    private let items: [(id: String, text: String)]
    private let preparing: Bool
    private var completion: FlutterResult?
    private var availabilityTask: Task<Void, Never>?
    private var releaseHost: (() -> Void)?
    private var started = false
    @Published var configuration: TranslationSession.Configuration?

    init(id: String, source: String, target: String, items: [(id: String, text: String)],
         preparing: Bool, completion: @escaping FlutterResult) {
        self.id = id; self.source = source; self.target = target
        self.items = items; self.preparing = preparing; self.completion = completion
    }

    func begin(parentController: @escaping () -> TranslationParentController?) {
        availabilityTask = Task { @MainActor [weak self] in
            guard let self = self else { return }
            let status = await LanguageAvailability().status(
                from: Locale.Language(identifier: self.source),
                to: Locale.Language(identifier: self.target))
            guard self.completion != nil, !Task.isCancelled else { return }
            switch status {
            case .installed:
                if self.preparing { self.finish(self.envelope()); return }
            case .supported:
                if !self.preparing {
                    self.finish(ComicNotesTranslationService.error("resources_not_ready",
                        "请先准备系统翻译语言资源。"))
                    return
                }
            case .unsupported:
                self.finish(ComicNotesTranslationService.error("unsupported",
                    "此设备的系统翻译不支持所选语言组合。"))
                return
            @unknown default:
                self.finish(ComicNotesTranslationService.error("unsupported",
                    "暂时无法使用此系统翻译语言组合。"))
                return
            }
            guard let parent = parentController(), parent.view.window != nil else {
                self.finish(ComicNotesTranslationService.error("window_unavailable",
                    "当前阅读窗口已关闭，请重新打开翻译面板。"))
                return
            }
            self.attach(to: parent)
        }
    }

    private func attach(to parent: TranslationParentController) {
        // A real, attached one-point host lets the system present its resource
        // permission sheet, without covering the Flutter reader or taking input.
        let content = TranslationHostView(operation: self)
        #if os(macOS)
        let host = NSHostingView(rootView: content)
        host.frame = NSRect(x: parent.view.bounds.midX, y: parent.view.bounds.midY, width: 1, height: 1)
        parent.view.addSubview(host)
        let observer = NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification,
            object: parent.view.window, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.cancel() }
            }
        releaseHost = {
            NotificationCenter.default.removeObserver(observer)
            host.removeFromSuperview()
        }
        #else
        let host = UIHostingController(rootView: content)
        host.view.backgroundColor = .clear
        host.view.isUserInteractionEnabled = false
        host.view.frame = CGRect(x: parent.view.bounds.midX, y: parent.view.bounds.midY, width: 1, height: 1)
        parent.addChild(host)
        parent.view.addSubview(host.view)
        host.didMove(toParent: parent)
        let observer = NotificationCenter.default.addObserver(forName: UIScene.didDisconnectNotification,
            object: parent.view.window?.windowScene, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.cancel() }
            }
        releaseHost = {
            NotificationCenter.default.removeObserver(observer)
            host.willMove(toParent: nil)
            host.view.removeFromSuperview()
            host.removeFromParent()
        }
        #endif
        configuration = .init(source: Locale.Language(identifier: source),
                              target: Locale.Language(identifier: target))
    }

    func run(using session: TranslationSession) async {
        guard completion != nil, !started else { return }
        started = true
        do {
            try Task.checkCancellation()
            if preparing {
                try await session.prepareTranslation()
                try Task.checkCancellation()
                finish(envelope())
                return
            }
            let requests = items.map {
                TranslationSession.Request(sourceText: $0.text, clientIdentifier: $0.id)
            }
            let responses = try await session.translations(from: requests)
            try Task.checkCancellation()
            guard completion != nil else { return }
            let expected = Set(items.map { $0.id })
            var seen = Set<String>()
            var output: [[String: String]] = []
            var length = 0
            for response in responses {
                guard let key = response.clientIdentifier, expected.contains(key),
                      seen.insert(key).inserted,
                      !response.targetText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                      response.targetText.utf16.count <= 32768 else {
                    finish(ComicNotesTranslationService.error("invalid_response", "系统翻译条目缺失或格式无效。"))
                    return
                }
                length += response.targetText.utf16.count
                guard length <= 131072 else {
                    finish(ComicNotesTranslationService.error("invalid_response", "系统译文超出限制。"))
                    return
                }
                output.append(["id": key, "text": response.targetText])
            }
            guard seen == expected else {
                finish(ComicNotesTranslationService.error("invalid_response", "系统翻译未返回所有条目。"))
                return
            }
            var value = envelope()
            value["items"] = output
            finish(value)
        } catch is CancellationError {
            cancel()
        } catch {
            // Do not forward system diagnostics containing source text to logs
            // or Dart exception reports. The reader retains the editable OCR.
            finish(ComicNotesTranslationService.error("translation_failed",
                "系统翻译未完成。请检查语言资源后重试；下载提示可重新打开。"))
        }
    }

    func cancel() {
        finish(ComicNotesTranslationService.error("cancelled", "系统翻译已取消。"))
    }

    private func envelope() -> [String: Any] {
        ["version": 1, "engine": "apple-translation", "requestId": id,
         "sourceLanguage": source, "targetLanguage": target]
    }

    private func finish(_ value: Any) {
        guard let callback = completion else { return }
        completion = nil
        availabilityTask?.cancel()
        availabilityTask = nil
        configuration = nil
        let release = releaseHost
        releaseHost = nil
        release?()
        callback(value)
    }
}

@available(macOS 15.0, iOS 18.0, *)
@MainActor
private struct TranslationHostView: View {
    @ObservedObject var operation: TranslationOperation

    var body: some View {
        Color.clear
            .frame(width: 1, height: 1)
            .accessibilityHidden(true)
            .translationTask(operation.configuration) { session in
                await operation.run(using: session)
            }
            .onDisappear {
                // Avoid publishing ObservableObject changes during SwiftUI's
                // view removal pass. The operation still rejects late replies.
                Task { @MainActor in operation.cancel() }
            }
    }
}
#endif
