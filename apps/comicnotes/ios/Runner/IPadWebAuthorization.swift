import Flutter
import UIKit
import WebKit

/// The relay requires the same ephemeral cookie jar for its start and callback.
final class IPadWebAuthorization: UINavigationController, WKNavigationDelegate, WKUIDelegate,
  WKScriptMessageHandler {
  let sessionID: String
  private let flow: OpenListWebFlow
  private var completion: FlutterResult?
  private let webView: WKWebView
  private let loading = UIActivityIndicatorView(style: .large)
  private var timeout: Timer?

  init(sessionID: String, flow: OpenListWebFlow, completion: @escaping FlutterResult) {
    self.sessionID = sessionID
    self.flow = flow
    self.completion = completion
    let config = WKWebViewConfiguration()
    config.websiteDataStore = .nonPersistent()
    config.defaultWebpagePreferences.preferredContentMode = .mobile
    config.userContentController.addUserScript(WKUserScript(
      source: OpenListWebFlow.captureScript, injectionTime: .atDocumentStart,
      forMainFrameOnly: true, in: .defaultClient
    ))
    webView = WKWebView(frame: .zero, configuration: config)
    super.init(nibName: nil, bundle: nil)
    modalPresentationStyle = .fullScreen
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("Use init(sessionID:flow:completion:)") }

  override func viewDidLoad() {
    super.viewDidLoad()
    let page = UIViewController()
    page.view.backgroundColor = .systemBackground
    page.title = flow.title
    page.navigationItem.leftBarButtonItem = UIBarButtonItem(
      barButtonSystemItem: .cancel, target: self, action: #selector(cancel)
    )
    setViewControllers([page], animated: false)
    webView.navigationDelegate = self
    webView.uiDelegate = self
    webView.configuration.userContentController.add(
      self, contentWorld: .defaultClient, name: OpenListWebFlow.callbackMessage
    )
    webView.isHidden = true
    webView.translatesAutoresizingMaskIntoConstraints = false
    loading.translatesAutoresizingMaskIntoConstraints = false
    page.view.addSubview(webView)
    page.view.addSubview(loading)
    let safe = page.view.safeAreaLayoutGuide
    NSLayoutConstraint.activate([
      webView.leadingAnchor.constraint(equalTo: safe.leadingAnchor),
      webView.trailingAnchor.constraint(equalTo: safe.trailingAnchor),
      webView.topAnchor.constraint(equalTo: safe.topAnchor),
      webView.bottomAnchor.constraint(equalTo: safe.bottomAnchor),
      loading.centerXAnchor.constraint(equalTo: safe.centerXAnchor),
      loading.centerYAnchor.constraint(equalTo: safe.centerYAnchor),
    ])
    loading.startAnimating()
    timeout = Timer.scheduledTimer(withTimeInterval: 300, repeats: false) { [weak self] _ in
      self?.fail("timeout")
    }
    webView.load(URLRequest(url: flow.startURL, cachePolicy: .reloadIgnoringLocalCacheData))
  }

  @objc func cancel() { finish(nil) }

  private func fail(_ code: String? = nil) {
    finish(FlutterError(code: code ?? flow.navigationErrorCode, message: nil, details: nil))
  }

  private func finish(_ result: Any?) {
    guard let callback = completion else { return }
    completion = nil
    timeout?.invalidate()
    timeout = nil
    webView.configuration.userContentController.removeScriptMessageHandler(
      forName: OpenListWebFlow.callbackMessage, contentWorld: .defaultClient
    )
    webView.stopLoading()
    webView.navigationDelegate = nil
    webView.uiDelegate = nil
    if presentingViewController != nil {
      dismiss(animated: true) { callback(result) }
    } else {
      callback(result)
    }
  }

  func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
               decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
    guard completion != nil, let url = action.request.url else { decisionHandler(.cancel); return }
    // A top-level pop-up is loaded into this session's view by the UI delegate.
    guard let target = action.targetFrame else {
      decisionHandler(action.sourceFrame.isMainFrame ? .allow : .cancel)
      return
    }
    switch flow.decide(url, isMainFrame: target.isMainFrame) {
    case .allow: decisionHandler(.allow)
    case .cancel: decisionHandler(.cancel)
    case .fail:
      decisionHandler(.cancel)
      fail("callback_invalid")
    case .denied:
      decisionHandler(.cancel)
      fail("denied")
    case .complete(let callback):
      decisionHandler(.cancel)
      finish(callback)
    }
  }

  func userContentController(_ userContentController: WKUserContentController,
    didReceive message: WKScriptMessage) {
    let origin = message.frameInfo.securityOrigin
    guard completion != nil, message.frameInfo.isMainFrame,
      origin.protocol == "https", origin.host == "api.oplist.org",
      let raw = message.body as? String, let url = URL(string: raw) else { return }
    switch flow.decide(url, isMainFrame: true) {
    case .complete(let callback): finish(callback)
    case .fail: fail("callback_invalid")
    case .denied: fail("denied")
    case .allow, .cancel: break
    }
  }

  func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
               for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
    if completion != nil, action.targetFrame == nil, action.sourceFrame.isMainFrame {
      webView.load(action.request)
    }
    return nil
  }

  func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
    guard completion != nil, let host = webView.url?.host else { return }
    let relay = host == flow.startURL.host
    webView.isHidden = relay
    if relay { loading.startAnimating() }
    else { loading.stopAnimating() }
    topViewController?.title = relay ? flow.title : host
  }

  func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
    guard completion != nil, let url = webView.url, url.host == flow.startURL.host else { return }
    if url.fragment != nil, case .complete(let callback) = flow.decide(url, isMainFrame: true) {
      finish(callback)
      return
    }
    guard url == flow.startURL else { fail(); return }
    webView.evaluateJavaScript("document.body?.textContent", in: nil, in: .defaultClient) { [weak self, weak webView] result in
      guard let self, let webView, self.completion != nil, webView.url == self.flow.startURL else { return }
      guard case .success(let value) = result, let body = value as? String,
            let url = self.flow.loginURL(from: body) else {
        self.fail()
        return
      }
      webView.load(URLRequest(url: url))
    }
  }

  func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
    failNavigation(error)
  }

  func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
    failNavigation(error)
  }

  func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { fail() }

  private func failNavigation(_ error: Error) {
    if let code = flow.navigationErrorCode(for: error) { fail(code) }
  }
}
