import AppKit
import MacsModel

/// A row's cell in the list's Model column (item 023218): the model the agent runs on, in the
/// caption font and secondary grey, as Working In's cell draws; the whole id is its help.
final class ListModelCell: NSTableCellView {
  static let identifier = NSUserInterfaceItemIdentifier("cell.model")
  /// The text's margin on each side.
  static let margin: CGFloat = 4
  static var font: NSFont { NSFont.preferredFont(forTextStyle: .caption1) }

  /// The words shown; blank for none.
  var words: String { textField?.stringValue ?? "" }

  override init(frame: NSRect) {
    super.init(frame: frame)
    identifier = Self.identifier
    let label = NSTextField(labelWithString: "")
    label.font = Self.font
    label.textColor = .secondaryLabelColor
    label.lineBreakMode = .byTruncatingTail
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
  func show(_ cell: AppModel.ModelCell?) {
    textField?.stringValue = cell?.words ?? ""
    toolTip = cell?.id
  }

  /// The width that shows `words` whole, with the cell's margins.
  static func fittingWidth(_ words: String) -> CGFloat {
    (words as NSString).size(withAttributes: [.font: font]).width.rounded(.up) + 2 * margin
  }
}
