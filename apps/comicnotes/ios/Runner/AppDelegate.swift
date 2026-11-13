import Flutter
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  private var localFileAccess: IPadFileAccess?
  private var authorization: IPadWebAuthorization?
  private var quarkAuthorization: IPadQuarkAuthorization?
  private var quarkVerificationChannel: FlutterMethodChannel?

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    let messenger = engineBridge.applicationRegistrar.messenger()
    localFileAccess = IPadFileAccess(messenger: messenger)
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
    case "closeQuarkAuthorization":
      quarkAuthorization?.cancel()
      result(nil)
    case "openQuarkAuthorization":
      guard authorization == nil, quarkAuthorization == nil,
            let channel = quarkVerificationChannel,
            let presenter = authorizationPresenter() else {
        result(FlutterError(code: "unavailable", message: "请关闭当前系统窗口后再登录。", details: nil)); return
      }
      let args = call.arguments as? [String: String]
      let sheet = IPadQuarkAuthorization(
        confirmAccountManually: args?["confirmAccount"] == "true",
        verify: { cookies, verified in
          channel.invokeMethod("verifyQuarkAuthorization", arguments: cookies) { response in
            if response == nil || response is NSNull { verified(nil) }
            else if let message = response as? String, !message.isEmpty { verified(message) }
            else { verified("暂时无法核验夸克登录，请重试。") }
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
      guard authorization == nil, quarkAuthorization == nil, let provider = args?["provider"],
            let flow = OpenListWebFlow(provider: provider),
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

  private func authorizationPresenter() -> UIViewController? {
    let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
      .first { $0.activationState == .foregroundActive }
    guard let root = scene?.windows.first(where: \.isKeyWindow)?.rootViewController,
          root.viewIfLoaded?.window != nil, root.presentedViewController == nil,
          !root.isBeingDismissed, !root.isBeingPresented else { return nil }
    return root
  }
}
