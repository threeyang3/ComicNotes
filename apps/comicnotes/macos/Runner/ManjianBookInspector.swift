import AppKit
import FlutterMacOS
import ImageIO

/// A document-modal file inspector. The library owns the projected fields and
/// supplies metadata and path updates independently as they resolve.
final class ManjianBookInspector: NSObject {
  static func register(window: NSWindow, messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(name: "comicnotes/book-inspector", binaryMessenger: messenger)
    var inspector: ManjianBookInspector?
    channel.setMethodCallHandler { [weak window] call, result in
      guard let window, let args = call.arguments as? [String: Any],
            let id = args["id"] as? Int else {
        result(FlutterMethodNotImplemented)
        return
      }
      switch call.method {
      case "show":
        guard window.attachedSheet == nil, inspector == nil else { result(false); return }
        let next = ManjianBookInspector(parent: window, id: id, arguments: args)
        inspector = next
        window.beginSheet(next.panel) { [weak window] response in
          next.isClosing = true
          inspector = nil
          next.panel.orderOut(nil)
          if let window, let view = window.contentViewController?.view, view.window === window {
            window.makeFirstResponder(view)
          }
          result(response == .OK)
        }
      case "update":
        if inspector?.id == id { inspector?.render(args, preserveScroll: true) }
        result(nil)
      case "cover":
        guard let inspector, inspector.id == id, !inspector.isClosing,
              let path = args["path"] as? String, path.hasPrefix("/") else { result(false); return }
        inspector.loadCover(path: path, crop: args["crop"] as? String, result: result)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  private let id: Int
  private let panel: InspectorPanel
  private let scroll = NSScrollView()
  private let cover = NSImageView()
  private let coverPlaceholder = NSImageView()
  private let identity = NSStackView()
  private let details = NSStackView()
  private let posterSize = NSSize(width: 86, height: 129)
  private let pageInset: CGFloat = 22
  private let preparation: String?
  private var renderedIdentity: [String] = []
  private var renderedEditionTags: [InspectorEditionTag] = []
  private var renderedSections: [NSDictionary] = []
  private var isClosing = false
  private var glassButtons: ManjianGlassButtons?

  private init(parent: NSWindow, id: Int, arguments: [String: Any]) {
    self.id = id
    preparation = arguments["preparation"] as? String
    let available = parent.contentLayoutRect.size
    let width = max(304, min(540, available.width - 28))
    let height = max(180, min(510, available.height - 24))
    panel = InspectorPanel(
      contentRect: NSRect(x: 0, y: 0, width: width, height: height),
      styleMask: [.titled, .resizable], backing: .buffered, defer: false)
    super.init()
    panel.identifier = .init("manjian-book-inspector")
    panel.title = ManjianLocale.text("文件详情", "ファイル情報")
    panel.titleVisibility = .hidden
    panel.titlebarAppearsTransparent = true
    panel.contentMinSize = NSSize(width: min(width, 350), height: min(height, 290))
    panel.isReleasedWhenClosed = false
    panel.onCancel = { [weak self] in self?.finish(.cancel) }

    let root = NSView()
    panel.contentView = root
    let heading = NSTextField(labelWithString: panel.title)
    heading.font = .systemFont(ofSize: 12, weight: .semibold)
    heading.textColor = .secondaryLabelColor
    heading.translatesAutoresizingMaskIntoConstraints = false
    root.addSubview(heading)

    scroll.translatesAutoresizingMaskIntoConstraints = false
    scroll.hasVerticalScroller = true
    scroll.autohidesScrollers = true
    scroll.drawsBackground = false
    root.addSubview(scroll)
    let document = InspectorDocument()
    document.translatesAutoresizingMaskIntoConstraints = false
    scroll.documentView = document
    let content = NSStackView()
    content.orientation = .vertical
    content.alignment = .leading
    content.spacing = 20
    content.translatesAutoresizingMaskIntoConstraints = false
    document.addSubview(content)

    let hero = makeHero()
    content.addArrangedSubview(hero)
    details.orientation = .vertical
    details.alignment = .leading
    details.spacing = 12
    content.addArrangedSubview(details)

    let divider = NSBox()
    divider.boxType = .separator
    divider.translatesAutoresizingMaskIntoConstraints = false
    root.addSubview(divider)
    let done = NSButton(title: ManjianLocale.text("完成", "完了"), target: self, action: #selector(donePressed))
    done.bezelStyle = .rounded
    done.keyEquivalent = "\r"
    done.translatesAutoresizingMaskIntoConstraints = false
    root.addSubview(done)
    panel.defaultButtonCell = done.cell as? NSButtonCell
    panel.initialFirstResponder = done

    var footerButtons = [done]
    if arguments["editable"] as? Bool == true {
      let edit = NSButton(title: ManjianLocale.text("编辑章节与资料…", "目次とメタデータを編集…"), target: self, action: #selector(editPressed))
      edit.bezelStyle = .rounded
      edit.translatesAutoresizingMaskIntoConstraints = false
      root.addSubview(edit)
      footerButtons.append(edit)
      NSLayoutConstraint.activate([
        edit.leadingAnchor.constraint(greaterThanOrEqualTo: root.leadingAnchor, constant: 20),
        edit.trailingAnchor.constraint(equalTo: done.leadingAnchor, constant: -8),
        edit.centerYAnchor.constraint(equalTo: done.centerYAnchor),
      ])
    }
    glassButtons = ManjianGlassButtons(footerButtons)

    NSLayoutConstraint.activate([
      heading.topAnchor.constraint(equalTo: root.topAnchor, constant: 5),
      heading.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 22),
      scroll.topAnchor.constraint(equalTo: heading.bottomAnchor, constant: 12),
      scroll.leadingAnchor.constraint(equalTo: root.leadingAnchor),
      scroll.trailingAnchor.constraint(equalTo: root.trailingAnchor),
      scroll.bottomAnchor.constraint(equalTo: divider.topAnchor),
      divider.leadingAnchor.constraint(equalTo: root.leadingAnchor),
      divider.trailingAnchor.constraint(equalTo: root.trailingAnchor),
      divider.bottomAnchor.constraint(equalTo: done.topAnchor, constant: -12),
      done.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -20),
      done.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -14),
      done.widthAnchor.constraint(greaterThanOrEqualToConstant: 64),
      document.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor),
      content.topAnchor.constraint(equalTo: document.topAnchor, constant: 2),
      content.leadingAnchor.constraint(equalTo: document.leadingAnchor, constant: pageInset),
      content.trailingAnchor.constraint(equalTo: document.trailingAnchor, constant: -pageInset),
      content.bottomAnchor.constraint(equalTo: document.bottomAnchor, constant: -16),
      hero.widthAnchor.constraint(equalTo: content.widthAnchor),
      details.widthAnchor.constraint(equalTo: content.widthAnchor),
    ])
    render(arguments, preserveScroll: false)
  }

  private func makeHero() -> NSView {
    let hero = NSStackView()
    hero.orientation = .horizontal
    hero.alignment = .top
    hero.spacing = 16

    let poster = NSBox()
    poster.boxType = .custom
    poster.borderWidth = 0.5
    poster.borderColor = .separatorColor
    poster.fillColor = .controlBackgroundColor
    poster.cornerRadius = 10
    poster.contentViewMargins = .zero
    let backing = NSView()
    backing.wantsLayer = true
    backing.layer?.cornerRadius = 9
    backing.layer?.masksToBounds = true
    poster.contentView = backing

    coverPlaceholder.image = NSImage(systemSymbolName: "book.closed", accessibilityDescription: nil)
    coverPlaceholder.symbolConfiguration = .init(pointSize: 24, weight: .regular)
    coverPlaceholder.contentTintColor = .secondaryLabelColor
    coverPlaceholder.setAccessibilityElement(false)
    coverPlaceholder.translatesAutoresizingMaskIntoConstraints = false
    backing.addSubview(coverPlaceholder)

    cover.imageScaling = .scaleProportionallyUpOrDown
    cover.isHidden = true
    cover.translatesAutoresizingMaskIntoConstraints = false
    backing.addSubview(cover)
    hero.addArrangedSubview(poster)

    identity.orientation = .vertical
    identity.alignment = .leading
    identity.spacing = 6
    identity.setHuggingPriority(.defaultLow, for: .horizontal)
    hero.addArrangedSubview(identity)
    NSLayoutConstraint.activate([
      poster.widthAnchor.constraint(equalToConstant: posterSize.width),
      poster.heightAnchor.constraint(equalToConstant: posterSize.height),
      identity.widthAnchor.constraint(
        equalTo: hero.widthAnchor, constant: -posterSize.width - hero.spacing),
      coverPlaceholder.centerXAnchor.constraint(equalTo: backing.centerXAnchor),
      coverPlaceholder.centerYAnchor.constraint(equalTo: backing.centerYAnchor),
      cover.leadingAnchor.constraint(equalTo: backing.leadingAnchor, constant: 1),
      cover.trailingAnchor.constraint(equalTo: backing.trailingAnchor, constant: -1),
      cover.topAnchor.constraint(equalTo: backing.topAnchor, constant: 1),
      cover.bottomAnchor.constraint(equalTo: backing.bottomAnchor, constant: -1),
    ])
    return hero
  }

  private func render(_ arguments: [String: Any], preserveScroll: Bool) {
    guard !isClosing else { return }
    let scrollPosition = scroll.contentView.bounds.origin
    let title = arguments["title"] as? String ?? ""
    let subtitles = arguments["subtitles"] as? [String] ?? []
    let badges = arguments["badges"] as? [String] ?? []
    let editionTags = (arguments["editionTags"] as? [[String: Any]] ?? [])
      .compactMap(InspectorEditionTag.init)
    let identityValues = [title] + subtitles + [badges.joined(separator: " · ")]
    let identityChanged = identityValues != renderedIdentity || editionTags != renderedEditionTags
    if identityChanged {
      renderedIdentity = identityValues
      renderedEditionTags = editionTags
      clear(identity)
      let titleLabel = valueLabel(title)
      titleLabel.font = .systemFont(ofSize: 23, weight: .semibold)
      append(titleLabel, to: identity)
      cover.setAccessibilityLabel(ManjianLocale.text("\(title)封面", "\(title) の表紙"))
      for subtitle in subtitles { append(valueLabel(subtitle, color: .secondaryLabelColor), to: identity) }
      if !badges.isEmpty {
        let volumeLabel = valueLabel(badges.joined(separator: " · "))
        volumeLabel.font = .systemFont(ofSize: 12, weight: .medium)
        append(volumeLabel, to: identity)
      }
      if !editionTags.isEmpty {
        let width = identity.bounds.width > 0
          ? identity.bounds.width
          : panel.contentLayoutRect.width - pageInset * 2 - posterSize.width - 16
        append(InspectorEditionTags(editionTags, initialWidth: width), to: identity)
      }
      if let preparation { append(valueLabel(preparation, color: .secondaryLabelColor), to: identity) }
    }

    let sections = arguments["sections"] as? [[String: Any]] ?? []
    let sectionValues = sections.map { NSDictionary(dictionary: $0) }
    let sectionsChanged = sectionValues != renderedSections
    if sectionsChanged {
      renderedSections = sectionValues
      clear(details)
      for section in sections {
        let divider = NSBox()
        divider.boxType = .separator
        append(divider, to: details)
        append(makeSection(section), to: details)
      }
      panel.recalculateKeyViewLoop()
    }

    guard identityChanged || sectionsChanged else { return }
    panel.contentView?.layoutSubtreeIfNeeded()
    if preserveScroll {
      scroll.contentView.scroll(to: scrollPosition)
      scroll.reflectScrolledClipView(scroll.contentView)
    }
  }

  private func makeSection(_ section: [String: Any]) -> NSView {
    let stack = NSStackView()
    stack.orientation = .vertical
    stack.alignment = .leading
    stack.spacing = 6
    let heading = NSTextField(labelWithString: section["title"] as? String ?? "")
    heading.font = .systemFont(ofSize: 13, weight: .semibold)
    stack.addArrangedSubview(heading)
    for field in section["fields"] as? [[String: Any]] ?? [] {
      guard let label = field["label"] as? String, let value = field["value"] as? String else { continue }
      append(makeRow(label: label, value: value, copy: field["copy"] as? Bool == true), to: stack)
    }
    if let body = section["body"] as? String { append(valueLabel(body), to: stack) }
    for status in section["statuses"] as? [[String: Any]] ?? [] {
      guard let text = status["text"] as? String else { continue }
      let label = valueLabel(text, color: .secondaryLabelColor)
      if status["loading"] as? Bool == true {
        let indicator = NSProgressIndicator()
        indicator.style = .spinning
        indicator.controlSize = .small
        indicator.startAnimation(nil)
        indicator.widthAnchor.constraint(equalToConstant: 12).isActive = true
        indicator.heightAnchor.constraint(equalToConstant: 12).isActive = true
        let statusRow = NSStackView(views: [indicator, label])
        statusRow.spacing = 6
        append(statusRow, to: stack)
      } else {
        append(label, to: stack)
      }
    }
    return stack
  }

  private func makeRow(label: String, value: String, copy: Bool) -> NSView {
    let labelView = valueLabel(label, color: .secondaryLabelColor)
    let valueView = valueLabel(value, charWrap: copy)
    valueView.setAccessibilityTitleUIElement(labelView)
    let row = NSStackView(views: [labelView, valueView])
    row.alignment = .firstBaseline
    row.spacing = 12
    labelView.widthAnchor.constraint(equalToConstant: 84).isActive = true
    if copy {
      let button = InspectorPathButton()
      button.path = value
      button.title = ""
      button.image = NSImage(systemSymbolName: "doc.on.doc", accessibilityDescription: nil)
      button.imagePosition = .imageOnly
      button.bezelStyle = .rounded
      button.controlSize = .small
      button.target = self
      button.action = #selector(copyPath(_:))
      button.toolTip = ManjianLocale.text("复制路径", "パスをコピー")
      button.setAccessibilityLabel(ManjianLocale.text("复制路径", "パスをコピー"))
      row.addArrangedSubview(button)
    }
    return row
  }

  private func valueLabel(_ text: String, color: NSColor = .labelColor, charWrap: Bool = false) -> NSTextField {
    let label = InspectorValueLabel(wrappingLabelWithString: text)
    label.font = .systemFont(ofSize: 13)
    label.textColor = color
    label.isSelectable = true
    label.lineBreakMode = charWrap ? .byCharWrapping : .byWordWrapping
    label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    return label
  }

  private func append(_ view: NSView, to stack: NSStackView) {
    stack.addArrangedSubview(view)
    view.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
  }

  private func clear(_ stack: NSStackView) {
    for view in stack.arrangedSubviews {
      stack.removeArrangedSubview(view)
      view.removeFromSuperview()
    }
  }

  private func loadCover(path: String, crop: String?, result: @escaping FlutterResult) {
    let pixels = Int(108 * panel.backingScaleFactor)
    DispatchQueue.global(qos: .userInitiated).async { [weak self] in
      let thumbnail = Self.thumbnail(path: path, crop: crop, maxPixels: pixels)
      DispatchQueue.main.async {
        guard let self, !self.isClosing, let thumbnail else { result(false); return }
        self.cover.image = NSImage(cgImage: thumbnail, size: .zero)
        self.cover.isHidden = false
        self.coverPlaceholder.isHidden = true
        result(true)
      }
    }
  }

  private static func thumbnail(path: String, crop: String?, maxPixels: Int) -> CGImage? {
    let url = URL(fileURLWithPath: path) as CFURL
    let sourceOptions = [kCGImageSourceShouldCache: false] as CFDictionary
    guard let source = CGImageSourceCreateWithURL(url, sourceOptions) else { return nil }
    let half = crop == "leftHalf" || crop == "rightHalf"
    let options = [
      kCGImageSourceCreateThumbnailFromImageAlways: true,
      kCGImageSourceCreateThumbnailWithTransform: true,
      kCGImageSourceThumbnailMaxPixelSize: half ? maxPixels * 2 : maxPixels,
    ] as CFDictionary
    guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options) else { return nil }
    if half, image.width >= 2 {
      let width = image.width / 2
      let x = crop == "rightHalf" ? image.width - width : 0
      return image.cropping(to: CGRect(x: x, y: 0, width: width, height: image.height))
    }
    return image
  }

