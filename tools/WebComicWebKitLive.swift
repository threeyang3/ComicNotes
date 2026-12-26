import AppKit
import CryptoKit
import WebKit

// Opt-in only. Time from starting a public page to obtaining the URL list.
// No screenshots, scrolls, saved cookies, or reader image downloads.
private typealias Row = [String: Any]

private enum Site: String, CaseIterable {
    case copyCn, copy, baozi
    var hosts: [String] {
        switch self {
        case .copyCn: return ["www.copy4000.com", "copy4000.com"]
        case .copy: return ["www.mangacopy.com", "mangacopy.com", "www.copy20.com", "copy20.com",
                            "www.2026copy.com", "2026copy.com"]
        case .baozi: return ["www.twmanga.com"]
        }
    }
    var book: String { self == .baozi ? "yuanzun-weitianchuanmei_q3py2w" : "yuekanshaonvyeqijun" }
    var work: String { "/comic/" + book }
    var chapters: [String] {
        if self == .baozi { return (1...3).map { "/comic/chapter/\(book)/0_\($0).html" } }
        return ["9b31c1ca", "9b31e8ee", "9b32113e"].map { work + "/chapter/\($0)-855d-11ea-a879-00163e0ca5bd" }
    }
    func accepts(_ page: URL) -> Bool {
        guard page.scheme == "https", let host = page.host, hosts.contains(host),
              page.user == nil, page.password == nil, page.port ?? 443 == 443 else { return false }
        return (self != .baozi && page.path == work) || chapters.contains(page.path)
    }

    func select(_ directory: Row) throws -> [String] {
        guard let groups = directory["groups"] as? [Row] else { throw Failure("Missing directory") }
        for group in groups {
            guard let links = group["links"] as? [[String]] else { continue }
            guard let i = links.firstIndex(where: { row in
                row.count == 2 && URL(string: row[0])?.path == chapters[0]
            }) else { continue }
            for direction in [1, -1] {
                let indices = [i, i + direction, i + 2 * direction]
                if !indices.allSatisfy(links.indices.contains) { continue }
                let triple = indices.map { links[$0] }
                if triple.enumerated().allSatisfy({ index, row in
                    row.count == 2 && row[1].contains(String(85 + index)) && URL(string: row[0])?.path == chapters[index]
                }) { return triple.map { $0[0] } }
            }
        }
        throw Failure("Cannot locate the three sample chapters in \(groups.count) groups")
    }
}

@MainActor
private final class Sample: NSObject, WKNavigationDelegate {
    let view: WKWebView
    let site: Site
    private var committed = false
    private var failed: String?
    private var active: WKNavigation?

    init(site: Site, rules: WKContentRuleList) throws {
        self.site = site
        view = try detachedView(rules: rules)
        super.init()
        view.navigationDelegate = self
    }

