import Foundation
import Testing

@testable import fx_macroscope
import MacsModel

/// Clicking a tree row with no content of its own changes the content area (tour finding
/// 75; every row, 004233): the agent that was showing goes, and the row's placeholder shows.
@MainActor
struct SpaceRowSelectionTests {
  let root = "/tmp/space-row-selection-ms"
  let model: AppModel

  init() {
    model = AppModel(factory: FakeSessionPaneFactory(), validate: { .success($0) })
    model.openTestMacrospace(
      root, microspaces: [root + "/a", root + "/group/b"],
      conversations: [
        root + "/a": [
          Conversation(
            id: "2026-11-01-090000+1100-first", lastActive: Date(timeIntervalSince1970: 2),
            lock: .free)
        ]
      ])
    model.setExpanded("a", true)
  }

  /// Selects microspace `a`'s agent, as a click on its row does.
  private func selectTheAgent() throws {
    let id = try #require(model.store.microspaces.first { $0.name == "a" }?.id)
    let agent = try #require(model.store.sessions(in: id).first)
    let row = try #require(
      model.sidebarItems.first {
        if case .session(let row) = $0.kind { row == agent.id } else { false }
      }?.id)
    model.setSidebarSelection([row])
    #expect(model.store.selectedSessionID == agent.id)
  }

  @Test func clickingAMicrospaceRowEmptiesTheContentArea() throws {
    try selectTheAgent()
    model.setSidebarSelection([AnyHashable("a")])
    #expect(model.store.selectedSessionID == nil, "the agent's transcript goes")
    #expect(model.selectedPlaceholder == .space("a", isMacrospace: false))
    #expect(model.selectedPlaceholder?.symbol == SidebarSymbols.microspace)
    #expect(model.selectedPlaceholder?.caption == "A microspace")
  }

  @Test func clickingTheMacrospaceRowEmptiesTheContentArea() throws {
    try selectTheAgent()
    model.setSidebarSelection([AnyHashable(MacroSpaceTree.rootKey)])
    #expect(model.store.selectedSessionID == nil)
    #expect(model.selectedPlaceholder?.name == model.displayName)
    #expect(model.selectedPlaceholder?.symbol == SidebarSymbols.folder)
    #expect(model.selectedPlaceholder?.caption == "The macrospace")
  }

  @Test func theNoMacrospaceWindowsRootShowsAsThatWindow() {
    model.anonymous = AnonymousMacroSpace(folders: [])
    let space = model.placeholder(forTreeKey: MacroSpaceTree.rootKey)
    #expect(space?.symbol == SidebarSymbols.anonymous, "its row's symbol, not a folder")
    #expect(space?.caption == "Microspaces opened from outside every macrospace")
  }

  @Test func clickingAFolderRowShowsTheFolder() throws {
    try selectTheAgent()
    model.setSidebarSelection([AnyHashable("group")])
    #expect(model.store.selectedSessionID == nil, "never the agent shown before")
    #expect(model.selectedPlaceholder == .folder("group"))
    #expect(model.selectedPlaceholder?.symbol == SidebarSymbols.folder)
    #expect(model.selectedPlaceholder?.caption == "A folder")
  }

  @Test func clickingTheNotesRowShowsNotes() throws {
    try selectTheAgent()
    model.clickTreeRow(AppModel.scratchNotesRowID)
    #expect(model.store.selectedSessionID == nil)
    #expect(model.selectedPlaceholder?.symbol == SidebarSymbols.notes)
    #expect(model.selectedPlaceholder?.caption == "Notes: double-click to open them")
  }

  @Test func aKeyWithNoRowLeavesTheContent() throws {
    try selectTheAgent()
    let before = model.store.selectedSessionID
    model.clickTreeRow("no/such/row")
    #expect(model.store.selectedSessionID == before)
    #expect(model.selectedPlaceholder == nil)
  }
}
