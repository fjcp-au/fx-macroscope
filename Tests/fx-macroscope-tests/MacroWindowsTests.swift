import AppKit
import Foundation
import MacroHarness
import MacsModel
import MacsTestSupport
import Observation
import SwiftUI
import Testing

@testable import fx_macroscope

/// Several windows on one macrospace (macs-19): each window's part (`MacroWindow`) holds
/// its own selection and folders, read and changed through `AppModel.within`; the
/// sessions are the model's, and end only with its last window.
@MainActor
struct MacroWindowsTests {
  let factory = FakeSessionPaneFactory()
  let model: AppModel
  let wsA = URL(fileURLWithPath: "/tmp/ws-a")

  init() {
    model = AppModel(factory: factory, validate: { .success($0) })
    // Its own defaults: the standard ones are shared with every other test of the run, and
    // a filter or window record another test saved for /tmp/ws-a landed in these windows.
    model.settings = MacroSpaceSettings(defaults: UserDefaults(suiteName: "mw-tests-\(UUID())")!)
  }

  private var store: MicroSpaceStore { model.store }

  /// Lets work queued for the main queue's next turn run.
  private func settle() async {
    for _ in 0..<2 {
      await withCheckedContinuation { done in DispatchQueue.main.async { done.resume() } }
    }
  }

  /// A microspace with its live session and two inactive rows, and a second window.
  private func rig() async throws -> (
    one: MacroWindow, two: MacroWindow, live: Session.ID, b: Session.ID, c: Session.ID
  ) {
    model.openMicroSpace(at: wsA)
    let live = try #require(store.selectedSessionID)
    let ms = try #require(store.microspaces.first?.id)
    let b = try #require(store.addSession(to: ms, conversation: "conv-b", selecting: false)).id
    let c = try #require(store.addSession(to: ms, conversation: "conv-c", selecting: false)).id
    let one = model.macroWindow
    let two = model.addWindow()
    await settle()
    return (one, two, live, b, c)
  }

  // MARK: A relaunch before the agents are listed

  /// 142505: at launch a window restores before the harness has listed the folder agents, so
  /// its saved agent has no row yet. The window must keep the choice (as it keeps a file for
  /// the harness), so the next save still holds the agent; today it falls back to the
  /// folder's row and the save overwrites the record.
  @Test func aSavedAgentNotListedYetIsKeptForTheListing() throws {
    model.openMicroSpace(at: wsA)
    // A harness that has not said hello: it will list the folder agents (macs-3, 153924).
    model.windowHarness = WindowHarness(root: wsA.deletingLastPathComponent()) { _, deliver in
      WindowHarnessTests.FakeConnection(deliver: deliver)
    }
    // The window's record is held as saved until the listing, and saves as saved. (The
    // restore of a selection alone, with no record, has nothing to hold it: the folder's row.)
    model.apply(WindowRecord(id: "w", selection: .init(microspace: wsA.path, conversation: "lead")))
    #expect(model.windowRecord.selection?.conversation == "lead", "the held record is kept")
  }

  // MARK: Each window its own

  @Test func aNewWindowStartsAtTheRootWithItsOpenersFolders() async throws {
    model.openMicroSpace(at: wsA)
    model.setExpanded("ws-a/docs", true)
    let one = model.macroWindow
    let two = model.addWindow()
    #expect(two !== one)
    #expect(two.listRoot == MacroSpaceTree.rootKey)
    #expect(two.expandedFolders == one.expandedFolders)
    #expect(two.collapsedFolders == one.collapsedFolders)
    #expect(model.macroWindows.count == 2)
    #expect(model.macroWindow === one, "the new one becomes active when its window is key")
  }

  @Test func eachWindowShowsAndChangesOnlyItsOwnSelectionAndFolders() async throws {
    let (one, two, _, b, c) = try await rig()
    model.within(one) {
      model.select(b)
      model.setExpanded("ws-a/one", true)
    }
    model.within(two) {
      model.select(c)
      model.setExpanded("ws-a/two", true)
    }
    #expect(one.selectedSessionID == b)
    #expect(two.selectedSessionID == c)
    #expect(model.within(one) { store.selectedSessionID } == b)
    #expect(model.within(two) { store.selectedSessionID } == c)
    #expect(model.within(one) { model.isExpanded("ws-a/one") && !model.isExpanded("ws-a/two") })
    #expect(model.within(two) { model.isExpanded("ws-a/two") && !model.isExpanded("ws-a/one") })
  }

