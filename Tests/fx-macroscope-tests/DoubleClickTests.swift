import AppKit
import Foundation
import MacroHarness
import MacsModel
import MacsTestSupport
import Testing

@testable import fx_macroscope

/// Click and double-click (macs-24): a click's reveal in another window waits the
/// double-click interval, and a double-click cancels it; a double-click, or Open in New
/// Window, opens an agent alone in a new window, or a folder as a new window's root.
@MainActor
struct DoubleClickTests {
  let factory = FakeSessionPaneFactory()
  let model: AppModel
  let wsA = URL(fileURLWithPath: "/tmp/double-click-ws-a")
  /// The windows `bringWindowForward` was asked for, and the ones `spawnWindow` made real.
  private let seen = Seen()
  private let made = Made()

  init() {
    model = AppModel(factory: factory, validate: { .success($0) })
    model.bringWindowForward = { [seen] window in seen.forward.append(window) }
    model.spawnWindow = { [seen] window in seen.spawned.append(window) }
    model.revealDelay = Self.doubleClickInterval
  }

  /// The double-click interval, as the model reads it for `firstClickShowed` (wall time
  /// between a click and the next, which a loaded run's `settle()` can stretch past a
  /// short one: 48 s in a full run, 1 issue, item 052254). Long, so a click is a first click however
  /// slow the run; the tests that wait out a reveal set `shortInterval`.
  private static let doubleClickInterval = 30.0
  private static let shortInterval = 0.05

  private var store: MicroSpaceStore { model.store }

  /// Lets work queued for the main queue's next turn run.
  private func settle() async {
    for _ in 0..<2 {
      await withCheckedContinuation { done in DispatchQueue.main.async { done.resume() } }
    }
  }

  /// Waits until `done`, or about two seconds.
  private func wait(until done: () -> Bool) async {
    for _ in 0..<200 where !done() { try? await Task.sleep(for: .milliseconds(10)) }
  }

  /// A microspace with its live session and an inactive one, and a second window; the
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

  /// The rig, with a session whose pane draws in one window only, which the first window
  /// shows: it has one place, so a click on it in another window reveals it (an agent's
  /// transcript shows in both).
  private func terminalRig() async throws -> (one: MacroWindow, two: MacroWindow, term: Session.ID) {
    let (one, two, _, _) = try await rig()
    let ms = try #require(store.microspaces.first)
    let session = try #require(store.addSession(to: ms.id, selecting: false))
    let pane = try #require(model.attachPane(to: session, in: ms) as? FakeSessionPane)
    pane.drawsInManyWindows = false
    model.revealDelay = Self.shortInterval
    let term = session.id
    model.within(one) { model.select(term) }
    seen.forward.removeAll()
    return (one, two, term)
  }

  private func place(of id: Session.ID) -> Placements.Place? {
    model.placed(id).flatMap(model.placements.place(of:))
  }

  private func ids(_ windows: [MacroWindow]) -> [ObjectIdentifier] { windows.map(ObjectIdentifier.init) }

  private static func row(_ kind: AppModel.SidebarItem.Kind) -> AppModel.SidebarItem {
    AppModel.SidebarItem(kind: kind, depth: 0, id: "row")
  }

  // MARK: A click

  /// An agent open in another window is selected here too and never jumps (085219): a
  /// click, or a selection that is none, shows the placeholder.
  @Test func aClickOnAnAgentAnotherWindowShowsSelectsItHereWithAPlaceholder() async throws {
    let (one, two, term) = try await terminalRig()
    model.activate(two)
    model.within(two) { model.selectByClick { model.select(term) } }
    #expect(!model.revealIsPending)
    #expect(two.selectedSessionID == term)
    #expect(place(of: term) == .sidePanel(one.id), "the first window keeps it")
    #expect(model.within(two) { model.selectionShownElsewhere } === one)
    try await Task.sleep(for: .milliseconds(150))
    #expect(seen.forward.isEmpty, "never jumps")
  }

