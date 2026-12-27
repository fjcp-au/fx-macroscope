import Foundation
import MacroHarness
import MacsSharedCore
import MicroProtocol
import Testing

@testable import fx_macroscope
import MacsModel

/// Stop After This Turn and Carry On (as-macs-3; fx-agents-arch's
/// `docs/2026-11-29-agent-states-design.md`): the items' offering and enabling by the
/// harness's `agent-stop`, for agents and shells; a file's agent row, which is its attached
/// agent's (103935); an unwatched summary's stopped stop; and the channel telling a stop only
/// as it changes.
@MainActor
struct AgentStopTests {
  typealias FakeConnection = WindowHarnessTests.FakeConnection

  let root = URL(fileURLWithPath: "/tmp/macs-agent-stop-root")
  let path = "/tmp/macs-agent-stop-root/ms"
  let stamp = "2026-11-29-120000+1100"
  private let made = Made()
  final class Made { var value: [FakeConnection] = [] }
  let factory = FakeSessionPaneFactory()
  let notifier = FakeAttentionNotifier()

  private var microspaceID: MicroSpace.ID { MicroSpace(url: URL(fileURLWithPath: path)).id }

  private static func hello(features: [String]) -> String {
    let list = features.map { "\"\($0)\"" }.joined(separator: ",")
    return
      #"{"type":"hello","protocol":1,"version":"1.1.0","kinds":["agent","mover","terminal","viewer","editor"],"root":"/tmp/macs-agent-stop-root","client":1,"features":[\#(list)]}"#
  }

  private func model(
    features: [String] = ["agent-stop"], conversations: [Conversation] = []
  ) async throws -> AppModel {
    let model = AppModel(factory: factory, validate: { .success($0) }, notifier: notifier)
    let made = self.made
    model.makeHarness = { root in
      WindowHarness(root: root) { _, deliver in
        let connection = FakeConnection(deliver: deliver)
        made.value.append(connection)
        return connection
      }
    }
    model.openTestMacrospace(root.path, microspaces: [path], conversations: [path: conversations])
    model.readMailAddress = { _ in "code" }
    try #require(model.windowHarness).start()
    try #require(made.value.last).feed(Self.hello(features: features))
    await settleMainQueue()
    return model
  }

  private func agent(_ model: AppModel) throws -> Session.ID {
    try #require(model.store.addSession(to: microspaceID, conversation: stamp)?.id)
  }

  // MARK: A folder agent and a shell

  @Test func theStopsAreHiddenBeforeAHarnessThatOffersThem() async throws {
    let model = try await model(features: [])
    let id = try agent(model)
    #expect(!model.offers(.stopAfterTurn, for: .session(id)))
    #expect(!model.offers(.carryOn, for: .session(id)))
    #expect(!model.canStopAfterTurn(.session(id)))
  }

  /// The agent menus design: both stops and Carry On are always in the menu, the one that
  /// doesn't apply greyed out.
  @Test func aRunningAgentOffersStopAfterThisTurnAndGreysCarryOn() async throws {
    let model = try await model()
    let id = try agent(model)
    #expect(model.offers(.stopAfterTurn, for: .session(id)))
    #expect(model.offers(.carryOn, for: .session(id)), "greyed out, not hidden")
    #expect(model.note(for: .carryOn, on: .session(id)) == AppModel.noStopNote)
    #expect(model.offers(.stop, for: .session(id)))
    #expect(model.note(for: .stop, on: .session(id)) == "")
    #expect(model.canStopAfterTurn(.session(id)))
    #expect(!model.canCarryOn(.session(id)))
  }

  @Test func aPendingStopOffersCarryOnAndStopNow() async throws {
    let model = try await model()
    let id = try agent(model)
    model.store.recordStop(id, AgentStop(state: .pending, by: "felix"))
    #expect(model.offers(.stopAfterTurn, for: .session(id)), "greyed out, not hidden")
    #expect(model.note(for: .stopAfterTurn, on: .session(id)) == AppModel.stopOnNote)
    #expect(model.offers(.carryOn, for: .session(id)))
    #expect(model.offers(.stop, for: .session(id)), "the turn still runs")
    #expect(model.canCarryOn(.session(id)))
    #expect(!model.canStopAfterTurn(.session(id)))
  }

