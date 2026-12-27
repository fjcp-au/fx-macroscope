import AppKit

/// A row's cell in the list's State column (the agent and worker states design, macs-3):
/// the row's Level 3 words (`ListRowState`) in the caption font and secondary grey, cut at
/// the tail, as Kind's. While the row's icon spins, the words are its output words; a timer
/// turns them back when the spin is spent, since nothing in the model changes then.
final class ListStateCell: NSTableCellView {
  static let identifier = NSUserInterfaceItemIdentifier("cell.state")
  /// The text's margin on each side.
  static let margin: CGFloat = 4
  static var font: NSFont { NSFont.preferredFont(forTextStyle: .caption1) }

  private var state: ListRowState?
  private var spinTimer: Timer?

  override init(frame: NSRect) {
    super.init(frame: frame)
    identifier = Self.identifier
    let label = NSTextField(labelWithString: "")
    label.font = Self.font
    label.textColor = .secondaryLabelColor
    label.lineBreakMode = .byTruncatingTail
    label.cell?.truncatesLastVisibleLine = true
    label.translatesAutoresizingMaskIntoConstraints = false
    addSubview(label)
    NSLayoutConstraint.activate([
      label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Self.margin),
      label.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -Self.margin),
      label.centerYAnchor.constraint(equalTo: centerYAnchor),
    ])
    label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    textField = label
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

  /// Shows `state`'s words at `now`; nil leaves the cell blank. While they are output
  /// words, they are shown again when the spin ends.
  func show(_ state: ListRowState?, now: Date = Date()) {
    self.state = state
    let words = state?.words(at: now) ?? ""
    if let state, let warning = state.warning {
      // The state's words, then the muted amber warning (004435): a warning only, no cap.
      let text = NSMutableAttributedString(
        string: words,
        attributes: [.font: Self.font, .foregroundColor: NSColor.secondaryLabelColor])
      text.append(
        NSAttributedString(
          string: state.warningSuffix(at: now),
          attributes: [.font: Self.font, .foregroundColor: ContextWarning.color]))
      textField?.attributedStringValue = text
      toolTip = warning.detail + ": over the recommended maximum per call"
    } else {
      textField?.stringValue = words
      // A named call's words may be cut in the column: whole here (item 114833).
      toolTip = state?.openCall == nil ? nil : words
    }
    spinTimer?.invalidate()
    spinTimer = nil
    guard let ends = state?.spinEnds, ends > now else { return }
    let timer = Timer(timeInterval: ends.timeIntervalSince(now), repeats: false) { [weak self] _ in
      MainActor.assumeIsolated {
        guard let self else { return }
        self.show(self.state)
      }
    }
    // The common modes, so the words turn back on time while the human scrolls or drags (M3-1).
    RunLoop.main.add(timer, forMode: .common)
    spinTimer = timer
  }

  /// A reused cell starts with no timer of its last row's.
  override func prepareForReuse() {
    super.prepareForReuse()
    spinTimer?.invalidate()
    spinTimer = nil
  }

  /// The width that shows `words` whole, with the cell's margins.
  static func fittingWidth(_ words: String) -> CGFloat {
    ((words as NSString).size(withAttributes: [.font: font]).width + 2 * margin).rounded(.up)
  }
}
