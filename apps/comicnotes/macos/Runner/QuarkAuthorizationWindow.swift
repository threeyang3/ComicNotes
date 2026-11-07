#if DEBUG
import Cocoa
import WebKit

/// A temporary, app-owned WebKit session opened after the user consents in the account form.
final class QuarkAuthorizationWindow: NSObject, NSWindowDelegate, WKNavigationDelegate {
  private static let driveURL = URL(string: "https://pan.quark.cn/list#/list/all")!
  private static let navigationHosts: Set<String> = [
    "pan.quark.cn", "uop.quark.cn", "su.quark.cn", "drive-pc.quark.cn", "drive.quark.cn",
  ]
  private static let sessionEndpoints = [
    ("pan.quark.cn", "/account/info"),
    ("drive-pc.quark.cn", "/1/clouddrive/file/sort"),
    ("drive-pc.quark.cn", "/1/clouddrive/file/search"),
    ("drive-pc.quark.cn", "/1/clouddrive/file/info"),
    ("drive-pc.quark.cn", "/1/clouddrive/file/download"),
    ("drive.quark.cn", "/1/clouddrive/file/download"),
    ("drive-pc.quark.cn", "/1/clouddrive/pdf/preview"),
    ("drive-pc.quark.cn", "/1/clouddrive/task"),
  ]
  private static let sessionSignals: Set<String> = ["__pus", "__puus"]
  private static let waitingText = "请在夸克网页内完成登录，漫笺会自动尝试核验。"
  private let window: NSWindow
  private let webView: WKWebView
  private let status = NSTextField(wrappingLabelWithString: waitingText)
  private let verifyButton = NSButton()
  private let confirmAccountManually: Bool
  private let verify: ([[String: Any]], @escaping (String?) -> Void) -> Void
  private var completion: ((Bool) -> Void)?
  private var automaticCheck: Task<Void, Never>?
  private var cookieStore: WKHTTPCookieStore { webView.configuration.websiteDataStore.httpCookieStore }

  init(confirmAccountManually: Bool,
       verify: @escaping ([[String: Any]], @escaping (String?) -> Void) -> Void,
       completion: @escaping (Bool) -> Void) {
    self.confirmAccountManually = confirmAccountManually
    self.verify = verify
    self.completion = completion
    let configuration = WKWebViewConfiguration()
    configuration.websiteDataStore = .nonPersistent()
    webView = WKWebView(frame: .zero, configuration: configuration)
    window = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: 900, height: 640),
      styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
    super.init()

    window.title = "夸克网盘登录 · 漫笺诊断版"
    window.minSize = NSSize(width: 620, height: 460)
    window.isReleasedWhenClosed = false
    window.delegate = self
    webView.navigationDelegate = self

    verifyButton.title = confirmAccountManually ? "确认账号一致并连接" : "已登录，立即核验"
    if confirmAccountManually {
      status.stringValue = "请先在网页内完成登录，核对账号后再确认。"
    }
    verifyButton.bezelStyle = .rounded
    verifyButton.target = self
    verifyButton.action = #selector(verifyManually)
    let cancel = NSButton(title: "取消", target: self, action: #selector(close))
    cancel.keyEquivalent = "\u{1b}"
    status.textColor = .secondaryLabelColor
    status.maximumNumberOfLines = 2
    verifyButton.setContentHuggingPriority(.defaultHigh, for: .horizontal)
    cancel.setContentHuggingPriority(.defaultHigh, for: .horizontal)
    let footer = NSStackView(views: [status, cancel, verifyButton])
    footer.orientation = .horizontal
    footer.alignment = .centerY
    footer.spacing = 12
    footer.edgeInsets = NSEdgeInsets(top: 12, left: 16, bottom: 12, right: 16)
    footer.distribution = .fill
    status.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    let content = NSView()
    webView.translatesAutoresizingMaskIntoConstraints = false
    footer.translatesAutoresizingMaskIntoConstraints = false
    content.addSubview(webView)
    content.addSubview(footer)
    NSLayoutConstraint.activate([
      webView.topAnchor.constraint(equalTo: content.topAnchor),
      webView.leadingAnchor.constraint(equalTo: content.leadingAnchor),
      webView.trailingAnchor.constraint(equalTo: content.trailingAnchor),
      webView.bottomAnchor.constraint(equalTo: footer.topAnchor),
      footer.leadingAnchor.constraint(equalTo: content.leadingAnchor),
      footer.trailingAnchor.constraint(equalTo: content.trailingAnchor),
      footer.bottomAnchor.constraint(equalTo: content.bottomAnchor),
    ])
    window.contentView = content
  }

