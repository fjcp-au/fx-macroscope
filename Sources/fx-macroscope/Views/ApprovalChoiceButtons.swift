import Foundation
import MicroProtocol

/// The approval card's buttons for a gate that offers choices instead of yes and no
/// (fx-microprotocol 6.6.0; arch's `docs/2026-11-26-limits-and-cold-resume-design.md`, Part 6:
/// the cold-resume gate's Send, Compact first, Clear context, Cancel). Each button answers
/// with its choice's id (`ProtocolPane.decide`, which sends it as input). Nil for a plain
/// approval, which keeps Deny and Approve.
///
/// The order is the Mac's, as the plain card's (Deny first, Approve last): the cancel choice
/// first (the cancel button, ⌘. and Escape), then the others in the wire's order, then the
/// default last (the default button, Return, prominent in the approve tint). Kept out of the
/// view so it's unit-testable.
struct ApprovalChoiceButtons: Equatable {
  struct Button: Equatable, Identifiable {
    /// The choice's id: the answer sent.
    var id: String
    var label: String
    var isDefault: Bool
    var isCancel: Bool
  }

  let buttons: [Button]

  init?(_ choices: MicaChoices?) {
    guard let choices else { return nil }
    let defaultID = choices.defaultChoice.id
    let cancelID = choices.cancelChoice?.id
    func button(_ choice: MicaChoice) -> Button {
      Button(
        id: choice.id, label: choice.label, isDefault: choice.id == defaultID,
        isCancel: choice.id == cancelID && choice.id != defaultID)
    }
    let all = choices.items.map(button)
    buttons =
      all.filter(\.isCancel) + all.filter { !$0.isDefault && !$0.isCancel } + all.filter(\.isDefault)
  }

  /// The default button's choice: what Return in an empty comment field answers.
  var defaultID: String? { buttons.first(where: \.isDefault)?.id }

  /// The cancel button's choice: what ⌘. answers (`ProtocolPane.turnStop`); nil when there is
  /// none.
  var cancelID: String? { buttons.first(where: \.isCancel)?.id }
}
