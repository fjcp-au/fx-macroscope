import Foundation
import MacroHarness
import MacsModel
import MacsTestSupport
import Testing

@testable import fx_macroscope

/// The emergency provider in a window (em-macs-1): an agent's switch (offered, held and
/// sent; no menu item since macs-15, the slash commands do it), the channel telling a summary's emergency once per change, the Resuming
/// view's all-agents buttons and note, and a switched row's spoken badge.
@MainActor
struct EmergencyAppTests {
  typealias FakeConnection = WindowHarnessTests.FakeConnection

  static let use = "2026-11-28-100000+1100"
  static let leave = "2026-11-28-110000+1100"
  static let elsewhere = "2026-11-28-120000+1100"
  static let plain = "2026-11-28-130000+1100"
  static let fireworks = "fireworks"

  let root = URL(fileURLWithPath: "/tmp/macs-emergency-root")
  let path = "/tmp/macs-emergency-root/ms"
  private let made = Made()
  final class Made { var value: [FakeConnection] = [] }
  final class Listed { var count = 0 }
  let factory = FakeSessionPaneFactory()
  let notifier = FakeAttentionNotifier()

  private var microspaceID: MicroSpace.ID { MicroSpace(url: URL(fileURLWithPath: path)).id }

  private static let hello =
    #"{"type":"hello","protocol":1,"version":"1.1.0","kinds":["agent","viewer","editor"],"root":"/tmp/macs-emergency-root","client":1}"#

  /// The inactive agents: one its microspace names a provider for, one on it, one another
  /// MICA has, and one with no provider named.
  private static func conversations() -> [Conversation] {
    func listed(_ stamp: String, _ emergency: AgentEmergency, lock: Conversation.Lock = .free)
      -> Conversation
    {
      var conversation = Conversation(id: stamp, lastActive: nil, lock: lock)
      conversation.emergency = emergency
      return conversation
    }
    return [
      listed(use, AgentEmergency(provider: fireworks)),
      listed(leave, AgentEmergency(on: true, provider: fireworks)),
      listed(elsewhere, AgentEmergency(provider: fireworks), lock: .held(pid: 0)),
      listed(plain, AgentEmergency()),
    ]
  }

  /// A model of the test macrospace; `connected`, its harness has said hello; not, it has
  /// no harness (a fake one would connect anyway, as the window's mail mover starts it).
  private func model(connected: Bool = true) async throws -> (AppModel, FakeConnection?) {
    let model = AppModel(factory: factory, validate: { .success($0) }, notifier: notifier)
    let made = self.made
    model.makeHarness = { root in
      guard connected else { return nil }
      return WindowHarness(root: root) { _, deliver in
        let connection = FakeConnection(deliver: deliver)
        made.value.append(connection)
        return connection
      }
    }
    model.openTestMacrospace(
      root.path, microspaces: [path], conversations: [path: Self.conversations()])
    guard connected else { return (model, nil) }
    try #require(model.windowHarness).start()
    let c = try #require(made.value.last)
    c.feed(Self.hello)
    await settleMainQueue()
    return (model, c)
  }

  private func row(_ model: AppModel, _ stamp: String) throws -> AgentSubject {
    let session = try #require(model.store.sessions(in: microspaceID).first { $0.stamp == stamp })
    return .session(session.id)
  }

  // MARK: An agent's switch

  @Test func anAgentsSwitchIsOfferedAndHeldAsItsStateSays() async throws {
    let (model, _) = try await model()
    let use = try row(model, Self.use)
    let leave = try row(model, Self.leave)
    let elsewhere = try row(model, Self.elsewhere)
    let plain = try row(model, Self.plain)
    #expect(model.agentEmergency(of: plain).offer == nil, "no provider named: nothing to switch")
    #expect(model.agentEmergency(of: use).offer != nil)
    #expect(!model.agentEmergency(of: use).on)
    #expect(model.agentEmergency(of: leave).on)
    // No mail here: the agent has no address (a scratch or anonymous microspace's case).
    #expect(model.emergencyHold(of: use) == EmergencyStatus.noAddress)
    model.readMailAddress = { _ in "ms" }
    #expect(model.emergencyHold(of: use) == nil)
    #expect(model.emergencyHold(of: leave) == nil)
    #expect(model.emergencyHold(of: elsewhere) == "Another MICA has this agent")
  }

  @Test func notConnectedTheSwitchIsHeldSayingSo() async throws {
    let (model, _) = try await model(connected: false)
    model.readMailAddress = { _ in "ms" }
    let use = try row(model, Self.use)
    #expect(model.emergencyHold(of: use) == EmergencyStatus.notSent)
  }

  @Test func theSwitchSendsTheAgentsAddressAndRelistsItsMicrospace() async throws {
    let (model, connection) = try await model()
    let c = try #require(connection)
    model.readMailAddress = { _ in "ms" }
    let listed = Listed()
    let list = model.listConversations
    model.listConversations = { url in
      listed.count += 1
      return list(url)
    }
    model.switchEmergency(try row(model, Self.use))
    await settleMainQueue()
    let sent = try #require(c.requests.last { $0["type"] as? String == "emergency-on" })
    #expect(sent["agents"] as? [String] == ["ms/\(Self.use)"])
    #expect(listed.count >= 1, "relisted at once")
    model.switchEmergency(try row(model, Self.leave))
    await settleMainQueue()
    #expect(c.requests.contains { $0["type"] as? String == "emergency-off" })
  }

  // MARK: The channel

