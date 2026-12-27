import Foundation
import Testing

@testable import MacsModel

/// Where each item is shown across a macrospace's windows (084223, 084224; the windows and
/// columns design's "The placement model"; one place per window since macs-18): every rule
/// of `Placements`.
struct PlacementsTests {
  private let one = UUID(uuidString: "00000000-0000-0000-0000-000000000001")!
  private let two = UUID(uuidString: "00000000-0000-0000-0000-000000000002")!

  private let agentKey = ItemKey.agent(microspace: "/m/a", stamp: "2026-12-02-090000+0800")
  private var agent: Placed { .item(agentKey) }
  private let other = Placed.item(.agent(microspace: "/m/a", stamp: "2026-12-02-100000+0800"))
  private let viewer = Placed.item(.viewer(microspace: "/m/a", path: "notes.md"))
  private let editor = Placed.editor(microspace: "/m/a", path: "notes.md")
  private let folder = Placed.folder(path: "/m/a/docs")

  // MARK: One place per window

  @Test func anAgentShownSomewhereNewInItsWindowLeavesItsOldPlace() {
    var placements = Placements()
    placements.show(agent, at: .sidePanel(one))
    let outcome = placements.show(agent, at: .newColumn(one, at: nil))
    #expect(outcome == .placed(.column(0, in: one)))
    #expect(placements.places(of: agent) == [.column(0, in: one)])
  }

  @Test func anAgentShownInAnotherWindowGetsAViewThereToo() throws {
    var placements = Placements()
    placements.show(agent, at: .newColumn(one, at: nil))
    let first = try #require(placements.showing(at: .column(0, in: one))?.id)
    let outcome = placements.show(agent, at: .newColumn(two, at: nil))
    #expect(outcome == .placed(.column(0, in: two)))
    #expect(placements.places(of: agent) == [.column(0, in: one), .column(0, in: two)])
    #expect(placements.showing(at: .column(0, in: two))?.id != first, "a view of its own")
    #expect(placements.place(of: agent, in: two) == .column(0, in: two))
    #expect(placements.place(of: agent, in: one) == .column(0, in: one))
  }

  @Test func anAgentWithOneHostLeavesItsPlaceInAnotherWindow() {
    var placements = Placements()
    placements.show(agent, at: .newColumn(one, at: nil))
    let outcome = placements.show(agent, at: .newColumn(two, at: nil), oneHost: true)
    #expect(outcome == .placed(.column(0, in: two)))
    #expect(placements.places(of: agent) == [.column(0, in: two)])
  }

  @Test func closingOneWindowKeepsTheOthersPlace() {
    var placements = Placements()
    placements.show(agent, at: .sidePanel(one))
    placements.show(agent, at: .sidePanel(two))
    placements.closeWindow(one)
    #expect(placements.places(of: agent) == [.sidePanel(two)])
  }

  @Test func itsOldColumnCloses() {
    var placements = Placements()
    placements.show(viewer, at: .newColumn(one, at: nil))
    placements.show(agent, at: .newColumn(one, at: nil))
    placements.show(folder, at: .newColumn(one, at: nil))
    placements.show(agent, at: .sidePanel(one))
    #expect(placements.window(one).columnItems == [viewer, folder])
  }

  @Test func itsOldSidePanelGoesBackToWhatItShowedBefore() {
    var placements = Placements()
    placements.show(folder, at: .sidePanel(one))
    placements.show(agent, at: .sidePanel(one))
    placements.show(agent, at: .newColumn(one, at: nil))
    #expect(placements.window(one).sidePanel?.item == folder)
  }

  @Test func anAgentReplacedInASidePanelIsUnplaced() {
    var placements = Placements()
    placements.show(agent, at: .sidePanel(one))
    placements.show(viewer, at: .sidePanel(one))
    #expect(placements.place(of: agent) == nil)
    placements.goBack(in: one)
    #expect(placements.window(one).sidePanel?.item == agent)
  }

  @Test func anAgentAlreadyInTheSidePanelIsRevealed() {
    var placements = Placements()
    placements.show(folder, at: .sidePanel(one))
    placements.show(agent, at: .sidePanel(one))
    #expect(placements.show(agent, at: .sidePanel(one)) == .revealed(.sidePanel(one)))
    #expect(placements.window(one).sidePanelBefore == folder)
  }

