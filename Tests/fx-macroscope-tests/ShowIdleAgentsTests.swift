import Foundation
import MacsModel
import MacsSharedCore
import Testing

@testable import fx_macroscope

/// View › Show Idle Agents (003050): Active hides an agent once it has been idle for
/// `AgentFilter.idleLinger`, unless the window shows idle agents, the agent is selected, or
/// something else keeps it; the flag is saved per window and per macrospace.
@MainActor
struct ShowIdleAgentsTests {
  /// A clock a test moves.
  final class Clock {
    var date = Date(timeIntervalSince1970: 1_800_000_000)
  }

  let clock = Clock()
  let model: AppModel
  let root = "/tmp/idle-agents-ms"

  init() {
    let clock = clock
    model = AppModel(
      store: MicroSpaceStore(now: { clock.date }), factory: FakeSessionPaneFactory(),
      validate: { .success($0) })
  }

  /// An agent running here, set to `.idle` after working, under the Active filter.
  private func idleAgent(filter: AgentFilter = .active) throws -> Session.ID {
    model.openTestMacrospace(root, microspaces: [root + "/a"], filter: filter)
    let id = MicroSpace(url: URL(fileURLWithPath: root + "/a")).id
    let agent = try #require(model.newSession(in: id))
    model.store.markStarting(agent)
    model.store.recordConversation(agent, conversation: "run-" + UUID().uuidString)
    model.select(nil)
    model.store.recordAgentStatus(agent, .waitingOnAI)
    model.store.recordAgentStatus(agent, .idle)
    return agent
  }

  private func listed(_ id: Session.ID) throws -> Bool {
    model.isListed(try #require(model.store.session(id)))
  }

  @Test func anAgentWorkingIsListedUnderActive() throws {
    let agent = try idleAgent()
    model.store.recordAgentStatus(agent, .waitingOnAI)
    clock.date.addTimeInterval(AgentFilter.idleLinger + 1)
    model.store.lingerEnded()
    #expect(try listed(agent))
  }

  @Test func anIdleAgentStaysListedForItsLingerThenHides() throws {
    let agent = try idleAgent()
    #expect(try listed(agent), "just finished its turn: lingers")
    clock.date.addTimeInterval(AgentFilter.idleLinger - 1)
    #expect(try listed(agent), "still within the linger")
    clock.date.addTimeInterval(2)
    model.store.lingerEnded()
    #expect(try !listed(agent), "idle for its linger: hidden")
  }

  @Test func showIdleAgentsListsAnIdleAgentUnderActive() throws {
    let agent = try idleAgent()
    clock.date.addTimeInterval(AgentFilter.idleLinger + 1)
    model.store.lingerEnded()
    #expect(try !listed(agent))
    model.setShowsIdleAgents(true)
    #expect(try listed(agent))
    model.setShowsIdleAgents(false)
    #expect(try !listed(agent))
  }

  @Test func theSelectedIdleAgentIsAlwaysListed() throws {
    let agent = try idleAgent()
    clock.date.addTimeInterval(AgentFilter.idleLinger + 1)
    model.store.lingerEnded()
    model.select(agent)
    #expect(try listed(agent))
  }

  /// 103948: a starred agent is listed whatever its state and filter; an unstarred idle one
  /// still hides.
  @Test func aStarredIdleAgentStaysListedPastItsLinger() throws {
    let agent = try idleAgent()
    let other = try #require(
      model.newSession(in: MicroSpace(url: URL(fileURLWithPath: root + "/a")).id))
    model.store.markStarting(other)
    model.store.recordConversation(other, conversation: "run-" + UUID().uuidString)
    model.select(nil)
    model.store.recordAgentStatus(other, .waitingOnAI)
    model.store.recordAgentStatus(other, .idle)
    model.store.recordStarred(other, true)
    clock.date.addTimeInterval(AgentFilter.idleLinger + 1)
    model.store.lingerEnded()
    #expect(try !listed(agent), "unstarred idle: hidden")
    #expect(try listed(other), "starred idle: listed")
  }

