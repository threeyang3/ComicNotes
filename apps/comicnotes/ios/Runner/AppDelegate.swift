import Flutter
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  private var authorization: IPadWebAuthorization?

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    let messenger = engineBridge.applicationRegistrar.messenger()
    FlutterMethodChannel(name: "comicnotes/platform", binaryMessenger: messenger)
      .setMethodCallHandler(IPadCredentialStore.handle)
    FlutterMethodChannel(name: "comicnotes/web-authorization", binaryMessenger: messenger)
      .setMethodCallHandler { [weak self] call, result in
        guard let self else { result(FlutterMethodNotImplemented); return }
        self.handleAuthorization(call, result: result)
      }
  }

  private func handleAuthorization(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    let args = call.arguments as? [String: String]
    guard let sessionID = args?["sessionId"], !sessionID.isEmpty else {
      result(FlutterError(code: "denied", message: nil, details: nil))
      return
    }
    switch call.method {
    case "cancel":
      if authorization?.sessionID == sessionID { authorization?.cancel() }
      result(nil)
    case "start":
      guard authorization == nil, let provider = args?["provider"],
            let flow = OpenListWebFlow(provider: provider),
            let presenter = authorizationPresenter() else {
        result(FlutterError(code: "unavailable", message: nil, details: nil))
        return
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
    let scene = UIApplication.shared.connectedScenes
      .compactMap { $0 as? UIWindowScene }
      .first { $0.activationState == .foregroundActive }
    var presenter = scene?.windows.first(where: \.isKeyWindow)?.rootViewController
    while let child = presenter?.presentedViewController { presenter = child }
    return presenter
  }
}
