import AppKit
import Foundation
import MacroHarness
import MacsModel
import MacsSharedCore
import MacsTerminal
import SwiftUI
import Testing

@testable import fx_macroscope

/// An agent's shells as columns of its row (153923, scope A; was the window's side slots,
/// macs-9): showing, bringing forward and closing a shell's column; one column per shell; a
/// stopped agent's shell column kept in its row; where `$` lines run; the sidebar's shell
/// rows. The row model itself is `ItemRowTests`; two windows on one item are
/// `TwoWindowsOneLayoutTests`.
@MainActor
@Suite("Slot model")
struct SlotModelTests {
  // MARK: Rules with no model

  @Test func aHostTakesAViewOnlyFromAHolderThatIsNotShowing() {
    #expect(ShellTerminalHost.takes(shown: true, held: false, holderShowing: false))
    #expect(ShellTerminalHost.takes(shown: false, held: false, holderShowing: false))
    #expect(ShellTerminalHost.takes(shown: true, held: true, holderShowing: false))
    #expect(!ShellTerminalHost.takes(shown: true, held: true, holderShowing: true))
    #expect(!ShellTerminalHost.takes(shown: false, held: true, holderShowing: false))
    #expect(!ShellTerminalHost.takes(shown: false, held: true, holderShowing: true))
  }

  @Test func aHostMadeShownTakesTheViewFromAShownHolderOnce() {
    #expect(ShellTerminalHost.takes(shown: true, held: true, holderShowing: true, fresh: true))
    #expect(!ShellTerminalHost.takes(shown: false, held: true, holderShowing: true, fresh: true))
  }

  @Test func aNewUnplacedContainerCountsAsShowingSoTheOldHostCannotTakeItBack() {
    let fresh = NSView()
    #expect(ShellTerminalHost.isShowing(fresh))
    fresh.isHidden = true
    #expect(!ShellTerminalHost.isShowing(fresh))
  }

  @Test func refusedHostsAreAskedAgainShownFirstAndAForgottenOneNever() {
    let view = NSView()
    let (shownHost, hiddenHost, gone) = (NSView(), NSView(), NSView())
    var order: [String] = []
    ShellTerminalHost.Refused.add(view, container: hiddenHost, shown: false) { _ in order.append("hidden") }
    ShellTerminalHost.Refused.add(view, container: shownHost, shown: true) { _ in order.append("shown") }
    ShellTerminalHost.Refused.add(view, container: gone, shown: true) { _ in order.append("gone") }
    ShellTerminalHost.Refused.forget(gone)
    #expect(ShellTerminalHost.refusedCount(view) == 2)
    ShellTerminalHost.Refused.retry(view, yielding: nil)
    #expect(order == ["shown", "hidden"])
  }

  @Test func newShellIsOfferedOnlyWhileTheAgentRunsAndUnderTheLimits() {
    let shells = FolderShells()
    #expect(!shells.canOpen(sandboxed: true), "no session yet")
    shells.update([HarnessShell(name: "1")])
    #expect(shells.canOpen(sandboxed: true))
    #expect(shells.canOpen(sandboxed: false))
    let four = (1...HarnessShell.maxSandboxed).map { HarnessShell(name: String($0)) }
    shells.update(four + [HarnessShell(name: "!", sandboxed: false)])
    #expect(!shells.canOpen(sandboxed: true), "at the harness's limit")
    #expect(!shells.canOpen(sandboxed: false), "`!` exists")
    shells.update([HarnessShell(name: "1")])
    shells.sessionEnded()
    #expect(!shells.canOpen(sandboxed: true), "the agent has ended")
    #expect(!shells.canOpen(sandboxed: false))
    #expect(shells.isFolderSession, "its rows stay")
  }

  // MARK: `$` lines

  @Test func dollarLinesRunInTheShellLastShownElseOne() {
    #expect(FolderShells.lineShell(lastShown: nil, listed: ["1", "2"]) == "1")
    #expect(FolderShells.lineShell(lastShown: "2", listed: ["1", "2"]) == "2")
    #expect(FolderShells.lineShell(lastShown: "2", listed: ["1"]) == "1", "a closed shell")
    #expect(FolderShells.lineShell(lastShown: "!", listed: []) == "!", "the list not known yet")
    let shells = FolderShells()
    #expect(shells.lineShell == nil, "not a folder session")
    shells.update([HarnessShell(name: "1"), HarnessShell(name: "2")])
    #expect(shells.lineShell == "1")
    shells.shown("2")
    #expect(shells.lineShell == "2")
    shells.update([HarnessShell(name: "1")])
    #expect(shells.lineShell == "1")
  }