  @Test(arguments: [Placed.item(.macromail), Placed.item(.audit)])
  func macromailAndTheAuditTrailHaveOnePlaceInEachWindow(_ item: Placed) {
    var placements = Placements()
    placements.show(item, at: .sidePanel(one))
    placements.show(item, at: .sidePanel(two))
    #expect(placements.places(of: item) == [.sidePanel(one), .sidePanel(two)])
    placements.show(item, at: .newColumn(two, at: nil))
    #expect(placements.places(of: item) == [.sidePanel(one), .column(0, in: two)])
  }

  // MARK: The side panel's past: one item, checked when going back

  @Test func theSidePanelsPastIsOneItem() {
    var placements = Placements()
    placements.show(folder, at: .sidePanel(one))
    placements.show(viewer, at: .sidePanel(one))
    placements.show(agent, at: .sidePanel(one))
    #expect(placements.window(one).sidePanelBefore == viewer)
    placements.goBack(in: one)
    #expect(placements.window(one).sidePanel?.item == viewer)
    #expect(placements.window(one).sidePanelBefore == nil)
    placements.goBack(in: one)
    #expect(placements.window(one).sidePanel == nil)
  }

  /// The agent left the side panel for a folder, then took a column in the same window:
  /// going back skips it while that column is open, and shows it once the column has closed.
  @Test func goingBackChecksThePlaceWhenItGoesBack() {
    var placements = Placements()
    placements.show(agent, at: .sidePanel(one))
    placements.show(folder, at: .sidePanel(one))
    placements.show(agent, at: .newColumn(one, at: nil))

    var skipped = placements
    skipped.goBack(in: one)
    #expect(skipped.window(one).sidePanel == nil)
    #expect(skipped.places(of: agent) == [.column(0, in: one)])

    placements.close(at: .column(0, in: one))
    placements.goBack(in: one)
    #expect(placements.window(one).sidePanel?.item == agent)
    #expect(placements.place(of: agent) == .sidePanel(one))
  }

  /// A place in another window doesn't stop going back to it (macs-18).
  @Test func goingBackIgnoresAnotherWindowsPlace() {
    var placements = Placements()
    placements.show(agent, at: .sidePanel(one))
    placements.show(folder, at: .sidePanel(one))
    placements.show(agent, at: .newColumn(two, at: nil))
    placements.goBack(in: one)
    #expect(placements.places(of: agent) == [.sidePanel(one), .column(0, in: two)])
  }

  /// An item with one host (a terminal session) shown in another window leaves this side panel's
  /// past: going back here can't show it in a second window (macs-18 review).
  @Test func goingBackSkipsAnItemWithOneHostShownElsewhere() {
    var placements = Placements()
    placements.show(agent, at: .sidePanel(one), oneHost: true)
    placements.show(folder, at: .sidePanel(one), oneHost: true)
    #expect(placements.window(one).sidePanelBefore == agent)
    placements.show(agent, at: .sidePanel(two), oneHost: true)
    #expect(placements.window(one).sidePanelBefore == nil)
    placements.goBack(in: one)
    #expect(placements.window(one).sidePanel == nil)
    #expect(placements.places(of: agent) == [.sidePanel(two)])
  }

  // MARK: Moving a column

  @Test func anAgentMovedInsideItsStripLandsWhereItWasDropped() {
    var placements = Placements()
    placements.show(agent, at: .newColumn(one, at: nil))
    placements.show(viewer, at: .newColumn(one, at: nil))
    placements.show(folder, at: .newColumn(one, at: nil))
    // Dropped between the viewer and the folder, as the strip was before the move.
    let outcome = placements.show(agent, at: .newColumn(one, at: 2))
    #expect(outcome == .placed(.column(1, in: one)))
    #expect(placements.window(one).columnItems == [viewer, agent, folder])
  }

  @Test func aViewerMovesAndKeepsItsView() throws {
    var placements = Placements()
    placements.show(viewer, at: .newColumn(one, at: nil))
    placements.show(viewer, at: .newColumn(one, at: nil))
    placements.show(folder, at: .newColumn(one, at: nil))
    let moved = try #require(placements.showing(at: .column(0, in: one)))
    let stays = try #require(placements.showing(at: .column(1, in: one)))
    #expect(placements.move(from: .column(0, in: one), to: .newColumn(one, at: 3)) == .placed(.column(2, in: one)))
    #expect(placements.window(one).columns.map(\.id) == [stays.id, placements.window(one).columns[1].id, moved.id])
    #expect(placements.move(from: .column(2, in: one), to: .newColumn(two, at: nil)) == .placed(.column(0, in: two)))
    #expect(placements.place(ofShowing: moved.id) == .column(0, in: two))
    #expect(placements.places(of: viewer).count == 2)
  }