  @Test func aBindingSetOnTheWindowThatIsntKeyChangesThatWindow() async throws {
    let (one, two, live, b, _) = try await rig()
    model.activate(one)  // one is key
    // As a view's binding is made: its window captured, each get and set wrapped.
    let selection = Binding<Session.ID?>(
      get: { [model] in model.within(two) { model.store.selectedSessionID } },
      set: { [model] id in model.within(two) { if let id { model.select(id) } } })
    selection.wrappedValue = b
    #expect(two.selectedSessionID == b)
    #expect(one.selectedSessionID == live, "the key window's selection is untouched")
    #expect(model.macroWindow === one, "the key window stays the active one")
    #expect(selection.wrappedValue == b)
  }

  // MARK: Per-window settings and titles (macs-21)

  @Test func eachWindowKeepsItsOwnFilterAndHiddenFiles() async throws {
    let (one, two, _, _, _) = try await rig()
    model.within(one) {
      model.setAgentFilter(.selected)
      model.setShowsHiddenFiles(true)
    }
    #expect(one.agentFilter == .selected && one.showsHiddenFiles)
    #expect(two.agentFilter == .standard && !two.showsHiddenFiles, "the other window's own")
    model.within(two) { model.setAgentFilter(.active) }
    #expect(one.agentFilter == .selected && two.agentFilter == .active)
    // A new window starts as the one it was opened from (the active one; `addWindow` wires
    // the new window with its own `within`, so it is never called inside one).
    model.activate(one)
    let three = model.addWindow()
    #expect(three.agentFilter == .selected && three.showsHiddenFiles)
  }

  @Test func aChosenFilterLandsInItsOwnWindow() async throws {
    let (one, two, _, _, _) = try await rig()
    model.activate(one)
    model.within(two) { model.chooseAgentFilter(.active) }
    #expect(two.agentFilter == .standard, "it waits a frame")
    // Poll with a deadline: a loaded full run can stall the main queue past any fixed sleep (234320).
    await waitUntil { two.agentFilter == .active }
    #expect(two.agentFilter == .active)
    #expect(one.agentFilter == .standard, "the key window's is untouched")
  }

  @Test func twoWindowsOnOneRootAreNumbered() async throws {
    let (one, two, _, _, _) = try await rig()
    let name = model.displayName
    model.within(one) { model.select(nil) }  // both windows show nothing: the same title
    #expect(model.within(one) { model.windowTitle } == name)
    #expect(model.within(two) { model.windowTitle } == "\(name) (2)", "the Window menu tells them apart (045031)")
    model.within(two) { model.applyListRoot("ws-a") }
    #expect(model.within(two) { model.windowNumber } == 2, "the list root is not in the title: still the same title")
    #expect(model.within(two) { model.windowTitle }.hasPrefix(name))
    let three = model.addWindow()
    #expect(model.within(three) { model.windowTitle } == "\(name) (3)")
  }

  @Test func aWindowNumberIsInBracketsAfterASpace() {
    #expect(AppModel.numberedTitle("fx-agents", number: 1) == "fx-agents", "the first stays plain")
    #expect(AppModel.numberedTitle("fx-agents", number: 2) == "fx-agents (2)")
    #expect(AppModel.numberedTitle("fx-agents", number: 3) == "fx-agents (3)")
  }

  @Test func aViewReadingItsWindowIsWokenOnlyByItsOwnWindow() async throws {
    let (one, two, _, b, c) = try await rig()
    let woken = Woken()
    withObservationTracking {
      _ = model.within(one) { store.selectedSessionID }
    } onChange: {
      woken.set()
    }
    model.within(two) { model.select(b) }
    #expect(!woken.value, "another window's selection doesn't wake it")
    model.within(one) { model.select(c) }
    #expect(woken.value)
  }

