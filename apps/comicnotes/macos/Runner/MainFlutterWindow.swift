import Cocoa
import FlutterMacOS
import Security
import PDFKit
import AuthenticationServices

class MainFlutterWindow: NSWindow, ASWebAuthenticationPresentationContextProviding {
  private var authorizationSession: ASWebAuthenticationSession?
  private var authorizationGeneration = UUID()
  func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor { self }
  private var noteEditor: ManjianNoteEditor?
  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    let windowFrame = self.frame
    self.contentViewController = flutterViewController
    self.setFrame(windowFrame, display: true)

    RegisterGeneratedPlugins(registry: flutterViewController)
    let glassRegistrar = flutterViewController.registrar(forPlugin: "ManjianNativeGlass")
    glassRegistrar.register(ManjianGlassFactory(messenger: glassRegistrar.messenger), withId: "comicnotes/native-glass")
    let glassChannel = FlutterMethodChannel(name: "comicnotes/native-glass", binaryMessenger: glassRegistrar.messenger)
    glassChannel.setMethodCallHandler { call, result in
      if call.method == "available" { if #available(macOS 26.0, *) { result(true) } else { result(false) } }
      else { result(FlutterMethodNotImplemented) }
    }

    let formsChannel = FlutterMethodChannel(name: "comicnotes/forms", binaryMessenger: glassRegistrar.messenger)
    formsChannel.setMethodCallHandler { [weak self] call, result in
      guard let self, call.method == "show", let args = call.arguments as? [String:Any] else {
        result(FlutterMethodNotImplemented); return
      }
      guard self.attachedSheet == nil else {
        result(FlutterError(code: "sheet_open", message: "请先关闭当前窗口", details: nil)); return
      }
      showManjianForm(window: self, args: args, result: result)
    }
    let seriesChannel = FlutterMethodChannel(name: "comicnotes/series-editor", binaryMessenger: glassRegistrar.messenger)
    seriesChannel.setMethodCallHandler { [weak self] call, result in
      guard let self = self, let args = call.arguments as? [String:Any], ["edit", "move"].contains(call.method) else { result(FlutterMethodNotImplemented); return }
      showManjianSeriesEditor(window: self, mode: call.method, args: args, result: result)
    }

    let noteChannel = FlutterMethodChannel(name: "comicnotes/note-editor", binaryMessenger: glassRegistrar.messenger)
    noteChannel.setMethodCallHandler { [weak self] call, result in
      guard let self = self, call.method == "create", let args = call.arguments as? [String: Any] else {
        result(FlutterMethodNotImplemented); return
      }
      guard self.noteEditor == nil else {
        result(FlutterError(code: "editor_open", message: "笔记窗口已打开", details: nil)); return
      }
      let editor = ManjianNoteEditor(title: args["title"] as? String ?? "", page: args["page"] as? Int ?? 1)
      self.noteEditor = editor
      self.beginSheet(editor.panel) { [weak self] response in
        result(response == .OK ? editor.text.string.trimmingCharacters(in: .whitespacesAndNewlines) : nil)
        self?.noteEditor = nil
      }
      editor.panel.makeFirstResponder(editor.text)
    }

    let channel = FlutterMethodChannel(name: "comicnotes/platform",
      binaryMessenger: flutterViewController.engine.binaryMessenger)
    let keychainQueue = DispatchQueue(label: "comicnotes.keychain")
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self else { result(FlutterError(code: "unavailable", message: "Window unavailable", details: nil)); return }
      let args = call.arguments as? [String: String] ?? [:]
      if call.method == "closeAuthorization" {
        self.authorizationGeneration = UUID()
        self.authorizationSession?.cancel()
        self.authorizationSession = nil
        result(nil); return
      }
      if call.method == "openAuthorization" {
        guard let raw = args["url"], let url = URL(string: raw),
          url.scheme == "https", url.host == "openapi.baidu.com",
          (url.port == nil || url.port == 443), url.user == nil, url.password == nil,
          ["/device", "/oauth/2.0/device"].contains(url.path), url.query == nil, url.fragment == nil else {
          result(FlutterError(code: "denied", message: "Untrusted authorization URL", details: nil)); return
        }
        self.authorizationSession?.cancel()
        let generation = UUID()
        self.authorizationGeneration = generation
        let session = ASWebAuthenticationSession(url: url, callbackURLScheme: nil) { [weak self] _, _ in
          if self?.authorizationGeneration == generation { self?.authorizationSession = nil }
        }
        session.presentationContextProvider = self
        session.prefersEphemeralWebBrowserSession = false
        self.authorizationSession = session
        let started = session.start()
        if !started { self.authorizationSession = nil }
        result(started); return
      }
      // Explicit user action only: allow the system to ask for access to this
      // Mac's personal app configuration. Normal startup reads stay silent.
      if call.method == "authorizeAccountCredentials" {
        guard let values = call.arguments as? [String: Any], let keys = values["keys"] as? [String],
              keys.allSatisfy({ $0.hasPrefix("comicnotes/baidu/") }) else {
          result(FlutterError(code: "denied", message: "Invalid credential reference", details: nil)); return
        }
        keychainQueue.async {
          var failure: OSStatus = errSecSuccess
          for key in keys {
            let (status, _) = ComicNotesKeychain.read(key, allowInteraction: true)
            if status != errSecSuccess && status != errSecItemNotFound { failure = status; break }
          }
          let finalStatus = failure
          DispatchQueue.main.async {
            if finalStatus == errSecSuccess { result(nil) }
            else { result(FlutterError(code: ComicNotesKeychain.errorCode(finalStatus, operation: "read"), message: "Credential storage unavailable", details: nil)) }
          }
        }
        return
      }
      if call.method == "readPersonalConfiguration" {
        keychainQueue.async {
          let (status, value) = ComicNotesKeychain.read("comicnotes/personal-baidu-app/v1", allowInteraction: true)
          DispatchQueue.main.async {
            if status == errSecSuccess || status == errSecItemNotFound { result(value) }
            else { result(FlutterError(code: ComicNotesKeychain.errorCode(status, operation: "read"), message: "Credential storage unavailable", details: nil)) }
          }
        }
        return
      }
      guard ["read", "write", "delete"].contains(call.method),
        let key = args["key"], key.hasPrefix("comicnotes/") else {
        result(FlutterError(code: "denied", message: "Invalid credential operation", details: nil)); return
      }
      keychainQueue.async {
        var status: OSStatus = errSecSuccess
        var value: String?
        switch call.method {
        case "read": (status, value) = ComicNotesKeychain.read(key)
        case "write":
          if let data = args["value"] { status = ComicNotesKeychain.write(key, value: data) }
          else { status = errSecParam }
        case "delete": status = ComicNotesKeychain.delete(key)
        default: status = errSecParam
        }
        let finalStatus = status
        let finalValue = value
        DispatchQueue.main.async {
          if finalStatus == errSecSuccess || (call.method == "read" && finalStatus == errSecItemNotFound) {
            result(finalValue)
          } else {
            result(FlutterError(code: ComicNotesKeychain.errorCode(finalStatus, operation: call.method),
              message: "Credential storage unavailable", details: nil))
          }
        }
      }
    }

