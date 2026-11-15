import Foundation

@main
struct TransferPolicyTests {
  static func main() throws {
    var checks = 0
    func verify(_ condition: @autoclosure () -> Bool, _ message: String) {
      checks += 1
      precondition(condition(), message)
    }
    for host in ["note", "series", "document"] {
      let raw = "manjian://\(host)?v=1&document=fixture"
      verify(IPadTransferPolicy.sourceLink(URL(string: raw)!) == raw, "supported intent")
    }
    for raw in [
      "https://note?v=1", "file:///tmp/private", "manjian://account?token=secret",
      "manjian://user@note?v=1", "manjian://user:secret@note?v=1",
      "manjian://note:123?v=1", "manjian://note/path?v=1", "manjian://note?v=1#fragment",
      "manjian://note?q=" + String(repeating: "x", count: 4097)
    ] {
      verify(IPadTransferPolicy.sourceLink(URL(string: raw)!) == nil, "reject \(raw.prefix(60))")
    }
    let fm = FileManager.default
    let temp = fm.temporaryDirectory.appendingPathComponent("ipad-policy-" + UUID().uuidString)
    try fm.createDirectory(at: temp, withIntermediateDirectories: false)
    defer { try? fm.removeItem(at: temp) }
    let root = temp.appendingPathComponent("exports")
    let outside = temp.appendingPathComponent("exports-other")
    try fm.createDirectory(at: root, withIntermediateDirectories: false)
    try fm.createDirectory(at: outside, withIntermediateDirectories: false)
    try fm.createDirectory(at: root.appendingPathComponent("valid"), withIntermediateDirectories: false)
    try fm.createDirectory(at: outside.appendingPathComponent("data"), withIntermediateDirectories: false)
    verify(IPadTransferPolicy.isDescendant(root.appendingPathComponent("valid"), of: root), "normal descendant")
    verify(!IPadTransferPolicy.isDescendant(root.appendingPathComponent("missing"), of: root), "complete staging only")
    verify(!IPadTransferPolicy.isDescendant(root, of: root), "cannot export entire temp root")
    verify(!IPadTransferPolicy.isDescendant(outside, of: root), "prefix is not ancestry")
    verify(!IPadTransferPolicy.isDescendant(root.appendingPathComponent("../exports-other"), of: root), "traversal")
    verify(!IPadTransferPolicy.isDescendant(URL(string: "https://example.invalid/file")!, of: root), "only local staging")
    let link = root.appendingPathComponent("escape")
    try fm.createSymbolicLink(at: link, withDestinationURL: outside)
    verify(!IPadTransferPolicy.isDescendant(link.appendingPathComponent("data"), of: root), "symlink escape")
    let alias = temp.appendingPathComponent("alias")
    try fm.createSymbolicLink(at: alias, withDestinationURL: root)
    verify(IPadTransferPolicy.isDescendant(alias.appendingPathComponent("valid"), of: root), "container alias")
    print("PASS: \(checks) iPad transfer-policy assertions")
  }
}
