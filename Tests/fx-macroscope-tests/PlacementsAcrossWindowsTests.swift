import AppKit
import Foundation
import MacsModel
import MacsTestSupport
import Testing

@testable import fx_macroscope

/// Agents placed across a macrospace's windows (macs-20): a pane that draws in one window
/// at a time has one host, so two windows never show it; a click in a second window reveals
/// it where it is, and its pane has one window's deck as its host. No real session pane
/// draws so since the old terminal went (163131); a fake pane keeps the path tested. An agent's transcript, Macromail and Audit trail draw
/// in each window that selects them (macs-17), each with a place of its own there (macs-18).
@MainActor
struct PlacementsAcrossWindowsTests {
  let factory = FakeSessionPaneFactory()
  let model: AppModel
  let wsA = URL(fileURLWithPath: "/tmp/placements-ws-a")
  /// The windows `bringWindowForward` was asked for, in order.
  private let forward = Forwarded()

  init() {
    model = AppModel(factory: factory, validate: { .success($0) })
    model.bringWindowForward = { [forward] window in forward.windows.append(window) }
  }

  private var store: MicroSpaceStore { model.store }

  /// Lets work queued for the main queue's next turn run.
  private func settle() async {
    for _ in 0..<2 {
      await withCheckedContinuation { done in DispatchQueue.main.async { done.resume() } }
    }
  }

  /// A microspace with its live session and an inactive row, and a second window; the
  /// first window shows the live session.
  private func rig() async throws -> (one: MacroWindow, two: MacroWindow, live: Session.ID, b: Session.ID) {
    model.openMicroSpace(at: wsA)
    let live = try #require(store.selectedSessionID)
    let ms = try #require(store.microspaces.first?.id)
    let b = try #require(store.addSession(to: ms, conversation: "conv-b", selecting: false)).id
    let one = model.macroWindow
    let two = model.addWindow()
    await settle()
    model.within(one) { model.select(live) }
    return (one, two, live, b)
  }

  /// A session whose pane draws in one window at a time, as the old terminal's did.
  private func onePlaceSession() throws -> Session.ID {
    let ms = try #require(store.microspaces.first)
    let session = try #require(store.addSession(to: ms.id, selecting: false))
    let pane = try #require(model.attachPane(to: session, in: ms) as? FakeSessionPane)
    pane.drawsInManyWindows = false
    return session.id
  }

  /// The rig, with a one-place session the first window shows.
  private func terminalRig() async throws -> (one: MacroWindow, two: MacroWindow, term: Session.ID) {
    let (one, two, _, _) = try await rig()
    let term = try onePlaceSession()
    model.within(one) { model.select(term) }
    forward.windows.removeAll()
    return (one, two, term)
  }

  /// An agent whose conversation is `stamp`, so it has a row (153923).
  private func stamped(_ stamp: String) throws -> Session.ID {
    let ms = try #require(store.microspaces.first?.id)
    return try #require(store.addSession(to: ms, conversation: stamp, selecting: false)).id
  }

  private func place(of id: Session.ID) -> Placements.Place? {
    model.placed(id).flatMap(model.placements.place(of:))
  }

  /// An agent shows in one window at a time (085219): a click in a second window selects it
  /// there and shows a placeholder; the window that shows it stays where it is.
  @Test func aClickOnAnAgentAnotherWindowShowsGivesAPlaceholderAndNeverJumps() async throws {
    let (one, two, term) = try await terminalRig()
    model.activate(two)
    model.within(two) { model.select(term) }
    #expect(two.selectedSessionID == term, "selected here")
    #expect(place(of: term) == .sidePanel(one.id), "drawn in the first window only")
    #expect(model.within(two) { model.selectionShownElsewhere } === one)
    #expect(model.within(two) { model.deckSelection == nil })
    #expect(forward.windows.isEmpty)
    #expect(model.macroWindow === two)
  }

  @Test func aClickOnAnAgentAnotherWindowShowsShowsItHereToo() async throws {
    let (one, two, live, _) = try await rig()
    model.activate(two)
    model.within(two) { model.select(live) }
    #expect(two.selectedSessionID == live)
    #expect(one.selectedSessionID == live, "the first window keeps it")
    #expect(forward.windows.isEmpty)
    #expect(model.macroWindow === two)
    let pane = try #require(model.pane(for: live))
    #expect(model.within(one) { model.deckSelection } === pane)
    #expect(model.within(two) { model.deckSelection } == nil, "a placeholder here")
    let item = try #require(model.placed(live))
    #expect(model.placements.places(of: item) == [.sidePanel(one.id)], "one place, the first window's")
  }

  @Test func closingOneWindowLeavesTheAgentPlacedInTheOther() async throws {
    let (one, two, live, _) = try await rig()
    model.within(two) { model.select(live) }
    let item = try #require(model.placed(live))
    model.removeWindow(two)
    #expect(model.placements.places(of: item) == [.sidePanel(one.id)])
    #expect(one.selectedSessionID == live)
  }

