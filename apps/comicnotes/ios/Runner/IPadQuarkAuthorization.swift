import Flutter
import UIKit
import WebKit

/// Keeps one ephemeral login session alive while Dart verifies its identity.
/// The receiving iPad always obtains its own cookies; sync never supplies them.
final class IPadQuarkAuthorization: UINavigationController, WKNavigationDelegate,
  WKUIDelegate, WKHTTPCookieStoreObserver, UIAdaptivePresentationControllerDelegate {
  private let webView: WKWebView
  private let status = UILabel()
  private let confirmAccountManually: Bool
  private let verify: ([[String: Any]], @escaping (String?) -> Void) -> Void
  private var completion: ((Bool) -> Void)?
  private var verifyButton: UIBarButtonItem!
  private var timeout: Timer?
  private var automaticAttempted = false
  private var readingCookies = false
  private var cookieStore: WKHTTPCookieStore { webView.configuration.websiteDataStore.httpCookieStore }

  init(confirmAccountManually: Bool,
       verify: @escaping ([[String: Any]], @escaping (String?) -> Void) -> Void,
       completion: @escaping (Bool) -> Void) {
    self.confirmAccountManually = confirmAccountManually
    self.verify = verify
    self.completion = completion
    let configuration = WKWebViewConfiguration()
    configuration.websiteDataStore = .nonPersistent()
    configuration.defaultWebpagePreferences.preferredContentMode = .desktop
    webView = WKWebView(frame: .zero, configuration: configuration)
    super.init(nibName: nil, bundle: nil)
    modalPresentationStyle = .formSheet
    preferredContentSize = CGSize(width: 900, height: 700)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("Use init(confirmAccountManually:verify:completion:)") }

  override func viewDidLoad() {
    super.viewDidLoad()
    let page = UIViewController()
    page.view.backgroundColor = .systemBackground
    page.title = "登录夸克网盘"
    page.navigationItem.leftBarButtonItem = UIBarButtonItem(
      barButtonSystemItem: .cancel, target: self, action: #selector(cancel)
    )
    verifyButton = UIBarButtonItem(
      title: confirmAccountManually ? "确认账号并连接" : "已登录，核验连接",
      style: .done, target: self, action: #selector(verifyManually)
    )
    page.navigationItem.rightBarButtonItem = verifyButton
    setViewControllers([page], animated: false)
    webView.navigationDelegate = self
    webView.uiDelegate = self
    webView.allowsLinkPreview = false
    status.text = confirmAccountManually
      ? "请在网页内登录原来的夸克账号，核对后再确认。"
      : "请在夸克网页内完成登录，漫笺会自动尝试核验。"
    status.font = .preferredFont(forTextStyle: .footnote)
    status.adjustsFontForContentSizeCategory = true
    status.textColor = .secondaryLabel
    status.numberOfLines = 0
    webView.translatesAutoresizingMaskIntoConstraints = false
    status.translatesAutoresizingMaskIntoConstraints = false
    page.view.addSubview(webView)
    page.view.addSubview(status)
    let safe = page.view.safeAreaLayoutGuide
    NSLayoutConstraint.activate([
      webView.leadingAnchor.constraint(equalTo: safe.leadingAnchor),
      webView.trailingAnchor.constraint(equalTo: safe.trailingAnchor),
      webView.topAnchor.constraint(equalTo: safe.topAnchor),
      webView.bottomAnchor.constraint(equalTo: status.topAnchor, constant: -12),
      status.leadingAnchor.constraint(equalTo: safe.leadingAnchor, constant: 16),
      status.trailingAnchor.constraint(equalTo: safe.trailingAnchor, constant: -16),
      status.bottomAnchor.constraint(equalTo: safe.bottomAnchor, constant: -12),
    ])
    cookieStore.add(self)
    timeout = Timer.scheduledTimer(withTimeInterval: 600, repeats: false) { [weak self] _ in
      self?.finish(false)
    }
    webView.load(URLRequest(url: QuarkWebFlow.driveURL))
  }

  override func viewDidAppear(_ animated: Bool) {
    super.viewDidAppear(animated)
    presentationController?.delegate = self
  }

  @objc func cancel() { finish(false) }

  func presentationControllerDidDismiss(_ presentationController: UIPresentationController) {
    finish(false)
  }

  private func finish(_ verified: Bool) {
    guard let callback = completion else { return }
    completion = nil
    timeout?.invalidate()
    timeout = nil
    cookieStore.remove(self)
    webView.stopLoading()
    webView.navigationDelegate = nil
    webView.uiDelegate = nil
    // Notify Dart first, so dismissing a verification cannot save a late reply.
    callback(verified)
    if presentingViewController != nil { dismiss(animated: true) }
  }

  func cookiesDidChange(in cookieStore: WKHTTPCookieStore) { tryAutomaticVerification() }

  private func tryAutomaticVerification() {
    guard !confirmAccountManually, !automaticAttempted, !readingCookies,
      completion != nil, verifyButton.isEnabled,
      UIApplication.shared.applicationState == .active,
      QuarkWebFlow.isDriveOrigin(webView.url) else { return }
    readingCookies = true
    cookieStore.getAllCookies { [weak self] cookies in
      guard let self else { return }
      self.readingCookies = false
      guard self.completion != nil, self.verifyButton.isEnabled, !self.automaticAttempted,
        QuarkWebFlow.isDriveOrigin(self.webView.url) else { return }
      let scoped = QuarkWebFlow.scopedCookies(cookies)
      guard QuarkWebFlow.hasSessionSignal(scoped) else { return }
      self.automaticAttempted = true
      self.verifySession(scoped)
    }
  }

  @objc private func verifyManually() {
    guard completion != nil, verifyButton.isEnabled else { return }
    guard QuarkWebFlow.isDriveOrigin(webView.url) else {
      showFailure("请先在夸克网盘页面完成登录。")
      return
    }
    verifyButton.isEnabled = false
    status.text = "正在核验夸克登录状态…"
    cookieStore.getAllCookies { [weak self] cookies in
      guard let self, self.completion != nil else { return }
      guard QuarkWebFlow.isDriveOrigin(self.webView.url) else {
        self.showFailure("请在夸克网盘页面完成登录后重试。")
        return
      }
      let scoped = QuarkWebFlow.scopedCookies(cookies)
      guard !scoped.isEmpty else {
        self.showFailure("请先完成网页登录，再核验连接。")
        return
      }
      self.verifySession(scoped)
    }
  }

  private func verifySession(_ cookies: [HTTPCookie]) {
    verifyButton.isEnabled = false
    status.text = "正在核验夸克登录状态…"
    verify(QuarkWebFlow.cookiePayload(cookies)) { [weak self] error in
      guard let self, self.completion != nil else { return }
      if let error { self.showFailure(error) }
      else { self.finish(true) }
    }
  }

  private func showFailure(_ message: String) {
    verifyButton.isEnabled = true
    verifyButton.title = confirmAccountManually ? "确认账号并连接" : "重试核验"
    status.text = message
  }

  func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
               decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
    guard completion != nil, !action.shouldPerformDownload else {
      decisionHandler(.cancel); return
    }
    if action.targetFrame?.isMainFrame == false,
       action.request.url?.absoluteString == "about:blank" {
      decisionHandler(.allow)
    } else if QuarkWebFlow.allowsNavigation(to: action.request.url) {
      if action.targetFrame == nil {
        decisionHandler(.cancel)
        webView.load(action.request)
      } else { decisionHandler(.allow) }
    } else { decisionHandler(.cancel) }
  }

  func webView(_ webView: WKWebView, decidePolicyFor response: WKNavigationResponse,
               decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void) {
    let allowed = QuarkWebFlow.allowsNavigation(to: response.response.url) ||
      (!response.isForMainFrame && response.response.url?.absoluteString == "about:blank")
    decisionHandler(completion != nil && allowed && response.canShowMIMEType ? .allow : .cancel)
  }

  func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
               for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
    if completion != nil, action.targetFrame == nil, action.sourceFrame.isMainFrame,
       QuarkWebFlow.allowsNavigation(to: action.request.url) {
      webView.load(action.request)
    }
    return nil
  }

  func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
    tryAutomaticVerification()
  }

  func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!,
               withError error: Error) {
    if (error as NSError).code != NSURLErrorCancelled {
      showFailure("暂时无法打开夸克登录页，请检查网络后重新打开。")
    }
  }

  func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
    finish(false)
  }
}
