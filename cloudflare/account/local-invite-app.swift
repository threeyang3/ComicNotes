import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var window: NSWindow!
    private let button = NSButton(title: "生成并复制邀请", target: nil, action: nil)
    private let status = NSTextField(labelWithString: "邀请码只能用一次。可以把复制的文案私发给朋友。")

    func applicationDidFinishLaunching(_ notification: Notification) {
        let stack = NSStackView(views: [button, status])
        stack.orientation = .vertical
        stack.alignment = .centerX
        stack.spacing = 16
        let content = NSView()
        stack.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: content.centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: content.centerYAnchor)
        ])
        button.target = self
        button.action = #selector(copyInvite)
        button.bezelStyle = .rounded
        button.keyEquivalent = "\r"
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 440, height: 150),
                          styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.title = "漫笺邀请"
        window.contentView = content
        window.center()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    @objc private func copyInvite() {
        guard let script = Bundle.main.url(forResource: "copy-local-invite", withExtension: "mjs") else {
            status.stringValue = "没有生成邀请：应用资源不完整。"
            return
        }
        let home = FileManager.default.homeDirectoryForCurrentUser
        let candidates = [home.appendingPathComponent(".local/bin/node").path,
                          "/opt/homebrew/bin/node", "/usr/local/bin/node"]
        guard let node = candidates.first(where: FileManager.default.isExecutableFile(atPath:)) else {
            status.stringValue = "没有生成邀请：未找到本机 Node.js。"
            return
        }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: node)
        process.arguments = [script.path]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        button.isEnabled = false
        process.terminationHandler = { [weak self] child in
            DispatchQueue.main.async {
                self?.status.stringValue = child.terminationStatus == 0
                    ? "已复制邀请。粘贴到聊天里私发给朋友即可。"
                    : "没有生成邀请。请检查本机签发配置。"
                self?.button.isEnabled = true
            }
        }
        do { try process.run() } catch {
            status.stringValue = "没有生成邀请：无法启动签发工具。"
            button.isEnabled = true
        }
    }
}

let delegate = AppDelegate()
NSApplication.shared.setActivationPolicy(.regular)
NSApplication.shared.delegate = delegate
NSApplication.shared.run()