  /// Two windows on one item share its row (153923): the agent opened in it from each is one
  /// column of the row, which each window shows.
  @Test func anAgentGetsAColumnInEachWindowThatOpensOne() async throws {
    let (one, two, _, _) = try await rig()
    let host = try stamped("2026-12-02-130000+0800")
    let shown = try stamped("2026-12-02-130100+0800")
    await settle()
    model.within(one) { model.select(host) }
    model.within(two) { model.select(host) }
    await settle()
    let item = try #require(model.placed(shown))
    model.within(one) { model.openInColumn(item) }
    await settle()
    model.within(two) { model.openInColumn(item) }
    await settle()
    let row: [RowColumn.Content] = [.conversation, .item(item)]
    #expect(model.within(one) { model.selectedRow?.columns.map(\.content) } == row, "never a copy")
    #expect(model.within(two) { model.selectedRow?.columns.map(\.content) } == row)
    #expect(model.placements.place(of: item, in: one.id) == nil, "one host (085219): it moved")
    #expect(model.placements.place(of: item, in: two.id) == .column(0, in: two.id))
    #expect(forward.windows.isEmpty, "no reveal")
  }

  /// A one-host agent opened in a column of the second window's selected row moves there.
  @Test func aTerminalOpenedInAColumnInAnotherWindowMovesThere() async throws {
    let (one, two, term) = try await terminalRig()
    // A stamp: a new agent with none gets no column (153923).
    let stamp = "2026-12-02-120000+0800"
    store.recordConversation(term, conversation: stamp, stamp: stamp)
    let host = try stamped("2026-12-02-130000+0800")
    await settle()
    model.within(two) { model.select(host) }
    await settle()
    let item = try #require(model.placed(term))
    model.within(two) { model.openInColumn(item) }
    #expect(model.placements.places(of: item) == [.column(0, in: two.id)], "one host")
    #expect(model.placements.place(of: item, in: one.id) == nil)
  }

  @Test func anAgentTheFirstWindowLeftCanBeShownInTheSecond() async throws {
    let (one, two, live, b) = try await rig()
    model.within(one) { model.select(b) }
    model.within(two) { model.select(live) }
    #expect(two.selectedSessionID == live)
    #expect(place(of: live) == .sidePanel(two.id))
    #expect(place(of: b) == .sidePanel(one.id))
    #expect(forward.windows.isEmpty)
  }

  @Test func eachOnePlacePaneHasOneWindowsDeckAsItsHost() async throws {
    let (one, two, term) = try await terminalRig()
    let other = try onePlaceSession()
    let pane = try #require(model.pane(for: term))
    #expect(model.within(one) { model.deckPanes.contains { $0 === pane } })
    #expect(model.within(two) { !model.deckPanes.contains { $0 === pane } })
    model.within(one) { model.select(other) }
    model.within(two) { model.select(term) }
    #expect(model.within(two) { model.deckPanes.contains { $0 === pane } })
    #expect(model.within(one) { !model.deckPanes.contains { $0 === pane } })
    // The first window, its selection moved back onto it underneath, shows the placeholder.
    model.within(one) { store.select(term) }
    #expect(model.within(one) { model.deckSelection == nil })
  }

  @Test func anAgentsPaneIsInTheDeckOfEachWindowThatSelectsIt() async throws {
    let (one, two, live, b) = try await rig()
    let pane = try #require(model.pane(for: live))
    model.within(one) { model.select(b) }
    model.within(two) { model.select(live) }
    #expect(model.within(two) { model.deckPanes.contains { $0 === pane } })
    model.within(one) { store.select(live) }
    #expect(model.within(one) { model.deckSelection } == nil, "a placeholder: it is drawn in the second")
    #expect(model.within(one) { model.selectionShownElsewhere } === two)
  }

  @Test func closingAWindowDropsItsPlacesAndItsAgentsRunOn() async throws {
    let (one, two, live, b) = try await rig()
    model.within(one) { model.select(b) }
    model.within(two) { model.select(live) }
    let pane = try #require(model.pane(for: live))
    model.removeWindow(two)
    #expect(place(of: live) == nil)
    #expect(model.placements.windows[two.id] == nil)
    #expect(store.session(live) != nil, "it keeps running")
    #expect(model.within(one) { model.deckPanes.contains { $0 === pane } })
    model.within(one) { model.select(live) }
    #expect(place(of: live) == .sidePanel(one.id))
  }

  @Test func macromailAndTheAuditTrailShowInEachWindowThatSelectsThem() async throws {
    let (one, two, _, _) = try await rig()
    model.within(one) { model.selectMacromail() }
    model.within(two) { model.selectAudit() }
    #expect(model.placements.place(of: .item(.macromail)) == .sidePanel(one.id))
    #expect(model.placements.place(of: .item(.audit)) == .sidePanel(two.id))
    model.within(two) { model.selectMacromail() }
    #expect(two.isMacromailSelected, "shown in the second window too")
    #expect(one.isMacromailSelected, "the first window keeps it")
    #expect(Set(model.placements.places(of: .item(.macromail))) == [.sidePanel(one.id), .sidePanel(two.id)])
    model.within(one) { model.selectAudit() }
    #expect(one.isAuditSelected)
    #expect(forward.windows.isEmpty)
  }