  @Test func aShellIsShownByItsLabelElseItsDerivedNameAndKeepsItsLabelWhenTheAgentEnds() {
    let shells = FolderShells()
    shells.update([HarnessShell(name: "1"), HarnessShell(name: "2", label: "build")])
    #expect(shells.displayName("1") == "sandboxed", "the first of a kind is plain (item 141117)")
    #expect(shells.displayName("2") == "build")
    #expect(shells.displayName("!") == "unsandboxed")
    #expect(shells.displayName("9") == "sandboxed-9", "not listed")
    #expect(shells.labels == ["2": "build"])
    shells.sessionEnded()
    #expect(shells.displayName("2") == "build")
    shells.reset()
    #expect(shells.labels.isEmpty)
  }

  @Test func thePlaceholderNamesTheShell() {
    #expect(AgentPaneBody.promptPlaceholder(lineShell: nil) == "Message the agent, a /command or a $ line")
    #expect(AgentPaneBody.promptPlaceholder(lineShell: "2").hasSuffix("($ runs in shell 2)"))
  }

  // MARK: An agent with no row yet (no key)

  // `selectShell` falls back to the side slots and the main column while the agent has no
  // key (153923). One place per shell holds there too: a shell in a shown slot isn't also
  // the main column's (`RowShellFocusTests.aNoKeyShellInASlotIsNotAlsoTheMainColumns`).

  /// arch/reviewer's should-fix: a file agent's shell in slot 1, hidden behind its file
  /// when its row is selected, is given up, so only the main column hosts it.
  @Test func aShellHiddenBehindAFileAgentsFileLeavesItsSlotWhenItsRowIsSelected() {
    let (a, b) = (UUID(), UUID())
    let one = ShellPlace(owner: a, name: "1")
    let window = WindowPanels(slots: [.shell(one), .shell(ShellPlace(owner: b, name: "2"))])
    #expect(window.hiddenSlots(of: one).isEmpty, "shown: nothing to give up")
    window.fileHoldsFirst = true
    #expect(window.hiddenSlots(of: one) == [0])
    #expect(window.hiddenSlots(of: ShellPlace(owner: b, name: "2")).isEmpty)
    window.selectedShell = one
    let pane = ProtocolPane(activityInterval: 3600)
    pane.agentID = a
    #expect(AgentPanels.folder(pane, window: window).mainShell == "1")
  }

  // MARK: Shells in the selected item's row

  private let stamp = "2026-11-01-090000+1100"

  /// A model whose selected agent is a real protocol pane that never launches MICA, with a
  /// stamp, so it has a row of its own, and shells 1, 2 and `!` listed.
  private func model() throws -> (AppModel, Session.ID, ProtocolPane) {
    let model = AppModel(
      factory: ProtocolPaneFactory(),
      launch: { _, microspace, _ in
        LaunchCommand(
          executable: "/nonexistent/fx-microharness", arguments: [], environment: [:],
          currentDirectory: microspace.url ?? URL(fileURLWithPath: "/tmp"))
      },
      validate: { .success($0) })
    let ws = URL(fileURLWithPath: "/tmp/slot-model-\(UUID())")
    model.openMicroSpace(at: ws)
    let id = try #require(model.store.sessions(in: ws.path).first?.id)
    let pane = try #require(model.pane(for: id) as? ProtocolPane)
    model.store.recordConversation(id, conversation: stamp, stamp: stamp)
    model.select(id)
    pane.shells.update(["1", "2", "!"].map { HarnessShell(name: $0, sandboxed: $0 != "!") })
    return (model, id, pane)
  }

  /// The row column of the agent's shell `name`.
  private func column(_ model: AppModel, _ id: Session.ID, _ name: String) throws -> RowColumn.Content {
    let microspace = try #require(model.store.session(id)).microspaceID
    return .shell(microspace: microspace, stamp: stamp, name: name)
  }

  private func contents(_ model: AppModel) -> [RowColumn.Content]? {
    model.selectedRow?.columns.map(\.content)
  }

  @Test func aSelectedAgentsRowStartsWithItsConversationAlone() throws {
    let (model, _, _) = try model()
    #expect(model.selectedItemKey != nil, "an agent with a stamp has a row")
    #expect(contents(model) == [.conversation])
  }

