import Cocoa
import FlutterMacOS

/// AppKit presents the shared Dart catalogue. It does not persist preferences
/// or alter global UserDefaults; NSApp.appearance is owned by the app bridge.
final class ManjianSettingsWindow: NSObject, NSToolbarDelegate, NSWindowDelegate, NSSearchFieldDelegate {
  private enum Category: String, CaseIterable {
    case general, reading, accounts, data, shortcuts, help
    var title: String {
      switch self {
      case .general: return ManjianLocale.text("通用", "一般")
      case .reading: return ManjianLocale.text("阅读", "閲覧")
      case .accounts: return ManjianLocale.text("账号", "アカウント")
      case .data: return ManjianLocale.text("数据", "データ")
      case .shortcuts: return ManjianLocale.text("快捷键", "ショートカット")
      case .help: return ManjianLocale.text("帮助", "ヘルプ")
      }
    }
    var symbol: String {
      switch self {
      case .general: return "gearshape"
      case .reading: return "book"
      case .accounts: return "person.crop.circle"
      case .data: return "externaldrive"
      case .shortcuts: return "keyboard"
      case .help: return "questionmark.circle"
      }
    }
    var identifier: NSToolbarItem.Identifier { .init("manjian.settings.\(rawValue)") }
  }

  private let channel: FlutterMethodChannel
  private let showLibrary: () -> Void
  private var presentingLibraryDialog = false
  private static let categoriesItem = NSToolbarItem.Identifier("manjian.settings.categories")
  private let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 720, height: 620),
    styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
  private let search = NSSearchField()
  private let scroll = NSScrollView()
  private let errorLabel = NSTextField(wrappingLabelWithString: "")
  private var snapshot: [String: Any] = [:]
  private var category = Category.general
  private weak var categoriesControl: NSToolbarItemGroup?
  private weak var solidCategoriesControl: NSSegmentedControl?
  private var categoriesUseGlass = false
  private var controls: [String: NSControl] = [:]
  private var brightnessLabel: NSTextField?
  private var systemLabel: NSTextField?
  private var skinPreview: ManjianSkinPreview?
  private var libraryPreviews: [String: NSImageView] = [:]
  private var bridgeId: String?
  private var revision = -1
  private var saving = false
  private var requestGeneration = 0
  private var hasShown = false
  private var observer: NSObjectProtocol?
  private var glassObserver: NSObjectProtocol?
  private var windowBackdrop: ManjianWindowBackdrop?
  private var opaqueWindowAppearance: (background: NSColor?, isOpaque: Bool)?

  var visibleWindow: NSWindow? { window.isVisible ? window : nil }

  init(channel: FlutterMethodChannel, showLibrary: @escaping () -> Void) {
    self.channel = channel
    self.showLibrary = showLibrary
    super.init()
    window.title = ManjianLocale.text("漫笺设置", "漫箋の設定")
    window.identifier = .init("manjian-settings-window")
    window.isReleasedWhenClosed = false
    window.minSize = NSSize(width: 570, height: 440)
    window.delegate = self
    window.setFrameAutosaveName("ManjianSettingsWindow")
    let toolbar = NSToolbar(identifier: "ManjianSettingsToolbar")
    toolbar.delegate = self
    toolbar.allowsUserCustomization = false
    if #available(macOS 26.0, *) {
      categoriesUseGlass = ManjianGlassPolicy.usesGlass
      toolbar.displayMode = .iconOnly
      toolbar.allowsDisplayModeCustomization = false
      toolbar.centeredItemIdentifiers = [Self.categoriesItem]
      window.toolbarStyle = .unifiedCompact
    } else {
      toolbar.displayMode = .iconAndLabel
      toolbar.selectedItemIdentifier = category.identifier
      window.toolbarStyle = .preference
    }
    window.toolbar = toolbar
    let root = NSView()
    window.contentView = root
    search.placeholderString = ManjianLocale.text("搜索设置", "設定を検索")
    search.delegate = self
    search.sendsSearchStringImmediately = true
    search.translatesAutoresizingMaskIntoConstraints = false
    scroll.translatesAutoresizingMaskIntoConstraints = false
    scroll.hasVerticalScroller = true
    scroll.autohidesScrollers = true
    scroll.drawsBackground = false
    errorLabel.translatesAutoresizingMaskIntoConstraints = false
    errorLabel.font = .systemFont(ofSize: 12)
    errorLabel.textColor = .systemRed
    errorLabel.maximumNumberOfLines = 2
    root.addSubview(search)
    root.addSubview(scroll)
    root.addSubview(errorLabel)
    NSLayoutConstraint.activate([
      search.topAnchor.constraint(equalTo: root.topAnchor, constant: 14),
      search.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 24),
      search.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -24),
      scroll.topAnchor.constraint(equalTo: search.bottomAnchor, constant: 8),
      scroll.leadingAnchor.constraint(equalTo: root.leadingAnchor),
      scroll.trailingAnchor.constraint(equalTo: root.trailingAnchor),
      scroll.bottomAnchor.constraint(equalTo: errorLabel.topAnchor, constant: -6),
      errorLabel.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 24),
      errorLabel.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -24),
      errorLabel.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -10),
    ])
    observer = NSWorkspace.shared.notificationCenter.addObserver(
      forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification,
      object: nil, queue: .main) { [weak self] _ in self?.refreshSystemLabel() }
    glassObserver = NotificationCenter.default.addObserver(
      forName: ManjianGlassPolicy.didChange, object: nil, queue: .main
    ) { [weak self] _ in self?.refreshGlass() }
  }

  deinit {
    if let observer { NSWorkspace.shared.notificationCenter.removeObserver(observer) }
    if let glassObserver { NotificationCenter.default.removeObserver(glassObserver) }
  }

  func show(_ arguments: [String: Any]) {
    accept(arguments, opening: true)
    if presentingLibraryDialog { return }
    if let name = arguments["initialCategory"] as? String, let next = Category(rawValue: name) {
      category = next
      updateCategorySelection()
      search.stringValue = ""
    }
    errorLabel.stringValue = ""
    render()
    if !hasShown { window.center(); hasShown = true }
    showWindow()
  }

  private func showWindow() {
    if NSApp.isActive { window.makeKeyAndOrderFront(nil) }
    else { window.orderFront(nil) }
  }

  func setWindowBackgroundMaterial(_ active: Bool) {
    if active {
      guard windowBackdrop == nil, let root = window.contentView else { return }
      opaqueWindowAppearance = (window.backgroundColor, window.isOpaque)
      window.isOpaque = false
      window.backgroundColor = .clear
      let backdrop = ManjianWindowBackdrop(frame: root.bounds)
      root.addSubview(backdrop, positioned: .below, relativeTo: nil)
      windowBackdrop = backdrop
    } else {
      guard let previous = opaqueWindowAppearance else { return }
      windowBackdrop?.removeFromSuperview()
      windowBackdrop = nil
      window.backgroundColor = previous.background
      window.isOpaque = previous.isOpaque
      opaqueWindowAppearance = nil
    }
    window.invalidateShadow()
  }

  func refreshLanguage() {
    window.title = ManjianLocale.text("漫笺设置", "漫箋の設定")
    search.placeholderString = ManjianLocale.text("搜索设置", "設定を検索")
    if let toolbar = window.toolbar {
      for item in toolbar.items {
        if item.itemIdentifier == Self.categoriesItem {
          let label = ManjianLocale.text("设置分类", "設定カテゴリ")
          item.label = label
          item.paletteLabel = label
          if let solid = solidCategoriesControl {
            for (index, cat) in Category.allCases.enumerated() {
              solid.setLabel(cat.title, forSegment: index)
            }
          } else if let group = categoriesControl {
            for (index, cat) in Category.allCases.enumerated() where index < group.subitems.count {
              group.subitems[index].label = cat.title
              group.subitems[index].title = cat.title
            }
          }
        } else if let cat = Category.allCases.first(where: { $0.identifier == item.itemIdentifier }) {
          item.label = cat.title
          item.paletteLabel = cat.title
        }
      }
    }
    refreshSystemLabel()
    if !snapshot.isEmpty {
      render(preserveScroll: true)
    }
  }

  func update(_ arguments: [String: Any]) {
    let prior = snapshot["statuses"] as? NSDictionary
    let priorActions = snapshot["actions"] as? NSDictionary
    let priorSections = snapshot["sections"] as? NSArray
    guard accept(arguments, opening: false) else { return }
    if prior != (snapshot["statuses"] as? NSDictionary) ||
       priorActions != (snapshot["actions"] as? NSDictionary) ||
       priorSections != (snapshot["sections"] as? NSArray) {
      render(preserveScroll: true)
    } else {
      applyValues()
    }
  }

  private func refreshGlass() {
    let next = ManjianGlassPolicy.usesGlass
    guard #available(macOS 26.0, *), categoriesUseGlass != next else { return }
    categoriesUseGlass = next
    guard let toolbar = window.toolbar,
          let index = toolbar.items.firstIndex(where: { $0.itemIdentifier == Self.categoriesItem }) else { return }
    let focused = window.firstResponder as? NSView
    let control = categoriesControl?.view ?? solidCategoriesControl
    let focusCategory = focused.flatMap { focus in
      control.map { focus === $0 || focus.isDescendant(of: $0) }
    } ?? false
    toolbar.removeItem(at: index)
    toolbar.insertItem(withItemIdentifier: Self.categoriesItem, at: index)
    if focusCategory { window.makeFirstResponder(categoriesControl?.view ?? solidCategoriesControl) }
  }

  /// Reject late responses from a closed bridge or an older request. Device
  /// clocks are not involved in ordering a window's preference snapshots.
  @discardableResult
  private func accept(_ arguments: [String: Any], opening: Bool) -> Bool {
    let epoch = arguments["bridgeId"] as? String ?? "legacy"
    let next = (arguments["snapshotRevision"] as? NSNumber)?.intValue ?? 0
    if !opening && bridgeId != nil && epoch != bridgeId { return false }
    if epoch == bridgeId && next < revision { return false }
    bridgeId = epoch
    revision = next
    snapshot = arguments
    return true
  }

  func close() {
    requestGeneration += 1
    presentingLibraryDialog = false
    saving = false
    window.close()
  }
  func windowWillClose(_ notification: Notification) {
    requestGeneration += 1
    saving = false
    presentingLibraryDialog = false
  }
  func windowDidBecomeKey(_ notification: Notification) {
    let generation = requestGeneration
    channel.invokeMethod("getSnapshot", arguments: nil) { [weak self] result in
      guard let self, self.requestGeneration == generation,
            let values = result as? [String: Any] else { return }
      self.update(values)
    }
    refreshSystemLabel()
  }
  func controlTextDidChange(_ obj: Notification) { render() }

  func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
    if #available(macOS 26.0, *) { return [Self.categoriesItem] }
    return Category.allCases.map(\.identifier)
  }
  func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
    toolbarAllowedItemIdentifiers(toolbar)
  }
  func toolbarSelectableItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
    if #available(macOS 26.0, *) { return [] }
    return Category.allCases.map(\.identifier)
  }
  func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier identifier: NSToolbarItem.Identifier,
               willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
    if identifier == Self.categoriesItem {
      if !categoriesUseGlass {
        let control = NSSegmentedControl(labels: Category.allCases.map(\.title),
          trackingMode: .selectOne, target: self, action: #selector(selectSolidCategory(_:)))
        control.segmentStyle = .rounded
        control.selectedSegment = Category.allCases.firstIndex(of: category) ?? 0
        let item = NSToolbarItem(itemIdentifier: identifier)
        item.label = ManjianLocale.text("设置分类", "設定カテゴリ")
        item.paletteLabel = item.label
        item.autovalidates = false
        item.view = control
        item.isBordered = false
        solidCategoriesControl = control
        categoriesControl = nil
        return item
      }
      let item = NSToolbarItemGroup(itemIdentifier: identifier,
        titles: Category.allCases.map(\.title), selectionMode: .selectOne,
        labels: Category.allCases.map(\.title), target: self, action: #selector(selectGroupedCategory(_:)))
      item.label = ManjianLocale.text("设置分类", "設定カテゴリ")
      item.paletteLabel = item.label
      item.autovalidates = false
      item.selectedIndex = Category.allCases.firstIndex(of: category) ?? 0
      categoriesControl = item
      solidCategoriesControl = nil
      return item
    }
    guard let value = Category.allCases.first(where: { $0.identifier == identifier }) else { return nil }
    let item = NSToolbarItem(itemIdentifier: identifier)
    item.label = value.title
    item.paletteLabel = value.title
    item.image = NSImage(systemSymbolName: value.symbol, accessibilityDescription: value.title)
    item.target = self
    item.action = #selector(selectCategory(_:))
    return item
  }
  @objc private func selectCategory(_ sender: NSToolbarItem) {
    guard let next = Category.allCases.first(where: { $0.identifier == sender.itemIdentifier }) else { return }
    select(next)
  }

  @objc private func selectGroupedCategory(_ sender: NSToolbarItemGroup) {
    let index = sender.selectedIndex
    guard Category.allCases.indices.contains(index) else { return }
    select(Category.allCases[index])
  }

  @objc private func selectSolidCategory(_ sender: NSSegmentedControl) {
    let index = sender.selectedSegment
    guard Category.allCases.indices.contains(index) else { return }
    select(Category.allCases[index])
  }

  private func select(_ next: Category) {
    category = next
    updateCategorySelection()
    search.stringValue = ""
    render()
  }

  private func updateCategorySelection() {
    if let categoriesControl {
      categoriesControl.selectedIndex = Category.allCases.firstIndex(of: category) ?? 0
    } else if let solidCategoriesControl {
      solidCategoriesControl.selectedSegment = Category.allCases.firstIndex(of: category) ?? 0
    } else {
      window.toolbar?.selectedItemIdentifier = category.identifier
    }
  }

  private func label(_ text: String, small: Bool = false) -> NSTextField {
    let view = NSTextField(wrappingLabelWithString: text)
    view.font = .systemFont(ofSize: small ? 12 : 13)
    if small { view.textColor = .secondaryLabelColor }
    return view
  }
  private func vertical(_ views: [NSView], spacing: CGFloat = 10,
      insets: NSEdgeInsets = NSEdgeInsets(top: 0, left: 0, bottom: 0, right: 0)) -> NSStackView {
    let stack = NSStackView(views: views)
    stack.orientation = .vertical
    stack.alignment = .leading
    stack.spacing = spacing
    stack.edgeInsets = insets
    for view in views {
      view.widthAnchor.constraint(equalTo: stack.widthAnchor,
        constant: -(insets.left + insets.right)).isActive = true
    }
    return stack
  }

  private func render(preserveScroll: Bool = false) {
    let oldPoint = scroll.contentView.bounds.origin
    controls.removeAll()
    brightnessLabel = nil
    systemLabel = nil
    skinPreview = nil
    libraryPreviews.removeAll()
    let query = search.stringValue.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    let actions = snapshot["actions"] as? [String: Bool] ?? [:]
    var views: [NSView] = []
    for section in snapshot["sections"] as? [[String: Any]] ?? [] {
      let group = section["category"] as? String ?? ""
      if query.isEmpty && group != category.rawValue { continue }
      let title = section["title"] as? String ?? ""
      let description = section["description"] as? String ?? ""
      let items = (section["items"] as? [[String: Any]] ?? []).filter { item in
        let id = item["id"] as? String ?? ""
        if item["kind"] as? String == "action" && actions[id] != true &&
           !["accounts", "backup", "notes", "nutstoreSyncNow"].contains(id) { return false }
        let choices = (item["options"] as? [[String: String]] ?? []).compactMap { $0["label"] }.joined(separator: " ")
        let haystack = [title, description, item["title"] as? String ?? "", item["detail"] as? String ?? "", choices].joined(separator: " ")
        return query.isEmpty || haystack.lowercased().contains(query)
      }
      let system = section["id"] as? String == "system"
      if items.isEmpty && !(system && (query.isEmpty || description.lowercased().contains(query))) { continue }
      let header = label(query.isEmpty ? title : "\(Category(rawValue: group)?.title ?? group) · \(title)")
      header.font = .systemFont(ofSize: 14, weight: .semibold)
      views.append(header)
      var rows: [NSView] = []
      for (index, item) in items.enumerated() {
        if group == "accounts" && index > 0 {
          let divider = NSBox()
          divider.boxType = .separator
          rows.append(divider)
        }
        rows.append(makeRow(item))
      }
      if system {
        let status = label("", small: true)
        status.setContentHuggingPriority(.defaultLow, for: .horizontal)
        status.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        systemLabel = status
        let open = NSButton(title: ManjianLocale.text("打开 macOS 系统设置…", "macOS システム設定を開く…"), target: self, action: #selector(openSystemSettings))
        open.bezelStyle = .rounded
        open.setContentHuggingPriority(.defaultHigh, for: .horizontal)
        open.setContentCompressionResistancePriority(.required, for: .horizontal)
        let row = NSStackView(views: [status, open])
        row.orientation = .horizontal
        row.distribution = .fill
        row.alignment = .centerY
        row.spacing = 12
        rows.append(row)
      }
      let box = ManjianSettingsSectionView()
      let content = vertical(rows, spacing: 12,
        insets: NSEdgeInsets(top: 14, left: 16, bottom: 14, right: 16))
      content.translatesAutoresizingMaskIntoConstraints = false
      box.addSubview(content)
      NSLayoutConstraint.activate([
        content.leadingAnchor.constraint(equalTo: box.leadingAnchor),
        content.trailingAnchor.constraint(equalTo: box.trailingAnchor),
        content.topAnchor.constraint(equalTo: box.topAnchor),
        content.bottomAnchor.constraint(equalTo: box.bottomAnchor),
      ])
      views.append(box)
      if !description.isEmpty { views.append(label(description, small: true)) }
    }
    if views.isEmpty { views.append(label(ManjianLocale.text("没有匹配的设置。尝试“外观”“亮度”或“同步”。", "一致する設定がありません。「外観」「明るさ」「同期」などで検索してみてください。"))) }
    let stack = vertical(views, spacing: 12,
      insets: NSEdgeInsets(top: 12, left: 24, bottom: 24, right: 24))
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
    applyValues()
    if preserveScroll { scroll.contentView.scroll(to: oldPoint); scroll.reflectScrolledClipView(scroll.contentView) }
  }

  private func makeRow(_ item: [String: Any]) -> NSView {
    let id = item["id"] as? String ?? ""
    let title = item["title"] as? String ?? ""
    let kind = item["kind"] as? String ?? ""
    let image = NSImageView(image: NSImage(systemSymbolName: item["symbol"] as? String ?? "gearshape",
      accessibilityDescription: nil) ?? NSImage())
    image.widthAnchor.constraint(equalToConstant: 20).isActive = true
    image.heightAnchor.constraint(equalToConstant: 20).isActive = true
    let name = label(title)
    name.setContentHuggingPriority(.defaultLow, for: .horizontal)
    name.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    let control: NSControl
    switch kind {
    case "choice":
      let menu = NSPopUpButton(frame: .zero, pullsDown: false)
      for choice in item["options"] as? [[String: String]] ?? [] {
        menu.addItem(withTitle: choice["label"] ?? "")
        menu.lastItem?.representedObject = choice["value"]
        if id == "skin" {
          menu.lastItem?.image = ManjianSkinPreview.menuImage(choice)
        }
      }
      menu.widthAnchor.constraint(equalToConstant: id == "skin" ? 154 : 180).isActive = true
      control = menu
    case "shortcut":
      let button = NSButton(title: "", target: self, action: #selector(recordShortcut(_:)))
      button.bezelStyle = .rounded
      control = button
    case "toggle": control = NSSwitch()
    case "slider":
      let slider = NSSlider(value: 1, minValue: 0.2, maxValue: 1, target: nil, action: nil)
      slider.isContinuous = false
      slider.widthAnchor.constraint(equalToConstant: 160).isActive = true
      control = slider
    default:
      let button = NSButton(title: item["button"] as? String ?? ManjianLocale.text("管理…", "管理…"), target: self, action: #selector(action(_:)))
      button.bezelStyle = .rounded
      control = button
    }
    control.identifier = .init(id)
    control.setAccessibilityLabel(title)
    control.setContentHuggingPriority(.defaultHigh, for: .horizontal)
    control.setContentCompressionResistancePriority(.required, for: .horizontal)
    control.target = self
    switch kind {
    case "action":
      control.action = item["opensLibraryDialog"] as? Bool == true
        ? #selector(libraryAction(_:)) : #selector(action(_:))
    case "shortcut": control.action = #selector(recordShortcut(_:))
    default: control.action = #selector(change(_:))
    }
    controls[id] = control
    var rowViews: [NSView] = [image, name, control]
    if kind == "slider" {
      let value = label("100%", small: true)
      value.widthAnchor.constraint(equalToConstant: 40).isActive = true
      brightnessLabel = value
      rowViews.append(value)
    }
    if id == "skin" {
      let preview = ManjianSkinPreview(options: item["options"] as? [[String: String]] ?? [])
      preview.heightAnchor.constraint(equalToConstant: 58).isActive = true
      preview.widthAnchor.constraint(equalToConstant: 198).isActive = true
      skinPreview = preview
      rowViews.append(preview)
    } else if item["preview"] as? Bool == true {
      let preview = NSImageView()
      preview.widthAnchor.constraint(equalToConstant: 130).isActive = true
      preview.heightAnchor.constraint(equalToConstant: 58).isActive = true
      preview.imageScaling = .scaleNone
      libraryPreviews[id] = preview
      rowViews.append(preview)
    }
    let row = NSStackView(views: rowViews)
    row.orientation = .horizontal
    row.distribution = .fill
    row.alignment = .centerY
    row.spacing = 12
    var contents: [NSView] = [row]
    if kind == "action" {
      let statuses = (snapshot["statuses"] as? [String: [[String: Any]]])?[id] ?? []
      if statuses.isEmpty {
        contents.append(label((snapshot["actions"] as? [String: Bool])?[id] == true
          ? item["detail"] as? String ?? "" : ManjianLocale.text("当前不可用", "現在利用できません"), small: true))
      }
      if ["accounts", "bangumi"].contains(id), !statuses.isEmpty {
        let details = vertical(statuses.map { statusRow($0, alignStatus: true) }, spacing: 8,
          insets: NSEdgeInsets(top: 2, left: 32, bottom: 3, right: 0))
        contents.append(details)
      } else {
        for status in statuses { contents.append(statusRow(status)) }
      }
    } else if let detail = item["detail"] as? String, !detail.isEmpty {
      contents.append(label(detail, small: true))
    }
    return vertical(contents, spacing: 8)
  }

  private func statusRow(_ status: [String: Any], alignStatus: Bool = false) -> NSView {
    var pieces: [NSView] = []
    if let provider = status["providerId"] as? String,
       let image = ManjianCloudProviderMark.image(for: provider, size: 24) {
      let icon = NSImageView(image: image)
      icon.widthAnchor.constraint(equalToConstant: 24).isActive = true
      icon.heightAnchor.constraint(equalToConstant: 24).isActive = true
      pieces.append(icon)
    }
    let names = (status["accountNames"] as? [String] ?? []).joined(separator: "、")
    let identity = [status["label"] as? String ?? "", names].filter { !$0.isEmpty }.joined(separator: " · ")
    if !identity.isEmpty {
      let name = label(identity)
      if alignStatus { name.setContentHuggingPriority(.defaultLow, for: .horizontal) }
      pieces.append(name)
    }
    let text = label(status["text"] as? String ?? "", small: true)
    switch status["tone"] as? String {
    case "good": text.textColor = .systemGreen
    case "caution": text.textColor = .systemOrange
    case "busy": text.textColor = .controlAccentColor
    default: break
    }
    if alignStatus {
      text.setContentHuggingPriority(.required, for: .horizontal)
      text.setContentCompressionResistancePriority(.required, for: .horizontal)
    }
    pieces.append(text)
    let row = NSStackView(views: pieces)
    row.spacing = 10
    var lines: [NSView] = [row]
    lines += (status["details"] as? [String] ?? []).map { label($0, small: true) }
    return vertical(lines, spacing: 5)
  }

  private func value(_ id: String) -> Any? {
    id.hasPrefix("reader.") ? (snapshot["reader"] as? [String: Any])?[String(id.dropFirst(7))] : snapshot[id]
  }
  private func applyValues() {
    skinPreview?.show(valueText(value("skin")))
    for (id, preview) in libraryPreviews {
      preview.image = libraryPreview(id, value: value(id))
    }
    for (id, control) in controls {
      if id.hasPrefix("shortcut."), let button = control as? NSButton {
        button.title = valueText(value(id))
      } else if let menu = control as? NSPopUpButton {
        if let item = menu.itemArray.first(where: {
          valueText($0.representedObject) == valueText(value(id))
        }) { menu.select(item) }
      } else if let toggle = control as? NSSwitch {
        toggle.state = value(id) as? Bool == true ? .on : .off
      } else if let slider = control as? NSSlider {
        slider.doubleValue = (value(id) as? NSNumber)?.doubleValue ?? 1
        brightnessLabel?.stringValue = "\(Int((slider.doubleValue * 100).rounded()))%"
      }
      control.isEnabled = !saving && (settingIsAction(id)
        ? (snapshot["actions"] as? [String: Bool])?[id] == true : true)
    }
    refreshSystemLabel()
  }
  private func libraryPreview(_ id: String, value: Any?) -> NSImage {
    let selection = valueText(value)
    let skin = (snapshot["sections"] as? [[String: Any]])?
      .compactMap { $0["items"] as? [[String: Any]] }.flatMap { $0 }
      .first { $0["id"] as? String == "skin" }?["options"] as? [[String: String]]
    let option = skin?.first { $0["value"] == valueText(self.value("skin")) }
    let mode = window.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? "dark" : "light"
    let canvas = ManjianSkinPreview.color(option?[mode + "Canvas"]) ?? .controlBackgroundColor
    let sidebar = ManjianSkinPreview.color(option?[mode + "Sidebar"]) ?? .windowBackgroundColor
    let accent = ManjianSkinPreview.color(option?[mode + "Accent"]) ?? .controlAccentColor
    return NSImage(size: NSSize(width: 130, height: 58), flipped: false) { rect in
      let frame = NSBezierPath(roundedRect: rect.insetBy(dx: 0.5, dy: 0.5), xRadius: 6, yRadius: 6)
      func block(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ color: NSColor) {
        color.setFill()
        NSBezierPath(roundedRect: NSRect(x: x, y: y, width: w, height: h), xRadius: 2, yRadius: 2).fill()
      }
      func text(_ value: String, _ x: CGFloat, _ y: CGFloat, _ size: CGFloat, color: NSColor = .labelColor) {
        (value as NSString).draw(at: NSPoint(x: x, y: y), withAttributes: [
          .font: NSFont.systemFont(ofSize: size, weight: .medium), .foregroundColor: color,
        ])
      }
      let inks = [
        NSColor(srgbRed: 0.24, green: 0.37, blue: 0.50, alpha: 1),
        NSColor(srgbRed: 0.48, green: 0.26, blue: 0.39, alpha: 1),
        NSColor(srgbRed: 0.28, green: 0.43, blue: 0.34, alpha: 1),
      ]
      func cover(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ index: Int) {
        let path = NSBezierPath(roundedRect: NSRect(x: x, y: y, width: w, height: h), xRadius: 2, yRadius: 2)
        inks[index % inks.count].setFill()
        path.fill()
        NSGraphicsContext.saveGraphicsState()
        path.addClip()
        NSColor.white.withAlphaComponent(0.22).setFill()
        let sweep = NSBezierPath()
        sweep.move(to: NSPoint(x: x, y: y))
        sweep.line(to: NSPoint(x: x + w, y: y + h * 0.65))
        sweep.line(to: NSPoint(x: x + w, y: y + h * 0.31))
        sweep.line(to: NSPoint(x: x + w * 0.35, y: y))
        sweep.close()
        sweep.fill()
        block(x + w * 0.18, y + h * 0.78, w * 0.58, max(1, h * 0.08), .white.withAlphaComponent(0.85))
        NSGraphicsContext.restoreGraphicsState()
      }
      NSGraphicsContext.saveGraphicsState()
      frame.addClip()
      canvas.setFill()
      rect.fill()
      block(0, 0, 19, 58, sidebar)
      for y in [CGFloat(42), 34, 26] { block(5, y, 9, 2, accent.withAlphaComponent(y == 42 ? 0.65 : 0.22)) }
      switch id {
      case "homeProgressStyle":
        cover(26, 8, 25, 41, 0)
        text(ManjianLocale.text("第 1 卷", "第 1 巻"), 58, 33, 8)
        if selection == "percentage" {
          text("64%", 98, 33, 9, color: accent)
        } else {
          block(58, 24, 59, 3, accent.withAlphaComponent(0.17))
          block(58, 24, 38, 3, accent)
          text(ManjianLocale.text("第 64 / 100 页", "64 / 100 ページ"), 58, 12, 7, color: .secondaryLabelColor)
        }
      case "volumeReadingStyle":
        for index in 0..<2 {
          let y = CGFloat(32 - index * 23)
          if selection != "buttons" {
            block(24, y - 3, 100, 22, index == 0 ? sidebar : NSColor.systemGreen.withAlphaComponent(0.16))
          }
          cover(28, y, 11, 16, index)
          text(ManjianLocale.text("第 \(index + 1) 卷", "第 \(index + 1) 巻"), 45, y + 3, 8)
          if selection == "buttons" {
            let dot = NSBezierPath(ovalIn: NSRect(x: 109, y: y + 4, width: 8, height: 8))
            if index == 0 { NSColor.tertiaryLabelColor.setStroke(); dot.stroke() }
            else { NSColor.systemGreen.withAlphaComponent(0.55).setFill(); dot.fill() }
          } else {
            text(index == 0 ? ManjianLocale.text("未读", "未読") : ManjianLocale.text("已读", "既読"), 102, y + 3, 7, color: .secondaryLabelColor)
          }
        }
      case "seriesVolumeLayout" where !selection.hasPrefix("gallery"):
        let columns = selection == "adaptive" ? 2 : 1
        let compact = selection == "compact"
        for index in 0..<(columns * (compact ? 3 : 2)) {
          let x = CGFloat(26 + (index % columns) * 49)
          let y = CGFloat(42 - (index / columns) * (compact ? 15 : 22))
          cover(x, y - 5, compact ? 8 : 11, compact ? 11 : 16, index)
          text(ManjianLocale.text("第 \(index + 1) 卷", "第 \(index + 1) 巻"), x + 15, y, 7)
          block(x + 15, y - 3, columns == 2 ? 24 : 51, 2, sidebar)
        }
      default:
        let sizes = ["128": 15.0, "160": 19.0, "200": 24.0, "240": 29.0,
                     "gallerySmall": 16.0, "galleryMedium": 22.0, "galleryLarge": 29.0]
        let width = CGFloat(sizes[selection] ?? 23)
        let height = width * 1.43
        let count = min(5, Int(100 / (width + 4)))
        for index in 0..<count {
          let x = 24 + CGFloat(index) * (width + 4)
          let y = 47 - height
          cover(x, y, width, height, index)
          if id == "showHomeComicTitles" && value as? Bool == true {
            let samples = ManjianLocale.isJapanese ? ["月と海", "紙飛行機", "星旅人"] : ["月与海", "纸飞机", "星际旅人"]
            text(samples[index % 3], x, y - 9, 5.5)
          }
          if id == "showPublicationStatusOnCovers" && value as? Bool == true {
            block(x + 2, y + height - 10, 17, 8, canvas)
            text(ManjianLocale.text("连载中", "連載中"), x + 3, y + height - 9.5, 4.5, color: accent)
          }
        }
      }
      NSGraphicsContext.restoreGraphicsState()
      accent.withAlphaComponent(0.25).setStroke()
      frame.stroke()
      return true
    }
  }

  private func settingIsAction(_ id: String) -> Bool {
    (snapshot["actions"] as? [String: Bool])?.keys.contains(id) == true
  }
  private func valueText(_ value: Any?) -> String {
    if let number = value as? NSNumber {
      let numeric = number.doubleValue
      if numeric.isFinite && numeric.rounded() == numeric {
        return String(number.intValue)
      }
      return String(numeric)
    }
    return value as? String ?? ""
  }
  private func refreshSystemLabel() {
    let on = ManjianLocale.text("开启", "オン")
    let off = ManjianLocale.text("关闭", "オフ")
    let motion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? on : off
    let contrast = NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast ? on : off
    let transparency = NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency ? on : off
    systemLabel?.stringValue = ManjianLocale.isJapanese
      ? "視差効果を減らす：\(motion) · 透明度を下げる：\(transparency) · コントラストを上げる：\(contrast)"
      : "减少动态效果：\(motion) · 减少透明度：\(transparency) · 高对比度：\(contrast)"
  }
  @objc private func openSystemSettings() {
    guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.systempreferences"),
          NSWorkspace.shared.open(url) else {
      errorLabel.stringValue = ManjianLocale.text("无法打开系统设置，请从 Apple 菜单进入。", "システム設定を開けません。Apple メニューから開いてください。")
      return
    }
  }

  @objc private func action(_ sender: NSControl) {
    guard !saving, let id = sender.identifier?.rawValue else { return }
    invokeAction(id)
  }

  @objc private func libraryAction(_ sender: NSControl) {
    guard !saving, !presentingLibraryDialog, window.attachedSheet == nil,
          let id = sender.identifier?.rawValue else { return }
    presentingLibraryDialog = true
    window.orderOut(nil)
    showLibrary()
    invokeAction(id, restoreWindow: true)
  }

  private func invokeAction(_ id: String, restoreWindow: Bool = false) {
    let generation = requestGeneration
    channel.invokeMethod("action", arguments: ["id": id]) { [weak self] response in
      guard let self, self.requestGeneration == generation else { return }
      if let error = response as? FlutterError {
        self.errorLabel.stringValue = error.message ?? ManjianLocale.text("操作暂不可用。", "この操作は現在利用できません。")
      } else {
        self.errorLabel.stringValue = ""
      }
      if restoreWindow {
        self.presentingLibraryDialog = false
        self.showWindow()
      }
    }
  }
  @objc private func recordShortcut(_ sender: NSControl) {
    guard !saving, window.attachedSheet == nil, let id = sender.identifier?.rawValue,
          let keys = snapshot["shortcutKeys"] as? [String: String] else { return }
    let alert = NSAlert()
    alert.messageText = sender.accessibilityLabel() ?? ManjianLocale.text("更改快捷键", "ショートカットを変更")
    alert.informativeText = ManjianLocale.text("按下要使用的组合键。", "使用するキーの組み合わせを押してください。")
    let preview = NSTextField(labelWithString: valueText(value(id)))
    preview.font = .monospacedSystemFont(ofSize: 14, weight: .medium)
    preview.frame = NSRect(x: 0, y: 0, width: 250, height: 22)
    preview.setAccessibilityLabel(ManjianLocale.text("选定的快捷键", "選択したショートカット"))
    alert.accessoryView = preview
    let saveButton = alert.addButton(withTitle: ManjianLocale.text("保存", "保存"))
    saveButton.isEnabled = false
    saveButton.keyEquivalent = ""
    let cancelButton = alert.addButton(withTitle: ManjianLocale.text("取消", "キャンセル"))
    cancelButton.keyEquivalent = "\u{1b}"
    alert.addButton(withTitle: ManjianLocale.text("恢复默认", "デフォルトに戻す"))
    alert.addButton(withTitle: ManjianLocale.text("停用", "無効にする"))
    var draft: String?
    let alertWindow = alert.window
    let monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
      guard event.window === alertWindow,
            let character = (event.characters(byApplyingModifiers: []) ?? event.charactersIgnoringModifiers)?.lowercased(),
            let token = keys[character] else { return event }
      if event.isARepeat { return nil }
      let flags = event.modifierFlags
      var modifiers: [String] = []
      var display = ""
      if flags.contains(.control) { modifiers.append("control"); display += "Ctrl+" }
      if flags.contains(.option) { modifiers.append("alt"); display += "⌥" }
      if flags.contains(.command) { modifiers.append("meta"); display += "⌘" }
      if flags.contains(.shift) { modifiers.append("shift"); display += "⇧" }
      draft = (modifiers + [token]).joined(separator: "+")
      let labels = [
        "left": "←", "right": "→", "up": "↑", "down": "↓", "space": ManjianLocale.text("空格", "スペース"),
        "enter": "Return", "backspace": "⌫", "delete": "⌦",
        "pageUp": "Page Up", "pageDown": "Page Down", "home": "Home", "end": "End",
      ]
      preview.stringValue = display + (labels[token] ?? token.uppercased())
      saveButton.isEnabled = true
      return nil
    }
    alert.beginSheetModal(for: window) { [weak self] response in
      if let monitor { NSEvent.removeMonitor(monitor) }
      let next: String?
      switch response.rawValue - NSApplication.ModalResponse.alertFirstButtonReturn.rawValue {
      case 0: next = draft
      case 2: next = "default"
      case 3: next = "disabled"
      default: next = nil
      }
      if let next { self?.save(id, value: next) }
    }
  }

  @objc private func change(_ sender: NSControl) {
    guard !saving, let id = sender.identifier?.rawValue else { return }
    let next: Any
    if let menu = sender as? NSPopUpButton { next = menu.selectedItem?.representedObject as? String ?? "" }
    else if let toggle = sender as? NSSwitch { next = toggle.state == .on }
    else if let slider = sender as? NSSlider { next = slider.doubleValue }
    else { return }
    save(id, value: next)
  }

  private func save(_ id: String, value next: Any) {
    saving = true
    requestGeneration += 1
    let generation = requestGeneration
    applyValues()
    channel.invokeMethod("change", arguments: ["key": id, "value": next]) { [weak self] result in
      guard let self, generation == self.requestGeneration else { return }
      self.saving = false
      if let values = result as? [String: Any] {
        self.errorLabel.stringValue = ""
        self.update(values)
      } else {
        self.errorLabel.stringValue = (result as? FlutterError)?.message ?? ManjianLocale.text("设置未能保存，请重试。", "設定を保存できませんでした。もう一度お試しください。")
      }
      self.applyValues()
    }
  }
}

private final class ManjianSettingsDocumentView: NSView {
  override var isFlipped: Bool { true }
}

private final class ManjianSkinPreview: NSView {
  private let options: [[String: String]]
  private let light = NSImageView()
  private let dark = NSImageView()

  init(options: [[String: String]]) {
    self.options = options
    super.init(frame: .zero)
    func column(_ image: NSImageView, title: String) -> NSStackView {
      image.imageScaling = .scaleNone
      image.widthAnchor.constraint(equalToConstant: 94).isActive = true
      image.heightAnchor.constraint(equalToConstant: 42).isActive = true
      let name = NSTextField(labelWithString: title)
      name.font = .systemFont(ofSize: 11)
      name.textColor = .secondaryLabelColor
      let stack = NSStackView(views: [image, name])
      stack.orientation = .vertical
      stack.alignment = .centerX
      stack.spacing = 3
      return stack
    }
    let row = NSStackView(views: [column(light, title: ManjianLocale.text("浅色", "ライト")), column(dark, title: ManjianLocale.text("深色", "ダーク"))])
    row.alignment = .top
    row.spacing = 10
    row.translatesAutoresizingMaskIntoConstraints = false
    addSubview(row)
    NSLayoutConstraint.activate([
      row.leadingAnchor.constraint(equalTo: leadingAnchor),
      row.centerYAnchor.constraint(equalTo: centerYAnchor),
    ])
  }

  required init?(coder: NSCoder) { nil }

  func show(_ value: String) {
    guard let option = options.first(where: { $0["value"] == value }) else { return }
    for (view, mode) in [(light, "light"), (dark, "dark")] {
      view.image = NSImage(size: NSSize(width: 94, height: 42), flipped: false) { rect in
        Self.draw(option, mode: mode, in: rect)
      }
      view.setAccessibilityLabel((option["label"] ?? "") + (mode == "light" ? ManjianLocale.text("浅色预览", "ライトプレビュー") : ManjianLocale.text("深色预览", "ダークプレビュー")))
    }
  }

  static func menuImage(_ option: [String: String]) -> NSImage {
    NSImage(size: NSSize(width: 42, height: 13), flipped: false) { _ in
      draw(option, mode: "light", in: NSRect(x: 0, y: 0, width: 19, height: 13))
        && draw(option, mode: "dark", in: NSRect(x: 23, y: 0, width: 19, height: 13))
    }
  }

  static func color(_ hex: String?) -> NSColor? {
    guard let hex, let rgb = UInt32(hex, radix: 16) else { return nil }
    return NSColor(srgbRed: CGFloat((rgb >> 16) & 255) / 255,
                   green: CGFloat((rgb >> 8) & 255) / 255,
                   blue: CGFloat(rgb & 255) / 255, alpha: 1)
  }

  private static func draw(_ option: [String: String], mode: String, in rect: NSRect) -> Bool {
    guard let canvas = color(option[mode + "Canvas"]), let sidebar = color(option[mode + "Sidebar"]),
          let panel = color(option[mode + "Panel"]), let accent = color(option[mode + "Accent"]) else { return false }
    let selected = color(option[mode + "Selected"]) ?? accent.withAlphaComponent(0.22)
    let compact = rect.height < 24
    let outline = NSBezierPath(roundedRect: rect.insetBy(dx: 0.5, dy: 0.5),
                              xRadius: rect.height * 0.14, yRadius: rect.height * 0.14)
    NSGraphicsContext.saveGraphicsState()
    outline.addClip()
    canvas.setFill()
    rect.fill()
    let sidebarWidth = rect.width * 0.27
    sidebar.setFill()
    NSRect(x: rect.minX, y: rect.minY, width: sidebarWidth, height: rect.height).fill()
    accent.withAlphaComponent(0.16).setFill()
    NSRect(x: rect.minX + sidebarWidth - 0.5, y: rect.minY, width: 0.5, height: rect.height).fill()
    // Sidebar active selection pill + accent dot
    let pillRect = NSRect(
      x: rect.minX + sidebarWidth * 0.14,
      y: rect.minY + rect.height * 0.68,
      width: sidebarWidth * 0.72,
      height: max(2, rect.height * 0.16)
    )
    selected.setFill()
    NSBezierPath(roundedRect: pillRect, xRadius: pillRect.height * 0.35, yRadius: pillRect.height * 0.35).fill()
    accent.setFill()
    let dotSize = max(1.5, pillRect.height * 0.5)
    NSBezierPath(
      ovalIn: NSRect(
        x: pillRect.minX + pillRect.height * 0.25,
        y: pillRect.midY - dotSize * 0.5,
        width: dotSize,
        height: dotSize
      )
    ).fill()
    if !compact {
      let navColor = (mode == "dark" ? NSColor.white : NSColor.black).withAlphaComponent(0.14)
      navColor.setFill()
      for row in 0..<2 {
        let navRect = NSRect(
          x: pillRect.minX,
          y: rect.minY + rect.height * (0.48 - CGFloat(row) * 0.16),
          width: pillRect.width * (row == 0 ? 0.78 : 0.62),
          height: 2
        )
        NSBezierPath(roundedRect: navRect, xRadius: 1, yRadius: 1).fill()
      }
    }
    // Main canvas cards with subtle rounded corners and hairline border
    let cardBorder = (mode == "dark" ? NSColor.white : NSColor.black).withAlphaComponent(0.10)
    for index in 0..<3 {
      let cardRect = NSRect(
        x: rect.minX + rect.width * (0.34 + CGFloat(index) * 0.20),
        y: rect.minY + rect.height * 0.16,
        width: rect.width * 0.16,
        height: rect.height * 0.46
      )
      let cardPath = NSBezierPath(
        roundedRect: cardRect,
        xRadius: compact ? 1 : 2.5,
        yRadius: compact ? 1 : 2.5
      )
      panel.setFill()
      cardPath.fill()
      if !compact {
        cardBorder.setStroke()
        cardPath.lineWidth = 0.5
        cardPath.stroke()
      }
    }
    // Accent header bar
    let accentRect = NSRect(
      x: rect.minX + rect.width * 0.34,
      y: rect.minY + rect.height * 0.73,
      width: rect.width * 0.24,
      height: max(1.5, rect.height * 0.10)
    )
    accent.setFill()
    NSBezierPath(roundedRect: accentRect, xRadius: accentRect.height * 0.45, yRadius: accentRect.height * 0.45).fill()
    NSGraphicsContext.restoreGraphicsState()
    accent.withAlphaComponent(0.30).setStroke()
    outline.lineWidth = 1
    outline.stroke()
    return true
  }
}

private final class ManjianSettingsSectionView: NSView {
  override init(frame frameRect: NSRect) {
    super.init(frame: frameRect)
    wantsLayer = true
  }
  required init?(coder: NSCoder) { super.init(coder: coder); wantsLayer = true }
  override var wantsUpdateLayer: Bool { true }
  override func viewDidChangeEffectiveAppearance() {
    super.viewDidChangeEffectiveAppearance()
    needsDisplay = true
  }
  override func updateLayer() {
    effectiveAppearance.performAsCurrentDrawingAppearance {
      layer?.backgroundColor = NSColor.controlBackgroundColor.cgColor
      layer?.borderColor = NSColor.separatorColor.cgColor
      layer?.borderWidth = 0.5
      layer?.cornerRadius = 10
    }
  }
}