  func show() {
    window.center()
    window.makeKeyAndOrderFront(nil)
    webView.load(URLRequest(url: Self.driveURL))
    if !confirmAccountManually { watchForSession() }
  }

  @objc func close() {
    window.close()
  }

  func windowWillClose(_ notification: Notification) {
    let finish = completion
    completion = nil
    automaticCheck?.cancel()
    automaticCheck = nil
    webView.stopLoading()
    finish?(false)
  }

  private var isOnDriveOrigin: Bool {
    Self.allowsNavigation(to: webView.url) && webView.url?.host == "pan.quark.cn"
  }

  private func watchForSession() {
    automaticCheck = Task { @MainActor [weak self] in
      // Login can finish within the same page. Only inspect the local store until
      // a session cookie appears, then ask the provider to verify it once.
      while !Task.isCancelled {
        do { try await Task.sleep(nanoseconds: 1_000_000_000) } catch { return }
        guard let self, self.completion != nil else { return }
        guard self.verifyButton.isEnabled, self.isOnDriveOrigin else { continue }
        let cookies = await self.cookieStore.allCookies()
        guard !Task.isCancelled, self.completion != nil else { return }
        guard self.verifyButton.isEnabled, self.isOnDriveOrigin else { continue }
        let scoped = Self.scopedCookies(cookies)
        guard Self.hasSessionSignal(scoped) else { continue }
        self.verifySession(scoped)
        return
      }
    }
  }

  @objc private func verifyManually() {
    guard completion != nil, verifyButton.isEnabled else { return }
    guard isOnDriveOrigin else {
      showVerificationFailure("请在夸克网盘页面完成登录后重试。")
      return
    }
    verifyButton.isEnabled = false
    status.stringValue = "正在核验夸克登录状态…"
    cookieStore.getAllCookies { [weak self] cookies in
      guard let self, self.completion != nil else { return }
      guard self.isOnDriveOrigin else {
        self.showVerificationFailure("请在夸克网盘页面完成登录后重试。")
        return
      }
      let scoped = Self.scopedCookies(cookies)
      guard !scoped.isEmpty else {
        self.showVerificationFailure("请先在网页内完成登录，再核验连接。")
        return
      }
      self.verifySession(scoped)
    }
  }

  private static func scopedCookies(_ cookies: [HTTPCookie]) -> [HTTPCookie] {
    let now = Date()
    return cookies.filter { cookie in
      guard !cookie.value.isEmpty, cookie.expiresDate.map({ $0 > now }) ?? true else { return false }
      let domain = cookie.domain.lowercased()
      let path = cookie.path
      return sessionEndpoints.contains { host, endpoint in
        let domainMatches = host == domain ||
          (domain.hasPrefix(".") && ("." + host).hasSuffix(domain))
        let pathMatches = endpoint == path || endpoint.hasPrefix(path.hasSuffix("/") ? path : path + "/")
        return domainMatches && pathMatches
      }
    }
  }

  private static func hasSessionSignal(_ cookies: [HTTPCookie]) -> Bool {
    cookies.contains { sessionSignals.contains($0.name) }
  }

  private func verifySession(_ cookies: [HTTPCookie]) {
    // A manual check before login must leave the automatic attempt available.
    if Self.hasSessionSignal(cookies) {
      automaticCheck?.cancel()
      automaticCheck = nil
    }
    verifyButton.isEnabled = false
    status.stringValue = "正在核验夸克登录状态…"
    let scoped = cookies.map { cookie -> [String: Any] in
      let expiresAt: Any = cookie.expiresDate.map {
        Int64($0.timeIntervalSince1970 * 1000)
      }.map { $0 as Any } ?? NSNull()
      return [
        "name": cookie.name, "value": cookie.value, "domain": cookie.domain,
        "path": cookie.path, "secure": cookie.isSecure, "expiresAt": expiresAt,
      ]
    }
    let knownSessionNames = Self.sessionSignals.union(["__uid", "__kps"])
    let sessionCount = cookies.filter { knownSessionNames.contains($0.name) }.count
    NSLog("Quark authorization WebKit scoped=\(scoped.count) recognizedSession=\(sessionCount)")
    verify(scoped) { [weak self] error in
      guard let self, let finish = self.completion else { return }
      if let error {
        self.showVerificationFailure(error)
        self.compareWebKitAccount()
        return
      }
      self.completion = nil
      self.close()
      finish(true)
    }
  }

