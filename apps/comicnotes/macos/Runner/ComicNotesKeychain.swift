import Foundation
import Security
import LocalAuthentication

// macOS login Keychain, generic password; no access group or iCloud sync.
// No authentication prompts during startup. Locked/denied are recoverable states.
enum ComicNotesKeychain {
  static let service = "com.example.comicnotes.credentials.v1"
  static func query(_ key: String) -> [String: Any] {
    let context = LAContext()
    context.interactionNotAllowed = true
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
  static func read(_ key: String) -> (OSStatus, String?) {
    var q = query(key)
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
    let q = query(key)
    let data = Data(value.utf8)
    let status = SecItemUpdate(q as CFDictionary, [kSecValueData as String: data] as CFDictionary)
    if status != errSecItemNotFound { return status }
    var insert = q
    insert[kSecValueData as String] = data
    return SecItemAdd(insert as CFDictionary, nil)
  }
  static func delete(_ key: String) -> OSStatus {
    let status = SecItemDelete(query(key) as CFDictionary)
    return status == errSecItemNotFound ? errSecSuccess : status
  }
}
