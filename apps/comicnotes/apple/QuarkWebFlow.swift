import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Shared by the Mac window and iPad sheet. Only the provider's own HTTPS
/// origins can supply the cookies that Dart subsequently verifies with Quark.
enum QuarkWebFlow {
  static let driveURL = URL(string: "https://pan.quark.cn/list#/list/all")!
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

  static func allowsNavigation(to url: URL?) -> Bool {
    guard let url, url.scheme == "https", let host = url.host,
      url.user == nil, url.password == nil, url.port == nil || url.port == 443 else {
      return false
    }
    return navigationHosts.contains(host.lowercased())
  }

  static func isDriveOrigin(_ url: URL?) -> Bool {
    allowsNavigation(to: url) && url?.host?.lowercased() == "pan.quark.cn"
  }

  static func scopedCookies(_ cookies: [HTTPCookie], now: Date = Date()) -> [HTTPCookie] {
    cookies.filter { cookie in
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

  static func hasSessionSignal(_ cookies: [HTTPCookie]) -> Bool {
    cookies.contains { sessionSignals.contains($0.name) }
  }

  static func cookiePayload(_ cookies: [HTTPCookie]) -> [[String: Any]] {
    cookies.map { cookie in
      let expiresAt: Any = cookie.expiresDate.map {
        Int64($0.timeIntervalSince1970 * 1000)
      }.map { $0 as Any } ?? NSNull()
      return [
        "name": cookie.name, "value": cookie.value, "domain": cookie.domain,
        "path": cookie.path, "secure": cookie.isSecure, "expiresAt": expiresAt,
      ]
    }
  }
}
