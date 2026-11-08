import Flutter
import Foundation
import Security

enum IPadCredentialStore {
  private static let queue = DispatchQueue(label: "com.manjian.ipad.keychain")
  private static let service = "\(Bundle.main.bundleIdentifier ?? "com.manjian.preview.ipad").credentials.v1"

  static func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    if call.method == "readPersonalConfiguration" {
      result(nil)
      return
    }
    guard ["read", "write", "delete"].contains(call.method) else {
      result(FlutterMethodNotImplemented)
      return
    }
    guard let args = call.arguments as? [String: String], let key = args["key"],
          key.hasPrefix("comicnotes/"), !key.hasPrefix("comicnotes/quark/"),
          key != "comicnotes/personal-baidu-app/v1" else {
      if call.method == "read" { result(nil) }
      else { result(FlutterError(code: "denied", message: nil, details: nil)) }
      return
    }
    let method = call.method
    queue.async {
      let query: [String: Any] = [
        kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: service,
        kSecAttrAccount as String: key,
        kSecAttrSynchronizable as String: false,
      ]
      let response: Any?
      switch method {
      case "read":
        var data: CFTypeRef?
        let status = SecItemCopyMatching(query.merging([
          kSecReturnData as String: true,
          kSecMatchLimit as String: kSecMatchLimitOne,
        ]) { _, value in value } as CFDictionary, &data)
        if status == errSecSuccess {
          response = (data as? Data).flatMap { String(data: $0, encoding: .utf8) }
            as Any? ?? FlutterError(code: "corrupt", message: nil, details: nil)
        } else {
          response = failure(status, fallback: "unavailable")
        }
      case "write":
        let status = args["value"].map { write(Data($0.utf8), query: query) } ?? errSecParam
        response = failure(status, fallback: "writeFailed", missingIsSuccess: false)
      default:
        response = failure(SecItemDelete(query as CFDictionary), fallback: "deleteFailed")
      }
      DispatchQueue.main.async { result(response) }
    }
  }

  private static func write(_ value: Data, query: [String: Any]) -> OSStatus {
    let attributes: [String: Any] = [
      kSecValueData as String: value,
      kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
    ]
    let status = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
    guard status == errSecItemNotFound else { return status }
    return SecItemAdd(query.merging(attributes) { _, value in value } as CFDictionary, nil)
  }

  private static func failure(_ status: OSStatus, fallback: String, missingIsSuccess: Bool = true) -> FlutterError? {
    switch status {
    case errSecSuccess: return nil
    case errSecItemNotFound where missingIsSuccess: return nil
    case errSecInteractionNotAllowed: return FlutterError(code: "locked", message: nil, details: nil)
    case errSecAuthFailed: return FlutterError(code: "denied", message: nil, details: nil)
    default: return FlutterError(code: fallback, message: nil, details: nil)
    }
  }
}
