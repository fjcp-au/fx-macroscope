import AppKit

@testable import fx_macroscope
import MacsModel
@testable import MacsTerminal

/// Records calls and lets tests emit events, standing in for a real PTY-backed pane.
@MainActor
final class FakeSessionPane: NSObject, SessionPane {
  var onEvent: ((SessionEvent) -> Void)?
  var isRunning = false
  let throttle = ActivityThrottle(interval: 0)
  var agentChannel: (@MainActor () -> any MicaChannel)?
  var view: NSView { theView }
  let theView = NSView()
  /// As a real agent pane, it draws in one window at a time (085219); the fake still gives
  /// every window its one view.
  var drawsInManyWindows = false
  private(set) var started: [LaunchCommand] = []
  private(set) var sent: [String] = []
  private(set) var notes: [String] = []
  private(set) var resetCount = 0
  private(set) var sizes: [(columns: Int, rows: Int)] = []
  private(set) var terminateCount = 0

  func start(_ command: LaunchCommand) {
    started.append(command)
    isRunning = true
  }

  func send(_ text: String) { sent.append(text) }

  func note(_ text: String) { notes.append(text) }

  func reset() { resetCount += 1 }

  /// What showing the pane does, when a test gives it something (a real pane takes the
  /// keyboard for its composer or terminal).
  var onEmbed: (@MainActor () -> Void)?
  func viewDidEmbed() { onEmbed?() }

  func resize(columns: Int, rows: Int) { sizes.append((columns, rows)) }

  func terminate() {
    terminateCount += 1
    isRunning = false
  }

  var historyText: String? { nil }

  var processID: pid_t? { nil }

  /// The harness session it stands for, when a test gives it one.
  var fakeHarnessHandle: HarnessSessionHandle?
  var harnessHandle: AnyObject? { fakeHarnessHandle }

  func emit(_ event: SessionEvent) {
    if case .exited = event { isRunning = false }
    onEvent?(event)
  }

  /// The open approval's ask id, when a test gives it one: the banner then carries
  /// Approve and Deny, as a protocol session's does.
  var openApprovalAsk: String?
  /// Whether that approval offers the five minutes, when a test says so.
  var openApprovalOffersFiveMinutes = false
  /// The category the open approval's choices call for, when a test says so.
  var openApprovalChoiceCategory: String?
  /// How the fake answers an approval chosen on a notification.
  var approvalOutcome: ApprovalAnswer = .sent
  private(set) var approvalAnswers: [(ask: String, verdict: ApprovalVerdict)] = []
  /// Who hears how each answer went, in order: a test tells them.
  private(set) var approvalOutcomes: [@MainActor (ApprovalOutcome) -> Void] = []
  /// The open ask's id (an approval's or a question's), when a test gives it one.
  var openAsk: String?
  /// Whether another client already dismissed the open ask, when a test says so.
  var openAskDismissed = false
  /// Whether the fake's harness offers `dismiss`, when a test says so.
  var dismissOffered = false
  /// The asks a dismissed notification sent `dismiss` for.
  private(set) var dismissedAsks: [String] = []
}

extension FakeSessionPane: ApprovalAnswering {
  func answerApproval(
    ask: String, verdict: ApprovalVerdict, outcome: @escaping @MainActor (ApprovalOutcome) -> Void
  ) -> ApprovalAnswer {
    approvalAnswers.append((ask, verdict))
    approvalOutcomes.append(outcome)
    return approvalOutcome
  }

  @discardableResult
  func dismissAsk(_ ask: String) -> Bool {
    guard dismissOffered, openAsk == ask else { return false }
    dismissedAsks.append(ask)
    return true
  }
}

@MainActor
final class FakeSessionPaneFactory: SessionPaneFactory {
  private(set) var made: [FakeSessionPane] = []

  func makePane() -> SessionPane {
    let pane = FakeSessionPane()
    made.append(pane)
    return pane
  }
}