    let pdfChannel = FlutterMethodChannel(name: "comicnotes/pdf",
      binaryMessenger: flutterViewController.engine.binaryMessenger)
    let pdfService = ComicNotesPDFService()
    pdfChannel.setMethodCallHandler { call, result in pdfService.handle(call, result: result) }

    super.awakeFromNib()
    title = "漫笺"
    titlebarAppearsTransparent = true
    toolbarStyle = .unifiedCompact
    backgroundColor = .windowBackgroundColor
  }
}

// Keep PDFKit access serialized, including closing a document while a page renders.
private final class ComicNotesPDFService {
  private let queue = DispatchQueue(label: "comicnotes.pdf")
  private var documents: [String: PDFDocument] = [:]

  func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    queue.async {
      let value: Any = autoreleasepool {
        self.execute(call)
      }
      DispatchQueue.main.async { result(value) }
    }
  }

  private func execute(_ call: FlutterMethodCall) -> Any {
    let args = call.arguments as? [String: Any] ?? [:]
    if call.method == "open" {
      guard let path = args["path"] as? String,
        let document = PDFDocument(url: URL(fileURLWithPath: path)) else {
        return FlutterError(code: "invalid_pdf", message: "无法打开 PDF，文件可能已损坏。", details: nil)
      }
      guard !document.isLocked else {
        return FlutterError(code: "locked_pdf", message: "暂不支持需要密码的 PDF，请先解锁后导入。", details: nil)
      }
      guard document.pageCount > 0 else {
        return FlutterError(code: "empty_pdf", message: "PDF 没有可阅读页面。", details: nil)
      }
      let handle = UUID().uuidString
      documents[handle] = document
      return ["handle": handle, "pageCount": document.pageCount]
    }
    guard let handle = args["handle"] as? String else {
      return FlutterError(code: "invalid_handle", message: "PDF 未打开。", details: nil)
    }
    if call.method == "close" {
      documents.removeValue(forKey: handle)
      return true
    }
    guard call.method == "render", let document = documents[handle],
      let index = args["index"] as? Int, index >= 0, index < document.pageCount,
      let page = document.page(at: index) else {
      return FlutterError(code: "invalid_page", message: "PDF 页面不可用。", details: nil)
    }
    let bounds = page.bounds(for: .cropBox)
    guard bounds.width > 0, bounds.height > 0 else {
      return FlutterError(code: "invalid_page", message: "PDF 页面尺寸无效。", details: nil)
    }
    // The bounding size limits memory for long pages and respects page rotation.
    let image = page.thumbnail(of: NSSize(width: 2048, height: 2048), for: .cropBox)
    guard let tiff = image.tiffRepresentation,
      let bitmap = NSBitmapImageRep(data: tiff),
      let png = bitmap.representation(using: .png, properties: [:]) else {
      return FlutterError(code: "render_failed", message: "无法渲染 PDF 页面。", details: nil)
    }
    return FlutterStandardTypedData(bytes: png)
  }
}

