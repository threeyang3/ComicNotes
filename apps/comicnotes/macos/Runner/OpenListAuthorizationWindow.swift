import AppKit
import FlutterMacOS
import WebKit

final class OpenListAuthorizationWindow: NSObject, NSWindowDelegate, WKNavigationDelegate,
  WKUIDelegate, WKScriptMessageHandler {
  let sessionId: String
  private let flow: OpenListWebFlow
  private let panel: NSPanel
  private let webView: WKWebView
  private var completion: FlutterResult?
  private var deadline: Timer?

  init(sessionId: String, flow: OpenListWebFlow, completion: @escaping FlutterResult) {
    self.sessionId = sessionId
    self.flow = flow
    self.completion = completion
    let frame = NSRect(x: 0, y: 0, width: 720, height: 640)
    panel = NSPanel(contentRect: frame, styleMask: [.titled, .closable, .resizable],
      backing: .buffered, defer: false)
    let configuration = WKWebViewConfiguration()
    configuration.websiteDataStore = .nonPersistent()
    configuration.userContentController.addUserScript(WKUserScript(
      source: OpenListWebFlow.captureScript, injectionTime: .atDocumentStart,
      forMainFrameOnly: true, in: .defaultClient))
    webView = WKWebView(frame: frame, configuration: configuration)
    super.init()
    panel.title = flow.title
    panel.isReleasedWhenClosed = false
    panel.level = .floating
    panel.contentView = webView
    panel.delegate = self
    webView.navigationDelegate = self
    webView.uiDelegate = self
  }

  func show() {
    webView.configuration.userContentController.add(
      self, contentWorld: .defaultClient, name: OpenListWebFlow.callbackMessage)
    deadline = Timer.scheduledTimer(withTimeInterval: 300, repeats: false) { [weak self] _ in
      self?.fail("timeout")
    }
    panel.center()
    panel.makeKeyAndOrderFront(nil)
    webView.load(URLRequest(url: flow.startURL, cachePolicy: .reloadIgnoringLocalCacheData))
  }

  func cancel() { finish(nil) }

  func windowWillClose(_ notification: Notification) {
    finish(nil, closeWindow: false)
  }

  func userContentController(_ userContentController: WKUserContentController,
    didReceive message: WKScriptMessage) {
    let origin = message.frameInfo.securityOrigin
    guard completion != nil, message.frameInfo.isMainFrame,
      origin.protocol == "https", origin.host == "api.oplist.org",
      let raw = message.body as? String, let url = URL(string: raw) else { return }
    handle(flow.decide(url, isMainFrame: true))
  }

  func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
    decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
    guard completion != nil, let url = action.request.url else { decisionHandler(.cancel); return }
    // The UI delegate routes top-level pop-ups through this view's policy.
    guard let target = action.targetFrame else {
      decisionHandler(action.sourceFrame.isMainFrame ? .allow : .cancel)
      return
    }
    let decision = flow.decide(url, isMainFrame: target.isMainFrame)
    guard decision == .allow else {
      decisionHandler(.cancel)
      handle(decision)
      return
    }
    decisionHandler(.allow)
  }

  func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
    for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
    if completion != nil, action.targetFrame == nil, action.sourceFrame.isMainFrame {
      webView.load(action.request)
    }
    return nil
  }

  func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
    guard let url = webView.url, completion != nil, url.host == flow.startURL.host else { return }
    if url.fragment != nil {
      handle(flow.decide(url, isMainFrame: true))
      return
    }
    guard url == flow.startURL else { fail(flow.navigationErrorCode); return }
    webView.evaluateJavaScript("document.body?.textContent", in: nil, in: .defaultClient) { [weak self] result in
      guard let self, self.completion != nil, self.webView.url == self.flow.startURL else { return }
      guard case .success(let value) = result, let body = value as? String,
        let login = self.flow.loginURL(from: body) else {
        self.fail(self.flow.navigationErrorCode)
        return
      }
      self.webView.load(URLRequest(url: login, cachePolicy: .reloadIgnoringLocalCacheData))
    }
  }

  func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!,
    withError error: Error) {
    navigationFailed(error)
  }

  func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
    navigationFailed(error)
  }

  private func navigationFailed(_ error: Error) {
    if let code = flow.navigationErrorCode(for: error) { fail(code) }
  }

  func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { fail(flow.navigationErrorCode) }

  private func handle(_ decision: OpenListWebFlow.Decision) {
    switch decision {
    case .complete(let callback): finish(callback)
    case .fail: fail("callback_invalid")
    case .denied: fail("denied")
    case .allow, .cancel: break
    }
  }

  private func fail(_ code: String) {
    finish(FlutterError(code: code, message: nil, details: nil))
  }

  private func finish(_ response: Any?, closeWindow: Bool = true) {
    guard let completion else { return }
    self.completion = nil
    deadline?.invalidate()
    deadline = nil
    webView.configuration.userContentController.removeScriptMessageHandler(
      forName: OpenListWebFlow.callbackMessage, contentWorld: .defaultClient)
    webView.stopLoading()
    webView.navigationDelegate = nil
    webView.uiDelegate = nil
    if closeWindow { panel.close() }
    completion(response)
  }
}