/// Records notifications and badge updates instead of touching macOS.
@MainActor
final class FakeAttentionNotifier: AttentionNotifier {
  var onActivate: ((AttentionClick) -> Void)?
  var onActivateHeld: ((String) -> Void)?
  var onActivateMail: ((MicroSpace.ID) -> Void)?
  var onActivateAlert: ((Int) -> Void)?
  var onMcpSignIn: ((String) -> Void)?
  var onActivateMcp: ((String) -> Void)?
  var onDecide: ApprovalDecide?
  var onDismiss: ((Session.ID, String) -> Void)?
  var onDismissHeld: ((String) -> Void)?
  var onNotAnswered: ((Session.ID, String, String, String) -> Void)?
  var isAppActive = true
  /// The ask each session's last plain notification carried; no entry for none.
  private(set) var asks: [Session.ID: String] = [:]
  /// The approvals that got Approve and Deny, with their asks and whether they offered the
  /// five minutes (they are in `notified` too).
  private(set) var notifiedApprovals:
    [(id: Session.ID, ask: String, fiveMinutes: Bool, title: String, body: String)] = []
  /// The choice category each approval's banner carried, in the order of `notifiedApprovals`
  /// (nil for Approve and Deny).
  private(set) var notifiedApprovalCategories: [String?] = []
  private(set) var notified: [(id: Session.ID, title: String, body: String)] = []
  /// The conversation each session's last notification carried; no entry for none.
  private(set) var conversations: [Session.ID: String] = [:]
  /// The microspace it carried, likewise.
  private(set) var microspaces: [Session.ID: MicroSpace.ID] = [:]
  private(set) var withdrawn: Set<Session.ID> = []
  private(set) var notifiedHeld: [(id: String, title: String, body: String)] = []
  private(set) var withdrawnHeld: [String] = []
  private(set) var notifiedMail: [(id: MicroSpace.ID, title: String, body: String)] = []
  private(set) var withdrawnMail: [MicroSpace.ID] = []
  private(set) var notifiedAlerts: [(seq: Int, title: String, body: String)] = []
  /// The account resets told, by their keys (em-macs-1).
  private(set) var notifiedResets: [(key: String, title: String, body: String)] = []
  /// The MCP servers' sign-in banners posted and withdrawn, by their keys.
  private(set) var notifiedMcp: [(key: String, title: String, body: String)] = []
  private(set) var withdrawnMcp: [String] = []
  private(set) var badge = 0

  func notify(
    _ id: Session.ID, conversation: String?, microspace: MicroSpace.ID?, ask: String?,
    title: String, body: String
  ) {
    asks[id] = ask
    conversations[id] = conversation
    microspaces[id] = microspace
    notified.append((id, title, body))
    withdrawn.remove(id)
  }

  func notifyApproval(
    _ id: Session.ID, conversation: String?, microspace: MicroSpace.ID?, ask: String,
    fiveMinutes: Bool, choiceCategory: String?, title: String, body: String
  ) {
    notifiedApprovalCategories.append(choiceCategory)
    conversations[id] = conversation
    microspaces[id] = microspace
    notified.append((id, title, body))
    notifiedApprovals.append((id, ask, fiveMinutes, title, body))
    withdrawn.remove(id)
  }

  func withdraw(_ id: Session.ID) { withdrawn.insert(id) }

  func notifyHeld(_ messageID: String, title: String, body: String) {
    notifiedHeld.append((messageID, title, body))
  }

  func withdrawHeld(_ messageID: String) { withdrawnHeld.append(messageID) }

  func notifyMail(_ microspaceID: MicroSpace.ID, title: String, body: String) {
    notifiedMail.append((microspaceID, title, body))
  }

  func withdrawMail(_ microspaceID: MicroSpace.ID) { withdrawnMail.append(microspaceID) }

  func notifyAlert(seq: Int, title: String, body: String) {
    notifiedAlerts.append((seq, title, body))
  }

  func notifyAccountReset(key: String, title: String, body: String) {
    notifiedResets.append((key, title, body))
  }

  func notifyMcpSignIn(key: String, title: String, body: String) {
    notifiedMcp.append((key, title, body))
  }

  func withdrawMcpSignIn(key: String) { withdrawnMcp.append(key) }

  func setBadge(count: Int) { badge = count }
}
