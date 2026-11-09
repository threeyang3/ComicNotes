import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

// Compile with apple/QuarkWebFlow.swift. No WebKit, credentials or network use.
@main
struct TestQuarkWebFlow {
  static func main() {
    precondition(QuarkWebFlow.isDriveOrigin(QuarkWebFlow.driveURL))
    for raw in [
      "http://pan.quark.cn/", "https://pan.quark.cn.evil.invalid/",
      "https://user@pan.quark.cn/", "https://pan.quark.cn:8443/", "file:///tmp/login",
    ] {
      precondition(!QuarkWebFlow.allowsNavigation(to: URL(string: raw)))
    }
    precondition(QuarkWebFlow.allowsNavigation(to: URL(string: "https://uop.quark.cn/login")))
    precondition(!QuarkWebFlow.isDriveOrigin(URL(string: "https://uop.quark.cn/login")))
    let now = Date(timeIntervalSince1970: 1_900_000_000)
    func cookie(_ name: String, domain: String = ".quark.cn", path: String = "/",
                expires: Date? = nil) -> HTTPCookie {
      var properties: [HTTPCookiePropertyKey: Any] = [
        .name: name, .value: "fixture", .domain: domain, .path: path, .secure: "TRUE",
      ]
      if let expires { properties[.expires] = expires }
      return HTTPCookie(properties: properties)!
    }
    let accepted = QuarkWebFlow.scopedCookies([
      cookie("__pus"), cookie("profile", domain: "pan.quark.cn", path: "/account"),
      cookie("other", domain: "unrelated.invalid"),
      cookie("suffix", domain: ".quark.cn.evil.invalid"),
      cookie("path", path: "/account/another"),
      cookie("expired", expires: now.addingTimeInterval(-1)),
    ], now: now)
    precondition(accepted.map(\.name) == ["__pus", "profile"])
    precondition(QuarkWebFlow.hasSessionSignal(accepted))
    precondition(!QuarkWebFlow.hasSessionSignal([cookie("profile")]))
    let payload = QuarkWebFlow.cookiePayload(accepted)
    precondition(payload.count == 2)
    precondition(payload[0]["secure"] as? Bool == true)
    precondition(payload[0]["expiresAt"] is NSNull)
    print("Shared Mac/iPad Quark navigation and cookie policy passed")
  }
}