  @objc private func copyPath(_ sender: InspectorPathButton) {
    let board = NSPasteboard.general
    board.clearContents()
    board.setString(sender.path, forType: .string)
  }

  @objc private func donePressed() { finish(.cancel) }
  @objc private func editPressed() { finish(.OK) }
  private func finish(_ response: NSApplication.ModalResponse) {
    guard !isClosing, let parent = panel.sheetParent else { return }
    isClosing = true
    parent.endSheet(panel, returnCode: response)
  }
}

private struct InspectorEditionTag: Equatable {
  let label: String
  let displayLabel: String
  let light: UInt32
  let dark: UInt32

  init?(_ fields: [String: Any]) {
    guard let label = fields["label"] as? String, !label.isEmpty,
          let light = fields["light"] as? NSNumber,
          let dark = fields["dark"] as? NSNumber else { return nil }
    self.label = label
    self.displayLabel = fields["displayLabel"] as? String ?? label
    self.light = light.uint32Value
    self.dark = dark.uint32Value
  }

  func color(lightAlpha: CGFloat, darkAlpha: CGFloat, contrastAlpha: CGFloat) -> NSColor {
    NSColor(name: nil) { appearance in
      let match = appearance.bestMatch(from: [
        .aqua, .darkAqua, .accessibilityHighContrastAqua, .accessibilityHighContrastDarkAqua,
      ])
      if match == .accessibilityHighContrastAqua || match == .accessibilityHighContrastDarkAqua {
        return NSColor.labelColor.withAlphaComponent(contrastAlpha)
      }
      let isDark = match == .darkAqua
      let rgb = isDark ? dark : light
      return NSColor(
        srgbRed: CGFloat((rgb >> 16) & 255) / 255,
        green: CGFloat((rgb >> 8) & 255) / 255,
        blue: CGFloat(rgb & 255) / 255,
        alpha: isDark ? darkAlpha : lightAlpha)
    }
  }
}