  @Test func aStoppedAgentCanOnlyCarryOn() async throws {
    let model = try await model()
    let id = try agent(model)
    model.store.recordStop(id, AgentStop(state: .stopped, by: "felix"))
    #expect(model.offers(.stopAfterTurn, for: .session(id)), "greyed out, not hidden")
    #expect(!model.canDo(.stopAfterTurn, on: .session(id)))
    #expect(model.offers(.carryOn, for: .session(id)))
    #expect(model.offers(.stop, for: .session(id)), "greyed out, not hidden")
    #expect(!model.canDo(.stop, on: .session(id)))
    #expect(model.note(for: .stop, on: .session(id)) == AppModel.stoppedNote)
    #expect(model.canCarryOn(.session(id)))
  }

  /// Close When Their Turns End (040533): the close's wait stops each running agent but one
  /// already stopped, and its Cancel carries on only those.
  @Test func aClosesWaitStopsTheAgentsWithNoStopAndLiftsOnlyThose() async throws {
    let model = try await model()
    let running = try agent(model)
    let pending = try #require(
      model.store.addSession(to: microspaceID, conversation: "2026-11-29-130000+1100")?.id)
    model.store.recordStop(pending, AgentStop(state: .pending, by: "felix"))
    let connection = try #require(made.value.last)

    let held = model.stopAgentsForClose()
    await settleMainQueue()
    #expect(held.stopped.map(\.subject) == [.session(running)])
    #expect(connection.written.contains { $0.contains("stop-after-turn") && $0.contains(stamp) })
    #expect(!connection.written.contains { $0.contains("stop-after-turn") && $0.contains("130000") })

