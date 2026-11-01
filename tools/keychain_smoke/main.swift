import Foundation
import Security

@main struct Smoke {
  static func main() {
    let args = CommandLine.arguments
    guard args.count == 3, args[1].hasPrefix("comicnotes/smoke/") else { exit(2) }
    let key = args[1]
    let mode = args[2]
    let status: OSStatus
    switch mode {
    case "write": status = ComicNotesKeychain.write(key, value: "synthetic-v1")
    case "overwrite": status = ComicNotesKeychain.write(key, value: "synthetic-v2")
    case "read1", "read2":
      let (code, value) = ComicNotesKeychain.read(key)
      status = code
      if code == errSecSuccess && value != (mode == "read1" ? "synthetic-v1" : "synthetic-v2") { exit(3) }
    case "delete": status = ComicNotesKeychain.delete(key)
    case "missing":
      let (code, _) = ComicNotesKeychain.read(key)
      status = code == errSecItemNotFound ? errSecSuccess : errSecDecode
    default: exit(2)
    }
    print("\(mode): status=\(status)")
    if status != errSecSuccess { exit(1) }
  }
}
