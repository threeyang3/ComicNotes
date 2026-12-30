import Foundation

// Compile alongside apple/OpenListWebFlow.swift with swiftc. This fixture only
// exercises navigation policy and does not launch the app or send requests.
@main
struct TestOpenListWebFlow {
  static func main() throws {
    let fragment = URL(string: "https://api.oplist.org/#fixture")!
    let direct = OpenListWebFlow(provider: "baidu")!
    precondition(direct.title == "百度网盘授权")
    precondition(OpenListWebFlow(provider: "baidu", japanese: true)?.title == "バイドゥ網盤の認証")
    precondition(OpenListWebFlow(provider: "115", japanese: true)?.title == "115 クラウドの認証")
    let baidu = URL(string: "https://openapi.baidu.com/oauth/2.0/authorize?response_type=code&scope=basic%2Cnetdisk&client_id=fixture&redirect_uri=https%3A%2F%2Fapi.oplist.org%2Fbaiduyun%2Fcallback")!

    let login = try enter(direct, providerURL: baidu)
    let state = fields(login)["state"]!
    let success = URL(string: "https://api.oplist.org/baiduyun/callback?code=fixture&state=\(state)")!
    precondition(direct.decide(success, isMainFrame: false) == .cancel)
    precondition(direct.decide(success, isMainFrame: true) == .allow)
    precondition(direct.decide(fragment, isMainFrame: true) == .complete(fragment.absoluteString))
    precondition(direct.decide(fragment, isMainFrame: true) == .cancel)

    let otherBaidu = OpenListWebFlow(provider: "baidu")!
    let otherLogin = try enter(otherBaidu, providerURL: baidu)
    precondition(fields(otherLogin)["state"] != state)
    precondition(otherBaidu.decide(success, isMainFrame: true) == .fail)
    precondition(otherBaidu.decide(fragment, isMainFrame: true) == .cancel)

    let cloud = OpenListWebFlow(provider: "115")!
    let offline = URLError(.notConnectedToInternet)
    precondition(cloud.navigationErrorCode(for: offline) == "start_unavailable")
    precondition(cloud.navigationErrorCode(for: URLError(.cancelled)) == nil)
    precondition(cloud.navigationErrorCode(for: NSError(domain: "WebKitErrorDomain", code: 102)) == nil)
    let authorize = "https://passportapi.115.com/open/authorize?response_type=code&client_id=fixture&state=cloudfixture&redirect_uri=https%3A%2F%2Fapi.oplist.org%2F115cloud%2Fcallback"
    var wrapper = URLComponents(string: "https://115.com/")!
    wrapper.queryItems = [URLQueryItem(name: "ac", value: "open"), URLQueryItem(name: "redirect_uri", value: authorize)]
    let cloudLogin = try enter(cloud, providerURL: wrapper.url!)
    precondition(cloudLogin == wrapper.url)
    precondition(cloud.navigationErrorCode(for: offline) == "login_unavailable")
    precondition(cloud.decide(URL(string: "https://115.com.fake.invalid/")!, isMainFrame: true) == .cancel)
    let deny = URL(string: "https://api.oplist.org/115cloud/callback?error=access_denied&state=cloudfixture")!
    precondition(cloud.decide(deny, isMainFrame: true) == .denied)
    precondition(cloud.decide(fragment, isMainFrame: true) == .cancel)

    let cloudSuccess = OpenListWebFlow(provider: "115")!
    _ = try enter(cloudSuccess, providerURL: wrapper.url!)
    let cloudCallback = URL(string: "https://api.oplist.org/115cloud/callback?code=fixture&state=cloudfixture")!
    precondition(cloudSuccess.decide(cloudCallback, isMainFrame: true) == .allow)
    precondition(cloudSuccess.navigationErrorCode(for: offline) == "callback_unavailable")
    precondition(cloudSuccess.decide(fragment, isMainFrame: true) == .complete(fragment.absoluteString))

    let unsolicited = OpenListWebFlow(provider: "115")!
    precondition(unsolicited.decide(fragment, isMainFrame: true) == .fail)
    print("OpenList WebKit navigation policy passed")
  }

  private static func enter(_ flow: OpenListWebFlow, providerURL: URL) throws -> URL {
    precondition(flow.decide(flow.startURL, isMainFrame: true) == .allow)
    let body = try JSONSerialization.data(withJSONObject: ["text": providerURL.absoluteString])
    let login = flow.loginURL(from: String(decoding: body, as: UTF8.self))!
    precondition(flow.decide(login, isMainFrame: true) == .allow)
    return login
  }

  private static func fields(_ url: URL) -> [String: String] {
    let items = URLComponents(url: url, resolvingAgainstBaseURL: false)!.queryItems!
    return Dictionary(uniqueKeysWithValues: items.compactMap { item in item.value.map { (item.name, $0) } })
  }
}