    func close() {
        view.stopLoading()
        view.navigationDelegate = nil
        view.configuration.userContentController.removeAllContentRuleLists()
    }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard action.targetFrame?.isMainFrame == true else { decisionHandler(.cancel); return }
        guard action.request.httpMethod == "GET", let url = action.request.url, site.accepts(url) else {
            failed = "Unexpected destination"
            decisionHandler(.cancel)
            return
        }
        decisionHandler(.allow)
    }

    func webView(_ webView: WKWebView, decidePolicyFor response: WKNavigationResponse,
                 decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void) {
        let status = (response.response as? HTTPURLResponse)?.statusCode ?? 0
        let allowed = status == 200 && response.response.expectedContentLength <= 4 * 1024 * 1024 &&
                      response.response.mimeType == "text/html"
        if !allowed { failed = "Unexpected main response HTTP \(status)" }
        decisionHandler(allowed ? .allow : .cancel)
    }

    func webView(_ webView: WKWebView, didReceive challenge: URLAuthenticationChallenge,
                 completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        let trust = challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust
        completionHandler(trust ? .performDefaultHandling : .cancelAuthenticationChallenge, nil)
    }

    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        if navigation === active { committed = true }
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        if navigation === active && failed == nil { failed = "Load failed \((error as NSError).code)" }
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        if navigation === active && failed == nil { failed = "Navigation failed \((error as NSError).code)" }
    }

    func read(_ address: String, script: String, probe: String, chapter: Bool) async throws -> (Row, Int) {
        guard let target = URL(string: address), site.accepts(target) else { throw Failure("Invalid sample") }
        defer { view.stopLoading() }
        try verifyDetached(view)
        committed = false
        failed = nil
        let start = ProcessInfo.processInfo.systemUptime
        func elapsed() -> Int { Int((ProcessInfo.processInfo.systemUptime - start) * 1000) }
        active = view.load(URLRequest(url: target, timeoutInterval: 20))
        var first = true
        var commitMs = 0
        while elapsed() < 20000 {
            if let error = failed { throw Failure(error) }
            if !committed {
                try await Task.sleep(nanoseconds: 10_000_000)
                continue
            }
            if first { commitMs = elapsed() }
            let raw = first
                ? try await view.callAsyncJavaScript(probe, contentWorld: .page)
                : try await view.evaluateJavaScript(script, contentWorld: .page)
            first = false
            try verifyDetached(view)
            if let error = failed { throw Failure(error) }
            if let text = raw as? String, let data = try JSONSerialization.jsonObject(with: Data(text.utf8)) as? Row,
               let page = data["url"] as? String, page == view.url?.absoluteString, view.url?.path == target.path {
                return (data, elapsed())
            }
            if elapsed() - commitMs > (chapter ? 15000 : 12000) { break }
            try await Task.sleep(nanoseconds: chapter ? 450_000_000 : 500_000_000)
        }
        throw Failure("No \(chapter ? "manifest" : "directory") after \(elapsed()) ms, commit \(commitMs) ms")
    }

    func measure(_ js: Scripts) async throws {
        let root = "https://" + site.hosts[0]
        let selected: [String]
        if site == .baozi {
            // Use the three published public links from the reader sample.
            // The directory requires additional access and is never requested.
            selected = site.chapters.map { root + $0 }
        } else {
            let (work, ms) = try await read(root + site.work, script: js.browse,
                                            probe: js.observe(js.browse), chapter: false)
            selected = try site.select(work)
            print("LIVE \(site.rawValue) directoryMs=\(ms) chapters=85,86,87")
        }
        let script = js.chapter(copy: site != .baozi)
        var seen = Set<String>()
        for (index, address) in selected.enumerated() {
            let (chapter, duration) = try await read(address, script: script,
                                                      probe: js.observe(script, chapter: true), chapter: true)
            guard let final = view.url, site.accepts(final), let images = chapter["images"] as? [String],
                  let first = images.first, let count = chapter["total"] as? Int, count >= images.count,
                  count <= 2000, Set(images).count == images.count,
                  images.allSatisfy({ link in
                      let cdn = site == .baozi ? "bzcdn.net" : "mangafunb.fun"
                      guard let url = URL(string: link), let host = url.host else { return false }
                      return url.scheme == "https" && url.user == nil && url.password == nil && url.port ?? 443 == 443 &&
                          link.utf16.count <= 8192 && !url.path.hasPrefix("/static/") &&
                          (host == cdn || host.hasSuffix("." + cdn))
                  }) else { throw Failure("Invalid chapter manifest") }
            try require(final.path == site.chapters[index], "Wrong chapter")
            let next = (chapter["next"] as? String).flatMap { URL(string: $0)?.path }
            let linked = index + 1 == selected.count ? "n/a" : String(next == site.chapters[index+1])
            let key = URL(string: first)?.path ?? first
            try require(seen.insert(key).inserted, "Repeated first page")
            let digest = SHA256.hash(data: Data(key.utf8)).prefix(8).map { String(format: "%02x", $0) }.joined()
            print("LIVE \(site.rawValue) chapter=\(index+1) manifestMs=\(duration) pages=\(images.count)/\(count) firstPathHash=\(digest) nextOK=\(linked)")
            if site == .baozi { try require(linked != "false", "Unexpected next chapter") }
        }
    }
}

