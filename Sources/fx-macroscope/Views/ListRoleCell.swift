import AppKit

/// A row's cell in the list's Role column (item 133221): the agent's role name as written, in
/// Kind's caption font and secondary grey, cut at the tail, with the whole name as its help.
/// It is Kind's cell under its own identifier, so a reused cell never carries the other's help.
final class ListRoleCell: NSTableCellView {
  static let identifier = NSUserInterfaceItemIdentifier("cell.role")

  private let text = ListKindCell(frame: .zero)

  override init(frame: NSRect) {
    super.init(frame: frame)
    identifier = Self.identifier
    text.translatesAutoresizingMaskIntoConstraints = false
    addSubview(text)
    NSLayoutConstraint.activate([
      text.leadingAnchor.constraint(equalTo: leadingAnchor),
      text.trailingAnchor.constraint(equalTo: trailingAnchor),
      text.topAnchor.constraint(equalTo: topAnchor),
      text.bottomAnchor.constraint(equalTo: bottomAnchor),
    ])
    textField = text.textField
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

  /// Shows `role`, read by VoiceOver as "role designer"; nil leaves the cell blank and silent.
  func show(_ role: String?) {
    text.show(role)
    toolTip = role
    textField?.setAccessibilityLabel(role.map { "role \($0)" })
  }

  /// The width that shows `role` whole, with the cell's margins.
  static func fittingWidth(_ role: String) -> CGFloat {
    ListKindCell.fittingWidth(role)
  }
}