private final class ManjianGlassFactory: NSObject, FlutterPlatformViewFactory {
  let messenger: FlutterBinaryMessenger
  init(messenger: FlutterBinaryMessenger) { self.messenger = messenger }
  func createArgsCodec() -> (FlutterMessageCodec & NSObjectProtocol)? { FlutterStandardMessageCodec.sharedInstance() }
  func create(withViewIdentifier viewId: Int64, arguments args: Any?) -> NSView {
    if #available(macOS 26.0, *) {
      return ManjianGlassView(messenger: messenger, viewId: viewId, args: args as? [String: Any] ?? [:])
    }
    return NSView()
  }
}

@available(macOS 26.0, *)
private final class ManjianGlassView: NSView {
  let glass = NSGlassEffectView()
  let stack = NSStackView()
  let channel: FlutterMethodChannel
  var menus: [String: NSMenu] = [:]
  init(messenger: FlutterBinaryMessenger, viewId: Int64, args: [String:Any]) {
    channel = FlutterMethodChannel(name: "comicnotes/native-glass/\(viewId)", binaryMessenger: messenger)
    super.init(frame: .zero)
    glass.style = .regular
    glass.contentView = stack
    addSubview(glass)
    glass.translatesAutoresizingMaskIntoConstraints = false
    NSLayoutConstraint.activate([glass.leadingAnchor.constraint(equalTo: leadingAnchor), glass.trailingAnchor.constraint(equalTo: trailingAnchor), glass.topAnchor.constraint(equalTo: topAnchor), glass.bottomAnchor.constraint(equalTo: bottomAnchor)])
    stack.orientation = .horizontal
    stack.alignment = .centerY
    stack.spacing = 0
    stack.edgeInsets = NSEdgeInsets(top: 3, left: 8, bottom: 3, right: 8)
    update(args)
    channel.setMethodCallHandler { [weak self] call, result in
      if call.method == "update", let args = call.arguments as? [String:Any] { self?.update(args); result(nil) }
      else { result(FlutterMethodNotImplemented) }
    }
  }
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
  deinit { channel.setMethodCallHandler(nil) }
  func update(_ args: [String:Any]) {
    glass.cornerRadius = args["radius"] as? CGFloat ?? 20
    for view in stack.arrangedSubviews { stack.removeArrangedSubview(view); view.removeFromSuperview() }
    menus.removeAll()
    for item in args["items"] as? [[String:Any]] ?? [] {
      let id = item["id"] as? String ?? ""
      let label = item["label"] as? String ?? ""
      let kind = item["kind"] as? String ?? ""
      let view: NSView
      if kind == "label" {
        let field = NSTextField(labelWithString: label)
        field.font = .monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        field.alignment = .center
        field.widthAnchor.constraint(equalToConstant: 72).isActive = true
        view = field
      } else if kind == "slider" {
        let slider = NSSlider(value: item["value"] as? Double ?? 0, minValue: item["min"] as? Double ?? 0, maxValue: item["max"] as? Double ?? 1, target: self, action: #selector(slide(_:)))
        slider.identifier = NSUserInterfaceItemIdentifier(id)
        slider.isContinuous = false
        slider.isEnabled = item["enabled"] as? Bool ?? true
        slider.setAccessibilityLabel(label)
        slider.setContentHuggingPriority(.defaultLow, for: .horizontal)
        view = slider
      } else {
        let button = NSButton(image: NSImage(systemSymbolName: item["symbol"] as? String ?? "ellipsis", accessibilityDescription: label) ?? NSImage(), target: self, action: #selector(press(_:)))
        button.identifier = NSUserInterfaceItemIdentifier(id)
        button.toolTip = label
        button.setAccessibilityLabel(label)
        button.isBordered = false
        button.bezelStyle = .regularSquare
        button.contentTintColor = item["selected"] as? Bool == true ? .controlAccentColor : .labelColor
        button.isEnabled = item["enabled"] as? Bool ?? true
        button.image = button.image?.withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 15, weight: .regular))
        button.widthAnchor.constraint(equalToConstant: 34).isActive = true
        button.heightAnchor.constraint(equalToConstant: 34).isActive = true
        if kind == "menu" {
          let menu = NSMenu(title: label)
          menu.autoenablesItems = false
          for option in item["options"] as? [[String:Any]] ?? [] {
            if option["separator"] as? Bool == true { menu.addItem(.separator()); continue }
            let entry = NSMenuItem(title: option["label"] as? String ?? "", action: #selector(choose(_:)), keyEquivalent: "")
            entry.target = self
            entry.representedObject = option["id"]
            entry.state = option["checked"] as? Bool == true ? .on : .off
            entry.isEnabled = option["enabled"] as? Bool ?? true
            menu.addItem(entry)
          }
          menus[id] = menu
        }
        view = button
      }
      stack.addArrangedSubview(view)
    }
  }
  @objc func press(_ sender: NSButton) {
    let id = sender.identifier!.rawValue
    if let menu = menus[id] { menu.popUp(positioning: nil, at: NSPoint(x: 0, y: sender.bounds.maxY + 5), in: sender) }
    else { channel.invokeMethod("action", arguments: ["id":id]) }
  }
  @objc func choose(_ sender: NSMenuItem) { channel.invokeMethod("action", arguments: ["id":sender.representedObject as? String ?? ""]) }
  @objc func slide(_ sender: NSSlider) { channel.invokeMethod("action", arguments: ["id":sender.identifier!.rawValue,"value":sender.doubleValue]) }
}

private func showManjianSeriesEditor(window: NSWindow, mode: String, args: [String:Any], result: @escaping FlutterResult) {
  let alert = NSAlert()
  alert.messageText = mode == "edit" ? "编辑系列" : "更改所属系列"
  alert.informativeText = mode == "edit" ? "自定义系列信息，阅读进度与笔记保持不变。" : (args["title"] as? String ?? "")
  alert.addButton(withTitle: mode == "edit" ? "保存" : "移动")
  alert.addButton(withTitle: "取消")
  let form = NSStackView()
  form.orientation = .vertical
  form.alignment = .leading
  form.spacing = 8
  form.frame = NSRect(x:0,y:0,width:360,height:mode == "edit" ? 220 : 112)
  func label(_ title: String) { let field = NSTextField(labelWithString:title); field.font = .systemFont(ofSize:12); field.textColor = .secondaryLabelColor; form.addArrangedSubview(field) }
  func input(_ value: String) -> NSTextField {
    let field = NSTextField(string:value)
    field.font = .systemFont(ofSize:13)
    field.widthAnchor.constraint(equalToConstant:360).isActive = true
    form.addArrangedSubview(field)
    return field
  }
  let choices = args["series"] as? [[String:String]] ?? []
  let popup = NSPopUpButton(frame: .zero, pullsDown:false)
  if mode == "move" {
    label("目标系列")
    for choice in choices { popup.addItem(withTitle:choice["title"] ?? ""); popup.lastItem?.representedObject = choice["id"] }
    popup.addItem(withTitle:"新建系列…"); popup.lastItem?.representedObject = ""
    if let index = choices.firstIndex(where: {$0["id"] == args["current"] as? String}) { popup.selectItem(at:index) }
    popup.widthAnchor.constraint(equalToConstant:360).isActive = true
    form.addArrangedSubview(popup)
  }
  label(mode == "edit" ? "系列名称" : "新系列名称（选择新建时填写）")
  let name = input(args["name"] as? String ?? "")
  var author: NSTextField?
  var description: NSTextView?
  if mode == "edit" {
    label("作者")
    author = input(args["author"] as? String ?? "")
    label("简介")
    let scroll = NSScrollView(frame:NSRect(x:0,y:0,width:360,height:76))
    scroll.hasVerticalScroller = true
    scroll.borderType = .bezelBorder
    let text = NSTextView(frame:scroll.contentView.bounds)
    text.isRichText = false
    text.font = .systemFont(ofSize:13)
    text.textContainerInset = NSSize(width: 6, height: 6)
    text.string = args["description"] as? String ?? ""
    text.isVerticallyResizable = true
    text.autoresizingMask = [.width]
    scroll.documentView = text
    scroll.widthAnchor.constraint(equalToConstant:360).isActive = true
    scroll.heightAnchor.constraint(equalToConstant:76).isActive = true
    form.addArrangedSubview(scroll)
    description = text
  }
  alert.accessoryView = form
  func present() {
    alert.beginSheetModal(for:window) { response in
      guard response == .alertFirstButtonReturn else { result(nil); return }
      let title = name.stringValue.trimmingCharacters(in:.whitespacesAndNewlines)
      let id = popup.selectedItem?.representedObject as? String ?? ""
      if (mode == "edit" || id.isEmpty) && title.isEmpty {
        alert.informativeText = "请输入系列名称。"
        present()
        return
      }
      result(["name":title,"id":id,"author":author?.stringValue ?? "","description":description?.string ?? ""])
    }
  }
  present()
}

// A document-attached editor: native text editing, keyboard commands and buttons.
private final class ManjianNoteEditor: NSObject, NSTextViewDelegate {
  let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 520, height: 390),
                      styleMask: [.titled, .resizable], backing: .buffered, defer: false)
  let text = NSTextView()
  private let save = NSButton()

  init(title: String, page: Int) {
    super.init()
    panel.minSize = NSSize(width: 480, height: 350)
    panel.title = "添加笔记"
    panel.titleVisibility = .hidden
    panel.titlebarAppearsTransparent = true
    panel.isReleasedWhenClosed = false
    let root = NSView()
    panel.contentView = root
    func label(_ value: String, size: CGFloat, weight: NSFont.Weight, color: NSColor) -> NSTextField {
      let field = NSTextField(labelWithString: value)
      field.font = .systemFont(ofSize: size, weight: weight)
      field.textColor = color
      field.lineBreakMode = .byTruncatingTail
      field.translatesAutoresizingMaskIntoConstraints = false
      root.addSubview(field)
      return field
    }
    let heading = label("添加笔记", size: 18, weight: .semibold, color: .labelColor)
    let context = label("\(title) · 第 \(page) 页", size: 12, weight: .regular, color: .secondaryLabelColor)
    let hint = label("记录对选中区域的想法", size: 12, weight: .regular, color: .secondaryLabelColor)
    let shortcut = label("⌘Return 保存", size: 11, weight: .regular, color: .tertiaryLabelColor)
    let scroll = NSScrollView()
    scroll.translatesAutoresizingMaskIntoConstraints = false
    scroll.hasVerticalScroller = true
    scroll.autohidesScrollers = true
    scroll.drawsBackground = true
    scroll.backgroundColor = .textBackgroundColor
    scroll.wantsLayer = true
    scroll.layer?.cornerRadius = 10
    scroll.layer?.borderWidth = 0.5
    scroll.layer?.borderColor = NSColor.separatorColor.cgColor
    text.isRichText = false
    text.isAutomaticQuoteSubstitutionEnabled = false
    text.font = .systemFont(ofSize: 14)
    text.textColor = .textColor
    text.backgroundColor = .textBackgroundColor
    text.textContainerInset = NSSize(width: 12, height: 12)
    text.isVerticallyResizable = true
    text.isHorizontallyResizable = false
    text.autoresizingMask = [.width]
    text.textContainer?.widthTracksTextView = true
    text.textContainer?.containerSize = NSSize(width: 408, height: CGFloat.greatestFiniteMagnitude)
    text.frame = NSRect(x: 0, y: 0, width: 432, height: 170)
    text.delegate = self
    text.setAccessibilityLabel("笔记内容")
    scroll.documentView = text
    root.addSubview(scroll)
    func button(_ title: String, action: Selector) -> NSButton {
      let button = NSButton(title: title, target: self, action: action)
      button.bezelStyle = .rounded
      button.translatesAutoresizingMaskIntoConstraints = false
      root.addSubview(button)
      return button
    }
    let cancel = button("取消", action: #selector(cancelNote))
    cancel.keyEquivalent = "\u{1b}"
    save.title = "保存笔记"
    save.target = self
    save.action = #selector(saveNote)
    save.bezelStyle = .rounded
    save.keyEquivalent = "\r"
    save.keyEquivalentModifierMask = [.command]
    save.isEnabled = false
    save.translatesAutoresizingMaskIntoConstraints = false
    root.addSubview(save)
    NSLayoutConstraint.activate([
      heading.topAnchor.constraint(equalTo: root.topAnchor, constant: 22),
      heading.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 24),
      context.topAnchor.constraint(equalTo: heading.bottomAnchor, constant: 6),
      context.leadingAnchor.constraint(equalTo: heading.leadingAnchor),
      context.trailingAnchor.constraint(lessThanOrEqualTo: root.trailingAnchor, constant: -24),
      hint.topAnchor.constraint(equalTo: context.bottomAnchor, constant: 18),
      hint.leadingAnchor.constraint(equalTo: heading.leadingAnchor),
      scroll.topAnchor.constraint(equalTo: hint.bottomAnchor, constant: 8),
      scroll.leadingAnchor.constraint(equalTo: heading.leadingAnchor),
      scroll.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -24),
      scroll.bottomAnchor.constraint(equalTo: save.topAnchor, constant: -18),
      save.trailingAnchor.constraint(equalTo: scroll.trailingAnchor),
      save.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -20),
      cancel.trailingAnchor.constraint(equalTo: save.leadingAnchor, constant: -8),
      cancel.centerYAnchor.constraint(equalTo: save.centerYAnchor),
      shortcut.leadingAnchor.constraint(equalTo: heading.leadingAnchor),
      shortcut.centerYAnchor.constraint(equalTo: save.centerYAnchor),
    ])
  }
  func textDidChange(_ notification: Notification) {
    save.isEnabled = !text.string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
  }
  func textView(_ textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
    if commandSelector == #selector(NSResponder.cancelOperation(_:)) { cancelNote(); return true }
    return false
  }
  @objc private func cancelNote() { panel.sheetParent?.endSheet(panel, returnCode: .cancel) }
  @objc private func saveNote() {
    guard !text.string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
    panel.sheetParent?.endSheet(panel, returnCode: .OK)
  }
}