  @Test func theChannelTellsTheEmergencyOnlyAsItChanges() async throws {
    let root = URL(fileURLWithPath: "/tmp/macs-emergency-root")
    var connection: FakeConnection?
    let h = WindowHarness(root: root) { _, deliver in
      let made = FakeConnection(deliver: deliver)
      connection = made
      return made
    }
    try h.start()
    try #require(connection).feed(Self.hello)
    await settleMainQueue()
    let channel = h.channel(attachingTo: "s1")
    var told: [AgentEmergency] = []
    try channel.start { event in
      if case .emergency(let emergency) = event { told.append(emergency) }
    }
    await settleMainQueue()
    channel.summaryChanged(nil)
    #expect(told == [], "no summary yet: the row keeps its listing's")
    channel.summaryChanged(HarnessSessionSummary(emergencyProvider: Self.fireworks))
    #expect(told == [AgentEmergency(provider: Self.fireworks)], "the first summary always tells it")
    channel.summaryChanged(HarnessSessionSummary(emergencyProvider: Self.fireworks))
    channel.summaryChanged(nil)
    #expect(told.count == 1, "no change, nothing told")
    channel.summaryChanged(HarnessSessionSummary(emergency: true, emergencyProvider: Self.fireworks))
    #expect(told.last == AgentEmergency(on: true, provider: Self.fireworks))
    #expect(told.count == 2)
  }

  /// Item 023218: the channel tells the summary's model as it changes, for the list's Model.
  @Test func theChannelTellsTheModelOnlyAsItChanges() async throws {
    let root = URL(fileURLWithPath: "/tmp/macs-model-root")
    var connection: FakeConnection?
    let h = WindowHarness(root: root) { _, deliver in
      let made = FakeConnection(deliver: deliver)
      connection = made
      return made
    }
    try h.start()
    try #require(connection).feed(Self.hello)
    await settleMainQueue()
    let channel = h.channel(attachingTo: "s1")
    var told: [String?] = []
    try channel.start { event in
      if case .model(let model) = event { told.append(model) }
    }
    await settleMainQueue()
    channel.summaryChanged(nil)
    #expect(told.isEmpty, "no summary yet")
    channel.summaryChanged(HarnessSessionSummary(model: "claude-opus-5-5"))
    channel.summaryChanged(HarnessSessionSummary(model: "claude-opus-5-5"))
    #expect(told == ["claude-opus-5-5"], "no change, nothing more told")
    channel.summaryChanged(HarnessSessionSummary(model: "claude-sonnet-5-5"))
    #expect(told == ["claude-opus-5-5", "claude-sonnet-5-5"])
  }

  /// A restarted agent's new channel: a first summary with no model tells nil, so the row
  /// drops its last run's model.
  @Test func aFirstSummaryWithNoModelTellsNil() async throws {
    let root = URL(fileURLWithPath: "/tmp/macs-model-first-root")
    var connection: FakeConnection?
    let h = WindowHarness(root: root) { _, deliver in
      let made = FakeConnection(deliver: deliver)
      connection = made
      return made
    }
    try h.start()
    try #require(connection).feed(Self.hello)
    await settleMainQueue()
    let channel = h.channel(attachingTo: "s1")
    var told: [String?] = []
    try channel.start { event in
      if case .model(let model) = event { told.append(model) }
    }
    await settleMainQueue()
    channel.summaryChanged(HarnessSessionSummary())
    #expect(told.count == 1 && told[0] == nil, "the first summary tells, though it has no model")
    channel.summaryChanged(HarnessSessionSummary())
    #expect(told.count == 1, "and only once")
  }

  // MARK: The Resuming view

  @Test func theResumingViewOffersTheAllItemsAndSaysWhenClaudeHasQuota() throws {
    let queue = ResumeQueue()
    queue.connect { _ in }
    queue.receive(
      payload:
        #"{"type":"resume-queue","state":"running","entries":[{"microspace":"ms/a","stamp":"2026-11-19-143000+1100","name":"a","address":"ms/a","why":"mid-turn","state":"queued"}]}"#
    )
    let named = try #require(
      ResumingContent(queue, emergency: EmergencyStatus(providers: [Self.fireworks])))
    #expect(named.buttons.last == .emergencyOn)
    #expect(!named.buttons.contains(.emergencyOff), "none switched: nothing to switch back")
    #expect(named.emergencyNote == nil)

    let switched = EmergencyStatus(providers: [Self.fireworks], switched: 2)
    let free = try #require(ResumingContent(queue, emergency: switched, claudeHasQuota: true))
    #expect(Array(free.buttons.suffix(2)) == [.emergencyOn, .emergencyOff])
    #expect(free.emergencyNote == EmergencyStatus.quotaAgain)
    #expect(ResumingContent(queue, emergency: switched)?.emergencyNote == nil, "still limited")

    let off = try #require(ResumingContent(queue))
    #expect(!off.buttons.contains(.emergencyOn), "no provider named: no all-agents buttons")
  }

  // MARK: A switched row

  @Test func aSwitchedRowSaysSoToVoiceOver() {
    var session = Session(id: UUID(), microspaceID: "/Users/x/proj", ordinal: 2, createdAt: Date())
    session.emergency = AgentEmergency(on: true, provider: Self.fireworks)
    let switched = SessionRowPresentation(session)
    #expect(switched.emergencyProvider == Self.fireworks)
    #expect(switched.accessibilityLabel().contains(EmergencyStatus.spoken))
    session.emergency = AgentEmergency(provider: Self.fireworks)
    #expect(SessionRowPresentation(session).emergencyProvider == nil)
    #expect(!SessionRowPresentation(session).accessibilityLabel().contains(EmergencyStatus.spoken))
  }
}
