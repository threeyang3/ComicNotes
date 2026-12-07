import Foundation
import WebKit
#if os(macOS)
import Cocoa
import FlutterMacOS
#else
import UIKit
import Flutter
#endif

/// This factory registers a capability only. A WebKit process is created when
/// Flutter actually inserts an EPUB view, never during application startup.
final class ComicNotesEpubViewFactory: NSObject, FlutterPlatformViewFactory {
    private let messenger: FlutterBinaryMessenger

    init(messenger: FlutterBinaryMessenger) {
        self.messenger = messenger
        super.init()
    }

    #if os(macOS)
    func createArgsCodec() -> (FlutterMessageCodec & NSObjectProtocol)? {
        FlutterStandardMessageCodec.sharedInstance()
    }

    func create(withViewIdentifier viewId: Int64, arguments args: Any?) -> NSView {
        ComicNotesEpubSurface(viewId: viewId, args: args, messenger: messenger)
    }
    #else
    func createArgsCodec() -> FlutterMessageCodec & NSObjectProtocol {
        FlutterStandardMessageCodec.sharedInstance()
    }

    func create(withFrame frame: CGRect, viewIdentifier viewId: Int64, arguments args: Any?) -> FlutterPlatformView {
        ComicNotesEpubSurface(frame: frame, viewId: viewId, args: args, messenger: messenger)
    }
    #endif
}

#if os(macOS)
private final class ComicNotesEpubSurface: NSView {
    private let reader: ComicNotesEpubReader

    init(viewId: Int64, args: Any?, messenger: FlutterBinaryMessenger) {
        reader = ComicNotesEpubReader(viewId: viewId, args: args, messenger: messenger)
        super.init(frame: .zero)
        reader.webView.frame = bounds
        reader.webView.autoresizingMask = [.width, .height]
        addSubview(reader.webView)
    }

    required init?(coder: NSCoder) { nil }
    deinit {
        let reader = self.reader
        if Thread.isMainThread { reader.close() } else { DispatchQueue.main.async { reader.close() } }
    }
}
#else
private final class ComicNotesEpubSurface: NSObject, FlutterPlatformView {
    private let reader: ComicNotesEpubReader
    private let container: UIView

    init(frame: CGRect, viewId: Int64, args: Any?, messenger: FlutterBinaryMessenger) {
        reader = ComicNotesEpubReader(viewId: viewId, args: args, messenger: messenger)
        container = UIView(frame: frame)
        super.init()
        reader.webView.frame = container.bounds
        reader.webView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        container.addSubview(reader.webView)
    }

    func view() -> UIView { container }
    deinit {
        let reader = self.reader
        if Thread.isMainThread { reader.close() } else { DispatchQueue.main.async { reader.close() } }
    }
}
#endif

private final class EpubWeakScriptHandler: NSObject, WKScriptMessageHandler {
    weak var reader: ComicNotesEpubReader?

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        reader?.received(message)
    }
}

private final class EpubSchemeHandler: NSObject, WKURLSchemeHandler {
    weak var reader: ComicNotesEpubReader?
    private var tasks: [ObjectIdentifier: WKURLSchemeTask] = [:]
    private var stopped = false

    func webView(_ webView: WKWebView, start urlSchemeTask: WKURLSchemeTask) {
        guard !stopped, tasks.count < 96, let reader = reader,
              let url = urlSchemeTask.request.url, reader.permits(url),
              urlSchemeTask.request.httpMethod == nil || urlSchemeTask.request.httpMethod == "GET" else {
            urlSchemeTask.didFailWithError(NSError(domain: "comicnotes.epub", code: 1))
            return
        }
        let id = ObjectIdentifier(urlSchemeTask as AnyObject)
        tasks[id] = urlSchemeTask
        reader.resource(url) { [weak self] value in
            guard let self = self, !self.stopped, let task = self.tasks.removeValue(forKey: id) else { return }
            switch value {
            case .success(let resource):
                task.didReceive(URLResponse(url: url, mimeType: resource.mime, expectedContentLength: resource.data.count, textEncodingName: nil))
                task.didReceive(resource.data)
                task.didFinish()
            case .failure(let error):
                task.didFailWithError(error)
            }
        }
    }

