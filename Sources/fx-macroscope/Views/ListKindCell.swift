import AppKit

/// A row's cell in the list's Kind column (the navigation columns design, step 1): the
/// row's kind in the caption font and secondary grey, cut at the tail, as Finder draws it.
final class ListKindCell: NSTableCellView {
  static let identifier = NSUserInterfaceItemIdentifier("cell.kind")
  /// The text's margin on each side.
  static let margin: CGFloat = 4
  static var font: NSFont { NSFont.preferredFont(forTextStyle: .caption1) }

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

  /// Shows `kind`; nil leaves the cell blank.
  func show(_ kind: String?) {
    textField?.stringValue = kind ?? ""
  }

  /// The width that shows `kind` whole, with the cell's margins.
  static func fittingWidth(_ kind: String) -> CGFloat {
    ((kind as NSString).size(withAttributes: [.font: font]).width + 2 * margin).rounded(.up)
  }
}