  @Test func anEditorMovesToAnotherWindow() throws {
    var placements = Placements()
    placements.show(editor, at: .newColumn(one, at: nil))
    let id = try #require(placements.showing(at: .column(0, in: one))?.id)
    #expect(placements.move(from: .column(0, in: one), to: .newColumn(two, at: nil)) == .placed(.column(0, in: two)))
    #expect(placements.place(of: editor) == .column(0, in: two))
    #expect(placements.place(ofShowing: id) == .column(0, in: two))
    #expect(placements.window(one).columns.isEmpty)
  }

  /// A view moved to a window that shows its item already goes there (macs-22): the moved
  /// view closes, and that window's is revealed, so a window never shows it twice.
  @Test func aViewMovedToAWindowShowingItAlreadyJoinsThatView() throws {
    for item in [editor, agent] {
      var placements = Placements()
      placements.show(item, at: .newColumn(one, at: nil))
      placements.show(folder, at: .newColumn(two, at: nil))
      placements.show(item, at: .newColumn(two, at: nil))
      let there = try #require(placements.showing(at: .column(1, in: two))?.id)
      #expect(placements.move(from: .column(0, in: one), to: .newColumn(two, at: 0)) == .revealed(.column(1, in: two)))
      #expect(placements.places(of: item) == [.column(1, in: two)])
      #expect(placements.place(ofShowing: there) == .column(1, in: two))
      #expect(placements.window(one).columns.isEmpty)
    }
  }

  @Test func anEditorMovedToASidePanelTakesAColumn() {
    var placements = Placements()
    placements.show(editor, at: .newColumn(one, at: nil))
    #expect(placements.move(from: .column(0, in: one), to: .sidePanel(two)) == .placed(.column(0, in: two)))
    #expect(placements.window(two).sidePanel == nil)
  }

  @Test func anAgentMovesFromASidePanelToAColumn() throws {
    var placements = Placements()
    placements.show(folder, at: .sidePanel(one))
    placements.show(agent, at: .sidePanel(one))
    let id = try #require(placements.showing(at: .sidePanel(one))?.id)
    #expect(placements.move(from: .sidePanel(one), to: .newColumn(one, at: nil)) == .placed(.column(0, in: one)))
    #expect(placements.window(one).sidePanel?.item == folder)
    #expect(placements.place(ofShowing: id) == .column(0, in: one))
  }

  @Test func movingNothingOrOntoItselfChangesNothing() {
    var placements = Placements()
    placements.show(agent, at: .sidePanel(one))
    let before = placements
    #expect(placements.move(from: .column(0, in: one), to: .sidePanel(two)) == nil)
    #expect(placements.move(from: .sidePanel(one), to: .sidePanel(one)) == .revealed(.sidePanel(one)))
    #expect(placements == before)
  }

  // MARK: Stable ids

  @Test func aColumnKeepsItsIdAsItsNeighboursComeAndGo() throws {
    var placements = Placements()
    placements.show(agent, at: .newColumn(one, at: nil))
    placements.show(viewer, at: .newColumn(one, at: nil))
    let id = try #require(placements.showing(at: .column(1, in: one))?.id)
    placements.show(folder, at: .newColumn(one, at: 0))
    #expect(placements.showing(at: .column(2, in: one))?.id == id)
    placements.close(at: .column(0, in: one))
    placements.close(at: .column(0, in: one))
    #expect(placements.showing(at: .column(0, in: one))?.id == id)
  }

  @Test func twoViewersOfOneFileDiffer() {
    var placements = Placements()
    placements.show(viewer, at: .newColumn(one, at: nil))
    placements.show(viewer, at: .newColumn(one, at: nil))
    let ids = placements.window(one).columns.map(\.id)
    #expect(Set(ids).count == 2)
  }

  @Test func anAgentShownAgainKeepsItsView() throws {
    var placements = Placements()
    let id = UUID()
    placements.show(agent, at: .sidePanel(one), id: id)
    placements.show(agent, at: .newColumn(one, at: nil))
    #expect(placements.place(ofShowing: id) == .column(0, in: one))
    placements.show(agent, at: .newColumn(two, at: nil), oneHost: true)
    #expect(placements.place(ofShowing: id) == .column(0, in: two), "one host: it moves")
  }

