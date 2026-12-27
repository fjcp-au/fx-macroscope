import AppKit

/// New Microspace…'s sheet, in AppKit (macs-7): the folder, its mail address (the
/// harness's default, editable), and the harness's refusal as it is, if it refused.
@MainActor
final class MakeMicrospaceSheet: ModelSheet, NSTextFieldDelegate {
  private let model: AppModel
  /// The sheet's state as the model last had it (its refusal, its waiting), else as it
  /// opened.
  private(set) var current: AppModel.MicrospaceMaking

  let heading = SheetParts.heading()
  let addressField = SheetParts.field(placeholder: "Address")
  let refusal = SheetParts.refusal()
  let spinner = SheetParts.spinner()
  private(set) lazy var cancelButton = SheetParts.button(
    "Cancel", key: SheetParts.escape, target: self, action: #selector(cancel))
  private(set) lazy var createButton = SheetParts.button(
    "Create", key: "\r", target: self, action: #selector(create))

  init(model: AppModel, making: AppModel.MicrospaceMaking) {
    self.model = model
    current = making
    super.init()
    // Return in the field is Create's key alone: the field has no action of its own, so
    // one press makes one try.
    addressField.delegate = self
  }

  override var width: CGFloat { 420 }

  override func rows() -> [NSView] {
    [
      heading,
      SheetParts.note("It gets a .microspace/ and a microbox, so it can run agents and get mail."),
      SheetParts.row("Mail address:", addressField),
      SheetParts.note("Letters and digits only, unused in this macrospace.", small: true),
      refusal,
      SheetParts.buttons(spinner: spinner, cancelButton, createButton),
    ]
  }

  override func refresh() {
    if let making = model.microspaceMaking { current = making }
    heading.stringValue = "New Microspace: \u{201C}\(current.name)\u{201D}"
    if addressField.stringValue != current.address { addressField.stringValue = current.address }
    addressField.isEnabled = !current.isMaking
    SheetParts.show(current.refusal, in: refusal)
    SheetParts.spin(spinner, current.isMaking)
    createButton.isEnabled =
      !current.isMaking && !current.address.trimmingCharacters(in: .whitespaces).isEmpty
  }

  func controlTextDidChange(_ notification: Notification) {
    model.microspaceMaking?.address = addressField.stringValue
  }

  @objc func cancel() { model.within(macroWindow) { model.cancelMakingMicrospace() } }

  /// Asks the harness, unless a try is already with it or the address is blank.
  @objc func create() {
    model.within(macroWindow) {
      guard let making = model.microspaceMaking, !making.isMaking,
        !making.address.trimmingCharacters(in: .whitespaces).isEmpty
      else { return }
      model.makeMicrospace()
    }
  }
}