    func webView(_ webView: WKWebView, stop urlSchemeTask: WKURLSchemeTask) {
        // Never call WKURLSchemeTask again after WebKit has stopped it. Archive
        // requests already underway may finish, but their results are discarded.
        tasks.removeValue(forKey: ObjectIdentifier(urlSchemeTask as AnyObject))
    }

    func close() {
        stopped = true
        tasks.removeAll()
        reader = nil
    }
}

private struct EpubNativeResource {
    let data: Data
    let mime: String
}

private final class ComicNotesEpubReader: NSObject, WKNavigationDelegate {
    let webView: WKWebView
    private let session: String
    private let channel: FlutterMethodChannel
    private let scheme: EpubSchemeHandler
    private let scriptHandler: EpubWeakScriptHandler
    private var configuration: [String: Any]?
    private var closed = false
    private var started = false
    private var ready = false
    private var pendingResources: [UUID: (Result<EpubNativeResource, Error>) -> Void] = [:]
    private var pendingCommands: [UUID: FlutterResult] = [:]

    init(viewId: Int64, args: Any?, messenger: FlutterBinaryMessenger) {
        let value = (args as? [String: Any])?["session"] as? String ?? ""
        session = value.range(of: "^[0-9a-f]{32}$", options: .regularExpression) == nil ? UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased() : value
        channel = FlutterMethodChannel(name: "comicnotes/epub-view/\(viewId)", binaryMessenger: messenger)
        scheme = EpubSchemeHandler()
        scriptHandler = EpubWeakScriptHandler()
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.preferences.javaScriptCanOpenWindowsAutomatically = false
        config.setURLSchemeHandler(scheme, forURLScheme: "manjian-epub")
        config.userContentController.add(scriptHandler, name: "epubReader")
        webView = WKWebView(frame: .zero, configuration: config)
        super.init()
        scheme.reader = self
        scriptHandler.reader = self
        webView.navigationDelegate = self
        #if os(iOS)
        webView.scrollView.bounces = false
        webView.isOpaque = false
        #endif
        channel.setMethodCallHandler { [weak self] call, result in
            guard let self = self else { result(FlutterError(code: "epub_closed", message: nil, details: nil)); return }
            self.handle(call, result: result)
        }
    }

    func permits(_ url: URL) -> Bool {
        let path = url.path
        let safePath = !path.contains("\\") &&
            !path.unicodeScalars.contains(where: { $0.value < 0x20 || $0.value == 0x7f }) &&
            !url.pathComponents.contains(where: { $0 == "." || $0 == ".." })
        return url.scheme == "manjian-epub" && url.host == session &&
            url.user == nil && url.password == nil && url.port == nil &&
            url.query == nil && url.fragment == nil &&
            safePath &&
            (path.hasPrefix("/book/") || path.hasPrefix("/reader/"))
    }