  // MARK: Editors

  /// One view of an editor in each window (macs-22): shown again in its window it is
  /// revealed; another window gets a view of its own.
  @Test func aShownEditorIsRevealedInItsWindowAndPlacedInAnother() throws {
    var placements = Placements()
    placements.show(editor, at: .newColumn(one, at: nil))
    placements.show(folder, at: .newColumn(one, at: nil))
    let first = try #require(placements.showing(at: .column(0, in: one))?.id)
    #expect(placements.show(editor, at: .newColumn(one, at: nil)) == .revealed(.column(0, in: one)))
    #expect(placements.show(editor, at: .newColumn(two, at: nil)) == .placed(.column(0, in: two)))
    #expect(placements.places(of: editor) == [.column(0, in: one), .column(0, in: two)])
    #expect(placements.showing(at: .column(0, in: two))?.id != first, "a view of its own")
    placements.close(at: .column(0, in: two))
    #expect(placements.places(of: editor) == [.column(0, in: one)], "the other view stays")
  }

  @Test func anEditorNeverGoesInASidePanel() {
    var placements = Placements()
    placements.show(viewer, at: .newColumn(one, at: nil))
    #expect(placements.show(editor, at: .sidePanel(one)) == .placed(.column(1, in: one)))
    #expect(placements.window(one).sidePanel == nil)
  }

  // MARK: Viewers, closing, removing

  @Test func aFileHasAnyNumberOfViewers() {
    var placements = Placements()
    placements.show(viewer, at: .newColumn(one, at: nil))
    placements.show(viewer, at: .newColumn(one, at: nil))
    placements.show(viewer, at: .sidePanel(two))
    #expect(placements.places(of: viewer).count == 3)
  }

  @Test func closingAColumnShiftsTheRest() {
    var placements = Placements()
    placements.show(agent, at: .newColumn(one, at: nil))
    placements.show(viewer, at: .newColumn(one, at: nil))
    #expect(placements.close(at: .column(0, in: one))?.item == agent)
    #expect(placements.window(one).columnItems == [viewer])
    #expect(placements.close(at: .column(5, in: one)) == nil)
  }

  @Test func closingAWindowDropsItsPlaces() {
    var placements = Placements()
    placements.show(folder, at: .sidePanel(one))
    placements.show(agent, at: .newColumn(one, at: nil))
    placements.show(editor, at: .newColumn(one, at: nil))
    placements.show(viewer, at: .sidePanel(two))
    #expect(placements.closeWindow(one).map(\.item) == [folder, agent, editor])
    #expect(placements.place(of: agent) == nil)
    #expect(placements.place(of: editor) == nil)
    #expect(placements.places(of: viewer) == [.sidePanel(two)])
    #expect(placements.closeWindow(one).isEmpty)
  }

  @Test func aGoneItemLeavesEveryPlaceAndThePast() {
    var placements = Placements()
    placements.show(viewer, at: .newColumn(one, at: nil))
    placements.show(folder, at: .sidePanel(one))
    placements.show(viewer, at: .sidePanel(one))
    placements.show(viewer, at: .sidePanel(two))
    placements.show(agent, at: .sidePanel(two))
    placements.remove(viewer)
    #expect(placements.places(of: viewer).isEmpty)
    #expect(placements.window(one).sidePanel?.item == folder)
    #expect(placements.window(two).sidePanelBefore == nil)
    #expect(placements.window(two).sidePanel?.item == agent)
  }

  @Test func closingAnItemsColumnsKeepsItsSidePanels() {
    var placements = Placements()
    placements.show(viewer, at: .newColumn(one, at: nil))
    placements.show(agent, at: .newColumn(one, at: nil))
    placements.show(viewer, at: .newColumn(one, at: nil))
    placements.show(viewer, at: .newColumn(two, at: nil))
    placements.show(viewer, at: .sidePanel(two))
    placements.closeColumns(of: viewer)
    #expect(placements.window(one).columns.map(\.item) == [agent])
    #expect(placements.window(two).columns.isEmpty)
    #expect(placements.window(two).sidePanel?.item == viewer)
  }

  // MARK: A file agent's column (084222, 084224)

