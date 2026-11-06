import Cocoa
import FlutterMacOS

/// A normal AppKit preferences window. Flutter only supplies persisted values.
final class ManjianSettingsWindow: NSObject, NSToolbarDelegate, NSWindowDelegate {
  private enum Category: String, CaseIterable {
    case general, reading, data
    var title: String {
      switch self { case .general: return "通用"; case .reading: return "阅读"; case .data: return "数据与账号" }
    }
    var symbol: String {
      switch self { case .general: return "gearshape"; case .reading: return "book"; case .data: return "folder" }
    }
    var identifier: NSToolbarItem.Identifier { NSToolbarItem.Identifier("manjian.settings.\(rawValue)") }
  }

  private let channel: FlutterMethodChannel
  private let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 680, height: 560),
                                styleMask: [.titled, .closable, .miniaturizable, .resizable],
                                backing: .buffered, defer: false)
  private let scroll = NSScrollView()
  private let errorLabel = NSTextField(wrappingLabelWithString: "")
  private lazy var errorHeight = errorLabel.heightAnchor.constraint(equalToConstant: 30)
  private var stack = NSStackView()
  private var category = Category.general
  private var snapshot: [String: Any] = [:]
  private var controls: [String: NSControl] = [:]
  private var brightnessLabel: NSTextField?
  private var saving = false
  private var hasShown = false

  init(channel: FlutterMethodChannel) {
    self.channel = channel
    super.init()
    window.title = "漫笺设置"
    window.identifier = NSUserInterfaceItemIdentifier("manjian-settings-window")
    window.isReleasedWhenClosed = false
    window.minSize = NSSize(width: 570, height: 440)
    window.delegate = self
    window.setFrameAutosaveName("ManjianSettingsWindow")
    let toolbar = NSToolbar(identifier: "ManjianSettingsToolbar")
    toolbar.delegate = self
    toolbar.displayMode = .iconAndLabel
    toolbar.allowsUserCustomization = false
    toolbar.selectedItemIdentifier = Category.general.identifier
    window.toolbar = toolbar
    window.toolbarStyle = .preference

    let root = NSView()
    window.contentView = root
    scroll.translatesAutoresizingMaskIntoConstraints = false
    scroll.hasVerticalScroller = true
    scroll.autohidesScrollers = true
    scroll.drawsBackground = false
    root.addSubview(scroll)
    errorLabel.translatesAutoresizingMaskIntoConstraints = false
    errorLabel.font = .systemFont(ofSize: 12)
    errorLabel.textColor = .systemRed
    errorLabel.maximumNumberOfLines = 2
    root.addSubview(errorLabel)
    NSLayoutConstraint.activate([
      scroll.topAnchor.constraint(equalTo: root.topAnchor),
      scroll.leadingAnchor.constraint(equalTo: root.leadingAnchor),
      scroll.trailingAnchor.constraint(equalTo: root.trailingAnchor),
      scroll.bottomAnchor.constraint(equalTo: errorLabel.topAnchor, constant: -4),
      errorLabel.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 28),
      errorLabel.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -28),
      errorLabel.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -10),
      errorHeight,
    ])
  }

  func show(_ arguments: [String: Any]) {
    snapshot = arguments
    if let initial = arguments["initialCategory"] as? String, let selected = Category(rawValue: initial) {
      category = selected
      window.toolbar?.selectedItemIdentifier = selected.identifier
    }
    errorLabel.stringValue = ""
    render()
    if !hasShown { window.center(); hasShown = true }
    window.makeKeyAndOrderFront(nil)
    NSApp.activate(ignoringOtherApps: true)
  }

  func update(_ arguments: [String: Any]) {
    snapshot = arguments
    applyValues()
  }

  func close() { window.close() }

  func windowDidBecomeKey(_ notification: Notification) {
    channel.invokeMethod("getSnapshot", arguments: nil) { [weak self] result in
      guard let self, let values = result as? [String: Any] else { return }
      self.update(values)
    }
  }

  func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
    Category.allCases.map(\.identifier)
  }
  func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
    Category.allCases.map(\.identifier)
  }
  func toolbarSelectableItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
    Category.allCases.map(\.identifier)
  }
  func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier identifier: NSToolbarItem.Identifier,
               willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
    guard let category = Category.allCases.first(where: { $0.identifier == identifier }) else { return nil }
    let item = NSToolbarItem(itemIdentifier: identifier)
    item.label = category.title
    item.paletteLabel = category.title
    item.image = NSImage(systemSymbolName: category.symbol, accessibilityDescription: category.title)
    item.target = self
    item.action = #selector(selectCategory(_:))
    return item
  }

  @objc private func selectCategory(_ item: NSToolbarItem) {
    guard let selected = Category.allCases.first(where: { $0.identifier == item.itemIdentifier }) else { return }
    category = selected
    window.toolbar?.selectedItemIdentifier = selected.identifier
    render()
  }

  private func render() {
    controls.removeAll()
    brightnessLabel = nil
    let compact = category == .data
    errorLabel.isHidden = compact
    errorHeight.constant = compact ? 0 : 30
    stack = NSStackView()
    stack.orientation = .vertical
    stack.alignment = .leading
    stack.spacing = compact ? 12 : 22
    stack.edgeInsets = NSEdgeInsets(top: compact ? 18 : 24, left: 28,
                                    bottom: compact ? 16 : 24, right: 28)
    stack.translatesAutoresizingMaskIntoConstraints = false
    let document = ManjianSettingsDocumentView()
    document.translatesAutoresizingMaskIntoConstraints = false
    scroll.documentView = document
    document.addSubview(stack)
    NSLayoutConstraint.activate([
      document.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor),
      stack.leadingAnchor.constraint(equalTo: document.leadingAnchor),
      stack.trailingAnchor.constraint(equalTo: document.trailingAnchor),
      stack.topAnchor.constraint(equalTo: document.topAnchor),
      stack.bottomAnchor.constraint(equalTo: document.bottomAnchor),
    ])
    switch category {
    case .general:
      section("外观与启动", [
        choice("外观：", key: "appearance", options: [("system", "跟随系统"), ("light", "浅色"), ("dark", "深色")]),
        choice("启动页面：", key: "startupPage", options: [("home", "主页"), ("library", "全部漫画"), ("search", "搜索"), ("notes", "笔记")]),
      ])
      explanation("外观立即生效。启动页面会在下次启动漫笺时打开。")
      section("作品详情", [
        choice("作品阅读状况：", key: "seriesReadingStatusSource", options: [
          ("local", "漫笺阅读记录"), ("bangumi", "Bangumi 收藏"),
        ]),
        choice("社区标签：", key: "communityTagVisibility", options: [
          ("automatic", "自动（有个人标签时隐藏）"), ("alwaysShow", "始终显示"), ("alwaysHide", "始终隐藏"),
        ]),
      ])
      explanation("漫笺按版本汇总阅读记录。Bangumi 显示账号中的收藏状态。")
    case .reading:
      section("默认阅读方式", [
        choice("页面适应：", key: "reader.fit", options: [("page", "整页"), ("height", "适合高度"), ("width", "适合宽度")]),
        choice("翻页方式：", key: "reader.layout", options: [("horizontal", "横向翻页"), ("vertical", "纵向翻页"), ("continuous", "连续滚动")]),
        choice("阅读方向：", key: "reader.direction", options: [("document", "跟随原作"), ("rightToLeft", "从右往左"), ("leftToRight", "从左往右")]),
      ])
      section("页面显示", [
        toggle("双页显示", key: "reader.doublePage"),
        toggle("封面单独显示", key: "reader.coverAlone"),
        toggle("宽页分半", key: "reader.splitWide"),
        toggle("交换分半顺序", key: "reader.swapSplitHalves"),
        brightness(),
      ])
      explanation("这些设置用于尚未单独设置阅读方式的作品。已有作品的独立偏好会保留。")
    case .data:
      let available = snapshot["actions"] as? [String: Bool] ?? [:]
      var sync: [NSView] = []
      if available["nutstoreSync"] == true {
        sync.append(actionRow("坚果云同步", detail: "同步笔记、截图、书库、阅读进度和来源配置。",
                              id: "nutstoreSync", button: "管理坚果云同步…"))
      }
      if available["readingSync"] == true {
        sync.append(actionRow("iCloud 旧版同步", detail: "从旧版 iCloud Drive 文件夹读取书库和阅读进度。",
                              id: "readingSync", button: "查看 iCloud 旧记录…"))
      }
      if !sync.isEmpty { section("跨设备同步", sync, compact: true) }

      var accounts = [
        actionRow("来源账号", detail: "连接坚果云、OneDrive、WebDAV 和百度网盘。", id: "accounts", button: "管理网盘账号…"),
      ]
      if available["bangumi"] == true {
        accounts.append(actionRow("Bangumi 账号", detail: "读取个人收藏标签和阅读进度。",
                                  id: "bangumi", button: "管理 Bangumi…"))
      }
      section("账号连接", accounts, compact: true)

      if available["baiduUpload"] == true {
        section("漫画文件", [
          actionRow("百度网盘上传", detail: "将本地导入的漫画上传到指定目录，查看上传任务。",
                    id: "baiduUpload", button: "管理上传…"),
        ], compact: true)
      }

      if available["localStorage"] == true {
        section("本机存储", [
          actionRow("空间占用与缓存", detail: "查看应用和资料占用的空间，清理可重新生成的缓存。",
                    id: "localStorage", button: "管理存储…"),
        ], compact: true)
      }
      section("备份与恢复", [
        actionRow("完整资料库", detail: "备份书库、阅读进度、笔记与设置。", id: "backup", button: "备份与恢复…"),
        actionRow("笔记独立备份", detail: "在笔记工作区备份或恢复笔记，管理附件。", id: "notes", button: "前往笔记…"),
      ], compact: true)
      if available["agentSettings"] == true {
        section("自动化", [
          actionRow("Agent 接入", detail: "允许本机客户端查询和整理此资料库。",
                    id: "agentSettings", button: "管理 Agent 接入…"),
        ], compact: true)
      }
    }
    applyValues()
    window.contentView?.layoutSubtreeIfNeeded()
    scroll.contentView.scroll(to: .zero)
    scroll.reflectScrolledClipView(scroll.contentView)
  }

  private func section(_ title: String, _ rows: [NSView], compact: Bool = false) {
    let group = NSStackView()
    group.orientation = .vertical
    group.alignment = .leading
    group.spacing = compact ? 6 : 12
    let heading = NSTextField(labelWithString: title)
    heading.font = .systemFont(ofSize: 13, weight: .semibold)
    group.addArrangedSubview(heading)
    let box = NSBox()
    box.boxType = .custom
    box.borderWidth = 0.5
    box.borderColor = .separatorColor
    box.fillColor = .controlBackgroundColor
    box.cornerRadius = 8
    let body = NSStackView()
    body.orientation = .vertical
    body.alignment = .leading
    body.spacing = compact ? 5 : 16
    let vertical: CGFloat = compact ? 7 : 20
    body.edgeInsets = NSEdgeInsets(top: vertical, left: 18, bottom: vertical, right: 18)
    body.translatesAutoresizingMaskIntoConstraints = false
    box.addSubview(body)
    NSLayoutConstraint.activate([
      body.leadingAnchor.constraint(equalTo: box.leadingAnchor),
      body.trailingAnchor.constraint(equalTo: box.trailingAnchor),
      body.topAnchor.constraint(equalTo: box.topAnchor),
      body.bottomAnchor.constraint(equalTo: box.bottomAnchor),
    ])
    for (index, row) in rows.enumerated() {
      if compact && index > 0 {
        let divider = NSBox()
        divider.boxType = .separator
        body.addArrangedSubview(divider)
        divider.widthAnchor.constraint(equalTo: body.widthAnchor, constant: -36).isActive = true
        divider.heightAnchor.constraint(equalToConstant: 1).isActive = true
      }
      body.addArrangedSubview(row)
      row.widthAnchor.constraint(equalTo: body.widthAnchor, constant: -36).isActive = true
    }
    group.addArrangedSubview(box)
    stack.addArrangedSubview(group)
    group.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -56).isActive = true
    box.widthAnchor.constraint(equalTo: group.widthAnchor).isActive = true
  }

  private func row(_ title: String, control: NSView) -> NSView {
    let label = NSTextField(labelWithString: title)
    label.font = .systemFont(ofSize: 13)
    label.alignment = .right
    let row = NSStackView(views: [label, control, NSView()])
    row.orientation = .horizontal
    row.alignment = .centerY
    row.spacing = 14
    label.widthAnchor.constraint(equalToConstant: 120).isActive = true
    control.setContentHuggingPriority(.defaultHigh, for: .horizontal)
    return row
  }

  private func choice(_ title: String, key: String, options: [(String, String)]) -> NSView {
    let popup = NSPopUpButton(frame: .zero, pullsDown: false)
    popup.identifier = NSUserInterfaceItemIdentifier(key)
    popup.font = .systemFont(ofSize: 13)
    popup.target = self
    popup.action = #selector(changeChoice(_:))
    for (value, label) in options {
      popup.addItem(withTitle: label)
      popup.lastItem?.representedObject = value
    }
    popup.widthAnchor.constraint(equalToConstant: 220).isActive = true
    controls[key] = popup
    return row(title, control: popup)
  }

  private func toggle(_ title: String, key: String) -> NSView {
    let checkbox = NSButton(checkboxWithTitle: title, target: self, action: #selector(changeToggle(_:)))
    checkbox.identifier = NSUserInterfaceItemIdentifier(key)
    checkbox.font = .systemFont(ofSize: 13)
    controls[key] = checkbox
    return row("", control: checkbox)
  }

  private func brightness() -> NSView {
    let slider = NSSlider(value: 1, minValue: 0.2, maxValue: 1, target: self, action: #selector(changeBrightness(_:)))
    slider.identifier = NSUserInterfaceItemIdentifier("reader.brightness")
    slider.isContinuous = false
    slider.widthAnchor.constraint(equalToConstant: 170).isActive = true
    let percent = NSTextField(labelWithString: "100%")
    percent.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular)
    percent.textColor = .secondaryLabelColor
    percent.alignment = .right
    percent.widthAnchor.constraint(equalToConstant: 42).isActive = true
    brightnessLabel = percent
    controls["reader.brightness"] = slider
    let sliderRow = NSStackView(views: [slider, percent])
    sliderRow.orientation = .horizontal
    sliderRow.spacing = 8
    return row("画面亮度：", control: sliderRow)
  }

  private func actionRow(_ title: String, detail: String, id: String, button: String) -> NSView {
    let text = NSStackView()
    text.orientation = .vertical
    text.alignment = .leading
    text.spacing = 2
    let titleLabel = NSTextField(labelWithString: title)
    titleLabel.font = .systemFont(ofSize: 13, weight: .medium)
    let detailLabel = NSTextField(wrappingLabelWithString: detail)
    detailLabel.font = .systemFont(ofSize: 12)
    detailLabel.textColor = .secondaryLabelColor
    detailLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    text.addArrangedSubview(titleLabel)
    text.addArrangedSubview(detailLabel)
    let action = NSButton(title: button, target: self, action: #selector(performAction(_:)))
    action.bezelStyle = .rounded
    action.controlSize = .small
    action.identifier = NSUserInterfaceItemIdentifier(id)
    action.font = .systemFont(ofSize: 12)
    action.setContentHuggingPriority(.required, for: .horizontal)
    action.setContentCompressionResistancePriority(.required, for: .horizontal)
    controls["action.\(id)"] = action
    let row = NSStackView(views: [text, action])
    row.orientation = .horizontal
    row.alignment = .centerY
    row.distribution = .fill
    row.spacing = 16
    return row
  }

  private func explanation(_ text: String) {
    let label = NSTextField(wrappingLabelWithString: text)
    label.font = .systemFont(ofSize: 12)
    label.textColor = .secondaryLabelColor
    stack.addArrangedSubview(label)
    label.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -56).isActive = true
  }

  private func value(for key: String) -> Any? {
    if key.hasPrefix("reader.") { return (snapshot["reader"] as? [String: Any])?[String(key.dropFirst(7))] }
    return snapshot[key]
  }

  private func applyValues() {
    for (key, control) in controls {
      if key.hasPrefix("action.") {
        let id = String(key.dropFirst(7))
        control.isEnabled = !saving && ((snapshot["actions"] as? [String: Bool])?[id] ?? false)
        continue
      }
      control.isEnabled = !saving
      if let popup = control as? NSPopUpButton, let selected = value(for: key) as? String,
         let item = popup.itemArray.first(where: { $0.representedObject as? String == selected }) {
        popup.select(item)
      } else if let slider = control as? NSSlider, let number = value(for: key) as? NSNumber {
        slider.doubleValue = number.doubleValue
        brightnessLabel?.stringValue = "\(Int((number.doubleValue * 100).rounded()))%"
      } else if let toggle = control as? NSButton, let selected = value(for: key) as? Bool {
        toggle.state = selected ? .on : .off
      }
    }
  }

  private func change(_ key: String?, _ value: Any) {
    guard let key, !saving else { return }
    saving = true
    errorLabel.stringValue = ""
    applyValues()
    channel.invokeMethod("change", arguments: ["key": key, "value": value]) { [weak self] result in
      guard let self else { return }
      self.saving = false
      if let saved = result as? [String: Any] {
        self.snapshot = saved
        self.applyValues()
      } else {
        self.errorLabel.stringValue = (result as? FlutterError)?.message ?? "设置未能保存，请重试。"
        self.applyValues()
        self.channel.invokeMethod("getSnapshot", arguments: nil) { [weak self] current in
          guard let self, let saved = current as? [String: Any] else { return }
          self.update(saved)
        }
      }
    }
  }

  @objc private func changeChoice(_ control: NSPopUpButton) {
    change(control.identifier?.rawValue, control.selectedItem?.representedObject ?? "")
  }
  @objc private func changeToggle(_ control: NSButton) { change(control.identifier?.rawValue, control.state == .on) }
  @objc private func changeBrightness(_ control: NSSlider) { change(control.identifier?.rawValue, control.doubleValue) }
  @objc private func performAction(_ control: NSButton) {
    guard let id = control.identifier?.rawValue,
          ((snapshot["actions"] as? [String: Bool])?[id] ?? false), !saving else { return }
    close()
    channel.invokeMethod("action", arguments: ["id": id])
  }
}

private final class ManjianSettingsDocumentView: NSView {
  override var isFlipped: Bool { true }
}