  @Test func showInSideColumnAddsTheShellsColumnAndItIsWhereDollarLinesGo() throws {
    let (model, id, pane) = try model()
    let (one, two, bang) = (try column(model, id, "1"), try column(model, id, "2"), try column(model, id, "!"))
    model.showInSideColumn(ShellPlace(owner: id, name: "2"))
    #expect(contents(model) == [.conversation, two])
    #expect(pane.shells.lineShell == "2")
    model.showInSideColumn(ShellPlace(owner: id, name: "!"))
    model.showInSideColumn(ShellPlace(owner: id, name: "1"))
    #expect(contents(model) == [.conversation, two, bang, one], "no limit of two: nothing replaced")
    #expect(model.selectedRow?.frontIndex == 3, "the last shown is in front")
  }

  /// One shell has one place: showing it again brings its column forward, never a copy.
  @Test func aShellShownAgainComesForwardAndIsNeverACopy() throws {
    let (model, id, _) = try model()
    let (two, bang) = (try column(model, id, "2"), try column(model, id, "!"))
    model.showInSideColumn(ShellPlace(owner: id, name: "2"))
    model.showInSideColumn(ShellPlace(owner: id, name: "!"))
    model.showInSideColumn(ShellPlace(owner: id, name: "2"))
    #expect(contents(model) == [.conversation, two, bang])
    #expect(model.selectedRow?.frontIndex == 1)
  }

  /// Finding 95: Open in Content Panel brings forward the column that already shows the
  /// shell, moving nothing; else it adds it as Show in Side Column does.
  @Test func openInNewColumnBringsTheShellsColumnForwardElseAddsIt() throws {
    let (model, id, _) = try model()
    let (two, bang) = (try column(model, id, "2"), try column(model, id, "!"))
    model.openInNewColumn(ShellPlace(owner: id, name: "2"))
    model.openInNewColumn(ShellPlace(owner: id, name: "!"))
    #expect(contents(model) == [.conversation, two, bang])
    model.openInNewColumn(ShellPlace(owner: id, name: "2"))
    #expect(contents(model) == [.conversation, two, bang], "nothing moves")
    #expect(model.selectedRow?.frontIndex == 1, "the column showing it comes forward")
    model.openInNewColumn(ShellPlace(owner: id, name: "9"))
    #expect(contents(model) == [.conversation, two, bang], "no such shell")
  }

  @Test func aRevealShowsTheShellWhereItIsElseAddsItsColumn() throws {
    let (model, id, _) = try model()
    let two = try column(model, id, "2")
    model.revealShell(ShellPlace(owner: id, name: "2"))
    #expect(contents(model) == [.conversation, two])
    model.revealShell(ShellPlace(owner: id, name: "2"))
    #expect(contents(model) == [.conversation, two], "where it is")
  }