    private func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
        if call.method == "dispose" { close(); result(nil); return }
        guard !closed else { result(FlutterError(code: "epub_closed", message: nil, details: nil)); return }
        let args = call.arguments as? [String: Any] ?? [:]
        switch call.method {
        case "start":
            guard !started, let path = args["packagePath"] as? String,
                  !path.isEmpty, path.utf8.count <= 8192 else {
                result(FlutterError(code: "epub_invalid_start", message: "EPUB 阅读参数无效。", details: nil)); return
            }
            started = true
            configuration = args.merging(["origin": "manjian-epub://\(session)"]) { _, new in new }
            installResourcePolicy()
            result(nil)
        case "command":
            guard ready, let name = args["name"] as? String,
                  ["next", "previous", "display", "settings", "location", "highlight",
                   "removeHighlight", "clearHighlights", "clearSelection"].contains(name),
                  pendingCommands.count < 32 else { result(nil); return }
            let id = UUID()
            pendingCommands[id] = result
            webView.callAsyncJavaScript(
                "return await window.ManjianEpub.command(name, values);",
                arguments: ["name": name, "values": args["arguments"] ?? [:]], in: nil, in: .page
            ) { [weak self] response in
                guard let finish = self?.pendingCommands.removeValue(forKey: id) else { return }
                switch response {
                case .success(let value): finish(value is NSNull ? nil : value)
                case .failure: finish(FlutterError(code: "epub_command_failed", message: "EPUB 阅读操作未完成，请重试。", details: nil))
                }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 30) { [weak self] in
                self?.pendingCommands.removeValue(forKey: id)?(FlutterError(code: "epub_command_timeout", message: "EPUB 阅读操作超时，请重试。", details: nil))
            }
        default:
            result(FlutterMethodNotImplemented)
        }
    }

    /// Navigation delegates do not cover CSS, image or font fetches. Install a
    /// deny-by-default subresource policy before loading any publication data.
    private func installResourcePolicy() {
        // WebKit's URL filters do not support alternation.
        let rules = """
        [
          {"trigger":{"url-filter":".*"},"action":{"type":"block"}},
          {"trigger":{"url-filter":"^manjian-epub://[a-f0-9]+/"},"action":{"type":"ignore-previous-rules"}},
          {"trigger":{"url-filter":"^data:"},"action":{"type":"ignore-previous-rules"}},
          {"trigger":{"url-filter":"^blob:"},"action":{"type":"ignore-previous-rules"}},
          {"trigger":{"url-filter":"^about:"},"action":{"type":"ignore-previous-rules"}}
        ]
        """
        WKContentRuleListStore.default().compileContentRuleList(forIdentifier: "comicnotes-epub-local-v1", encodedContentRuleList: rules) { [weak self] policy, error in
            guard let self = self, !self.closed else { return }
            guard error == nil, let policy = policy else {
                self.fail("EPUB 本地资源保护未能初始化，请重新打开。"); return
            }
            self.webView.configuration.userContentController.add(policy)
            guard let url = URL(string: "manjian-epub://\(self.session)/reader/index.html") else { return }
            self.webView.load(URLRequest(url: url))
        }
    }

    func resource(_ url: URL, completion: @escaping (Result<EpubNativeResource, Error>) -> Void) {
        guard !closed, permits(url), pendingResources.count < 96 else {
            completion(.failure(NSError(domain: "comicnotes.epub", code: 2))); return
        }
        let id = UUID()
        pendingResources[id] = completion
        channel.invokeMethod("readResource", arguments: ["url": url.absoluteString]) { [weak self] value in
            guard let self = self, !self.closed,
                  let finish = self.pendingResources.removeValue(forKey: id) else { return }
            guard let map = value as? [String: Any],
                  let data = (map["bytes"] as? FlutterStandardTypedData)?.data,
                  let mime = map["mimeType"] as? String,
                  data.count <= 32 * 1024 * 1024, !mime.isEmpty, mime.count <= 128 else {
                finish(.failure(NSError(domain: "comicnotes.epub", code: 3))); return
            }
            finish(.success(EpubNativeResource(data: data, mime: mime)))
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 60) { [weak self] in
            self?.pendingResources.removeValue(forKey: id)?(.failure(NSError(domain: "comicnotes.epub", code: 4)))
        }
    }

    func received(_ message: WKScriptMessage) {
        guard !closed, message.frameInfo.isMainFrame, message.webView === webView,
              let page = message.frameInfo.request.url,
              page.scheme == "manjian-epub", page.port == nil,
              page.host == session, page.path == "/reader/index.html",
              let body = message.body as? [String: Any], let kind = body["kind"] as? String else { return }
        switch kind {
        case "boot":
            guard let config = configuration else { return }
            configuration = nil
            webView.callAsyncJavaScript(
                "return await window.ManjianEpub.open(config);",
                arguments: ["config": config], in: nil, in: .page
            ) { [weak self] result in
                guard let self = self, !self.closed else { return }
                if case .failure = result { self.fail("EPUB 内容无法显示，请检查文件或网络后重试。") }
            }
        case "resource":
            guard let requestId = body["id"] as? String, requestId.count <= 64,
                  let rawUrl = body["url"] as? String, rawUrl.count <= 16384,
                  let url = URL(string: rawUrl) else { return }
            resource(url) { [weak self] result in
                guard let self = self, !self.closed else { return }
                let payload: [String: Any]
                switch result {
                case .success(let value):
                    if let text = String(data: value.data, encoding: .utf8) {
                        payload = ["text": text, "mimeType": value.mime]
                    } else {
                        payload = ["base64": value.data.base64EncodedString(), "mimeType": value.mime]
                    }
                case .failure:
                    payload = ["error": "书籍资源读取失败，请检查文件或网络后重试。"]
                }
                self.webView.callAsyncJavaScript(
                    "window.ManjianEpub.resourceResponse(id, payload); return null;",
                    arguments: ["id": requestId, "payload": payload], in: nil, in: .page,
                    completionHandler: nil
                )
            }
        case "location":
            if let value = body["value"] as? [String: Any] { channel.invokeMethod("location", arguments: value) }
        case "selection":
            if body["value"] is NSNull {
                channel.invokeMethod("selection", arguments: nil)
            } else if let value = body["value"] as? [String: Any],
                      let text = value["text"] as? String, text.utf16.count <= 8192,
                      let cfi = value["cfi"] as? String, cfi.utf16.count <= 8192,
                      let href = value["href"] as? String, href.utf16.count <= 8192,
                      let prefix = value["prefix"] as? String, prefix.utf16.count <= 128,
                      let suffix = value["suffix"] as? String, suffix.utf16.count <= 128 {
                channel.invokeMethod("selection", arguments: value)
            }
        case "ready":
            ready = true
            channel.invokeMethod("ready", arguments: nil)
        case "error":
            fail("EPUB 页面显示失败，请检查文件或网络后重试。")
        default: break
        }
    }

    private func fail(_ message: String) {
        if !closed { channel.invokeMethod("error", arguments: message) }
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard !closed, let url = navigationAction.request.url else { decisionHandler(.cancel); return }
        // Chapter links are handled inside EPUB.js. Never open arbitrary network,
        // file or application URLs requested by an imported publication.
        let internalBlank = ["about:blank", "about:srcdoc"].contains(url.absoluteString)
        decisionHandler(permits(url) || internalBlank ? .allow : .cancel)
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        if (error as NSError).code != NSURLErrorCancelled { fail("EPUB 页面加载失败，请重试。") }
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        if (error as NSError).code != NSURLErrorCancelled { fail("EPUB 页面加载失败，请重试。") }
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        ready = false
        fail("系统已回收阅读页面，请退出后重新打开；阅读进度已保留。")
    }

    func close() {
        guard !closed else { return }
        closed = true
        ready = false
        // Break scheme/message ownership before stopping WebKit. No late Dart
        // response is allowed to touch a stopped WKURLSchemeTask or old view.
        scheme.close()
        scriptHandler.reader = nil
        webView.configuration.userContentController.removeScriptMessageHandler(forName: "epubReader")
        webView.configuration.userContentController.removeAllContentRuleLists()
        webView.navigationDelegate = nil
        webView.stopLoading()
        // Unload the document even if Flutter releases the platform-view state
        // lazily. This drops DOM, iframe timers and chapter images immediately.
        webView.loadHTMLString("<!doctype html><title></title>", baseURL: nil)
        webView.removeFromSuperview()
        channel.setMethodCallHandler(nil)
        configuration = nil
        pendingResources.removeAll()
        let commands = Array(pendingCommands.values)
        pendingCommands.removeAll()
        for finish in commands { finish(FlutterError(code: "epub_closed", message: nil, details: nil)) }
    }
}