private final class InspectorEditionTags: NSView {
  private static let horizontalPadding: CGFloat = 6
  private static let height: CGFloat = 18
  private static let spacing: CGFloat = 4
  private var pills: [(box: NSBox, label: NSTextField, width: CGFloat, height: CGFloat)] = []
  private var preferredHeight: CGFloat = 0

  init(_ tags: [InspectorEditionTag], initialWidth: CGFloat) {
    super.init(frame: .zero)
    setAccessibilityElement(false)
    for tag in tags {
      let label = NSTextField(labelWithString: tag.displayLabel)
      label.font = .systemFont(ofSize: 10.5, weight: .semibold)
      label.textColor = tag.color(lightAlpha: 1, darkAlpha: 1, contrastAlpha: 1)
      label.lineBreakMode = .byTruncatingTail
      label.setAccessibilityLabel(tag.label)
      let labelSize = label.intrinsicContentSize
      let box = NSBox()
      box.boxType = .custom
      box.titlePosition = .noTitle
      box.borderWidth = 0.75
      box.borderColor = tag.color(lightAlpha: 0.25, darkAlpha: 0.25, contrastAlpha: 1)
      box.fillColor = tag.color(lightAlpha: 0.11, darkAlpha: 0.17, contrastAlpha: 0.08)
      box.cornerRadius = 6
      box.contentViewMargins = .zero
      box.setAccessibilityElement(false)
      box.toolTip = tag.label
      box.contentView?.addSubview(label)
      addSubview(box)
      pills.append((
        box: box, label: label,
        width: ceil(labelSize.width) + 2 * Self.horizontalPadding,
        height: ceil(labelSize.height)))
    }
    preferredHeight = placePills(width: initialWidth)
  }

