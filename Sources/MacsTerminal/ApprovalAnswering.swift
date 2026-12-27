import Foundation

/// How an answer chosen on a notification went.
package enum ApprovalAnswer: Equatable, Sendable {
  /// The answer went to the harness, as the in-app buttons' do.
  case sent
  /// Nothing was sent, and why, in the human's words: said in a quiet notification.
  case notAnswered(String)
}

/// What the harness made of an answer sent by its ask's id (`decide`): taken, or refused,
/// saying why, in the harness's words.
package enum ApprovalOutcome: Equatable, Sendable {
  case decided
  case refused(String)
}

/// An answer chosen on an approval's notification: its Approve, Approve for 5 Minutes or
/// Deny, or one choice of a gate with choices (a yes/no/cancel question's Yes, No or Cancel,
/// cold-resume's Compact first, Send or Not now).
package enum ApprovalVerdict: Equatable, Sendable {
  case approve
  /// Approve, and open MICA's five-minute pass: offered only where the approval offers it
  /// (`ApprovalOffer.offersFiveMinutes(command:)`).
  case approveForFiveMinutes
  case deny
  /// A choice of a gate with choices, by its id: what the card's choice buttons answer.
  case choice(String)

  /// The answer the card's buttons give for it: `y`, `5` or `n`, or the choice's id.
  package var answer: String {
    switch self {
    case .approve: "y"
    case .approveForFiveMinutes: "5"
    case .deny: "n"
    case .choice(let id): id
    }
  }

  /// Whether it is an approval, for the plain verdicts. A choice is neither: read `isChoice`
  /// first (`.choice("cancel")` answers true here).
  package var approves: Bool { self != .deny }

  /// Whether it is a choice's id, so "approved" and "denied" are the wrong words for it.
  package var isChoice: Bool {
    if case .choice = self { true } else { false }
  }
}

/// A pane whose open approval can be answered from outside its window: a notification's
/// buttons. Apart from `SessionPane`, which every pane kind meets: only a protocol session
/// has approvals to answer.
@MainActor
package protocol ApprovalAnswering: AnyObject {
  /// The id of the open approval, when it can be answered by that id from a notification:
  /// an `approve` gate (not a question) that carries an id, on a channel that decides in
  /// the harness. Nil otherwise: such an ask gets a plain notification.
  var openApprovalAsk: String? { get }

  /// Whether the open approval offers "Approve for 5 Minutes" (no read pass, not a
  /// `chrome-*` command): its notification then carries that button too.
  var openApprovalOffersFiveMinutes: Bool { get }

  /// The notification category the open approval's choices call for (`cold-resume` or
  /// `yes-no-cancel`, scki's `HarnessPushAction.category(forChoices:)`); nil for a gate
  /// without choices, or with choices that call for none: Approve and Deny stay.
  var openApprovalChoiceCategory: String? { get }

  /// Answers the approval `ask`, exactly as the in-app buttons do. Nothing is sent when
  /// `ask` is no longer the open one, the session can't answer by id, or the approval
  /// doesn't offer the five minutes asked for. When it is sent, `outcome` later hears what
  /// the harness made of it; never, if the harness doesn't answer.
  func answerApproval(
    ask: String, verdict: ApprovalVerdict, outcome: @escaping @MainActor (ApprovalOutcome) -> Void
  ) -> ApprovalAnswer

  /// The id of the open ask, an approval's or a question's, when the harness stamped one:
  /// what a dismissed notification names. Nil when no ask is open, or it has no id.
  var openAsk: String? { get }

  /// Whether another client already dismissed the open ask (the summary's `dismissed`
  /// names it, even when it came before the gate): its notification is not posted.
  var openAskDismissed: Bool { get }

  /// Its notification was dismissed: tells the harness the ask `ask` was seen (`dismiss`),
  /// for every client. Sends nothing when `ask` isn't the open one any more (a stale
  /// dismissal), or the hub doesn't offer `dismiss`; true when it was sent.
  @discardableResult
  func dismissAsk(_ ask: String) -> Bool
}

package extension ApprovalAnswering {
  /// Answers the approval `ask`, not waiting to hear how the harness took it.
  func answerApproval(ask: String, verdict: ApprovalVerdict) -> ApprovalAnswer {
    answerApproval(ask: ask, verdict: verdict) { _ in }
  }
  var openApprovalOffersFiveMinutes: Bool { false }
  var openApprovalChoiceCategory: String? { nil }
  var openAsk: String? { nil }
  var openAskDismissed: Bool { false }
  @discardableResult
  func dismissAsk(_ ask: String) -> Bool { false }
}
