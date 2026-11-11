import Cocoa
import FlutterMacOS

/// An AppKit preferences window backed by the app's settings and service state.
final class ManjianSettingsWindow: NSObject, NSToolbarDelegate, NSWindowDelegate {
  private enum Category: String, CaseIterable {
    case general, reading, accounts, data
    var title: String {
      switch self {
      case .general: return "通用"
      case .reading: return "阅读"
      case .accounts: return "账号"
      case .data: return "数据"
      }
    }
    var symbol: String {
      switch self {
      case .general: return "gearshape"
      case .reading: return "book"
      case .accounts: return "person.crop.circle"
      case .data: return "externaldrive"
      }
    }
    var identifier: NSToolbarItem.Identifier { NSToolbarItem.Identifier("manjian.settings.\(rawValue)") }
  }

  private struct ActionStatus: Equatable {
    let text: String
    let tone: String
    let label: String?
    let providerId: String?
    let details: [String]
    let accountNames: [String]

    init?(_ value: [String: Any]) {
      guard let text = value["text"] as? String, !text.isEmpty else { return nil }
      self.text = text
      tone = value["tone"] as? String ?? "neutral"
      label = value["label"] as? String
      providerId = value["providerId"] as? String
      details = value["details"] as? [String] ?? []
      accountNames = value["accountNames"] as? [String] ?? []
    }
  }