  @Test func withinPutsTheActiveWindowBack() async throws {
    let (one, two, _, _, _) = try await rig()
    model.activate(one)
    model.within(two) { #expect(model.macroWindow === two) }
    #expect(model.macroWindow === one)
  }

  @Test func withinPutsTheActiveWindowBackAfterAThrow() async throws {
    let (one, two, _, _, _) = try await rig()
    model.activate(one)
    #expect(throws: Boom.self) { try model.within(two) { throw Boom() } }
    #expect(model.macroWindow === one)
  }

  @Test func withinGoesToAWindowLeftWhenTheOneToGoBackToClosed() async throws {
    let (one, two, _, _, _) = try await rig()
    model.activate(one)
    model.within(two) { model.removeWindow(one) }
    #expect(model.macroWindows.count == 1)
    #expect(model.macroWindow === two, "never a window that has gone")
  }

  // MARK: A real list, made for the window that isn't key

  @Test func aListMadeForTheWindowThatIsntKeyChangesOnlyThatWindow() async throws {
    _ = NSApplication.shared
    // A macrospace, so the list has rows: a lone microspace's list is empty.
    let root = "/tmp/macro-windows"
    model.openTestMacrospace(root, microspaces: [root + "/ws-a"])
    let ms = try #require(store.microspaces.first?.id)
    let a = try #require(store.addSession(to: ms, conversation: "conv-a", selecting: false)).id
    _ = try #require(store.addSession(to: ms, conversation: "conv-b", selecting: false))
    model.select(a)
    let one = model.macroWindow
    let two = model.addWindow()
    await settle()
    let list = ListNavigatorController(model: model, manager: manager(), window: two)
    _ = list.view
    list.refresh()
    model.activate(one)  // one is key
    let outline = list.outline
    let rows = (0..<outline.numberOfRows).compactMap { outline.item(atRow: $0) as? ListNode }
    let oneSelected = model.within(one) { model.selectedRowIDs }
    let twoSelected = model.within(two) { model.selectedRowIDs }
    // A click on a row: the outline's own callback, outside any `within`.
    let row = try #require(rows.firstIndex { node in
      guard case .session = node.item.kind else { return false }
      return !oneSelected.contains(node.item.id) && !twoSelected.contains(node.item.id)
    }, "rows \(rows.map { $0.item.id }), one \(oneSelected), two \(twoSelected)")
    outline.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
    #expect(model.within(two) { model.selectedRowIDs } == [rows[row].item.id])
    #expect(model.within(one) { model.selectedRowIDs } == oneSelected, "the key window's is untouched")
    #expect(model.macroWindow === one)
    // A triangle clicked.
    let folder = try #require(rows.first { row in
      if case .folder = model.within(two, { model.listDisclosure(of: row.item) }) { true } else { false }
    })
    guard case .folder(let key) = model.within(two, { model.listDisclosure(of: folder.item) }) else { return }
    let twoOpen = model.within(two) { model.isExpanded(key) }
    let oneOpen = model.within(one) { model.isExpanded(key) }
    let note = Notification(
      name: NSOutlineView.itemDidExpandNotification, object: outline, userInfo: ["NSObject": folder])
    if twoOpen { list.outlineViewItemDidCollapse(note) } else { list.outlineViewItemDidExpand(note) }
    #expect(model.within(two) { model.isExpanded(key) } == !twoOpen)
    #expect(model.within(one) { model.isExpanded(key) } == oneOpen, "the key window's folders are untouched")
    #expect(model.macroWindow === one)
  }

  // MARK: The menus' state

  @Test func theMenusHearAChangeInAWindowAddedLater() async throws {
    let (_, two, _, b, _) = try await rig()
    model.activate(two)
    store.select(b)
    await settle()
    #expect(model.menuState.hasSelectedSession)
    store.select(nil)
    await settle()
    #expect(!model.menuState.hasSelectedSession, "the new window's selection is observed")
  }

  @Test func theMenusShowTheKeyWindowsStateWhateverWindowChanged() async throws {
    let (one, two, _, b, _) = try await rig()
    model.activate(one)
    model.within(one) { store.select(b) }
    await settle()
    #expect(model.menuState.hasSelectedSession)
    model.within(two) { store.select(nil) }
    await settle()
    #expect(model.menuState.hasSelectedSession, "another window's change leaves the key window's state")
    model.within(two) { store.select(nil, in: one.selection) }
    await settle()
    #expect(!model.menuState.hasSelectedSession, "the key window's change, made within another, is heard")
  }

  // MARK: Removals

  @Test func aRemovedSessionsFallbackHappensInEachWindowOnItsOwn() async throws {
    let (one, two, live, b, c) = try await rig()
    model.within(one) { model.select(b) }
    model.within(two) { model.select(c) }
    model.activate(one)
    store.removeSession(c)
    #expect(one.selectedSessionID == b, "the active window keeps its own")
    #expect(two.selectedSessionID != nil && two.selectedSessionID != c, "the other moves on")
    // A removal inside the other window's `within` moves this one on too.
    model.within(two) { store.removeSession(b) }
    await settle()
    #expect(one.selectedSessionID == live, "its neighbour, the one left")
  }

  @Test func aNewFilterClearsTheSelectedAuditEntryInEveryWindow() async throws {
    let (one, two, _, _, _) = try await rig()
    one.selectedAuditSeq = 3
    two.selectedAuditSeq = 5
    model.within(two) { model.showAudit(AuditFilter(kinds: ["approval"])) }
    #expect(one.selectedAuditSeq == nil)
    #expect(two.selectedAuditSeq == nil)
  }

  // MARK: Sheets and dialogs

  @Test func aSheetShowsOnlyInTheWindowThatAskedUntilThatWindowCloses() async throws {
    let (one, two, _, _, _) = try await rig()
    model.within(two) { model.alert = AppAlert(title: "t", message: "m") }
    #expect(model.showsSheets(in: two))
    #expect(!model.showsSheets(in: one))
    model.removeWindow(two)
    #expect(model.showsSheets(in: one), "its window gone, the alert shows in another")
  }

  @Test func everySheetHasOneOwnerAndTheWindowLeftIsToldWhenItMoves() async throws {
    let (one, two, _, _, _) = try await rig()
    let sheetsOne = ModelSheets(model: model, manager: manager(), window: one)
    // The last to close clears the owner, so the next sheet goes where it was asked.
    model.within(two) { model.alert = AppAlert(title: "t", message: "m") }
    model.within(two) { model.alert = nil }
    model.within(one) { model.alert = AppAlert(title: "t", message: "m") }
    #expect(model.showsSheets(in: one) && !model.showsSheets(in: two))
    model.within(one) { model.alert = nil }
    // A sheet asked for while another is up keeps the first one's window.
    model.within(two) { model.alert = AppAlert(title: "t", message: "m") }
    model.within(one) { model.microspaceMaking = ModelSheetsTests.making() }
    #expect(model.showsSheets(in: two) && !model.showsSheets(in: one))
    #expect(sheetsOne.wanted == nil)
    let woken = Woken()
    withObservationTracking {
      _ = sheetsOne.wanted
    } onChange: {
      woken.set()
    }
    model.removeWindow(two)
    #expect(woken.value, "the window left hears that the sheets are its own now")
    if case .makeMicrospace = sheetsOne.wanted {} else { Issue.record("the sheet comes up in the window left") }
  }

  // MARK: Windows, opened and closed

  private func manager() -> WindowManager {
    let manager = WindowManager(notifier: nil, factory: factory, hosts: HostStore(fileURL: nil))
    manager.validate = { .success($0) }
    manager.settings = MacroSpaceSettings(defaults: UserDefaults(suiteName: "mw-tests-\(UUID())")!)
    manager.spawn = { [weak manager] model, _ in manager?.register(model: model, window: nil) }
    manager.spawnAnother = { [weak manager] model, part, _ in
      manager?.register(model: model, window: nil, macroWindow: part)
    }
    return manager
  }

  @Test func newWindowWithNoWindowOpenDoesWhatDockReopenDoes() {
    let manager = manager()
    let entry = manager.newWindowOnMacroSpace()
    #expect(entry != nil)
    #expect(manager.entries.count == 1)
  }

  @Test func newWindowOnTheEmptyWindowBringsItForward() {
    let manager = manager()
    let model = manager.makeModel()
    manager.register(model: model, window: nil)
    let entry = manager.newWindowOnMacroSpace()
    #expect(entry?.model === model)
    #expect(manager.entries.count == 1, "no second empty window")
    #expect(model.macroWindows.count == 1)
  }

  @Test func newWindowOpensAnotherWindowOnTheSameMacrospace() {
    let manager = manager()
    let model = manager.makeModel()
    manager.register(model: model, window: nil)
    model.openAnonymous()  // a macrospace: the anonymous one
    let first = model.macroWindow
    let entry = manager.newWindowOnMacroSpace()
    #expect(manager.entries.count == 2)
    #expect(entry?.model === model)
    #expect(entry?.macroWindow !== first)
    #expect(model.macroWindows.count == 2)
    #expect(model.macroWindow === entry?.macroWindow, "the new window is the active one")
  }

  @Test func closingOneOfTwoWindowsKeepsTheSessionsAndClosingTheLastEndsThem() throws {
    let manager = manager()
    let model = manager.makeModel()
    manager.register(model: model, window: nil)
    model.openAnonymous()
    model.openMicroSpace(at: wsA)
    let pane = try #require(factory.made.first)
    let first = model.macroWindow
    let second = try #require(manager.newWindowOnMacroSpace()).macroWindow
    let asks = Asks()
    let ask: @MainActor (EndQuestion, @escaping @MainActor (EndAnswer) -> Void) -> Void = {
      question, answered in
      asks.questions.append(question)
      answered(.now)
    }
    let closedSecond = manager.mayCloseWindow(model, second, ask: ask, closeAgain: { asks.closes += 1 })
    #expect(closedSecond)
    manager.unregister(model: model, second)
    #expect(asks.questions.isEmpty, "one of two closes without asking")
    #expect(pane.terminateCount == 0, "its sessions run on")
    #expect(manager.entries.count == 1)
    #expect(model.macroWindows.count == 1 && model.macroWindow === first)

    // Close Now asks the close again; `performClose` comes straight back here, as this does.
    let closeAgain: @MainActor () -> Void = {
      asks.closes += 1
      #expect(pane.terminateCount == 0, "nothing ends before the answer is acted on")
      asks.closedAgain.append(
        manager.mayCloseWindow(model, first, ask: ask, closeAgain: { asks.closes += 1 }))
    }
    let closedFirst = manager.mayCloseWindow(model, first, ask: ask, closeAgain: closeAgain)
    #expect(!closedFirst, "the last is held while the sheet asks")
    #expect(asks.questions.map(\.title) == ["Close \(AnonymousMacroSpace.name)?"], "it names the macrospace")
    #expect(asks.questions.first?.message.hasPrefix("Closing its last window stops its active agent.") == true)
    #expect(asks.closes == 1, "Close asks the close again")
    #expect(asks.closedAgain == [true], "and that close goes through")
    manager.unregister(model: model, first)
    #expect(asks.questions.count == 1, "the answer is not asked for again")
    #expect(pane.terminateCount >= 1, "and the session ends")
    #expect(manager.entries.isEmpty)
  }

  @Test func cancellingTheLastWindowsCloseKeepsItAndItsAgents() throws {
    let manager = manager()
    let model = manager.makeModel()
    manager.register(model: model, window: nil)
    model.openAnonymous()
    model.openMicroSpace(at: wsA)
    let pane = try #require(factory.made.first)
    let window = model.macroWindow
    let asks = Asks()
    let ask: @MainActor (EndQuestion, @escaping @MainActor (EndAnswer) -> Void) -> Void = {
      question, answered in
      asks.questions.append(question)
      answered(.cancel)
    }
    let closed = manager.mayCloseWindow(model, window, ask: ask, closeAgain: { asks.closes += 1 })
    #expect(!closed)
    #expect(asks.questions.count == 1)
    #expect(asks.closes == 0, "Cancel doesn't close")
    #expect(pane.terminateCount == 0)
    #expect(manager.entries.count == 1)
    // The next close asks again: a cancelled answer is not kept.
    _ = manager.mayCloseWindow(model, window, ask: ask, closeAgain: { asks.closes += 1 })
    #expect(asks.questions.count == 2)
  }

  @Test func aCloseNowWhoseCloseNeverComesBackClosesTheWindowAnyway() throws {
    let manager = manager()
    let model = manager.makeModel()
    manager.register(model: model, window: nil)
    model.openAnonymous()
    model.openMicroSpace(at: wsA)
    let pane = try #require(factory.made.first)
    let window = model.macroWindow
    let asks = Asks()
    let ask: @MainActor (EndQuestion, @escaping @MainActor (EndAnswer) -> Void) -> Void = {
      question, answered in
      asks.questions.append(question)
      answered(.now)
    }
    // The close asked again never arrives: AppKit refused it before the guard (item 133305:
    // the window stayed open whatever the human answered).
    let closed = manager.mayCloseWindow(model, window, ask: ask, closeAgain: { asks.closes += 1 })
    #expect(!closed, "this close is held while the sheet asks")
    #expect(asks.closes == 1)
    #expect(manager.entries.isEmpty, "the window closes anyway, past the guard")
    #expect(pane.terminateCount >= 1, "and its agent stops, as the human answered")
    #expect(asks.questions.count == 1)
  }

  @Test func theLastWindowWithNoAgentClosesWithoutAsking() {
    let manager = manager()
    let model = manager.makeModel()
    manager.register(model: model, window: nil)
    let asks = Asks()
    let closes = manager.mayCloseWindow(
      model, model.macroWindow, ask: { question, _ in asks.questions.append(question) },
      closeAgain: {})
    #expect(closes)
    #expect(asks.questions.isEmpty)
  }

  // MARK: Each window's record (macs-22)

  @Test func twoWindowsOnOneModelKeepARecordEachAndAClosedOneGoes() throws {
    let manager = manager()
    let model = manager.makeModel()
    manager.register(model: model, window: nil)
    model.openAnonymous()
    let first = model.macroWindow
    let second = try #require(manager.newWindowOnMacroSpace()).macroWindow
    first.listRoot = "x"
    second.showsHiddenFiles = true
    second.navigationWidth = 250
    model.saveWindowRecords()
    let records = model.layouts.windows
    #expect(Set(records.map(\.id)) == [first.id.uuidString, second.id.uuidString])
    let one = try #require(records.first { $0.id == first.id.uuidString })
    let two = try #require(records.first { $0.id == second.id.uuidString })
    #expect(one.listRoot == "x" && !one.showsHiddenFiles)
    #expect(two.listRoot != "x" && two.showsHiddenFiles && two.navigationWidth == 250)
    manager.unregister(model: model, second)
    #expect(model.layouts.windows.map(\.id) == [first.id.uuidString])
  }

  /// The rows selected together are kept with the focused row, and come back with it
  /// (reviewer-4, macs-22); one row selected keeps none.
  @Test func aWindowsSeveralSelectedRowsAreSavedAndComeBack() async throws {
    let (one, two, _, b, c) = try await rig()
    let folder = AnyHashable("ws-a/docs")
    let path = try #require(store.microspaces.first?.url?.path)
    let conversation = try #require(store.session(c)?.conversationID)
    let mail = AnyHashable(AppModel.macromailRowID)
    let record = model.within(one) {
      model.select(b)
      #expect(model.windowRecord.selectedRows == nil, "one row: no others")
      model.macroWindow.multiSelection = MultiSelection(
        ids: [AnyHashable(b), AnyHashable(c), folder, mail], primary: AnyHashable(b))
      return model.windowRecord
    }
    let rows = try #require(record.selectedRows)
    #expect(rows.count == 3)
    #expect(rows.contains(.init(selection: .init(microspace: path, conversation: conversation))))
    #expect(rows.contains(.init(tree: "ws-a/docs")))
    #expect(rows.contains(.init(selection: .init(place: .macromail))))

    // An agent shows in one window at a time: the first lets it go, as at a relaunch.
    model.within(one) { model.select(nil) }
    model.within(two) { model.apply(record) }
    #expect(two.selectedSessionID == b, "the focused row first")
    // The folder isn't a row of this list (no such folder on disk), so it is left out.
    #expect(two.multiSelection == MultiSelection(ids: [AnyHashable(b), AnyHashable(c), mail], primary: AnyHashable(b)))
    var gone = record
    gone.selectedRows = [.init(tree: "no/such/row"), .init(selection: .init(microspace: path, conversation: "gone"))]
    model.within(two) {
      model.macroWindow.multiSelection = nil
      model.apply(gone)
    }
    #expect(two.multiSelection == nil, "rows no longer there aren't selected")
  }

  @Test func theSavedWindowsOpenAgainWithTheirOwnState() {
    let manager = manager()
    let model = manager.makeModel()
    manager.register(model: model, window: nil)
    model.openAnonymous()
    var front = WindowRecord(id: "front", navigationWidth: 200)
    front.listRoot = "a"
    let back = WindowRecord(id: "back", favouritesHidden: true, favouritesWidth: 150)
    let shut = WindowRecord(id: "shut", navigationHidden: true)
    model.layouts.windows = [front, back, shut]
    #expect(manager.restoreMacroWindows(of: model))
    #expect(model.macroWindows.count == 2, "the empty window with its navigation hidden stays shut")
    #expect(manager.entries.count == 2)
    let main = model.macroWindows[0]
    let other = model.macroWindows[1]
    #expect(main.listRoot == "a" && main.navigationWidth == 200)
    #expect(other.favouritesHidden == true && other.favouritesWidth == 150)
    #expect(other.listRoot != "a")
    #expect(
      model.layouts.windows.map(\.id) == [main.id.uuidString, other.id.uuidString],
      "the records take the windows' new ids, front to back")
  }

  @Test func aWindowKeepsItsMonitorInItsRecord() throws {
    let manager = manager()
    let model = manager.makeModel()
    manager.register(model: model, window: nil)
    model.openAnonymous()
    var saved = WindowRecord(id: "w")
    saved.display = "B"
    saved.displayName = "Studio Display"
    saved.relativeFrame = NSStringFromRect(CGRect(x: 100, y: 50, width: 800, height: 600))
    saved.fullScreen = true
    model.layouts.windows = [saved]
    #expect(manager.restoreMacroWindows(of: model))
    let main = model.macroWindow
    #expect(main.display == "B" && main.displayName == "Studio Display")
    #expect(main.relativeFrame == saved.relativeFrame)
    #expect(!main.fullScreen, "full screen is entered once the window shows, not by the record")
    main.fullScreen = true
    model.saveWindowRecords()
    let record = try #require(model.layouts.windows.first)
    #expect(record.display == "B" && record.relativeFrame == saved.relativeFrame && record.fullScreen)
  }

  /// A window's frame keeps the monitor it is on (macs-23); nothing while the full-screen
  /// flag is set, until a window not in full screen clears it.
  @Test func aWindowsFrameKeepsItsMonitor() {
    let manager = manager()
    let screenA = MacsModel.WindowPlacement.Screen(
      display: "A", name: "Built-in", visible: CGRect(x: -30_000, y: -30_000, width: 2000, height: 1200))
    let screenB = MacsModel.WindowPlacement.Screen(
      display: "B", name: "Studio Display", visible: CGRect(x: -28_000, y: -30_000, width: 2500, height: 1400))
    manager.screens = { [screenA, screenB] }
    let part = model.macroWindow
    let window = QuietWindow(
      contentRect: NSRect(x: 0, y: 0, width: 800, height: 600), styleMask: [.titled, .resizable],
      backing: .buffered, defer: false)
    let onB = CGRect(x: -27_900, y: -29_950, width: 800, height: 600)
    let relative = NSStringFromRect(CGRect(x: 100, y: 50, width: 800, height: 600))
    window.setFrame(onB, display: false)
    manager.recordFrame(of: window, into: part)
    #expect(part.display == "B" && part.displayName == "Studio Display")
    #expect(part.relativeFrame == relative && part.frame == NSStringFromRect(onB))

    part.fullScreen = true  // as `willEnterFullScreen` sets it, before an entry that fails
    window.setFrame(CGRect(x: -29_900, y: -29_950, width: 800, height: 600), display: false)
    manager.recordFrame(of: window, into: part)
    #expect(part.display == "B", "nothing is kept while the flag is set")
    manager.clearStaleFullScreen(of: window, part)
    #expect(!part.fullScreen, "the window isn't in full screen, so the flag goes")
    #expect(part.display == "A" && part.relativeFrame == relative, "and the frame is kept again")
    window.close()
  }

  @Test func noSavedWindowRestoresNothing() {
    let manager = manager()
    let model = manager.makeModel()
    manager.register(model: model, window: nil)
    #expect(!manager.restoreMacroWindows(of: model))
    #expect(model.macroWindows.count == 1)
  }
}

/// The close questions asked, and how many times the close was asked again.
@MainActor private final class Asks {
  var questions: [EndQuestion] = []
  var closes = 0
  var closedAgain: [Bool] = []
}

/// A body's error, for `within`'s throwing path.
private struct Boom: Error {}

/// Whether an observation's onChange ran.
private final class Woken: @unchecked Sendable {
  private(set) var value = false
  func set() { value = true }
}