  /// Closing a shell's column takes it out of the row; the shell itself runs on. The last
  /// column never closes.
  @Test func closingAShellsColumnLeavesTheShellRunning() throws {
    let (model, id, pane) = try model()
    let bang = try column(model, id, "!")
    model.showInSideColumn(ShellPlace(owner: id, name: "2"))
    model.showInSideColumn(ShellPlace(owner: id, name: "!"))
    model.showInSideColumn(ShellPlace(owner: id, name: "2"))
    model.closeRowColumn(at: try #require(model.selectedRow?.frontIndex))
    #expect(contents(model) == [.conversation, bang], "shell 2 was in front")
    #expect(pane.shells.shell("2") != nil, "the shell runs on")
    model.closeRowColumn(at: 1)
    model.closeRowColumn(at: 0)
    #expect(contents(model) == [.conversation], "the last column stays")
  }

  /// A shell closed while its agent runs leaves the row.
  @Test func aShellClosedWhileTheAgentRunsLeavesTheRow() throws {
    let (model, id, pane) = try model()
    let two = try column(model, id, "2")
    model.showInSideColumn(ShellPlace(owner: id, name: "2"))
    model.showInSideColumn(ShellPlace(owner: id, name: "!"))
    pane.shells.update([HarnessShell(name: "1"), HarnessShell(name: "2")])
    #expect(contents(model) == [.conversation, two])
  }

  /// macs-4 part 1 and macs-33, on the row: an ended agent's shell column stays in its row
  /// (drawn as a placeholder), is kept in the layout book, and is the live shell again once
  /// the agent runs and lists it; an agent that runs without it yet keeps it waiting.
  @Test func anEndedAgentsShellColumnStaysInItsRowAndComesBackWhenItRunsAgain() throws {
    let (model, id, pane) = try model()
    let two = try column(model, id, "2")
    let item = try #require(model.selectedItemKey)
    model.showInSideColumn(ShellPlace(owner: id, name: "2"))
    #expect(model.shellTerminal(for: two) != nil, "live")
    pane.shells.sessionEnded()
    #expect(contents(model) == [.conversation, two], "kept while stopped")
    #expect(model.layouts.row(for: item).columns.map(\.content) == [.conversation, two], "and saved")
    #expect(model.shellTerminal(for: two) == nil, "a placeholder")
    pane.shells.reset()
    pane.shells.update([HarnessShell(name: "1")])
    #expect(contents(model) == [.conversation, two], "running, the shell not open yet: it waits")
    #expect(model.shellTerminal(for: two) == nil)
    pane.shells.update(["1", "2"].map { HarnessShell(name: $0) })
    #expect(contents(model) == [.conversation, two], "opened: the same column")
    #expect(model.shellTerminal(for: two) != nil, "live again")
    #expect(pane.shells.lastShown == "2", "shown: `$` lines run there")
  }

  // MARK: The sidebar's shell rows

  /// Finding 96: every shell's row menu has Close Shell; on the agent's own first shell it
  /// is greyed, with its reason.
  @Test func everyShellsMenuHasCloseShellGreyedOnTheFirst() throws {
    let (model, id, _) = try model()
    let manager = WindowManager(notifier: nil, factory: FakeSessionPaneFactory(), hosts: HostStore(fileURL: nil))
    let list = ListNavigatorController(model: model, manager: manager)
    func close(_ name: String) -> NSMenuItem? {
      let place = ShellPlace(owner: id, name: name)
      let menu = NSMenu()
      list.fillRowMenu(
        menu, rows: [AppModel.SidebarItem(kind: .shell(place), depth: 0, id: AnyHashable(name))],
        canRename: false)
      #expect(menu.items.contains { $0.title == AppModel.openInContentPanelTitle }, "one open item")
      #expect(!menu.items.contains { $0.title == "Open in Side Column" })
      return menu.items.first { $0.title == SlotHeader.closeShellTitle }
    }
    let first = try #require(close("1"))
    #expect(!first.isEnabled)
    #expect(first.toolTip == AppModel.firstShellNote)
    let second = try #require(close("2"))
    #expect(second.isEnabled)
    #expect(second.toolTip == nil)
  }

  @Test func theAgentsShellRowsFollowItsRowInOrder() throws {
    let (model, id, _) = try model()
    #expect(model.hasShellRows(id))
    #expect(model.shellRows(of: id, depth: 1).isEmpty, "collapsed by default")
    model.setShellsExpanded(id, true)
    let rows = model.shellRows(of: id, depth: 1)
    #expect(rows.compactMap { if case .shell(let p) = $0.kind { p.name } else { nil } } == ["1", "2", "!"])
    #expect(rows.allSatisfy { $0.depth == 1 })
    let items = model.sidebarItems
    if let row = items.firstIndex(where: { if case .session(id) = $0.kind { true } else { false } }) {
      let next = items[(row + 1)...].prefix(3).compactMap { item -> String? in
        if case .shell(let p) = item.kind { p.name } else { nil }
      }
      #expect(next == ["1", "2", "!"], "right under the agent's row")
    }
  }

  /// The unsandboxed shell's yellow triangle is a mark at the end of its name, where an
  /// agent's envelope sits, not a badge on its cog's corner: the icon's shape says what it
  /// is, its colour, motion and corner tag its state (the human, 101631).
  @Test func theUnsandboxedShellsTriangleFollowsItsName() throws {
    let (model, id, _) = try model()
    model.setShellsExpanded(id, true)
    let rows = model.shellRows(of: id, depth: 1)
    func look(_ name: String) throws -> ListRowLook {
      let row = try #require(rows.first { if case .shell(let p) = $0.kind { p.name == name } else { false } })
      return model.listRowLook(of: row)
    }
    let unsandboxed = try look("!")
    #expect(unsandboxed.marks.count == 1, "the triangle after the name")
    #expect(unsandboxed.rowIcon?.badge == nil, "no triangle on the cog's corner")
    #expect(unsandboxed.rowIcon?.shape == .cog)
    let sandboxed = try look("1")
    #expect(sandboxed.marks.isEmpty)
    #expect(sandboxed.rowIcon?.badge == nil)
  }
}