  private let channel: FlutterMethodChannel
  private let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 680, height: 560),
                                styleMask: [.titled, .closable, .miniaturizable, .resizable],
                                backing: .buffered, defer: false)
  private let scroll = NSScrollView()
  private let errorLabel = NSTextField(wrappingLabelWithString: "")
  private lazy var errorHeight = errorLabel.heightAnchor.constraint(equalToConstant: 0)
  private var stack = NSStackView()
  private var category = Category.general
  private var snapshot: [String: Any] = [:]
  private var controls: [String: NSControl] = [:]
  private var statusRows: [String: (
    summary: NSStackView, fallback: NSTextField, titleNames: NSStackView?, shown: [ActionStatus]
  )] = [:]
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
    errorLabel.isHidden = true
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
    showError()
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
    statusRows.removeAll()
    brightnessLabel = nil
    stack = NSStackView()
    stack.orientation = .vertical
    stack.alignment = .leading
    stack.spacing = 16
    stack.edgeInsets = NSEdgeInsets(top: 22, left: 28, bottom: 16, right: 28)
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
        choice("外观", symbol: "circle.lefthalf.filled", key: "appearance",
               options: [("system", "跟随系统"), ("light", "浅色"), ("dark", "深色")]),
        choice("启动页面", symbol: "house", key: "startupPage",
               options: [("home", "主页"), ("library", "全部漫画"), ("lastRead", "上次阅读"), ("search", "搜索"), ("notes", "笔记")]),
      ])
      explanation("启动页面在下次打开漫笺时生效。")
      if (snapshot["actions"] as? [String: Bool])?["fileAssociations"] == true {
        section("系统集成", [
          actionRow("漫画文件的默认打开方式", symbol: "doc", detail: "从 Finder 双击漫画即可用漫笺阅读。",
                    id: "fileAssociations", button: "设置…"),
        ])
      }
      section("书库与作品", [
        choice("默认封面尺寸", symbol: "rectangle.portrait", key: "libraryCoverWidth", options: [
          (128, "小"), (160, "中"), (200, "大"), (240, "特大"),
        ]),
        toggle("封面连载状态", symbol: "tag", key: "showPublicationStatusOnCovers"),
        choice("作品阅读状况", symbol: "book.closed", key: "seriesReadingStatusSource", options: [
          ("local", "漫笺阅读记录"), ("bangumi", "Bangumi 收藏"),
        ]),
        choice("社区标签", symbol: "tag", key: "communityTagVisibility", options: [
          ("automatic", "自动（有个人标签时隐藏）"), ("alwaysShow", "始终显示"), ("alwaysHide", "始终隐藏"),
        ]),
      ])
      section("系列详情", [
        choice("每页卷册数", symbol: "number", key: "seriesVolumesPerPage", options: [
          (10, "10 卷"), (20, "20 卷"), (50, "50 卷"), (100, "100 卷"),
        ]),
        choice("卷册布局", symbol: "rectangle.grid.1x2", key: "seriesVolumeLayout", options: [
          ("adaptive", "双列卡片"), ("comfortable", "单列卡片"), ("compact", "紧凑列表"),
        ]),
        choice("作品简介", symbol: "text.alignleft", key: "seriesDescriptionPosition", options: [
          ("aboveVolumes", "卷册列表上方"), ("belowVolumes", "卷册列表下方"), ("hidden", "隐藏"),
        ]),
        choice("资源概览", symbol: "square.stack", key: "seriesResourceOverviewPosition", options: [
          ("aboveVolumes", "卷册列表上方"), ("belowVolumes", "卷册列表下方"), ("hidden", "隐藏"),
        ]),
      ])
      explanation("显示设置立即生效，并在重新打开漫笺后保留。双列卡片在窄窗口自动改为单列。")
    case .reading:
      section("默认阅读方式", [
        choice("页面适应", symbol: "arrow.up.left.and.arrow.down.right", key: "reader.fit",
               options: [("page", "整页"), ("height", "适合高度"), ("width", "适合宽度")]),
        choice("翻页方式", symbol: "doc.on.doc", key: "reader.layout",
               options: [("horizontal", "横向翻页"), ("vertical", "纵向翻页"), ("continuous", "连续滚动")]),
        choice("翻页特效", symbol: "book.pages", key: "reader.turnEffect",
               options: [("slide", "滑动"), ("curl", "仿真翻页"), ("fade", "淡入淡出"), ("none", "无特效")]),
        choice("阅读方向", symbol: "arrow.left.and.right", key: "reader.direction",
               options: [("document", "跟随原作"), ("rightToLeft", "从右往左"), ("leftToRight", "从左往右")]),
      ])
      section("页面显示", [
        toggle("双页显示", symbol: "book", key: "reader.doublePage"),
        toggle("封面独立显示", symbol: "book.closed", key: "reader.coverAlone"),
        toggle("宽页分半", symbol: "rectangle.split.2x1", key: "reader.splitWide"),
        toggle("交换分半顺序", symbol: "arrow.left.arrow.right", key: "reader.swapSplitHalves"),
        brightness(),
      ])
      explanation("默认值用于未单独设置阅读偏好的作品。")
    case .accounts:
      let available = snapshot["actions"] as? [String: Bool] ?? [:]
      var accounts = [
        statusCard("网盘账号", symbol: "cloud", detail: "连接网盘，在「网盘来源」浏览漫画。",
                   id: "accounts", button: "管理网盘账号…"),
      ]
      if available["bangumi"] == true {
        accounts.append(statusCard("Bangumi 账号", symbol: "star", detail: "查看收藏、个人标签和追读进度。",
                                   id: "bangumi", button: "管理 Bangumi…"))
      }
      section("连接服务", accounts, separated: true)
    case .data:
      let available = snapshot["actions"] as? [String: Bool] ?? [:]
      var sync: [NSView] = []
      if available["nutstoreSync"] == true {
        sync.append(statusCard("坚果云同步", symbol: "arrow.triangle.2.circlepath", detail: "同步书库、进度、笔记和来源配置。",
                               id: "nutstoreSync", button: "管理坚果云同步…"))
      }
      if available["readingSync"] == true {
        sync.append(statusCard("iCloud 旧版同步", symbol: "icloud.and.arrow.down", detail: "读取旧版书库和阅读进度。",
                               id: "readingSync", button: "查看 iCloud 旧记录…"))
      }
      if !sync.isEmpty { section("同步与迁移", sync, separated: true) }
      var files: [NSView] = []
      if available["baiduUpload"] == true {
        files.append(actionRow("百度网盘上传", symbol: "icloud.and.arrow.up", detail: "设置上传目录，查看任务。",
                               id: "baiduUpload", button: "管理上传…"))
      }
      if available["localStorage"] == true {
        files.append(actionRow("空间占用与缓存", symbol: "internaldrive", detail: "查看本机占用，清理缓存。",
                               id: "localStorage", button: "管理存储…"))
      }
      if !files.isEmpty { section("文件与存储", files) }
      section("备份与恢复", [
        actionRow("完整资料库", symbol: "archivebox", detail: "备份书库、进度、笔记和设置。",
                  id: "backup", button: "备份与恢复…"),
        actionRow("笔记独立备份", symbol: "note.text", detail: "备份笔记及其附件。",
                  id: "notes", button: "前往笔记…"),
      ])
      if available["agentSettings"] == true {
        section("自动化", [
          actionRow("Agent 接入", symbol: "terminal", detail: "允许本机客户端查询和整理书库。",
                    id: "agentSettings", button: "管理 Agent 接入…"),
        ])
      }
    }
    applyValues()
    window.contentView?.layoutSubtreeIfNeeded()
    scroll.contentView.scroll(to: .zero)
    scroll.reflectScrolledClipView(scroll.contentView)
  }

  private func section(_ title: String, _ rows: [NSView], separated: Bool = false) {
    let group = NSStackView()
    group.orientation = .vertical
    group.alignment = .leading
    group.spacing = separated ? 12 : 7
    let heading = NSTextField(labelWithString: title)
    heading.font = .systemFont(ofSize: separated ? 15 : 13, weight: .semibold)
    group.addArrangedSubview(heading)
    for rows in separated ? rows.map({ [$0] }) : [rows] {
      let box = settingsBox(rows)
      group.addArrangedSubview(box)
      box.widthAnchor.constraint(equalTo: group.widthAnchor).isActive = true
    }
    stack.addArrangedSubview(group)
    group.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -56).isActive = true
  }

  private func settingsBox(_ rows: [NSView]) -> NSBox {
    let box = NSBox()
    box.boxType = .custom
    box.borderWidth = 0.5
    box.borderColor = .separatorColor
    box.fillColor = .controlBackgroundColor
    box.cornerRadius = 8
    let body = NSStackView()
    body.orientation = .vertical
    body.alignment = .leading
    body.spacing = 0
    body.edgeInsets = NSEdgeInsets(top: 0, left: 16, bottom: 0, right: 16)
    body.translatesAutoresizingMaskIntoConstraints = false
    box.addSubview(body)
    NSLayoutConstraint.activate([
      body.leadingAnchor.constraint(equalTo: box.leadingAnchor),
      body.trailingAnchor.constraint(equalTo: box.trailingAnchor),
      body.topAnchor.constraint(equalTo: box.topAnchor),
      body.bottomAnchor.constraint(equalTo: box.bottomAnchor),
    ])
    for (index, row) in rows.enumerated() {
      if index > 0 {
        let divider = NSBox()
        divider.boxType = .separator
        body.addArrangedSubview(divider)
        divider.widthAnchor.constraint(equalTo: body.widthAnchor, constant: -32).isActive = true
        divider.heightAnchor.constraint(equalToConstant: 1).isActive = true
      }
      body.addArrangedSubview(row)
      row.widthAnchor.constraint(equalTo: body.widthAnchor, constant: -32).isActive = true
    }
    return box
  }

  private func icon(_ symbol: String, pointSize: CGFloat = 16, slot: CGFloat = 22) -> NSImageView {
    let icon = NSImageView()
    icon.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
      .withSymbolConfiguration(.init(pointSize: pointSize, weight: .regular))
    icon.contentTintColor = .secondaryLabelColor
    icon.imageScaling = .scaleNone
    icon.widthAnchor.constraint(equalToConstant: slot).isActive = true
    icon.heightAnchor.constraint(equalToConstant: slot).isActive = true
    icon.setAccessibilityElement(false)
    return icon
  }

  private func row(_ title: String, symbol: String, control: NSView) -> NSView {
    let label = NSTextField(labelWithString: title)
    label.font = .systemFont(ofSize: 13)
    label.setContentHuggingPriority(.defaultLow, for: .horizontal)
    let row = NSStackView(views: [icon(symbol), label, control])
    row.orientation = .horizontal
    row.alignment = .centerY
    row.spacing = 12
    row.edgeInsets = NSEdgeInsets(top: 9, left: 0, bottom: 9, right: 0)
    control.setContentHuggingPriority(.required, for: .horizontal)
    control.setAccessibilityLabel(title)
    return row
  }

  private func choice<Value>(_ title: String, symbol: String, key: String, options: [(Value, String)]) -> NSView {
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
    return row(title, symbol: symbol, control: popup)
  }

  private func toggle(_ title: String, symbol: String, key: String) -> NSView {
    let toggle = NSSwitch()
    toggle.target = self
    toggle.action = #selector(changeToggle(_:))
    toggle.identifier = NSUserInterfaceItemIdentifier(key)
    toggle.controlSize = .small
    controls[key] = toggle
    return row(title, symbol: symbol, control: toggle)
  }

  private func brightness() -> NSView {
    let slider = NSSlider(value: 1, minValue: 0.2, maxValue: 1, target: self, action: #selector(changeBrightness(_:)))
    slider.identifier = NSUserInterfaceItemIdentifier("reader.brightness")
    slider.setAccessibilityLabel("画面亮度")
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
    return row("画面亮度", symbol: "sun.max", control: sliderRow)
  }

  private func actionRow(_ title: String, symbol: String, detail: String, id: String, button: String) -> NSView {
    let text = NSStackView()
    text.orientation = .vertical
    text.alignment = .leading
    text.spacing = 2
    text.setContentHuggingPriority(.defaultLow, for: .horizontal)
    let titleLabel = NSTextField(labelWithString: title)
    titleLabel.font = .systemFont(ofSize: 13, weight: .medium)
    let detailLabel = NSTextField(wrappingLabelWithString: detail)
    detailLabel.font = .systemFont(ofSize: 12)
    detailLabel.textColor = .secondaryLabelColor
    detailLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    text.addArrangedSubview(titleLabel)
    text.addArrangedSubview(detailLabel)
    let row = NSStackView(views: [icon(symbol), text, actionButton(button, id: id)])
    row.orientation = .horizontal
    row.alignment = .centerY
    row.distribution = .fill
    row.spacing = 12
    row.edgeInsets = NSEdgeInsets(top: 11, left: 0, bottom: 11, right: 0)
    return row
  }

  private func actionButton(_ button: String, id: String, prominent: Bool = false) -> NSButton {
    let action = NSButton(title: button, target: self, action: #selector(performAction(_:)))
    action.bezelStyle = .rounded
    action.controlSize = prominent ? .regular : .small
    action.identifier = NSUserInterfaceItemIdentifier(id)
    action.font = .systemFont(ofSize: prominent ? 13 : 12)
    action.setContentHuggingPriority(.required, for: .horizontal)
    action.setContentCompressionResistancePriority(.required, for: .horizontal)
    controls["action.\(id)"] = action
    return action
  }

  private func statusCard(_ title: String, symbol: String, detail: String, id: String, button: String) -> NSView {
    let label = NSTextField(labelWithString: title)
    label.font = .systemFont(ofSize: 16, weight: .semibold)
    let titleGroup = NSStackView(views: [icon(symbol, pointSize: 20, slot: 26), label])
    titleGroup.orientation = .horizontal
    titleGroup.alignment = .centerY
    titleGroup.spacing = 12
    let titleNames = id == "bangumi" ? accountNameStack() : nil
    if let titleNames {
      titleNames.isHidden = true
      titleGroup.addArrangedSubview(titleNames)
    }
    let header = alignedRow(
      leading: titleGroup,
      trailing: actionButton(button, id: id, prominent: true),
      minimumHeight: 34
    )

    let fallback = NSTextField(wrappingLabelWithString: detail)
    fallback.font = .systemFont(ofSize: 14)
    fallback.textColor = .secondaryLabelColor
    let summary = NSStackView()
    summary.orientation = .vertical
    summary.alignment = .leading
    summary.spacing = 0
    summary.isHidden = true
    statusRows[id] = (summary, fallback, titleNames, [])

    let card = NSStackView(views: [header, fallback, summary])
    card.orientation = .vertical
    card.alignment = .leading
    card.spacing = 10
    card.edgeInsets = NSEdgeInsets(top: 14, left: 4, bottom: 14, right: 4)
    for view in [header, fallback, summary] as [NSView] {
      view.widthAnchor.constraint(equalTo: card.widthAnchor, constant: -8).isActive = true
    }
    return card
  }

  private func statusView(_ status: ActionStatus, id: String) -> NSView {
    let identity = NSStackView()
    identity.orientation = .horizontal
    identity.alignment = .centerY
    identity.spacing = 12
    if let providerId = status.providerId {
      let mark = NSImageView()
      mark.image = ManjianCloudProviderMark.image(for: providerId, size: 26)
      mark.imageScaling = .scaleNone
      mark.widthAnchor.constraint(equalToConstant: 26).isActive = true
      mark.heightAnchor.constraint(equalToConstant: 26).isActive = true
      mark.setAccessibilityElement(false)
      identity.addArrangedSubview(mark)
    }
    if let label = status.label ?? (id == "bangumi" ? "连接状态" : nil) {
      let labelView = NSTextField(labelWithString: label)
      labelView.font = .systemFont(ofSize: 15, weight: .medium)
      labelView.setContentCompressionResistancePriority(.required, for: .horizontal)
      identity.addArrangedSubview(labelView)
    }
    let showsAccountNames = id != "bangumi" && !status.accountNames.isEmpty
    if showsAccountNames {
      let names = accountNameStack()
      showAccountNames(status.accountNames, in: names)
      identity.addArrangedSubview(names)
    }
    let (symbol, tint): (String, NSColor)
    switch status.tone {
    case "good": (symbol, tint) = ("checkmark.circle.fill", .systemGreen)
    case "caution": (symbol, tint) = ("exclamationmark.circle.fill", .systemOrange)
    case "busy": (symbol, tint) = ("clock", .controlAccentColor)
    default: (symbol, tint) = ("minus.circle", .secondaryLabelColor)
    }
    let indicator = NSImageView()
    indicator.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
      .withSymbolConfiguration(.init(pointSize: 16, weight: .medium))
    indicator.contentTintColor = tint
    indicator.imageScaling = .scaleNone
    indicator.setAccessibilityElement(false)
    let state = NSTextField(labelWithString: status.text)
    state.font = .systemFont(ofSize: 14, weight: .medium)
    state.textColor = status.tone == "neutral" ? .secondaryLabelColor : .labelColor
    let badge = NSStackView(views: [indicator, state])
    badge.orientation = .horizontal
    badge.alignment = .centerY
    badge.spacing = 7
    let hasIdentity = !identity.arrangedSubviews.isEmpty
    let heading = alignedRow(
      leading: hasIdentity ? identity : badge,
      trailing: hasIdentity ? badge : nil,
      minimumHeight: status.providerId != nil ? 48 : 34,
      verticalPadding: showsAccountNames ? 8 : 0
    )
    if status.details.isEmpty { return heading }

    let summary = NSStackView(views: [heading])
    summary.orientation = .vertical
    summary.alignment = .leading
    summary.spacing = 6
    heading.widthAnchor.constraint(equalTo: summary.widthAnchor).isActive = true
    for detail in status.details {
      let label = NSTextField(wrappingLabelWithString: detail)
      label.font = .systemFont(ofSize: 14)
      label.textColor = .secondaryLabelColor
      summary.addArrangedSubview(label)
      label.widthAnchor.constraint(equalTo: summary.widthAnchor).isActive = true
    }
    return summary
  }

  private func accountNameStack() -> NSStackView {
    let names = NSStackView()
    names.orientation = .vertical
    names.alignment = .leading
    names.spacing = 3
    return names
  }

  private func showAccountNames(_ values: [String], in names: NSStackView) {
    for view in names.arrangedSubviews {
      names.removeArrangedSubview(view)
      view.removeFromSuperview()
    }
    for value in values {
      let label = NSTextField(wrappingLabelWithString: value)
      label.font = .systemFont(ofSize: 14)
      label.textColor = .secondaryLabelColor
      label.lineBreakMode = .byCharWrapping
      label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
      names.addArrangedSubview(label)
      label.widthAnchor.constraint(equalTo: names.widthAnchor).isActive = true
    }
    names.isHidden = values.isEmpty
  }

  private func alignedRow(
    leading: NSView, trailing: NSView?, minimumHeight: CGFloat, verticalPadding: CGFloat = 0
  ) -> NSView {
    let row = NSView()
    leading.translatesAutoresizingMaskIntoConstraints = false
    row.addSubview(leading)
    NSLayoutConstraint.activate([
      row.heightAnchor.constraint(greaterThanOrEqualToConstant: minimumHeight),
      leading.leadingAnchor.constraint(equalTo: row.leadingAnchor),
      leading.centerYAnchor.constraint(equalTo: row.centerYAnchor),
      leading.topAnchor.constraint(greaterThanOrEqualTo: row.topAnchor, constant: verticalPadding),
      leading.bottomAnchor.constraint(lessThanOrEqualTo: row.bottomAnchor, constant: -verticalPadding),
    ])
    if let trailing {
      trailing.translatesAutoresizingMaskIntoConstraints = false
      row.addSubview(trailing)
      NSLayoutConstraint.activate([
        trailing.trailingAnchor.constraint(equalTo: row.trailingAnchor),
        trailing.centerYAnchor.constraint(equalTo: row.centerYAnchor),
        trailing.topAnchor.constraint(greaterThanOrEqualTo: row.topAnchor),
        trailing.bottomAnchor.constraint(lessThanOrEqualTo: row.bottomAnchor),
        leading.trailingAnchor.constraint(lessThanOrEqualTo: trailing.leadingAnchor, constant: -12),
      ])
    } else {
      leading.trailingAnchor.constraint(lessThanOrEqualTo: row.trailingAnchor).isActive = true
    }
    return row
  }

  private func applyStatuses() {
    let statuses = snapshot["statuses"] as? [String: [[String: Any]]] ?? [:]
    for (id, row) in statusRows {
      let items = (statuses[id] ?? []).compactMap(ActionStatus.init)
      guard row.shown != items else { continue }
      if let names = row.titleNames {
        showAccountNames(items.first?.accountNames ?? [], in: names)
      }
      for view in row.summary.arrangedSubviews {
        row.summary.removeArrangedSubview(view)
        view.removeFromSuperview()
      }
      for (index, item) in items.enumerated() {
        if index > 0 {
          let divider = NSBox()
          divider.boxType = .separator
          row.summary.addArrangedSubview(divider)
          divider.widthAnchor.constraint(equalTo: row.summary.widthAnchor).isActive = true
          divider.heightAnchor.constraint(equalToConstant: 1).isActive = true
        }
        let view = statusView(item, id: id)
        row.summary.addArrangedSubview(view)
        view.widthAnchor.constraint(equalTo: row.summary.widthAnchor).isActive = true
      }
      row.summary.isHidden = items.isEmpty
      row.fallback.isHidden = !items.isEmpty
      statusRows[id]?.shown = items
    }
  }

  private func showError(_ message: String = "") {
    errorLabel.stringValue = message
    errorLabel.isHidden = message.isEmpty
    errorHeight.constant = message.isEmpty ? 0 : 30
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
    applyStatuses()
    for (key, control) in controls {
      if key.hasPrefix("action.") {
        let id = String(key.dropFirst(7))
        control.isEnabled = !saving && ((snapshot["actions"] as? [String: Bool])?[id] ?? false)
        continue
      }
      control.isEnabled = !saving
      if let popup = control as? NSPopUpButton, let selected = value(for: key),
         let item = popup.itemArray.first(where: { ($0.representedObject as? NSObject)?.isEqual(selected) == true }) {
        popup.select(item)
      } else if let slider = control as? NSSlider, let number = value(for: key) as? NSNumber {
        slider.doubleValue = number.doubleValue
        brightnessLabel?.stringValue = "\(Int((number.doubleValue * 100).rounded()))%"
      } else if let toggle = control as? NSSwitch, let selected = value(for: key) as? Bool {
        toggle.state = selected ? .on : .off
      }
    }
  }

  private func change(_ key: String?, _ value: Any) {
    guard let key, !saving else { return }
    saving = true
    showError()
    applyValues()
    channel.invokeMethod("change", arguments: ["key": key, "value": value]) { [weak self] result in
      guard let self else { return }
      self.saving = false
      if let saved = result as? [String: Any] {
        self.snapshot = saved
        self.applyValues()
      } else {
        self.showError((result as? FlutterError)?.message ?? "设置未能保存，请重试。")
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
  @objc private func changeToggle(_ control: NSSwitch) { change(control.identifier?.rawValue, control.state == .on) }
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