  @Test func thePacerAndTheOtherPanesFreeTheAgentTheyCover() async throws {
    let (one, two, live, _) = try await rig()
    model.within(one) { model.selectPacer() }
    #expect(model.placements.place(of: .item(.pacer)) == .sidePanel(one.id))
    #expect(place(of: live) == nil, "selected underneath, not shown")
    model.within(two) { model.select(live) }
    #expect(two.selectedSessionID == live, "shown in the second window, not revealed in the first")
    #expect(place(of: live) == .sidePanel(two.id))
    #expect(forward.windows.isEmpty)
    // Resuming, Location and a Services group hold nothing the registry keeps.
    model.within(two) { model.selectResuming() }
    #expect(place(of: live) == nil)
    #expect(model.placements.shown(at: .sidePanel(two.id)) == nil)
  }

  @Test func aTerminalShownElsewhereGetsItsOwnPlaceholderEvenWhenInactive() async throws {
    let (one, two, _) = try await terminalRig()
    let b = try onePlaceSession()
    store.markInactive(b)
    model.within(one) { model.select(b) }
    #expect(store.session(b)?.state == .inactive)
    forward.windows.removeAll()
    // The store moves the second window's selection onto it.
    model.within(two) { store.select(b) }
    await settle()
    #expect(model.within(two) { model.selectionShownElsewhere } === one)
    #expect(model.within(two) { model.deckSelection == nil })
    #expect(model.within(one) { model.selectionShownElsewhere == nil })
    model.within(two) { model.revealSelection() }
    #expect(forward.windows.map(ObjectIdentifier.init) == [ObjectIdentifier(one)])
    #expect(model.macroWindow === one)
  }

  @Test func aClickedListGoesBackToItsWindowsSelectionAfterAReveal() async throws {
    _ = NSApplication.shared
    // A macrospace, so the list has rows: a lone microspace's list is empty.
    let root = "/tmp/placements-macro"
    model.openTestMacrospace(root, microspaces: [root + "/ws-a"])
    let ms = try #require(store.microspaces.first?.id)
    // One place: an agent's transcript shows in both windows, with no reveal.
    let a = try onePlaceSession()
    // The list shows an agent by its package's node, and a bare session has none.
    store.recordPackageIn(a, folder: ".")
    let b = try #require(store.addSession(to: ms, conversation: "conv-b", selecting: false)).id
    model.select(a)
    let two = model.addWindow()
    await settle()
    model.within(two) { model.select(b) }
    let list = ListNavigatorController(model: model, manager: manager(), window: two)
    _ = list.view
    list.refresh()
    model.activate(two)  // two is key: the click is in it
    let outline = list.outline
    let row = try #require((0..<outline.numberOfRows).first {
      (outline.item(atRow: $0) as? ListNode)?.item.id == AnyHashable(a)
    })
    outline.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
    #expect(forward.windows.isEmpty, "never jumps (085219)")
    #expect(model.macroWindow === two)
    let shown = Set(outline.selectedRowIndexes.compactMap { (outline.item(atRow: $0) as? ListNode)?.item.id })
    #expect(shown == [AnyHashable(a)], "the click's agent is selected here, as a placeholder")
  }

  @Test func aSelectionTheStoreMakesIsPlacedOnceItSettles() async throws {
    let (one, _, live, b) = try await rig()
    model.within(one) { store.select(b) }
    await settle()
    #expect(place(of: b) == .sidePanel(one.id))
    #expect(place(of: live) == nil, "the agent it replaced is placed nowhere")
  }

  @Test func aNewAgentsPlaceTakesItsStampWhenItArrives() async throws {
    let (one, _, live, _) = try await rig()
    try #require(model.layoutKey(of: live) == nil, "no stamp yet")
    let fresh = Placed.item(.newAgent(session: live.uuidString))
    #expect(model.placements.place(of: fresh) == .sidePanel(one.id))
    let view = model.placements.showing(at: .sidePanel(one.id))?.id
    store.recordConversation(live, conversation: "2026-12-02-120000+1100", stamp: "2026-12-02-120000+1100")
    #expect(place(of: live) == .sidePanel(one.id), "found where it is before the re-key runs")
    await settle()
    let key = try #require(model.layoutKey(of: live))
    #expect(key.stamp == "2026-12-02-120000+1100")
    #expect(model.placements.place(of: .item(key.item)) == .sidePanel(one.id), "where it was")
    #expect(model.placements.showing(at: .sidePanel(one.id))?.id == view, "the same view")
    #expect(model.placements.place(of: fresh) == nil)
    #expect(place(of: live) == .sidePanel(one.id))
  }

  private func manager() -> WindowManager {
    let manager = WindowManager(notifier: nil, factory: factory, hosts: HostStore(fileURL: nil))
    manager.validate = { .success($0) }
    manager.settings = MacroSpaceSettings(defaults: UserDefaults(suiteName: "pw-tests-\(UUID())")!)
    return manager
  }
}

/// A reference the model's hook appends to.
@MainActor private final class Forwarded {
  var windows: [MacroWindow] = []
}
