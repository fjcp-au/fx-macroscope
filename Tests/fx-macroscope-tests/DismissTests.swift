import Foundation
import MacroHarness
import MicroProtocol
import Testing
import UserNotifications

@testable import fx_macroscope
import MacsModel
@testable import MacsTerminal

/// Notifications cleared everywhere (UX wave 3, macs-3): every category reports its
/// dismissal; a dismissed ask's notification tells the harness (`dismiss`), when the hub
/// offers it and the ask is still the open one; a summary naming the open ask as dismissed
/// takes it off this Mac's banner and badge, though the ask still waits.
@MainActor
struct DismissTests {
  // MARK: The categories

  @Test func everyCategoryReportsItsDismissal() {
    let categories = ApprovalNotification.categories
    #expect(
      Set(categories.map(\.identifier)) == [
        ApprovalNotification.category, ApprovalNotification.timedCategory,
        ApprovalNotification.questionCategory, ApprovalNotification.macromailCategory,
        ApprovalNotification.mcpCategory, HarnessPushAction.coldResumeCategory,
        HarnessPushAction.yesNoCancelCategory,
      ])
    for category in categories {
      #expect(category.options.contains(.customDismissAction), "\(category.identifier)")
    }
    let plain = categories.filter {
      [ApprovalNotification.questionCategory, ApprovalNotification.macromailCategory]
        .contains($0.identifier)
    }
    #expect(plain.allSatisfy { $0.actions.isEmpty }, "a question and Macromail have no buttons")
  }

  @Test func aDismissalNamesTheAskOrTheHeldMessage() {
    let session = UUID()
    let question = ApprovalNotification.userInfo(session: session, ask: "q7", question: true)
    #expect(ApprovalNotification.dismissal(in: question) == .ask(session: session, ask: "q7"))
    let approval = ApprovalNotification.userInfo(session: session, ask: "a3")
    #expect(ApprovalNotification.dismissal(in: approval) == .ask(session: session, ask: "a3"))
    #expect(ApprovalNotification.dismissal(in: [ApprovalNotification.heldKey: "m.md"]) == .held("m.md"))
    #expect(ApprovalNotification.dismissal(in: ApprovalNotification.userInfo(session: session)) == nil)
    #expect(ApprovalNotification.dismissal(in: ["mail": "/ws"]) == nil)
    // An MCP server's sign-in banner names no ask: closing it only clears it here.
    #expect(ApprovalNotification.dismissal(in: [ApprovalNotification.mcpKey: "mcp.notion.com"]) == nil)
    #expect(ApprovalNotification.heldAsk == "held")
  }

  @Test func aQuestionsClickIsNotAnApprovals() {
    let session = UUID()
    let question = ApprovalNotification.userInfo(session: session, ask: "q7", question: true)
    #expect(ApprovalNotification.click(in: question)?.isApproval == false)
    #expect(ApprovalNotification.target(in: question)?.ask == "q7")
    let approval = ApprovalNotification.userInfo(session: session, ask: "a3")
    #expect(ApprovalNotification.click(in: approval)?.isApproval == true)
  }

  // MARK: The pane

  private func pane(dismisses: Bool) -> (ProtocolPane, UnpauseTests.Channel) {
    let channel = UnpauseTests.Channel(inHarness: true, dismisses: dismisses)
    let pane = ProtocolPane()
    pane.agentChannel = { channel }
    pane.start(LaunchCommand(executable: "/usr/bin/true", arguments: [], environment: [:]))
    pane.receive(.message(.hello(protocolVersion: 2, version: "5.17.0", features: [])))
    pane.receive(.message(.approve(command: "ls", detail: "list", ask: "17", readPassHost: nil)))
    return (pane, channel)
  }

  @Test func theOpenAskIsDismissedByItsId() {
    let (pane, channel) = pane(dismisses: true)
    #expect(pane.openAsk == "17")
    #expect(pane.dismissAsk("17"))
    #expect(channel.dismissed == ["17"])
    #expect(channel.sent.isEmpty)
  }

  @Test func aStaleDismissalSendsNothing() {
    let (pane, channel) = pane(dismisses: true)
    #expect(!pane.dismissAsk("16"))
    #expect(channel.dismissed.isEmpty)
  }

  @Test func aHubThatDoesNotOfferDismissIsSentNothing() {
    let (pane, channel) = pane(dismisses: false)
    #expect(!pane.dismissAsk("17"))
    #expect(channel.dismissed.isEmpty)
  }

  @Test func theSummarysDismissedIsToldOnlyForTheOpenAsk() {
    let (pane, _) = pane(dismisses: true)
    var events: [SessionEvent] = []
    pane.onEvent = { events.append($0) }
    pane.receive(.dismissed("16"))
    #expect(!events.contains(.askDismissed), "a stale ask's")
    pane.receive(.dismissed("17"))
    #expect(events.contains(.askDismissed))
    #expect(pane.transcript.gate != nil, "the ask itself still waits")
  }

  @Test func aDismissalThatCameBeforeTheGateStillCounts() {
    let channel = UnpauseTests.Channel(inHarness: true, dismisses: true)
    let pane = ProtocolPane()
    pane.agentChannel = { channel }
    pane.start(LaunchCommand(executable: "/usr/bin/true", arguments: [], environment: [:]))
    pane.receive(.message(.hello(protocolVersion: 2, version: "5.17.0", features: [])))
    // a relaunch or a reconnect: the summary lands first
    pane.receive(.dismissed("a1"))
    #expect(!pane.openAskDismissed, "no ask open yet")
    pane.receive(.message(.approve(command: "ls", detail: "list", ask: "a1", readPassHost: nil)))
    #expect(pane.openAskDismissed)
    pane.receive(.message(.approve(command: "ls", detail: "list", ask: "a2", readPassHost: nil)))
    #expect(!pane.openAskDismissed, "a later ask is not")
  }

  // MARK: The model

  let factory = FakeSessionPaneFactory()
  let notifier = FakeAttentionNotifier()
  let model: AppModel
  let wsA = URL(fileURLWithPath: "/tmp/ws-dismiss")

  init() {
    model = AppModel(factory: factory, validate: { .success($0) }, notifier: notifier)
  }

  /// Two working sessions; the first, in the background, asks `ask` (a question).
  private func backgroundAsk(_ ask: String?, dismissed: Bool = false) throws -> Session.ID {
    let ws = model.store.openMicroSpace(at: wsA).id
    let first = try #require(model.newSession(in: ws))
    _ = try #require(model.newSession(in: ws))
    factory.made[0].emit(.activityChanged(.working))
    factory.made[1].emit(.activityChanged(.working))
    factory.made[0].openAsk = ask
    factory.made[0].openAskDismissed = dismissed
    factory.made[0].emit(.notificationReceived(title: "", body: "question: which tmp?"))
    factory.made[0].emit(.activityChanged(.question))
    return first
  }

  @Test func aQuestionsNotificationCarriesItsAsk() throws {
    let id = try backgroundAsk("q1")
    #expect(notifier.notified.map(\.id) == [id])
    #expect(notifier.asks[id] == "q1")
    #expect(notifier.notifiedApprovals.isEmpty, "a question has no buttons")
  }

  @Test func dismissingTheNotificationTellsTheHarnessAndClearsTheBadge() throws {
    let id = try backgroundAsk("q1")
    factory.made[0].dismissOffered = true
    #expect(notifier.badge == 1)
    model.notificationDismissed(id, ask: "q1")
    #expect(factory.made[0].dismissedAsks == ["q1"])
    #expect(model.store.session(id)?.needsAttention == true, "the row's dot stays: the ask waits")
    #expect(model.store.session(id)?.askDismissed == true)
    #expect(notifier.badge == 0, "a dismissed ask isn't counted")
    #expect(notifier.withdrawn.contains(id))
  }

  @Test func anAskDismissedBeforeItOpenedHereIsNeitherBanneredNorCounted() throws {
    let id = try backgroundAsk("a1", dismissed: true)
    #expect(notifier.notified.isEmpty)
    #expect(notifier.notifiedApprovals.isEmpty)
    #expect(model.store.session(id)?.needsAttention == true, "the row's dot stays")
    #expect(model.store.session(id)?.askDismissed == true)
    model.syncAttention()
    #expect(notifier.badge == 0)
  }

  @Test func aStaleDismissalDoesNothing() throws {
    let id = try backgroundAsk("q2")
    factory.made[0].dismissOffered = true
    model.notificationDismissed(id, ask: "q1")
    #expect(factory.made[0].dismissedAsks.isEmpty)
    #expect(model.store.session(id)?.needsAttention == true)
    #expect(notifier.badge == 1)
  }

  @Test func aDismissalElsewhereTakesTheAskOffTheBadge() throws {
    let id = try backgroundAsk("q1")
    #expect(notifier.badge == 1)
    factory.made[0].emit(.askDismissed)
    #expect(model.store.session(id)?.needsAttention == true, "the row's dot stays")
    #expect(notifier.badge == 0)
    #expect(notifier.withdrawn.contains(id))
  }

  @Test func theDotAndTheBadgeAreSeparate() throws {
    let store = model.store
    let ws = store.openMicroSpace(at: wsA).id
    let id = try #require(model.newSession(in: ws))
    factory.made[0].emit(.activityChanged(.working))
    store.markNeedsAttention(id)
    #expect(store.attentionCount == 1)
    store.markAskDismissed(id)
    #expect(store.session(id)?.needsAttention == true)
    #expect(store.attentionCount == 0, "dismissed: the dot stays, the badge drops")
    store.markNeedsAttention(id)
    #expect(store.attentionCount == 1, "a new ask is counted again")
    store.markAskDismissed(id)
    store.clearNeedsAttention(id)
    #expect(store.session(id)?.askDismissed == false)
  }
}
