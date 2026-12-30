import Foundation

/// Checks the navigation of one app-initiated, ephemeral APIPages session.
/// The provider returns to APIPages before the fragment containing credentials.
final class OpenListWebFlow {
  static let callbackMessage = "manjianOpenListResult"
  static let captureScript = """
    if (window.top === window && location.origin === 'https://api.oplist.org' &&
        location.pathname === '/' && location.hash.length > 1) {
      window.webkit.messageHandlers.manjianOpenListResult.postMessage(location.href);
    }
    """

  enum Decision: Equatable {
    case allow, cancel, fail, denied
    case complete(String)
  }

  private enum Phase {
    case start, loginPrepared, login, callback, finished
  }

  let startURL: URL
  let title: String
  private let provider: String
  private let callbackPath: String
  private let officialHosts: Set<String>
  private var phase = Phase.start
  private var loginEntry: URL?
  private var state: String?

  var navigationErrorCode: String {
    switch phase {
    case .start: return "start_unavailable"
    case .loginPrepared, .login: return "login_unavailable"
    case .callback, .finished: return "callback_unavailable"
    }
  }

  func navigationErrorCode(for error: Error) -> String? {
    let failure = error as NSError
    // WebKit also reports an interruption after a deliberate policy cancellation.
    if (failure.domain == NSURLErrorDomain && failure.code == NSURLErrorCancelled) ||
      (failure.domain == "WebKitErrorDomain" && failure.code == 102) { return nil }
    return navigationErrorCode
  }

  init?(provider: String, japanese: Bool = false) {
    let route: String
    let driver: String
    switch provider {
    case "baidu":
      route = "baiduyun"
      driver = "baiduyun_go"
      title = japanese ? "バイドゥ網盤の認証" : "百度网盘授权"
      officialHosts = ["openapi.baidu.com", "passport.baidu.com", "pan.baidu.com", "wappass.baidu.com"]
    case "115":
      route = "115cloud"
      driver = "115cloud_go"
      title = japanese ? "115 クラウドの認証" : "115 网盘授权"
      officialHosts = ["115.com", "passport.115.com", "passportapi.115.com", "qrcodeapi.115.com"]
    default:
      return nil
    }
    self.provider = provider
    callbackPath = "/\(route)/callback"
    startURL = URL(string: "https://api.oplist.org/\(route)/requests?driver_txt=\(driver)&server_use=true")!
  }

  func loginURL(from body: String) -> URL? {
    guard phase == .start, body.utf8.count <= 32_768,
      let object = try? JSONSerialization.jsonObject(with: Data(body.utf8)) as? [String: Any],
      let raw = object["text"] as? String,
      let received = URL(string: raw),
      var entry = trustedComponents(received), entry.fragment == nil else { return nil }

    let expectedCallback = "https://api.oplist.org\(callbackPath)"
    let callback: String?
    if provider == "baidu" {
      guard entry.host == "openapi.baidu.com", entry.percentEncodedPath == "/oauth/2.0/authorize",
        query("response_type", in: entry) == "code",
        query("scope", in: entry) == "basic,netdisk",
        query("client_id", in: entry) != nil else { return nil }
      callback = query("redirect_uri", in: entry)
      // Baidu supports OAuth state. APIPages does not send one for Baidu, so
      // attach it to the provider URL and check it before APIPages sees the code.
      let freshState = UUID().uuidString
      var fields = (entry.queryItems ?? []).filter { $0.name != "state" }
      fields.append(URLQueryItem(name: "state", value: freshState))
      entry.queryItems = fields
      state = freshState
    } else {
      var authorization = entry
      if entry.host == "115.com" && entry.percentEncodedPath == "/" {
        guard query("ac", in: entry) == "open",
          let redirect = query("redirect_uri", in: entry), let nested = URL(string: redirect),
          let components = trustedComponents(nested), components.fragment == nil else { return nil }
        authorization = components
      }
      guard authorization.host == "passportapi.115.com",
        authorization.percentEncodedPath == "/open/authorize",
        query("client_id", in: authorization) != nil,
        query("response_type", in: authorization) == "code",
        let providerState = query("state", in: authorization) else { return nil }
      state = providerState
      callback = query("redirect_uri", in: authorization)
    }

    guard callback == expectedCallback, let url = entry.url else { return nil }
    phase = .loginPrepared
    loginEntry = url
    return url
  }

  func decide(_ url: URL, isMainFrame: Bool) -> Decision {
    guard phase != .finished, let parts = trustedComponents(url) else { return .cancel }
    if parts.host == "api.oplist.org" {
      guard isMainFrame else { return .cancel }
      if phase == .start && url == startURL { return .allow }
      if phase == .login && parts.percentEncodedPath == callbackPath && parts.fragment == nil {
        guard let state, query("state", in: parts) == state else { return finish(.fail) }
        if query("error", in: parts) == "access_denied" { return finish(.denied) }
        guard query("code", in: parts) != nil else { return finish(.fail) }
        phase = .callback
        return .allow
      }
      if phase == .callback && parts.percentEncodedPath == "/" && parts.query == nil,
        let fragment = parts.percentEncodedFragment, !fragment.isEmpty, fragment.utf8.count <= 32_768 {
        return finish(.complete(url.absoluteString))
      }
      return finish(.fail)
    }
    if phase == .loginPrepared && isMainFrame && loginEntry == url {
      phase = .login
      return .allow
    }
    if phase == .login && officialHosts.contains(parts.host ?? "") { return .allow }
    return .cancel
  }

  private func finish(_ decision: Decision) -> Decision {
    phase = .finished
    return decision
  }

  private func trustedComponents(_ url: URL) -> URLComponents? {
    guard let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
      parts.scheme == "https", parts.port == nil || parts.port == 443,
      parts.user == nil, parts.password == nil else { return nil }
    return parts
  }

  private func query(_ name: String, in parts: URLComponents) -> String? {
    let items = (parts.queryItems ?? []).filter { $0.name == name }
    guard items.count == 1, let value = items.first?.value, !value.isEmpty else { return nil }
    return value
  }
}
