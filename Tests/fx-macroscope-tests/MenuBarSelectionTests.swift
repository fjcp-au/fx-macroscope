import AppKit
import Foundation
import Testing

@testable import fx_macroscope
import MacsModel

/// The menu bar acting on several selected rows, as Finder's does (the agent-menus design,
/// macs-d): an item is enabled when every row offers it and some row can do it now, else
/// greyed out with a note; an item for one agent alone says "Select one agent".
@MainActor
struct MenuBarSelectionTests {
  let root = "/tmp/menu-bar-selection-ms"
  let factory = FakeSessionPaneFactory()
  let model: AppModel

  let first = "2026-11-01-090000+1100-first"
  let second = "2026-11-01-090100+1100-second"

  init() {
    model = AppModel(factory: factory, validate: { .success($0) })
    model.openTestMacrospace(
      root, microspaces: [root + "/a", root + "/b"],
      conversations: [
        root + "/a": [
          Conversation(id: first, lastActive: Date(timeIntervalSince1970: 2), lock: .free),
          Conversation(id: second, lastActive: Date(timeIntervalSince1970: 1), lock: .free),
        ]
      ])
    model.setExpanded("a", true)
  }

  private var store: MicroSpaceStore { model.store }

  private func microspaceID(_ name: String) -> MicroSpace.ID {
    store.microspaces.first { $0.name == name }!.id
  }

  /// The conversation rows of microspace `a`, newest first (the sidebar's order).
  private var conversations: [Session] { store.sessions(in: microspaceID("a")) }

  private func microspaceRow(_ name: String) throws -> AnyHashable {
    let id = microspaceID(name)
    return try #require(
      model.sidebarItems.first {
        if case .microspace(let row, _) = $0.kind { row == id } else { false }
      }?.id)
  }

  private func sessionRow(_ id: Session.ID) throws -> AnyHashable {
    try #require(
      model.sidebarItems.first {
        if case .session(let row) = $0.kind { row == id } else { false }
      }?.id)
  }

  private func selectBothConversations() throws {
    let rows = conversations
    #expect(rows.count == 2)
    let ids = try rows.map { try sessionRow($0.id) }
    model.setSidebarSelection(Set(ids))
    #expect(model.hasMultiSelection)
  }

  @Test func severalInactiveAgentsCanStartTogether() throws {
    try selectBothConversations()
    #expect(model.selectedAgents?.count == 2)
    #expect(model.menuBarCan(AgentItem.start))
    #expect(model.menuBarNote(AgentItem.start) == nil)
    model.menuBarPerform(AgentItem.start)
    let rows = conversations
    #expect(rows.allSatisfy { store.session($0.id)?.state.isLive == true }, "both started")
    #expect(factory.made.count == 2)
  }

  @Test func whatNoRowOffersIsGreyedWithANote() throws {
    try selectBothConversations()
    #expect(!model.menuBarCan(AgentItem.restart), "an inactive agent can't restart")
    #expect(model.menuBarNote(AgentItem.restart) == AppModel.noneCanNowNote)
    #expect(!model.menuBarCan(AgentItem.wake))
    #expect(model.menuBarNote(AgentItem.wake) == AppModel.noneCanNowNote)
  }

  @Test func anItemForOneAgentAloneSaysSelectOne() throws {
    try selectBothConversations()
    for item in AgentItem.allCases where item.needsOneAgent {
      #expect(!model.menuBarCan(item))
      #expect(model.menuBarNote(item) == AppModel.selectOneNote)
    }
  }

  @Test func aMixedSelectionGreysTheAgentItems() throws {
    let agent = try #require(conversations.first)
    let microspace = try microspaceRow("b")
    let session = try sessionRow(agent.id)
    model.setSidebarSelection([microspace, session])
    #expect(model.hasMultiSelection)
    #expect(model.selectedAgents == nil, "a microspace isn't an agent")
    #expect(!model.menuBarCan(AgentItem.start))
    #expect(model.menuBarNote(AgentItem.start) == AppModel.notEveryRowNote)
    #expect(model.menuBarNote(AgentItem.wake) == AppModel.notEveryRowNote)
  }

  /// The Agent menu goes by the lot whichever row was selected first: here microspace `a`,
  /// first in the sidebar, is the primary row, and Start still says why it's greyed.
  @Test func theAgentMenuGoesByTheLotWhenTheFirstRowIsAMicrospace() throws {
    let agent = try #require(conversations.first)
    let microspace = try microspaceRow("a")
    let session = try sessionRow(agent.id)
    model.setSidebarSelection([microspace, session])
    #expect(model.hasMultiSelection)
    #expect(model.selectedAgent == nil, "the primary row is the microspace")
    let manager = WindowManager(
      notifier: nil, factory: FakeSessionPaneFactory(), hosts: HostStore(fileURL: nil))
    manager.noteBecameKey(model)
    let owner = AgentMenuOwner(manager: manager)
    if case .several = owner.target {} else { Issue.record("not a several-row target") }
    let start = try #require(owner.menu.items.first { $0.title == AppModel.title(of: .start) })
    #expect(!owner.validateMenuItem(start))
    #expect(start.toolTip == AppModel.notEveryRowNote)
    #expect(start.state == .off)
  }

  @Test func theSelectedMicrospacesComeInTheSidebarsOrder() throws {
    let a = try microspaceRow("a")
    let b = try microspaceRow("b")
    model.setSidebarSelection([b, a])
    #expect(model.selectedMicrospaceIDs == [microspaceID("a"), microspaceID("b")])
    try selectBothConversations()
    #expect(model.selectedMicrospaceIDs.isEmpty)
  }

  /// File › Move to Bin with agents selected bins the agents (macs-15; was Agent › Move
  /// Agent to Bin…): it runs `.delete`, and is enabled.
  @Test func fileMoveToBinOnAgentsBinsTheAgents() throws {
    let agent = try #require(conversations.first)
    model.setSidebarSelection([try sessionRow(agent.id)])
    #expect(model.menuBarBinAction == .moveToBin)
    #expect(model.menuBarCan(model.menuBarBinAction))
    try selectBothConversations()
    #expect(model.menuBarBinAction == .moveToBin)
    #expect(model.menuBarCan(model.menuBarBinAction))
  }

  /// A selection mixing an agent with a row neither action takes greys File › Move to Bin.
  @Test func fileMoveToBinOnAMixedSelectionIsGreyed() throws {
    let agent = try #require(conversations.first)
    model.setSidebarSelection([try microspaceRow("b"), try sessionRow(agent.id)])
    let action = model.menuBarBinAction
    #expect(!model.menuBarCan(action))
    #expect(model.menuBarNote(action) == AppModel.notEveryRowNote)
  }

  @Test func theAgentItemsMapOntoTheSeveralRowActions() {
    #expect(AgentItem.start.selectionAction == .start)
    #expect(AgentItem.putToSleep.selectionAction == .pause)
    #expect(AgentItem.delete.selectionAction == .delete)
    #expect(AgentItem.wake.selectionAction == nil)
    #expect(AgentItem.keepAwake.selectionAction == nil)
  }
}
