import AppKit
import MacsModel
import MacsSharedCore

/// A row's cell in the list's Working In column (item 102545): where the agent works, in the
/// caption font and secondary grey, as Kind's cell draws. A long path is cut in the middle,
/// keeping its start and its last folder (`WorkingIn.fitted`), each time the cell is laid
/// out; the full path is its help.
final class ListWorkingInCell: NSTableCellView {
  static let identifier = NSUserInterfaceItemIdentifier("cell.workingIn")
  /// The text's margin on each side.
  static let margin: CGFloat = 4
  static var font: NSFont { NSFont.preferredFont(forTextStyle: .caption1) }

  /// The words in full; the label shows them cut to the cell's width.
  private(set) var words = ""

  override init(frame: NSRect) {
    super.init(frame: frame)
    identifier = Self.identifier
    let label = NSTextField(labelWithString: "")
    label.font = Self.font
    label.textColor = .secondaryLabelColor
    label.lineBreakMode = .byTruncatingMiddle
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

  /// Shows `cell`; nil leaves the cell blank.
  func show(_ cell: AppModel.WorkingInCell?) {
    words = cell?.words ?? ""
    toolTip = cell?.path
    fit()
  }

  override func layout() {
    super.layout()
    fit()
  }

  /// The words cut to the cell's room.
  private func fit() {
    let room = bounds.width - 2 * Self.margin
    let shown = WorkingIn.fitted(words) { Self.textWidth($0) <= room }
    if textField?.stringValue != shown { textField?.stringValue = shown }
  }

  private static func textWidth(_ text: String) -> CGFloat {
    (text as NSString).size(withAttributes: [.font: font]).width.rounded(.up)
  }

  /// The width that shows `words` whole, with the cell's margins.
  static func fittingWidth(_ words: String) -> CGFloat {
    textWidth(words) + 2 * margin
  }
}