  private func showVerificationFailure(_ message: String) {
    verifyButton.title = confirmAccountManually ? "确认账号一致并连接" : "重试核验"
    verifyButton.isEnabled = true
    status.stringValue = message
  }

  /// Compare the same read-only endpoint inside the signed-in WebKit session.
  /// The page body and identity stay in WebKit; Swift receives only a category.
  private func compareWebKitAccount() {
    guard isOnDriveOrigin else { return }
    webView.callAsyncJavaScript(
      """
      if (location.origin !== 'https://pan.quark.cn') return 'wrongOrigin';
      const controller = new AbortController();
      const timeout = setTimeout(() => controller.abort(), 5000);
      try {
        const response = await fetch('/account/info?fr=pc&platform=pc', {
          credentials: 'same-origin', redirect: 'error', cache: 'no-store',
          headers: {Accept: 'application/json'}, signal: controller.signal,
        });
        if (!response.ok) return 'responseStatus';
        const result = await response.json();
        if (result?.success === false) return 'rejected';
        if (result?.success !== true && result?.code !== 'OK') return 'invalidEnvelope';
        const data = result?.data;
        if (data === null || typeof data !== 'object' || Array.isArray(data)) {
          return 'invalidEnvelope';
        }
        if (Object.keys(data).length === 0) return 'emptyProfile';
        const hasId = value => (typeof value === 'string' && value.trim().length > 0) ||
          (Number.isSafeInteger(value) && value > 0);
        return hasId(data.uid) || hasId(data.user_id) ? 'hasKnownId' : 'missingKnownId';
      } catch (error) {
        return error instanceof SyntaxError ? 'unreadableResponse' : 'requestFailed';
      } finally {
        clearTimeout(timeout);
      }
      """, arguments: [:], in: nil, in: .defaultClient) { result in
        let categories: Set<String> = [
          "wrongOrigin", "responseStatus", "rejected", "invalidEnvelope", "emptyProfile",
          "hasKnownId", "missingKnownId", "unreadableResponse", "requestFailed",
        ]
        let value = (try? result.get()) as? String ?? ""
        let category = categories.contains(value) ? value : "unavailable"
        NSLog("Quark authorization WebKit account=\(category)")
      }
  }

  private static func allowsNavigation(to url: URL?) -> Bool {
    guard let url, url.scheme == "https", let host = url.host,
      url.user == nil, url.password == nil, url.port == nil || url.port == 443 else {
      return false
    }
    return navigationHosts.contains(host.lowercased())
  }

  func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
               decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
    if action.targetFrame?.isMainFrame == false, action.request.url?.absoluteString == "about:blank" {
      decisionHandler(.allow)
    } else if Self.allowsNavigation(to: action.request.url), !action.shouldPerformDownload {
      if action.targetFrame == nil {
        decisionHandler(.cancel)
        webView.load(action.request)
      } else {
        decisionHandler(.allow)
      }
    } else {
      decisionHandler(.cancel)
    }
  }

  func webView(_ webView: WKWebView, decidePolicyFor response: WKNavigationResponse,
               decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void) {
    let allowed = Self.allowsNavigation(to: response.response.url) ||
      (!response.isForMainFrame && response.response.url?.absoluteString == "about:blank")
    decisionHandler(allowed && response.canShowMIMEType ? .allow : .cancel)
  }

  func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!,
               withError error: Error) {
    guard (error as NSError).code != NSURLErrorCancelled else { return }
    status.stringValue = "暂时无法打开夸克登录页，请检查网络后重新打开。"
  }
}
#endif
