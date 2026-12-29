import Cocoa
import WebKit

/// A temporary, app-owned WebKit session opened after the user consents in the account form.
final class QuarkAuthorizationWindow: NSObject, NSWindowDelegate, WKNavigationDelegate,
  WKHTTPCookieStoreObserver {
  private static var waitingText: String {
    ManjianLocale.text("请在夸克网页内完成登录，漫笺会自动尝试核验。", "Quark ウェブページでログインしてください。漫箋が自動的に認証を確認します。")
  }
  private let window: NSWindow
  private let webView: WKWebView
  private let status = NSTextField(wrappingLabelWithString: QuarkAuthorizationWindow.waitingText)
  private let verifyButton = NSButton()
  private let confirmAccountManually: Bool
  private let verify: ([[String: Any]], @escaping (String?) -> Void) -> Void
  private var completion: ((Bool) -> Void)?
  private var automaticAttempted = false
  private var readingCookies = false
  private var timeout: Timer?
  private var glassButtons: ManjianGlassButtons?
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

    window.title = ManjianLocale.text("登录夸克网盘", "Quark Drive にログイン")
    window.minSize = NSSize(width: 620, height: 460)
    window.isReleasedWhenClosed = false
    window.delegate = self
    webView.navigationDelegate = self

    verifyButton.title = confirmAccountManually
      ? ManjianLocale.text("确认账号一致并连接", "アカウントを確認して接続")
      : ManjianLocale.text("已登录，立即核验", "ログイン済み・確認")
    if confirmAccountManually {
      status.stringValue = ManjianLocale.text("请先在网页内完成登录，核对账号后再确认。", "ページ内でログインし、アカウントを確認してから確定してください。")
    }
    verifyButton.bezelStyle = .rounded
    verifyButton.target = self
    verifyButton.action = #selector(verifyManually)
    let cancel = NSButton(title: ManjianLocale.text("取消", "キャンセル"), target: self, action: #selector(close))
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
    glassButtons = ManjianGlassButtons([cancel, verifyButton])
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
    cookieStore.add(self)
    timeout = Timer.scheduledTimer(withTimeInterval: 600, repeats: false) { [weak self] _ in
      self?.close()
    }
    webView.load(URLRequest(url: QuarkWebFlow.driveURL))
  }

  @objc func close() {
    window.close()
  }

  func windowWillClose(_ notification: Notification) {
    let finish = completion
    completion = nil
    timeout?.invalidate()
    timeout = nil
    cookieStore.remove(self)
    webView.stopLoading()
    webView.navigationDelegate = nil
    finish?(false)
  }

  private var isOnDriveOrigin: Bool {
    QuarkWebFlow.isDriveOrigin(webView.url)
  }

  func cookiesDidChange(in cookieStore: WKHTTPCookieStore) { tryAutomaticVerification() }

  private func tryAutomaticVerification() {
    guard !confirmAccountManually, !automaticAttempted, !readingCookies,
      completion != nil, verifyButton.isEnabled, isOnDriveOrigin else { return }
    readingCookies = true
    cookieStore.getAllCookies { [weak self] cookies in
      guard let self else { return }
      self.readingCookies = false
      guard self.completion != nil, self.verifyButton.isEnabled,
        !self.automaticAttempted, self.isOnDriveOrigin else { return }
      let scoped = QuarkWebFlow.scopedCookies(cookies)
      guard QuarkWebFlow.hasSessionSignal(scoped) else { return }
      self.automaticAttempted = true
      self.verifySession(scoped)
    }
  }

  @objc private func verifyManually() {
    guard completion != nil, verifyButton.isEnabled else { return }
    guard isOnDriveOrigin else {
      showVerificationFailure(ManjianLocale.text("请在夸克网盘页面完成登录后重试。", "Quark Drive のページでログインしてからやり直してください。"))
      return
    }
    verifyButton.isEnabled = false
    status.stringValue = ManjianLocale.text("正在核验夸克登录状态…", "Quark のログイン状態を確認しています…")
    cookieStore.getAllCookies { [weak self] cookies in
      guard let self, self.completion != nil else { return }
      guard self.isOnDriveOrigin else {
        self.showVerificationFailure(ManjianLocale.text("请在夸克网盘页面完成登录后重试。", "Quark Drive のページでログインしてからやり直してください。"))
        return
      }
      let scoped = QuarkWebFlow.scopedCookies(cookies)
      guard !scoped.isEmpty else {
        self.showVerificationFailure(ManjianLocale.text("请先在网页内完成登录，再核验连接。", "先にページ内でログインしてから接続を確認してください。"))
        return
      }
      self.verifySession(scoped)
    }
  }

  private func verifySession(_ cookies: [HTTPCookie]) {
    // A manual check before login must leave the automatic attempt available.
    if QuarkWebFlow.hasSessionSignal(cookies) { automaticAttempted = true }
    verifyButton.isEnabled = false
    status.stringValue = ManjianLocale.text("正在核验夸克登录状态…", "Quark のログイン状態を確認しています…")
    verify(QuarkWebFlow.cookiePayload(cookies)) { [weak self] error in
      guard let self, let finish = self.completion else { return }
      if let error {
        self.showVerificationFailure(error)
        #if DEBUG
        self.compareWebKitAccount()
        #endif
        return
      }
      self.completion = nil
      self.close()
      finish(true)
    }
  }

  private func showVerificationFailure(_ message: String) {
    verifyButton.title = confirmAccountManually
      ? ManjianLocale.text("确认账号一致并连接", "アカウントを確認して接続")
      : ManjianLocale.text("重试核验", "再確認")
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

  func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
               decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
    if action.targetFrame?.isMainFrame == false, action.request.url?.absoluteString == "about:blank" {
      decisionHandler(.allow)
    } else if QuarkWebFlow.allowsNavigation(to: action.request.url), !action.shouldPerformDownload {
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
    let allowed = QuarkWebFlow.allowsNavigation(to: response.response.url) ||
      (!response.isForMainFrame && response.response.url?.absoluteString == "about:blank")
    decisionHandler(allowed && response.canShowMIMEType ? .allow : .cancel)
  }

  func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!,
               withError error: Error) {
    guard (error as NSError).code != NSURLErrorCancelled else { return }
    status.stringValue = ManjianLocale.text("暂时无法打开夸克登录页，请检查网络后重新打开。", "Quark ログインページを開けません。ネットワークを確認してやり直してください。")
  }

  func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
    tryAutomaticVerification()
  }
}