  /// Placements with the agent attached to `notes.md` with the given kind.
  private func attached(_ kind: AttachedFile.Kind) -> Placements {
    var placements = Placements()
    placements.attach(AttachedFile(path: "notes.md", kind: kind), to: agentKey)
    return placements
  }

  @Test func aFileAgentsColumnIsItsFilesEditor() {
    var placements = attached(.editor)
    placements.show(agent, at: .newColumn(one, at: nil))
    #expect(placements.fileView(at: .column(0, in: one)) == editor)
    #expect(placements.places(of: editor) == [.column(0, in: one)])
    #expect(placements.show(editor, at: .newColumn(one, at: nil)) == .revealed(.column(0, in: one)))
    #expect(placements.show(editor, at: .newColumn(two, at: nil)) == .placed(.column(0, in: two)), "a view of its own there")
  }

  @Test func aViewerKindShowsAViewerThatCountsAsOne() {
    var placements = attached(.viewer)
    placements.show(agent, at: .newColumn(one, at: nil))
    #expect(placements.fileView(at: .column(0, in: one)) == viewer)
    #expect(placements.places(of: viewer) == [.column(0, in: one)])
    #expect(placements.show(editor, at: .newColumn(one, at: nil)) == .placed(.column(1, in: one)))
  }

  @Test func anEditorWithItsOwnColumnLeavesTheAgentAViewerUntilItCloses() {
    var placements = attached(.editor)
    placements.show(editor, at: .newColumn(one, at: nil))
    placements.show(agent, at: .newColumn(one, at: nil))
    #expect(placements.fileView(at: .column(1, in: one)) == viewer)
    #expect(placements.places(of: editor) == [.column(0, in: one)])
    placements.close(at: .column(0, in: one))
    #expect(placements.fileView(at: .column(0, in: one)) == editor)
  }

  /// Each window has its own editor view (macs-22): the editor's column in one window
  /// leaves the agent's place in another showing the editor too.
  @Test func anEditorsColumnInAnotherWindowLeavesTheAgentTheEditor() {
    var placements = attached(.editor)
    placements.show(editor, at: .newColumn(two, at: nil))
    placements.show(agent, at: .newColumn(one, at: nil))
    #expect(placements.fileView(at: .column(0, in: one)) == editor)
    #expect(placements.places(of: editor) == [.column(0, in: one), .column(0, in: two)])
  }

  @Test func inASidePanelAFileAgentShowsAViewer() {
    var placements = attached(.editor)
    placements.show(agent, at: .sidePanel(one))
    #expect(placements.fileView(at: .sidePanel(one)) == viewer)
    #expect(placements.show(editor, at: .sidePanel(one)) == .placed(.column(0, in: one)))
  }

  @Test func detachingLeavesTheFilesViewAsAColumnBesideTheAgent() {
    var placements = attached(.editor)
    placements.show(agent, at: .newColumn(one, at: nil))
    placements.show(folder, at: .newColumn(one, at: nil))
    #expect(placements.detach(agentKey) == .placed(.column(1, in: one)))
    #expect(placements.window(one).columnItems == [agent, editor, folder])
    #expect(placements.fileView(at: .column(0, in: one)) == nil)
    #expect(placements.attached.isEmpty)
    #expect(placements.detach(agentKey) == nil)
  }

  @Test func detachingLeavesTheFilesViewInEachWindowThatShowsTheAgent() {
    var placements = attached(.viewer)
    placements.show(agent, at: .newColumn(one, at: nil))
    placements.show(agent, at: .sidePanel(two))
    #expect(placements.detach(agentKey) == .placed(.column(1, in: one)))
    #expect(placements.window(one).columnItems == [agent, viewer])
    #expect(placements.window(two).columnItems == [viewer])
  }

  @Test func detachingInASidePanelTakesTheFirstColumn() {
    var placements = attached(.editor)
    placements.show(folder, at: .newColumn(one, at: nil))
    placements.show(agent, at: .sidePanel(one))
    #expect(placements.detach(agentKey) == .placed(.column(0, in: one)))
    #expect(placements.window(one).columnItems == [viewer, folder])
  }

