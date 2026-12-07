import Foundation
import Security
import LocalAuthentication

// macOS login Keychain, generic password; no access group or iCloud sync.
// No authentication prompts during startup. Locked/denied are recoverable states.
enum ComicNotesKeychain {
  static let queue = DispatchQueue(label: "comicnotes.keychain")

  static var usesQuarkExperimentBundle: Bool {
    Bundle.main.bundleIdentifier == "com.example.comicnotes.quark-experiment"
  }
  static var usesCloudAuthPreviewBundle: Bool {
    Bundle.main.bundleIdentifier == "com.example.comicnotes.cloud-auth-preview"
  }
  private static let cloudAuthScopeInput = ProcessInfo.processInfo.environment["MANJIAN_CLOUD_AUTH_KEYCHAIN_SCOPE"]
  private static let cloudAuthRunScope = cloudAuthScopeInput.flatMap { UUID(uuidString: $0) }
  static var cloudAuthPreviewStorage: [String: String]? {
    guard usesCloudAuthPreviewBundle else { return nil }
    let workspace = ProcessInfo.processInfo.environment["MANJIAN_CLOUD_AUTH_WORKSPACE"]
    if workspace != nil || cloudAuthScopeInput != nil {
      guard cloudAuthRunScope != nil, let workspace else { return nil }
      return ["acceptanceWorkspace": workspace]
    }
    guard let support = FileManager.default.urls(for: .applicationSupportDirectory,
      in: .userDomainMask).first else { return nil }
    return ["applicationSupport": support.path]
  }

  private static let quarkRunScope = ProcessInfo.processInfo.environment["MANJIAN_QUARK_KEYCHAIN_SCOPE"]
    .flatMap { UUID(uuidString: $0) }

  static var service: String {
    if usesCloudAuthPreviewBundle {
      let previewService = "com.example.comicnotes.cloud-auth-preview.credentials.v1"
      return cloudAuthRunScope.map { "\(previewService).\($0.uuidString)" } ?? previewService
    }
    guard usesQuarkExperimentBundle else { return "com.example.comicnotes.credentials.v1" }
    let experimentService = "com.example.comicnotes.quark-experiment.credentials.v1"
    return quarkRunScope.map { "\(experimentService).\($0.uuidString)" } ?? experimentService
  }

  static func clearCloudAuthPreviewRun() -> OSStatus {
    guard usesCloudAuthPreviewBundle, cloudAuthRunScope != nil else { return errSecParam }
    return queue.sync {
      var scope = query("")
      scope.removeValue(forKey: kSecAttrAccount as String)
      let status = SecItemDelete(scope as CFDictionary)
      return status == errSecItemNotFound ? errSecSuccess : status
    }
  }

  #if DEBUG
  static func clearQuarkRun() -> OSStatus {
    guard usesQuarkExperimentBundle, quarkRunScope != nil,
      ProcessInfo.processInfo.environment["MANJIAN_QUARK_EXPERIMENT"] == "1" else {
      return errSecParam
    }
    return queue.sync {
      var scope = query("")
      scope.removeValue(forKey: kSecAttrAccount as String)
      let status = SecItemDelete(scope as CFDictionary)
      return status == errSecItemNotFound ? errSecSuccess : status
    }
  }
  #endif

  static func query(_ key: String, allowInteraction: Bool = false) -> [String: Any] {
    // The legacy login Keychain may ignore LAContext's interaction flag.
    // Explicitly disallow its process-wide UI so a read cannot wait for an
    // invisible password/ACL prompt during application startup.
    SecKeychainSetUserInteractionAllowed(allowInteraction)
    let context = LAContext()
    context.interactionNotAllowed = !allowInteraction
    return [kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key,
            kSecAttrSynchronizable as String: false,
            kSecUseAuthenticationContext as String: context]
  }
  static func errorCode(_ status: OSStatus, operation: String) -> String {
    switch status {
    case errSecInteractionNotAllowed: return "locked"
    case errSecAuthFailed, errSecUserCanceled, errSecMissingEntitlement: return "denied"
    case errSecDecode: return "corrupt"
    default: return operation == "delete" ? "deleteFailed" :
      operation == "write" ? "writeFailed" : "unavailable"
    }
  }
  #if !MANJIAN_CREDENTIAL_HELPER
  private static func helper(_ method: String, key: String, value: String? = nil, interactive: Bool = false) -> (OSStatus, String?)? {
    guard !usesQuarkExperimentBundle && !usesCloudAuthPreviewBundle else { return nil }
    let url = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/ManjianCredentials")
    guard FileManager.default.isExecutableFile(atPath: url.path) else { return nil }
    let process = Process()
    process.executableURL = url
    let input = Pipe(), output = Pipe()
    process.standardInput = input
    process.standardOutput = output
    process.standardError = FileHandle.nullDevice
    var request: [String: Any] = ["method": method, "key": key, "interactive": interactive]
    if let value { request["value"] = value }
    do {
      let data = try JSONSerialization.data(withJSONObject: request)
      try process.run()
      defer {
        try? input.fileHandleForWriting.close()
        try? output.fileHandleForReading.close()
        if process.isRunning {
          process.terminate()
          process.waitUntilExit()
        }
      }
      try input.fileHandleForWriting.write(contentsOf: data)
      try input.fileHandleForWriting.close()
      let response = try output.fileHandleForReading.readToEnd() ?? Data()
      process.waitUntilExit()
      guard process.terminationStatus == 0,
        let reply = try JSONSerialization.jsonObject(with: response) as? [String: Any],
        let status = reply["status"] as? Int else { return (errSecAuthFailed, nil) }
      return (OSStatus(status), reply["value"] as? String)
    } catch { return (errSecNotAvailable, nil) }
  }
  #endif
  static func read(_ key: String, allowInteraction: Bool = false) -> (OSStatus, String?) {
    #if !MANJIAN_CREDENTIAL_HELPER
    if let result = helper("read", key: key, interactive: allowInteraction) { return result }
    #endif
    var q = query(key, allowInteraction: allowInteraction)
    defer { SecKeychainSetUserInteractionAllowed(false) }
    q[kSecReturnData as String] = true
    q[kSecMatchLimit as String] = kSecMatchLimitOne
    var item: CFTypeRef?
    let status = SecItemCopyMatching(q as CFDictionary, &item)
    if status == errSecItemNotFound { return (status, nil) }
    guard status == errSecSuccess else { return (status, nil) }
    guard let data = item as? Data, let value = String(data: data, encoding: .utf8) else {
      return (errSecDecode, nil)
    }
    return (status, value)
  }
  static func write(_ key: String, value: String) -> OSStatus {
    #if !MANJIAN_CREDENTIAL_HELPER
    if let result = helper("write", key: key, value: value) { return result.0 }
    #endif
    let q = query(key)
    let data = Data(value.utf8)
    let status = SecItemUpdate(q as CFDictionary, [kSecValueData as String: data] as CFDictionary)
    if status != errSecItemNotFound { return status }
    var insert = q
    insert[kSecValueData as String] = data
    return SecItemAdd(insert as CFDictionary, nil)
  }
  static func delete(_ key: String) -> OSStatus {
    #if !MANJIAN_CREDENTIAL_HELPER
    if let result = helper("delete", key: key) { return result.0 }
    #endif
    let status = SecItemDelete(query(key) as CFDictionary)
    return status == errSecItemNotFound ? errSecSuccess : status
  }
}
