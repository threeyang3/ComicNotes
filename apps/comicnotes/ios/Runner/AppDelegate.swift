import Flutter
import SafariServices
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate,
  SFSafariViewControllerDelegate {
  private var localFileAccess: IPadFileAccess?
  private var libraryFolders: LibraryFolders?
  private var iCloudDriveSync: ICloudDriveSync?
  private var authorization: IPadWebAuthorization?
  private var quarkAuthorization: IPadQuarkAuthorization?
  private var oneDriveAuthorization: SFSafariViewController?
  private var quarkVerificationChannel: FlutterMethodChannel?

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    let messenger = engineBridge.applicationRegistrar.messenger()
    FlutterMethodChannel(name: "comicnotes/locale", binaryMessenger: messenger)
      .setMethodCallHandler { call, result in
        guard call.method == "setLanguage", let language = call.arguments as? String else {
          result(FlutterMethodNotImplemented)
          return
        }
        ManjianLocale.isJapanese = language == "ja"
        result(nil)
      }
    localFileAccess = IPadFileAccess(messenger: messenger)
    libraryFolders = LibraryFolders(messenger: messenger) { [weak self] in
      self?.authorizationPresenter()
    }
    iCloudDriveSync = ICloudDriveSync(messenger: messenger) { [weak self] in
      self?.authorizationPresenter()
    }
    quarkVerificationChannel = FlutterMethodChannel(
      name: "comicnotes/quark-authorization", binaryMessenger: messenger)
    FlutterMethodChannel(name: "comicnotes/platform", binaryMessenger: messenger)
      .setMethodCallHandler { [weak self] call, result in
        guard let self else { result(FlutterMethodNotImplemented); return }
        self.handlePlatform(call, result: result)
      }
    FlutterMethodChannel(name: "comicnotes/web-authorization", binaryMessenger: messenger)
      .setMethodCallHandler { [weak self] call, result in
        guard let self else { result(FlutterMethodNotImplemented); return }
        self.handleAuthorization(call, result: result)
      }
  }

  private func handlePlatform(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    switch call.method {
    case "isPhone":
      result(UIDevice.current.userInterfaceIdiom == .phone)
    case "openSeriesWebLink":
      guard let args = call.arguments as? [String: Any], let raw = args["url"] as? String,
            raw.utf8.count <= 4096, let url = URL(string: raw),
            ["https", "http"].contains(url.scheme?.lowercased() ?? ""),
            url.host?.isEmpty == false, url.user == nil, url.password == nil else {
        result(false); return
      }
      // External book/source links open only after an explicit user action.
      // They never share the ephemeral authorization WebView cookie jar.
      UIApplication.shared.open(url, options: [:]) { result($0) }
    case "openOneDriveAuthorization":
      guard let args = call.arguments as? [String: Any], let raw = args["url"] as? String,
            let url = Self.oneDriveVerificationURL(raw) else {
        result(FlutterError(code: "denied", message: "Untrusted authorization URL", details: nil)); return
      }
      guard authorization == nil, quarkAuthorization == nil, oneDriveAuthorization == nil,
            let presenter = authorizationPresenter() else {
        result(false); return
      }
      // Dart polls the device-code flow. The browser does not receive credentials or an app callback.
      let safari = SFSafariViewController(url: url)
      safari.delegate = self
      safari.modalPresentationStyle = .fullScreen
      oneDriveAuthorization = safari
      presenter.present(safari, animated: true)
      result(true)
    case "closeAuthorization":
      if let safari = oneDriveAuthorization {
        oneDriveAuthorization = nil
        safari.dismiss(animated: true) { result(nil) }
      } else {
        result(nil)
      }
    case "closeQuarkAuthorization":
      quarkAuthorization?.cancel()
      result(nil)
    case "openQuarkAuthorization":
      let args = call.arguments as? [String: String]
      let strings = QuarkAuthorizationStrings(language: args?["language"])
      guard authorization == nil, quarkAuthorization == nil, oneDriveAuthorization == nil,
            let channel = quarkVerificationChannel,
            let presenter = authorizationPresenter() else {
        result(FlutterError(code: "unavailable", message: strings.unavailable, details: nil)); return
      }
      let sheet = IPadQuarkAuthorization(
        confirmAccountManually: args?["confirmAccount"] == "true",
        strings: strings,
        verify: { cookies, verified in
          channel.invokeMethod("verifyQuarkAuthorization", arguments: cookies) { response in
            if response == nil || response is NSNull { verified(nil) }
            else if let message = response as? String, !message.isEmpty { verified(message) }
            else { verified(strings.verificationFailed) }
          }
        },
        completion: { [weak self] verified in
          self?.quarkAuthorization = nil
          result(verified)
        })
      quarkAuthorization = sheet
      presenter.present(sheet, animated: true)
    default: IPadCredentialStore.handle(call, result: result)
    }
  }

  private func handleAuthorization(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    let args = call.arguments as? [String: String]
    guard let sessionID = args?["sessionId"], !sessionID.isEmpty else {
      result(FlutterError(code: "denied", message: nil, details: nil)); return
    }
    switch call.method {
    case "cancel":
      if authorization?.sessionID == sessionID { authorization?.cancel() }
      result(nil)
    case "start":
      guard authorization == nil, quarkAuthorization == nil, oneDriveAuthorization == nil,
            let provider = args?["provider"],
            let flow = OpenListWebFlow(provider: provider, japanese: ManjianLocale.isJapanese),
            let presenter = authorizationPresenter() else {
        result(FlutterError(code: "unavailable", message: nil, details: nil)); return
      }
      let sheet = IPadWebAuthorization(sessionID: sessionID, flow: flow) { [weak self] value in
        self?.authorization = nil
        result(value)
      }
      authorization = sheet
      presenter.present(sheet, animated: true)
    default: result(FlutterMethodNotImplemented)
    }
  }

  func safariViewControllerDidFinish(_ controller: SFSafariViewController) {
    if oneDriveAuthorization === controller { oneDriveAuthorization = nil }
  }

  private static func oneDriveVerificationURL(_ raw: String) -> URL? {
    guard let url = URL(string: raw), url.scheme == "https", let host = url.host,
          url.port == nil || url.port == 443, url.user == nil, url.password == nil,
          url.query == nil, url.fragment == nil else { return nil }
    switch host {
    case "microsoft.com", "www.microsoft.com":
      return ["/devicelogin", "/link"].contains(url.path) ? url : nil
    case "login.microsoftonline.com":
      return url.path == "/common/oauth2/deviceauth" ? url : nil
    default:
      return nil
    }
  }

  private func authorizationPresenter() -> UIViewController? {
    let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
      .first { $0.activationState == .foregroundActive }
    guard let root = scene?.windows.first(where: \.isKeyWindow)?.rootViewController,
          root.viewIfLoaded?.window != nil, root.presentedViewController == nil,
          !root.isBeingDismissed, !root.isBeingPresented else { return nil }
    return root
  }
}