  /// 175647: a starred idle agent is listed under Active and All, but Selected lists only
  /// what is selected, a starred agent included (scopekit's `AgentFilter.lists`).
  @Test func aStarredIdleAgentIsNotListedInSelectedMode() throws {
    let agent = try idleAgent()
    model.store.recordStarred(agent, true)
    clock.date.addTimeInterval(AgentFilter.idleLinger + 1)
    model.store.lingerEnded()
    #expect(try listed(agent), "Active: starred idle is listed")
    model.setAgentFilter(.all)
    #expect(try listed(agent), "All: listed")
    model.setAgentFilter(.selected)
    #expect(try !listed(agent), "Selected: only the selected agent")
    model.select(agent)
    #expect(try listed(agent), "Selected: it is the selected one")
  }

  @Test func anAgentThatWorksAgainLosesItsLingerMoment() throws {
    let agent = try idleAgent()
    #expect(model.store.idleSince[agent] != nil)
    model.store.recordAgentStatus(agent, .waitingOnAI)
    #expect(model.store.idleSince[agent] == nil)
  }

  @Test func theOtherFiltersIgnoreTheToggle() throws {
    let agent = try idleAgent(filter: .all)
    clock.date.addTimeInterval(AgentFilter.idleLinger + 1)
    model.store.lingerEnded()
    #expect(try listed(agent), "All lists it")
    model.setAgentFilter(.allFiles)
    #expect(try listed(agent), "All Files lists it")
  }

  @Test func anIdleSelectedAgentsTooltipNamesItsState() throws {
    let agent = try idleAgent()
    clock.date.addTimeInterval(AgentFilter.idleLinger + 1)
    model.store.lingerEnded()
    model.select(agent)
    let item = AppModel.SidebarItem(kind: .session(agent), depth: 0, id: AnyHashable(agent))
    #expect(model.listRowLook(of: item).help.hasSuffix("\nIdle, kept in the list: selected"))
    model.setShowsIdleAgents(true)
    #expect(!model.listRowLook(of: item).help.contains("kept in the list"), "shown anyway")
  }

  @Test func theFlagIsOffUntilChosenAndIsSavedPerWindowAndMacrospace() {
    let writes = CollapsedWrites()
    model.openTestMacrospace(root, microspaces: [], collapsedWrites: writes)
    #expect(!model.macroWindow.showsIdleAgents)
    model.setShowsIdleAgents(true)
    #expect(model.macroWindow.showsIdleAgents)
    #expect(writes.states.last?.showsIdleAgents == true)

    let settings = MacroSpaceSettings(defaults: UserDefaults(suiteName: "idle-\(UUID())")!)
    #expect(settings.sidebar(for: "k") == nil)
    let state = MacroSpaceFolder.SidebarState(showsIdleAgents: true)
    settings.setSidebar(state, for: "k")
    #expect(settings.sidebar(for: "k")?.showsIdleAgents == true)
    settings.anonymousSidebar = state
    #expect(settings.anonymousSidebar.showsIdleAgents)
    #expect(WindowRecord(id: "w", sidebar: state).sidebar.showsIdleAgents)
  }

  @Test func aRecordFromBeforeTheToggleReadsAsOff() throws {
    let json = Data(#"{"id":"w","agentFilter":"active","showsHiddenFiles":true}"#.utf8)
    let record = try JSONDecoder().decode(WindowRecord.self, from: json)
    #expect(!record.showsIdleAgents && record.showsHiddenFiles)
    let saved = WindowRecord(id: "w", sidebar: .init(showsIdleAgents: true))
    let again = try JSONDecoder().decode(WindowRecord.self, from: JSONEncoder().encode(saved))
    #expect(again.showsIdleAgents)
  }
}