@MainActor
func measureWebsites(_ store: WKContentRuleListStore, _ scripts: Scripts, filter: String) async throws {
    let sites = Site.allCases.filter { filter == "all" || filter == $0.rawValue ||
        (filter == "copies" && $0 != .baozi) }
    try require(!sites.isEmpty, "Unknown site")
    let policy = #"[{"trigger":{"url-filter":".*","resource-type":["image","font","media"]},"action":{"type":"block"}}]"#
    guard let rules = try await store.compileContentRuleList(forIdentifier: "manifest", encodedContentRuleList: policy)
    else { throw Failure("Missing content blocker") }
    var failed = false
    for site in sites {
        let sample = try Sample(site: site, rules: rules)
        defer { sample.close() }
        do { try await sample.measure(scripts) }
        catch {
            print("FAIL \(site.rawValue) \((error as? Failure)?.description ?? "WebKit error \((error as NSError).code)")")
            failed = true
        }
    }
    try require(!failed, "Incomplete website measurements")
}

// The opt-in Flutter harness drives the same, detached WebKit views over
// stdin. Each platform view has its own non-persistent data store. Run a
// single engine process so startup isn't charged on every chapter change.
private extension Sample {
    func navigate(to url: URL) async throws -> String {
        try require(site.accepts(url) && site.chapters.contains(url.path), "Invalid chapter")
        try verifyDetached(view)
        committed = false
        failed = nil
        active = view.load(URLRequest(url: url, timeoutInterval: 20))
        let start = ProcessInfo.processInfo.systemUptime
        while !committed && failed == nil && ProcessInfo.processInfo.systemUptime - start < 22 {
            try await Task.sleep(nanoseconds: 5_000_000)
        }
        guard committed, failed == nil, let page = view.url, site.accepts(page),
              page.path == url.path else { throw Failure(failed ?? "Missing chapter commit") }
        try verifyDetached(view)
        return page.absoluteString
    }
}

@MainActor
func readerBridge(_ store: WKContentRuleListStore) async throws {
    // Mirror the website reader: Baozi has complete AMP manifests. CopyManga
    // needs its actual image sizes for lazy display; don't block its requests.
    let policy = #"[{"trigger":{"url-filter":"^https://([^/]+\\.)?bzcdn\\.net/","resource-type":["image"]},"action":{"type":"block"}}]"#
    guard let rules = try await store.compileContentRuleList(forIdentifier: "reader", encodedContentRuleList: policy)
        else { throw Failure("Cannot install reader rules") }
    var views = [Int: Sample]()
    defer { for view in views.values { view.close() } }
    print("ready")
    fflush(stdout)
    while let line = await Task.detached(operation: { readLine() }).value {
        guard let request = try JSONSerialization.jsonObject(with: Data(line.utf8)) as? Row,
              let id = request["id"] as? Int, let op = request["op"] as? String else { throw Failure("Invalid message") }
        var result: Any?
        if op == "load", let address = request["url"] as? String, let url = URL(string: address),
           let site = Site.allCases.first(where: { $0.accepts(url) }) {
            if views[id] == nil {
                let sample = try Sample(site: site, rules: rules)
                views[id] = sample
                if let source = request["conceal"] as? String {
                    sample.view.configuration.userContentController.addUserScript(
                        WKUserScript(source: source, injectionTime: .atDocumentStart, forMainFrameOnly: true))
                }
            }
            result = try await views[id]?.navigate(to: url)
        } else if let sample = views[id] {
            try verifyDetached(sample.view)
            switch op {
            case "stop": sample.view.stopLoading()
            case "close": views.removeValue(forKey: id)?.close()
            case "probe":
                guard let body = request["script"] as? String else { throw Failure("Missing page script") }
                let args = request["arguments"] as? Row ?? [:]
                result = try await sample.view.callAsyncJavaScript(body, arguments: args, in: nil, contentWorld: .page)
                try verifyDetached(sample.view)
            default: throw Failure("Unknown command")
            }
        } else { throw Failure("Unknown view") }
        let bytes = try JSONSerialization.data(withJSONObject: [result ?? NSNull()])
        FileHandle.standardOutput.write(bytes + Data([10]))
    }
    try require(views.isEmpty, "Reader left WebKit views open")
}
