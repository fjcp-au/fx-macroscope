import AppKit

/// One section of an AppKit suite pane, `QuietSection`'s twin (fx-agents-arch's Audit trail
/// and Macromail screen designs): a thin divider (none over the first section), the title in
/// `QuietSectionLook`'s font and colour, then the content. Its look comes from
/// `QuietSectionLook` alone, so the SwiftUI and AppKit sections can't drift.
///
/// With `disclosure`, a chevron leads the title, and a click on either opens or closes the
/// section: closed, the content hides and the section takes only its title's height.
@MainActor
final class SuitePaneSection: NSView {
  private let stack = NSStackView()
  private let titleLabel: NSTextField
  private let chevron: NSButton?
  let content: NSView?
  /// Called with the new state when a click opens or closes the section.
  var onToggle: ((Bool) -> Void)?

  init(
    title: String, isFirst: Bool = false, content: NSView? = nil, disclosure: Bool = false,
    isOpen: Bool = true, inset: CGFloat = 0, top: CGFloat = 0
  ) {
    titleLabel = NSTextField(labelWithString: title)
    chevron = disclosure ? NSButton() : nil
    self.content = content
    super.init(frame: .zero)
    titleLabel.font = QuietSectionLook.titleNSFont
    titleLabel.textColor = QuietSectionLook.titleNSColor
    titleLabel.lineBreakMode = .byTruncatingTail
    titleLabel.setAccessibilityRole(.staticText)
    titleLabel.setContentCompressionResistancePriority(.init(200), for: .horizontal)

    stack.orientation = .vertical
    stack.alignment = .leading
    stack.spacing = 0
    stack.distribution = .fill
    stack.edgeInsets = NSEdgeInsets(top: top, left: 0, bottom: 0, right: 0)
    suitePanePin(stack, in: self)

    if !isFirst && QuietSectionLook.showsDivider {
      let divider = NSBox()
      divider.boxType = .separator
      add(divider, gapAfter: QuietSectionLook.dividerSpacing)
    }
    let row = NSStackView()
    row.orientation = .horizontal
    row.spacing = 4
    row.edgeInsets = NSEdgeInsets(top: 0, left: inset, bottom: 0, right: inset)
    if let chevron {
      chevron.bezelStyle = .disclosure
      chevron.setButtonType(.pushOnPushOff)
      chevron.title = ""
      chevron.target = self
      chevron.action = #selector(chevronPressed)
      chevron.setAccessibilityLabel(title)
      row.addArrangedSubview(chevron)
      let click = NSClickGestureRecognizer(target: self, action: #selector(titleClicked))
      titleLabel.addGestureRecognizer(click)
    }
    row.addArrangedSubview(titleLabel)
    add(row, gapAfter: QuietSectionLook.titleSpacing)
    // The content keeps the height its own constraints give it: a section is a title over
    // its content, not a filler.
    if let content { add(content, gapAfter: 0) }
    setOpen(isOpen)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

  private func add(_ view: NSView, gapAfter gap: CGFloat) {
    stack.addArrangedSubview(view)
    view.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
    view.setContentHuggingPriority(.required, for: .vertical)
    stack.setCustomSpacing(gap, after: view)
  }

  /// The title's words: a count in it changes as the pane's data does.
  var title: String {
    get { titleLabel.stringValue }
    set {
      guard newValue != titleLabel.stringValue else { return }
      titleLabel.stringValue = newValue
      chevron?.setAccessibilityLabel(newValue)
    }
  }

  /// The title's font and colour, for the tests: `QuietSectionLook`'s.
  var titleFont: NSFont? { titleLabel.font }
  var titleColor: NSColor? { titleLabel.textColor }

  /// Whether the content shows; a section with no chevron is always open.
  private(set) var isOpen = true

  /// Opens or closes the section without calling `onToggle`.
  func setOpen(_ open: Bool) {
    isOpen = chevron == nil ? true : open
    chevron?.state = isOpen ? .on : .off
    content?.isHidden = !isOpen
  }

  /// A click on the chevron or the title: the tests' way in too.
  func toggle() {
    setOpen(!isOpen)
    onToggle?(isOpen)
  }

  @objc private func chevronPressed() {
    // The button flipped its own state: follow it.
    let open = chevron?.state == .on
    guard open != isOpen else { return }
    toggle()
  }

  @objc private func titleClicked() { toggle() }
}