  required init?(coder: NSCoder) { nil }
  override var isFlipped: Bool { true }
  override var intrinsicContentSize: NSSize {
    NSSize(width: NSView.noIntrinsicMetric, height: preferredHeight)
  }

  override func layout() {
    super.layout()
    guard bounds.width > 0 else { return }
    let nextHeight = placePills(width: bounds.width)
    if nextHeight != preferredHeight {
      preferredHeight = nextHeight
      invalidateIntrinsicContentSize()
    }
  }

  private func placePills(width: CGFloat) -> CGFloat {
    let width = max(1, width)
    var x: CGFloat = 0
    var y: CGFloat = 0
    for pill in pills {
      let pillWidth = min(pill.width, width)
      if x > 0 && x + pillWidth > width {
        x = 0
        y += Self.height + Self.spacing
      }
      pill.box.frame = NSRect(x: x, y: y, width: pillWidth, height: Self.height)
      pill.label.frame = NSRect(
        x: Self.horizontalPadding, y: (Self.height - pill.height) / 2,
        width: max(0, pillWidth - 2 * Self.horizontalPadding), height: pill.height)
      x += pillWidth + Self.spacing
    }
    return pills.isEmpty ? 0 : y + Self.height
  }
}

private final class InspectorDocument: NSView {
  override var isFlipped: Bool { true }
}

private final class InspectorPanel: NSPanel {
  var onCancel: (() -> Void)?
  override func cancelOperation(_ sender: Any?) { onCancel?() }
}

private final class InspectorPathButton: NSButton {
  var path = ""
}

private final class InspectorValueLabel: NSTextField {
  override func layout() {
    // Width changes with the parent sheet and the scrollbar setting. The
    // intrinsic height of selectable multiline text must follow that width.
    if bounds.width > 0, abs(preferredMaxLayoutWidth - bounds.width) > 0.5 {
      preferredMaxLayoutWidth = bounds.width
      invalidateIntrinsicContentSize()
    }
    super.layout()
  }
}