    held.liftAll()
    await settleMainQueue()
    #expect(connection.written.contains { $0.contains("carry-on") && $0.contains(stamp) })
    #expect(!connection.written.contains { $0.contains("carry-on") && $0.contains("130000") })
  }

  /// 081024: the close's wait leaves a kept-awake agent alone, so it carries no stop mark
  /// and resumes when the macrospace reopens.
  @Test func aClosesWaitLeavesAKeptAwakeAgentAlone() async throws {
    let model = try await model()
    let plain = try agent(model)
    let awake = try #require(
      model.store.addSession(to: microspaceID, conversation: "2026-11-29-130000+1100")?.id)
    model.store.recordStaysAwake(awake, true)
    let connection = try #require(made.value.last)

    let held = model.stopAgentsForClose()
    await settleMainQueue()
    #expect(held.stopped.map(\.subject) == [.session(plain)])
    #expect(connection.written.contains { $0.contains("stop-after-turn") && $0.contains(stamp) })
    #expect(!connection.written.contains { $0.contains("stop-after-turn") && $0.contains("130000") })
  }

  /// 175802: an unwatched agent whose harness summary says standing gets no stop mark from
  /// the close's wait (`closeLeavesAwake` asks the harness's summary), and the close's count
  /// leaves it out.
  @Test func aClosesWaitLeavesAnUnwatchedStandingAgentAlone() async throws {
    let model = try await model()
    let plain = try agent(model)
    let standing = try #require(
      model.store.addSession(to: microspaceID, conversation: "2026-11-29-130000+1100")?.id)
    let connection = try #require(made.value.last)
    for (id, stamp, extra) in [("p1", self.stamp, ""), ("p2", "2026-11-29-130000+1100", #","standing":true"#)] {
      connection.feed(
        #"{"type":"session-started","session":"\#(id)","kind":"agent","location":"ms","summary":{"conversation":"\#(stamp)","state":"idle"\#(extra)}}"#
      )
    }
    await settleMainQueue()
    // The row is inactive with the harness's run of it, as an unwatched agent's is: the
    // run alone (no pane) leads `harnessSessionID(of:)` to the registry's summary.
    model.store.markInactive(standing)
    model.store.setHarnessRuns([standing: Session.HarnessRun(session: "p2", status: .starting)])
    #expect(model.pane(for: standing) == nil, "unwatched")
    #expect(model.closeLeavesAwake(.session(standing)))
    #expect(!model.closeLeavesAwake(.session(plain)))
    #expect(model.activeAgentCount(forClose: true) < model.activeAgentCount())

    let held = model.stopAgentsForClose()
    await settleMainQueue()
    #expect(held.stopped.map(\.subject) == [.session(plain)])
    #expect(!connection.written.contains { $0.contains("stop-after-turn") && $0.contains("130000") })
  }

  @Test func anUnwatchedStoppedSummaryReadsStopped() {
    let summary = HarnessSessionSummary(
      object: ["state": "idle", "stop": ["state": "stopped", "by": "felix"]])
    #expect(AppModel.status(summary) == .stopped)
    let pending = HarnessSessionSummary(
      object: ["state": "working", "stop": ["state": "pending", "by": "felix"]])
    #expect(AppModel.status(pending) == .working, "a pending stop changes no state")
  }

  // MARK: An inactive agent (110258)

  /// A package agent no session runs, as the harness lists it: its id is its package's path,
  /// its stamp listed beside it, with `stop` its listed stop mark; a `copy` is a second
  /// package with the same stamp.
  private func listedPackage(
    stop: AgentStop?, emergencyProvider: String? = nil, copy: Bool = false
  ) -> Conversation {
    let package = copy ? "comms-copy.agent" : "comms.agent"
    var conversation = Conversation(id: package, lastActive: nil, lock: .free)
    conversation.package = package
    conversation.listedStamp = stamp
    conversation.listedStop = stop
    conversation.emergency = AgentEmergency(provider: emergencyProvider)
    if copy { conversation.notice = .copy }
    return conversation
  }

  private static func isListing(_ line: String) -> Bool { line.contains(#""type":"conversations""#) }

  private func inactiveRow(_ model: AppModel) throws -> Session {
    try #require(
      model.store.sessions(in: microspaceID).first { $0.kind == .microAgent && $0.state == .inactive })
  }

  @Test func anInactiveStoppedAgentReadsStoppedAndCarriesOnByItsStamp() async throws {
    let model = try await model(
      conversations: [listedPackage(stop: AgentStop(state: .stopped, by: "felix"))])
    let row = try inactiveRow(model)
    let subject = AgentSubject.session(row.id)
    #expect(row.status == .stopped)
    #expect(model.offers(.carryOn, for: subject))
    #expect(!model.canStopAfterTurn(subject))
    #expect(model.note(for: .stopAfterTurn, on: subject) == AppModel.stopOnNote)
    #expect(model.canCarryOn(subject))
    #expect(model.note(for: .carryOn, on: subject) == "")
    #expect(model.controlAddress(of: subject) == "code/\(stamp)", "the stamp, not the package path")

    model.carryOn(subject)
    await settleMainQueue()
    let written = try #require(made.value.last).written
    #expect(written.contains { $0.contains("carry-on") && $0.contains(stamp) })
  }

  @Test func carryingOnRelistsTheAgentsAtOnce() async throws {
    let model = try await model(
      features: ["agent-stop", "agent-packages"],
      conversations: [listedPackage(stop: AgentStop(state: .stopped, by: "felix"))])
    let subject = AgentSubject.session(try inactiveRow(model).id)
    let connection = try #require(made.value.last)
    let before = connection.written.filter(Self.isListing).count

    model.carryOn(subject)
    await settleMainQueue()
    #expect(connection.written.filter(Self.isListing).count > before, "its lifted stop comes only in a listing")
  }

  @Test func waitingMailRelistsItsMicrospace() async throws {
    let model = try await model(
      features: ["agent-stop", "agent-packages"],
      conversations: [listedPackage(stop: AgentStop(state: .stopped, by: "felix"))])
    let connection = try #require(made.value.last)
    let before = connection.written.filter(Self.isListing).count

    connection.feed(#"{"type":"mail-waiting","microspace":"ms","count":1,"reason":"stopped"}"#)
    await settleMainQueue()
    #expect(
      connection.written.filter(Self.isListing).count > before,
      "a stopped agent's mail count comes only in a listing (M2-2)")
    withExtendedLifetime(model) {}
  }

  @Test func anInactivePackageAgentSwitchesToTheEmergencyProviderByItsStamp() async throws {
    let model = try await model(
      conversations: [listedPackage(stop: nil, emergencyProvider: "openrouter")])
    let subject = AgentSubject.session(try inactiveRow(model).id)
    #expect(model.agentEmergency(of: subject).offer == true)

    model.switchEmergency(subject)
    await settleMainQueue()
    let written = try #require(made.value.last).written
    #expect(model.controlAddress(of: subject) == "code/\(stamp)")
    #expect(written.contains { $0.contains("emergency-on") && $0.contains(stamp) })
    #expect(!written.contains { $0.contains("comms.agent") }, "the stamp, not the package path")
  }

  @Test func aStoppedCopyIsGreyedWithTheCopysNote() async throws {
    let model = try await model(
      conversations: [listedPackage(stop: AgentStop(state: .stopped, by: "felix"), copy: true)])
    let row = try inactiveRow(model)
    let subject = AgentSubject.session(row.id)
    #expect(row.packageNotice == .copy)
    #expect(row.status == .stopped, "it shares its original's stop mark")
    #expect(model.offers(.carryOn, for: subject))
    #expect(model.controlAddress(of: subject) == nil, "the harness refuses a copy's path")
    #expect(!model.canCarryOn(subject))
    #expect(model.note(for: .carryOn, on: subject) == AppModel.copyStopNote)

    model.carryOn(subject)
    await settleMainQueue()
    #expect(!(try #require(made.value.last).written.contains { $0.contains("carry-on") }))
  }

  @Test func anInactiveAgentWithNoStopGreysCarryOn() async throws {
    let model = try await model(conversations: [listedPackage(stop: nil)])
    let row = try inactiveRow(model)
    #expect(row.status == .inactive)
    #expect(model.offers(.carryOn, for: .session(row.id)), "greyed out, not hidden")
    #expect(!model.canDo(.carryOn, on: .session(row.id)))
    #expect(!model.canCarryOn(.session(row.id)))
  }

  @Test func anInactiveStoppedAgentWithNoAddressIsGreyedWithItsNote() async throws {
    let model = try await model(
      conversations: [listedPackage(stop: AgentStop(state: .stopped, by: "felix"))])
    model.readMailAddress = { _ in nil }
    let subject = AgentSubject.session(try inactiveRow(model).id)
    #expect(!model.canCarryOn(subject))
    #expect(model.note(for: .carryOn, on: subject) == AppModel.agentStopNote)
  }

  // MARK: A file's agent

  /// An open `plan.md`, with no agent of its own (103935).
  private func openFile(_ model: AppModel) throws -> ViewerSession {
    let harness = try #require(model.windowHarness)
    let microspace = try #require(model.store.microspace(microspaceID))
    let handle = HarnessFileSession(
      harness: harness, kind: "viewer", location: path, path: "plan.md", payload: "{}",
      attachingTo: nil)
    return model.addViewer(handle, path: "plan.md", in: microspace, alertsOnFailure: false)
  }

  /// Items 232958, 084222 and 103935: a file's agent row carries the inactive outline while
  /// the file has only a conversation, and its attached agent's sparkle and stop while one is
  /// live. The file's own row carries none.
  @Test func aFilesAgentRowCarriesItsSparkle() async throws {
    let model = try await model()
    let viewer = try openFile(model)
    let place = AppModel.FileAgentPlace(
      fileKey: "plan.md", microspaceID: viewer.microspaceID, path: viewer.path,
      url: viewer.fileURL, viewer: viewer.id, conversation: stamp)
    let item = AppModel.SidebarItem(kind: .fileAgent(place), depth: 2, id: AnyHashable(place.id))
    let file = AppModel.SidebarItem(kind: .viewer(viewer.id), depth: 1, id: AnyHashable(viewer.id))
    #expect(
      model.listRowLook(of: item).rowIcon == AgentStatus.inactive.look(sessionRuns: false),
      "inactive: the outline")
    let agent = try agent(model)
    model.store.recordAttachedFile(agent, path: "plan.md")
    let session = try #require(model.store.session(agent))
    let live = model.listRowLook(of: item)
    #expect(live.rowIcon == SessionRowPresentation(session).rowIcon, "the attached agent's")
    #expect(live.kick == SessionRowPresentation.cogKick(model.store.lastActivity(agent)))
    // Running: its stop shows only once it runs. The agent has stated its activity (a MICA
    // does at its first prompt): until then the row says Starting (104435).
    model.store.recordActivity(agent, stated: .idle)
    model.store.recordStop(agent, AgentStop(state: .stopped))
    #expect(model.listRowLook(of: item).rowIcon?.badge?.symbol == "pause")
    #expect(model.listRowLook(of: file).rowIcon == nil, "the file's row is its view's")
  }

  /// 084222 (macs-13 review): an open file's agent row is found by the file's tree key, a
  /// click on it selects it, a click on the file's row selects the file's again, and
  /// closing the file's chevron hands the selection back to the file's row.
  @Test func aClickOnAnOpenFilesAgentRowSelectsThatRow() async throws {
    let model = try await model(
      conversations: [
        Conversation(id: stamp, lastActive: .now, lock: .free, about: .init(path: "plan.md"))
      ])
    let viewer = try openFile(model)
    model.setAgentFilter(.allFiles)
    let place = try #require(
      model.selectableItems.lazy.compactMap { item -> AppModel.FileAgentPlace? in
        if case .fileAgent(let place) = item.kind { place } else { nil }
      }.first)
    #expect(place.fileKey == "ms/plan.md")
    #expect(place.viewer == viewer.id)
    #expect(model.fileAgentRowID(of: viewer.id) == place.id, "the open file's key is its row's")
    model.clickFileAgentRow(place.id)
    #expect(model.sidebarSelection == AnyHashable(AppModel.FileAgentRowID(fileKey: "ms/plan.md")))
    model.clickViewerRow(viewer.id)
    #expect(model.sidebarSelection == AnyHashable(viewer.id), "the file's row again")
    model.clickFileAgentRow(place.id)
    model.setFileAgentExpanded(place.fileKey, false)
    #expect(model.sidebarSelection == AnyHashable(viewer.id), "its row is gone: the file's")
  }

  // MARK: The channel

  @Test func theChannelTellsTheStopOnlyAsItChanges() async throws {
    var connection: FakeConnection?
    let h = WindowHarness(root: root) { _, deliver in
      let made = FakeConnection(deliver: deliver)
      connection = made
      return made
    }
    try h.start()
    try #require(connection).feed(Self.hello(features: ["agent-stop"]))
    await settleMainQueue()
    let channel = h.channel(attachingTo: "s1")
    var told: [AgentStop?] = []
    try channel.start { event in
      if case .stop(let stop) = event { told.append(stop) }
    }
    await settleMainQueue()
    let stopped = AgentStop(state: .stopped, by: "felix")
    var summary = HarnessSessionSummary()
    summary.stop = stopped
    channel.summaryChanged(summary)
    channel.summaryChanged(summary)
    channel.summaryChanged(HarnessSessionSummary())
    #expect(told == [stopped, nil])
  }

  /// macs-1, review F2: the channel tells the summary's `agentStatus` as it changes: maha's
  /// `status`, else scopekit's fallback from an older maha's fields; nil only with no summary.
  @Test func theChannelTellsTheAgentStatusOnlyAsItChanges() async throws {
    var connection: FakeConnection?
    let h = WindowHarness(root: root) { _, deliver in
      let made = FakeConnection(deliver: deliver)
      connection = made
      return made
    }
    try h.start()
    try #require(connection).feed(Self.hello(features: ["agent-stop"]))
    await settleMainQueue()
    let channel = h.channel(attachingTo: "s1")
    var told: [AgentStatus?] = []
    try channel.start { event in
      if case .agentStatus(let status) = event { told.append(status) }
    }
    await settleMainQueue()
    var stated = HarnessSessionSummary()
    stated.status = .hasQuestion
    channel.summaryChanged(stated)
    channel.summaryChanged(stated)
    var old = HarnessSessionSummary()
    old.state = "working"
    #expect(old.status == nil)
    channel.summaryChanged(old)
    channel.summaryChanged(nil)
    #expect(told == [.hasQuestion, old.agentStatus, nil])
    #expect(old.agentStatus != .hasQuestion, "the fallback, not the last stated value")
  }
}