/// Native AppKit sheets keep system typography, focus, menus and button behavior.
private func showManjianForm(window: NSWindow, args: [String:Any], result: @escaping FlutterResult) {
  let alert = NSAlert()
  alert.messageText = args["title"] as? String ?? ""
  let message = args["message"] as? String ?? ""
  alert.informativeText = message
  let submit = alert.addButton(withTitle: args["submit"] as? String ?? "保存")
  alert.addButton(withTitle: "取消")
  if #available(macOS 11.0, *), args["destructive"] as? Bool == true {
    submit.hasDestructiveAction = true
  }
  let fields = args["fields"] as? [[String:Any]] ?? []
  var readers: [String: () -> String] = [:]
  var firstResponder: NSView?
  if !fields.isEmpty {
    let form = NSStackView()
    form.orientation = .vertical
    form.alignment = .leading
    form.spacing = 7
    var height: CGFloat = 0
    for field in fields {
      guard let id = field["id"] as? String else { continue }
      let label = NSTextField(labelWithString: field["label"] as? String ?? "")
      label.font = .systemFont(ofSize: 12)
      label.textColor = .secondaryLabelColor
      form.addArrangedSubview(label)
      height += 24
      let value = field["value"] as? String ?? ""
      if let options = field["options"] as? [[String:String]] {
        let popup = NSPopUpButton(frame: .zero, pullsDown: false)
        for option in options {
          popup.addItem(withTitle: option["label"] ?? "")
          popup.lastItem?.representedObject = option["value"] ?? ""
        }
        if let index = options.firstIndex(where: { $0["value"] == value }) { popup.selectItem(at: index) }
        popup.widthAnchor.constraint(equalToConstant: 360).isActive = true
        form.addArrangedSubview(popup)
        readers[id] = { popup.selectedItem?.representedObject as? String ?? "" }
        firstResponder = firstResponder ?? popup
        height += 36
      } else if field["multiline"] as? Bool == true {
        let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 360, height: 130))
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.borderType = .bezelBorder
        let text = NSTextView(frame: scroll.contentView.bounds)
        text.isRichText = false
        text.font = .systemFont(ofSize: 13)
        text.string = value
        text.textContainerInset = NSSize(width: 8, height: 8)
        text.isVerticallyResizable = true
        text.isHorizontallyResizable = false
        text.autoresizingMask = [.width]
        text.textContainer?.widthTracksTextView = true
        text.setAccessibilityLabel(field["label"] as? String)
        scroll.documentView = text
        scroll.widthAnchor.constraint(equalToConstant: 360).isActive = true
        scroll.heightAnchor.constraint(equalToConstant: 130).isActive = true
        form.addArrangedSubview(scroll)
        readers[id] = { text.string }
        firstResponder = firstResponder ?? text
        height += 140
      } else {
        let input = NSTextField(string: value)
        input.font = .systemFont(ofSize: 13)
        input.placeholderString = field["placeholder"] as? String
        input.setAccessibilityLabel(field["label"] as? String)
        input.widthAnchor.constraint(equalToConstant: 360).isActive = true
        form.addArrangedSubview(input)
        readers[id] = { input.stringValue }
        firstResponder = firstResponder ?? input
        height += 34
      }
      form.setCustomSpacing(14, after: form.arrangedSubviews.last!)
    }
    form.frame = NSRect(x: 0, y: 0, width: 360, height: height)
    alert.accessoryView = form
  }
  func present() {
    alert.beginSheetModal(for: window) { response in
      guard response == .alertFirstButtonReturn else { result(nil); return }
      let values = readers.mapValues { $0().trimmingCharacters(in: .whitespacesAndNewlines) }
      for field in fields {
        guard let id = field["id"] as? String else { continue }
        if field["positiveInteger"] as? Bool == true, (Int(values[id] ?? "") ?? 0) < 1 {
          alert.informativeText = "请输入大于零的页数。"
          present()
          return
        }
        let conditional = field["requiredWhen"] as? String
        let required = field["required"] as? Bool == true ||
          (conditional != nil && values[conditional!] == "")
        if required && (values[id] ?? "").isEmpty {
          alert.informativeText = "请填写" + (field["label"] as? String ?? "必填项") + "。"
          present()
          return
        }
      }
      result(values)
    }
    if let firstResponder { alert.window.makeFirstResponder(firstResponder) }
  }
  present()
}
