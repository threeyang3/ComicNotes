import Foundation
import Security

// Keep this executable byte-for-byte unchanged across ordinary app updates.
// It accepts requests only from the running Manjian app signed by the same
// certificate, never from an arbitrary command-line caller.
@main struct ManjianCredentials {
  static func signingInfo(_ code: SecCode) -> [String: Any]? {
    guard SecCodeCheckValidity(code, [], nil) == errSecSuccess else { return nil }
    var staticCode: SecStaticCode?
    guard SecCodeCopyStaticCode(code, [], &staticCode) == errSecSuccess, let staticCode else { return nil }
    var info: CFDictionary?
    guard SecCodeCopySigningInformation(staticCode, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess else { return nil }
    return info as? [String: Any]
  }
  static func authorizedParent() -> Bool {
    var ownCode: SecCode?, parent: SecCode?
    guard SecCodeCopySelf([], &ownCode) == errSecSuccess,
      SecCodeCopyGuestWithAttributes(nil, [kSecGuestAttributePid as String: getppid()] as CFDictionary, [], &parent) == errSecSuccess,
      let ownCode, let parent, let own = signingInfo(ownCode), let caller = signingInfo(parent),
      caller[kSecCodeInfoIdentifier as String] as? String == "com.example.comicnotes",
      let ownCertificates = own[kSecCodeInfoCertificates as String] as? [SecCertificate],
      let callerCertificates = caller[kSecCodeInfoCertificates as String] as? [SecCertificate],
      let ownLeaf = ownCertificates.first, let callerLeaf = callerCertificates.first else { return false }
    return SecCertificateCopyData(ownLeaf) as Data == SecCertificateCopyData(callerLeaf) as Data
  }
  static func main() {
    guard authorizedParent() else { exit(77) }
    let data = FileHandle.standardInput.readDataToEndOfFile()
    guard let request = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
      let method = request["method"] as? String, let key = request["key"] as? String,
      key.hasPrefix("comicnotes/") else { exit(64) }
    var status: OSStatus = errSecParam
    var value: String?
    switch method {
    case "read": (status, value) = ComicNotesKeychain.read(key, allowInteraction: request["interactive"] as? Bool == true)
    case "write": if let text = request["value"] as? String { status = ComicNotesKeychain.write(key, value: text) }
    case "delete": status = ComicNotesKeychain.delete(key)
    default: break
    }
    var reply: [String: Any] = ["status": Int(status)]
    if let value { reply["value"] = value }
    if let data = try? JSONSerialization.data(withJSONObject: reply) { FileHandle.standardOutput.write(data) }
  }
}