  @Test func twoEditorAgentsOfOneFileShareOneEditor() {
    var placements = attached(.editor)
    let otherKey = ItemKey.agent(microspace: "/m/a", stamp: "2026-12-02-100000+0800")
    #expect(other == .item(otherKey))
    placements.attach(AttachedFile(path: "notes.md", kind: .editor), to: otherKey)
    placements.show(agent, at: .newColumn(one, at: nil))
    placements.show(other, at: .newColumn(one, at: nil))
    #expect(placements.places(of: editor) == [.column(0, in: one)])
    #expect(placements.fileView(at: .column(1, in: one)) == viewer)
    placements.close(at: .column(0, in: one))
    #expect(placements.fileView(at: .column(0, in: one)) == editor)
  }

  @Test func aGoneAgentLosesItsFile() {
    var placements = attached(.editor)
    placements.show(agent, at: .newColumn(one, at: nil))
    placements.remove(agent)
    #expect(placements.attached.isEmpty)
    #expect(placements.places(of: editor).isEmpty)
  }

  @Test func aNewWindowHasNothingPlaced() {
    var placements = Placements()
    placements.addWindow(one)
    #expect(placements.window(one) == Placements.Window())
    #expect(placements.windows.keys.contains(one))
  }

  // MARK: A new agent's stamp

  private let fresh = Placed.item(.newAgent(session: "5E55105D-0000-0000-0000-000000000001"))

  @Test func aNewAgentHasOnePlaceInEachWindow() {
    var placements = Placements()
    placements.show(fresh, at: .sidePanel(one))
    placements.show(fresh, at: .sidePanel(two))
    placements.show(fresh, at: .newColumn(two, at: nil))
    #expect(placements.places(of: fresh) == [.sidePanel(one), .column(0, in: two)])
  }

  @Test func aNewAgentIsReKeyedToItsStampInPlace() throws {
    var placements = Placements()
    placements.show(viewer, at: .newColumn(one, at: nil))
    placements.show(fresh, at: .newColumn(one, at: nil))
    let view = try #require(placements.showing(at: .column(1, in: one))?.id)
    placements.rekey(fresh, to: agent)
    #expect(placements.places(of: fresh).isEmpty)
    #expect(placements.places(of: agent) == [.column(1, in: one)], "the same place")
    #expect(placements.showing(at: .column(1, in: one))?.id == view, "the same view")
    #expect(placements.window(one).columnItems == [viewer, agent])
  }

  @Test func aSidePanelsPastIsReKeyedToo() {
    var placements = Placements()
    placements.show(fresh, at: .sidePanel(one))
    placements.show(viewer, at: .sidePanel(one))
    #expect(placements.heldItems.contains(fresh))
    placements.rekey(fresh, to: agent)
    #expect(placements.window(one).sidePanelBefore == agent)
    #expect(!placements.heldItems.contains(fresh))
  }

  /// In a window that already shows the agent, the new key gives way; in another window,
  /// it becomes the agent's place there (macs-18).
  @Test func aReKeyOntoAPlacedAgentDropsTheNewKeyInThatWindow() {
    var placements = Placements()
    placements.show(agent, at: .sidePanel(one))
    placements.show(fresh, at: .newColumn(one, at: nil))
    placements.show(fresh, at: .sidePanel(two))
    placements.rekey(fresh, to: agent)
    #expect(placements.places(of: agent) == [.sidePanel(one), .sidePanel(two)])
    #expect(placements.window(one).columns.isEmpty)
    #expect(!placements.heldItems.contains(fresh))
  }

  /// A fresh agent's Start (macs-33): the agent it starts takes its column and keeps its
  /// view; an agent placed already in that window doesn't.
  @Test func aFreshAgentsColumnIsTakenByTheAgentItStarts() throws {
    let placeholder = Placed.item(.freshAgent(microspace: "/m/a", folder: "docs"))
    var placements = Placements()
    placements.show(viewer, at: .newColumn(one, at: nil))
    placements.show(placeholder, at: .newColumn(one, at: nil))
    let view = try #require(placements.showing(at: .column(1, in: one))?.id)
    let replaced = placements.replace(showing: view, with: fresh)
    #expect(replaced)
    #expect(placements.showing(at: .column(1, in: one))?.id == view, "the same view")
    #expect(placements.window(one).columnItems == [viewer, fresh])

    placements.show(agent, at: .sidePanel(one))
    let placedTwice = placements.replace(showing: view, with: agent)
    #expect(!placedTwice, "it has one place in the window")
    let noSuchView = placements.replace(showing: UUID(), with: other)
    #expect(!noSuchView, "no such view")
    #expect(placements.window(one).columnItems == [viewer, fresh])
  }
}