  @Test func onlyAMouseEventIsAClick() throws {
    #expect(!AppModel.isClick(nil))
    let key = try #require(
      NSEvent.keyEvent(
        with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
        characters: "a", charactersIgnoringModifiers: "a", isARepeat: false, keyCode: 0))
    #expect(!AppModel.isClick(key))
    let mouse = try #require(
      NSEvent.mouseEvent(
        with: .leftMouseDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
        eventNumber: 0, clickCount: 2, pressure: 1))
    #expect(AppModel.isClick(mouse))
  }

  // MARK: A double-click

  @Test func aDoubleClickCancelsTheRevealAndOpensTheTerminalAlone() async throws {
    let (one, two, term) = try await terminalRig()
    model.activate(two)
    model.within(two) { model.selectByClick { model.select(term) } }
    model.doubleClickListRow(Self.row(.session(term)), from: two)
    #expect(!model.revealIsPending)
    let three = try #require(model.macroWindows.last)
    #expect(three !== one && three !== two)
    #expect(three.navigationHidden && three.favouritesHidden == true, "the item alone")
    #expect(place(of: term) == .sidePanel(three.id), "it leaves its old place")
    #expect(three.selectedSessionID == term)
    #expect(one.selectedSessionID == term, "the old window keeps it selected, as a placeholder")
    #expect(model.within(one) { model.selectionShownElsewhere } === three)
    #expect(ids(seen.spawned) == [ObjectIdentifier(three)])
    try await Task.sleep(for: .milliseconds(150))
    #expect(seen.forward.isEmpty, "the click's reveal never comes")
  }

  @Test func aDoubleClickOpensAnAgentAloneAndTheOtherWindowKeepsIt() async throws {
    let (one, two, live, _) = try await rig()
    let before = two.selectedSessionID
    model.activate(two)
    // Each place is recorded on the next turn of the run loop, as between real clicks.
    await settle()
    model.within(two) { model.selectByClick { model.select(live) } }
    #expect(!model.revealIsPending, "a click on an agent selects it here")
    #expect(two.selectedSessionID == live)
    await settle()
    model.doubleClickListRow(Self.row(.session(live)), from: two)
    let three = try #require(model.macroWindows.last)
    #expect(three !== one && three !== two)
    #expect(three.selectedSessionID == live)
    #expect(one.selectedSessionID == live, "the first window keeps showing it")
    #expect(two.selectedSessionID == before, "the opener goes back")
    #expect(ids(seen.spawned) == [ObjectIdentifier(three)])
    #expect(seen.forward.isEmpty)
  }

  @Test func anItemAloneInAWindowBringsThatWindowForward() async throws {
    let (one, _, live, _) = try await rig()
    model.openInNewMacroWindow(.session(live), from: one)
    let count = model.macroWindows.count
    let alone = try #require(model.macroWindows.last)
    model.openInNewMacroWindow(.session(live), from: one)
    #expect(model.macroWindows.count == count, "no second window")
    #expect(ids(seen.forward) == [ObjectIdentifier(alone)])
    #expect(model.macroWindow === alone)
  }

  @Test func aDoubleClickOnAFolderMakesItTheRoot() async throws {
    let (one, _, _, _) = try await rig()
    let count = model.macroWindows.count
    let node = MacroSpaceTree.Node(path: "docs", name: "docs", kind: .folder)
    model.doubleClickListRow(Self.row(.folder(node)), from: one)
    #expect(model.macroWindows.count == count)
    #expect(one.listRoot == "docs")
  }

  // MARK: Open in New Window

  @Test func openInNewWindowOnAFolderRootsANewWindowThere() async throws {
    let (one, _, _, _) = try await rig()
    model.openInNewMacroWindow(.folder("docs"), from: one)
    let window = try #require(model.macroWindows.last)
    #expect(window !== one)
    #expect(window.listRoot == "docs")
    #expect(!window.navigationHidden, "its navigation shown")
    #expect(one.listRoot != "docs", "the opener keeps its root")
  }

  @Test func openInNewWindowWithinAWindowWaitsForItToEnd() async throws {
    let (one, _, _, b) = try await rig()
    let count = model.macroWindows.count
    model.within(one) { model.openInNewMacroWindow(.session(b), from: one) }
    #expect(model.macroWindows.count == count)
    await settle()
    #expect(model.macroWindows.count == count + 1)
    #expect(place(of: b) == .sidePanel(try #require(model.macroWindows.last).id))
  }

  @Test func openInNewWindowOnAnAgentTheOpenerShowsLeavesItThere() async throws {
    let (one, _, live, _) = try await rig()
    await settle()
    model.openInNewMacroWindow(.session(live), from: one)
    let alone = try #require(model.macroWindows.last)
    #expect(alone !== one)
    #expect(alone.selectedSessionID == live)
    #expect(one.selectedSessionID == live, "the opener keeps it selected")
    let windows = model.placements.places(of: try #require(model.placed(live))).map(\.window)
    #expect(windows == [alone.id], "one window shows it (085219)")
    #expect(model.within(one) { model.selectionShownElsewhere } === alone, "the opener's placeholder")
  }

  @Test func openInNewWindowOnATerminalStillMovesIt() async throws {
    let (one, _, term) = try await terminalRig()
    await settle()
    model.openInNewMacroWindow(.session(term), from: one)
    let alone = try #require(model.macroWindows.last)
    #expect(place(of: term) == .sidePanel(alone.id), "one host: it leaves its old place")
    #expect(one.selectedSessionID == term, "the opener keeps it selected, as a placeholder")
  }

  @Test func theRowMenuOffersOpenInNewWindowOnAnAgent() async throws {
    let (_, _, live, _) = try await rig()
    let plan = model.rowMenuPlan(for: [.session(live)], row: Self.row(.session(live)))
    let entry = try #require(plan.joined().first { $0.command == .openInNewWindow })
    #expect(entry.title == AppModel.openInNewWindowTitle)
    #expect(entry.run == .newWindow(.session(live)))
  }

  // MARK: The window it came from goes back

  /// A second click that comes late is still the double-click's: the interval is the
  /// model's, not the run's speed. With a 0.05 s interval this failed: the opener
  /// didn't go back.
  @Test func aSlowSecondClickIsStillTheDoubleClicks() async throws {
    let (one, _, live, b) = try await rig()
    await settle()
    model.within(one) { model.selectByClick { model.select(b) } }
    try await Task.sleep(for: .milliseconds(200))
    model.doubleClickListRow(Self.row(.session(b)), from: one)
    #expect(one.selectedSessionID == live, "the opener shows what it did before the click")
  }

  /// The other path: a click older than the interval isn't the first click, so the opener
  /// keeps the item it was clicked on.
  @Test func aClickOlderThanTheIntervalIsNotTheFirstClick() async throws {
    let (one, _, _, b) = try await rig()
    model.revealDelay = Self.shortInterval
    await settle()
    model.within(one) { model.selectByClick { model.select(b) } }
    try await Task.sleep(for: .milliseconds(200))
    model.doubleClickListRow(Self.row(.session(b)), from: one)
    #expect(one.selectedSessionID == b, "the opener keeps what it showed")
  }

  @Test func aClickThenADoubleClickOnAnAgentPutsTheOpenerBack() async throws {
    let (one, _, live, b) = try await rig()
    // Each place is recorded on the next turn of the run loop, as between real clicks.
    await settle()
    model.within(one) { model.selectByClick { model.select(b) } }
    #expect(one.selectedSessionID == b, "the first click shows it")
    await settle()
    model.doubleClickListRow(Self.row(.session(b)), from: one)
    let alone = try #require(model.macroWindows.last)
    #expect(alone !== one)
    #expect(place(of: b) == .sidePanel(alone.id))
    #expect(one.selectedSessionID == live, "the opener shows what it did before the click")
  }

  @Test func aClickThenADoubleClickOnAFilePutsTheOpenerBack() async throws {
    let (one, file, scratch) = try await fileRig()
    _ = scratch
    let before = model.within(one) { model.sidePanelItem }
    model.within(one) { model.selectByClick { model.openSidebarFile(file, other: false) } }
    let shown = model.within(one) { model.sidePanelItem }
    let ms = try #require(model.store.microspaces.first?.id)
    #expect(shown == .item(.viewer(microspace: ms, path: "notes.md")), "the first click shows it")
    model.doubleClickListRow(Self.row(.file(file)), from: one)
    let alone = try #require(model.macroWindows.last)
    #expect(alone !== one)
    #expect(model.within(one) { model.sidePanelItem } == before, "the opener goes back")
    #expect(model.within(alone) { model.sidePanelItem } == shown, "the new window shows the file")
  }

  /// The opener already showed the agent before the double-click's first click: the new
  /// window shows it alone, and the opener keeps it (macs-19 review).
  @Test func aDoubleClickOnTheRowTheOpenerShowsLeavesItThere() async throws {
    let (one, _, live, _) = try await rig()
    await settle()
    model.within(one) { model.selectByClick { model.select(live) } }
    #expect(one.selectedSessionID == live, "it was shown before the click")
    await settle()
    model.doubleClickListRow(Self.row(.session(live)), from: one)
    let alone = try #require(model.macroWindows.last)
    #expect(alone !== one)
    #expect(alone.selectedSessionID == live, "the new window shows it")
    #expect(one.selectedSessionID == live, "the opener keeps it")
  }

  // MARK: A file and a file's agent

  @Test func aFileNotYetOpenOpensAloneInANewWindow() async throws {
    let (one, file, scratch) = try await fileRig()
    _ = scratch
    model.openInNewMacroWindow(.file(file), from: one)
    let alone = try #require(model.macroWindows.last)
    #expect(alone !== one)
    #expect(alone.navigationHidden && alone.favouritesHidden == true, "the item alone")
    #expect(model.within(alone) { model.selectedViewer?.path } == "notes.md")
    #expect(model.within(one) { model.selectedViewer } == nil, "the opener opens nothing")
  }

  @Test func aFilesAgentOpensAloneInANewWindow() async throws {
    let (one, file, scratch) = try await fileRig()
    _ = scratch
    model.within(one) { model.openSidebarFile(file, other: false) }
    let viewer = try #require(model.viewers.first)
    let agent = try #require(model.store.addSession(to: viewer.microspaceID, selecting: false))
    model.store.recordAttachedFile(agent.id, path: viewer.path)
    let place = try #require(
      model.within(one) { model.selectableItems }.lazy.compactMap { item -> AppModel.FileAgentPlace? in
        if case .fileAgent(let place) = item.kind { place } else { nil }
      }.first)
    model.openInNewMacroWindow(.fileAgent(place), from: one)
    let alone = try #require(model.macroWindows.last)
    #expect(alone !== one)
    #expect(alone.navigationHidden && alone.favouritesHidden == true)
    #expect(model.within(alone) { model.selectedViewer?.id } == viewer.id)
    #expect(alone.selectsFileAgent, "the agent's row selected")
    #expect(model.within(one) { model.selectedViewer?.id } == viewer.id, "the opener keeps its file (macs-19)")
  }

  // MARK: Favourites

  @Test func aFavouriteAgentsDoubleClickOpensItAlone() async throws {
    let (one, _, _, b) = try await rig()
    let row = AppModel.FavouriteRow(entry: "b", kind: .agent(name: "b", session: b))
    model.doubleClickFavourite(row, from: one)
    let alone = try #require(model.macroWindows.last)
    #expect(alone !== one)
    #expect(alone.navigationHidden && alone.favouritesHidden == true)
    #expect(place(of: b) == .sidePanel(alone.id))
    #expect(ids(seen.spawned) == [ObjectIdentifier(alone)])
  }

  @Test func aFavouriteFoldersDoubleClickMakesItTheRootOneBackAway() async throws {
    let (one, _, _, _) = try await rig()
    let root = one.listRoot
    let count = model.macroWindows.count
    let docs = AppModel.Favourite(key: "docs", name: "docs", url: wsA.appendingPathComponent("docs"))
    let row = AppModel.FavouriteRow(entry: "docs", kind: .folder(docs))
    model.doubleClickFavourite(row, from: one)
    model.doubleClickFavourite(row, from: one)
    #expect(model.macroWindows.count == count, "no new window")
    #expect(one.listRoot == "docs")
    model.within(one) { model.goBack() }
    #expect(one.listRoot == root, "one Back press")
  }

  /// Item 091433: its folder closed, so its row isn't listed.
  @Test func aFavouriteFilesDoubleClickOpensItAlone() async throws {
    let (one, file, scratch) = try await fileRig()
    _ = scratch
    let favourite = AppModel.Favourite(key: file.key, name: file.name, url: file.url, isFolder: false)
    model.doubleClickFavourite(AppModel.FavouriteRow(entry: file.url.path, kind: .folder(favourite)), from: one)
    let alone = try #require(model.macroWindows.last)
    #expect(alone !== one)
    #expect(alone.navigationHidden && alone.favouritesHidden == true, "the file alone")
    #expect(model.within(alone) { model.selectedViewer?.path } == "notes.md")
    #expect(model.within(one) { model.selectedViewer } == nil, "the opener opens nothing")
  }

  /// Item 141211: the first click of a double-click on a favourite file opens it in the
  /// opener too (a click opens it now); the double-click adds the file alone in a new window
  /// and leaves the opener as the click made it, as Open in New Window does.
  @Test func aFavouriteFilesFirstClickKeepsItOpenInTheOpener() async throws {
    let (one, file, scratch) = try await fileRig()
    _ = scratch
    let favourite = AppModel.Favourite(key: file.key, name: file.name, url: file.url, isFolder: false)
    let row = AppModel.FavouriteRow(entry: file.url.path, kind: .folder(favourite))
    model.chooseFavourite(row)
    #expect(model.within(one) { model.selectedViewer?.path } == "notes.md", "the click opens it")
    model.doubleClickFavourite(row, from: one)
    let alone = try #require(model.macroWindows.last)
    #expect(alone !== one)
    #expect(model.within(alone) { model.selectedViewer?.path } == "notes.md", "alone in the new window")
    #expect(model.within(one) { model.selectedViewer?.path } == "notes.md", "the opener keeps it")
  }

  /// Item 103321: a single click on a file's row opens its viewer alone, as a double-click
  /// does, and a click on another file's row closes it (nothing pins it): one viewer open.
  @Test func aSingleClickOnAFileRowOpensItsViewerAndAnotherRowClosesIt() async throws {
    let (one, file, scratch) = try await fileRig(tree: true)
    _ = scratch
    model.setAgentFilter(.allFiles)
    await settle()
    // The listing of `a` arrives off the main queue: the file's row comes when it has.
    await wait { model.fileRow(forTreeKey: file.key) != nil }
    _ = try #require(model.fileRow(forTreeKey: file.key), "the file's row is listed")
    model.within(one) { model.clickTreeRow(file.key) }
    #expect(model.within(one) { model.selectedViewer?.path } == "notes.md", "the click opens it")
    model.within(one) { model.clickTreeRow("a") }
    #expect(model.viewers.isEmpty, "selecting another row closes the file left behind")
  }

  /// A window whose harness starts viewers, its microspace `ms/a` holding `notes.md`, and
  /// that file's row. With `tree`, the harness offers `nav-tree` and its tree lists the file
  /// (a click needs the row); without, the sidebar's own list (the file-agent rows).
  private func fileRig(tree: Bool = false) async throws -> (one: MacroWindow, file: AppModel.SidebarFile, scratch: ScratchDir) {
    let scratch = try ScratchDir()
    let root = scratch.url.appendingPathComponent("ms").standardizedFileURL
    try scratch.dir("ms/a")
    try scratch.file("ms/a/notes.md")
    let made = self.made
    model.makeHarness = { root in
      WindowHarness(root: root) { _, deliver in
        let connection = WindowHarnessTests.FakeConnection(deliver: deliver)
        made.value.append(connection)
        return connection
      }
    }
    model.openTestMacrospace(root.path, microspaces: [root.appendingPathComponent("a").path])
    try #require(model.windowHarness).start()
    try #require(made.value.last).feed(
      #"{"type":"hello","protocol":1,"version":"0.9.0","kinds":["agent","mover","terminal","viewer"],"root":"\#(root.path)","client":1\#(tree ? #","features":["nav-tree"]"# : "")}"#
    )
    for _ in 0..<3 { await settle() }
    // The mail mover's start is out from the hello on, and nothing else is offered while a
    // start is out (084757): answer it, as the harness would.
    let connection = try #require(made.value.last)
    let mover = connection.requests.last {
      $0["type"] as? String == "start" && $0["kind"] as? String == "mover"
    }
    if let req = mover?["req"] as? String {
      connection.feed(#"{"type":"started","req":"\#(req)","session":"m1","kind":"mover","location":"."}"#)
      await settle()
    }
    if tree {
      // The file's row comes from maha's tree: a node on `notes.md` under the microspace `a`.
      connection.feed(
        #"{"type":"nav-root","nodes":[{"key":"a","kind":"microspace","label":"a","children":[],"location":"a"}]}"#)
      connection.feed(
        #"{"type":"nav-microspace","location":"a","nodes":[{"key":"file:notes.md","kind":"file","label":"notes.md","children":[],"path":"notes.md"}]}"#)
      await settle()
    }
    let url = root.appendingPathComponent("a/notes.md")
    let file = AppModel.SidebarFile(key: "a/notes.md", name: "notes.md", url: url, opens: true)
    return (model.macroWindow, file, scratch)
  }
}

/// The fake harness connections a rig made.
private final class Made {
  var value: [WindowHarnessTests.FakeConnection] = []
}

/// References the model's hooks append to.
@MainActor private final class Seen {
  var forward: [MacroWindow] = []
  var spawned: [MacroWindow] = []
}
