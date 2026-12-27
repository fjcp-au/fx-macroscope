import AppKit
import Foundation
import MacroHarness
import MacsModel
import MacsShared
import MacsSharedCore
import MacsTerminal
import QuartzCore
import Testing

@testable import fx_macroscope

/// Column 1 as an outline, the Go menu and column 0's places, without a window (macs-3,
/// AppKit 4, item 113358).
@MainActor
struct ListNavigatorModelTests {
  /// A model whose agents are protocol panes that never launch MICA.
  private func model() -> AppModel {
    let model = AppModel(
      factory: ProtocolPaneFactory(),
      launch: { _, microspace, _ in
        LaunchCommand(
          executable: "/nonexistent/fx-microharness", arguments: [], environment: [:],
          currentDirectory: microspace.url ?? URL(fileURLWithPath: "/tmp"))
      },
      validate: { .success($0) })
    model.openMicroSpace(at: URL(fileURLWithPath: "/tmp/list-\(UUID())"))
    // A first launch's Favourites, in settings of their own.
    model.favourites = FavouriteFolders(defaults: UserDefaults(suiteName: "list-\(UUID())")!)
    return model
  }

  private func row(_ id: String, _ depth: Int) -> AppModel.SidebarItem {
    AppModel.SidebarItem(kind: .notes, depth: depth, id: AnyHashable(id))
  }

  // MARK: The tree

  @Test func theFlatRowsNestByDepth() {
    let roots = ListNode.tree([row("a", 0), row("b", 1), row("c", 2), row("d", 1), row("e", 0)])
    #expect(roots.map { $0.item.id } == [AnyHashable("a"), AnyHashable("e")])
    let a = roots[0]
    #expect(a.children.map { $0.item.id } == [AnyHashable("b"), AnyHashable("d")])
    #expect(a.children[0].children.map { $0.item.id } == [AnyHashable("c")])
    #expect(roots[1].children.isEmpty)
  }

  /// A row deeper than the one before it by more than a level still nests under it.
  @Test func aJumpInDepthNestsUnderTheRowAbove() {
    let roots = ListNode.tree([row("a", 0), row("b", 3)])
    #expect(roots.count == 1)
    #expect(roots[0].children.map { $0.item.id } == [AnyHashable("b")])
  }

  // MARK: The columns

  /// Item 135233: Name, then Progress and Last Active; Close, Started By and Mail are gone
  /// (findings 84, 85 and 87), and Workers too (item 111936). Kind comes last (macs-21),
  /// drawn by its own cell. State follows Name (the agent states design, macs-3), drawn by
  /// its own cell too. Working In (item 102545) comes before Last Active, a text cell too.
  /// Progress is a text cell since item 074815: its bar is in Name.
  @Test func nameComesFirstThenStateProgressWorkingInLastActiveAndKind() {
    #expect(ListColumn.allCases == [.name, .state, .progress, .workingIn, .provider, .model, .time, .kind, .role])
    #expect(ListColumn.provider.slot == nil)
    #expect(ListColumn.provider.title == "Provider", "110823")
    #expect(ListColumn.provider.rawValue == "provider")
    #expect(ListColumn.model.slot == nil)
    #expect(ListColumn.model.title == "Model")
    #expect(ListColumn.model.rawValue == "model")
    #expect(ListColumn.workingIn.slot == nil)
    #expect(ListColumn.name.slot == nil)
    #expect(ListColumn.state.slot == nil)
    #expect(ListColumn.state.title == "State")
    #expect(ListColumn.kind.slot == nil)
    #expect(ListColumn.progress.slot == nil)
    #expect(ListColumn.time.slot != nil)
    #expect(Set(ListColumn.allCases.map(\.title)).count == ListColumn.allCases.count)
    #expect(ListColumn.name.width > ListColumn.allCases.dropFirst().map(\.width).max() ?? 0)
  }

  /// Finding 88: the headings say what the columns hold; the saved ids stay. Item 111936:
  /// no Workers column, since an agent's workers are rows beneath it.
  @Test func theHeadingsReadLastActiveAndKindAndKeepTheirIds() {
    #expect(ListColumn(rawValue: "commands") == nil)
    #expect(!ListColumn.allCases.map(\.title).contains("Workers"))
    #expect(ListColumn.time.title == "Last Active", "headings are title style")
    #expect(ListColumn.time.rawValue == "time")
    #expect(ListColumn.kind.title == "Kind")
    #expect(ListColumn.kind.rawValue == "kind")
    #expect(ListColumn.workingIn.title == "Working In")
    #expect(ListColumn.workingIn.rawValue == "workingIn")
  }

  /// Finding 89: every column but Name can be dragged, and nothing is dragged before it.
  @Test func nameStaysFirstAndTheOthersMove() {
    #expect(ListNavigatorController.mayMove(from: 1, to: 3, nameAt: 0))
    #expect(ListNavigatorController.mayMove(from: 3, to: 1, nameAt: 0))
    #expect(!ListNavigatorController.mayMove(from: 0, to: 2, nameAt: 0), "Name itself")
    #expect(!ListNavigatorController.mayMove(from: 2, to: 0, nameAt: 0), "before Name")
  }

  /// Finding 89: each macrospace saves its own columns; a window with none yet saves none.
  @Test func eachMacrospaceSavesItsOwnColumns() throws {
    let fresh = AppModel(factory: FakeSessionPaneFactory(), validate: { .success($0) })
    #expect(ListNavigatorController.columnsName(for: fresh) == nil)
    let model = macrospaceModel()
    let key = try #require(model.macrospace?.settingsKey)
    #expect(ListNavigatorController.columnsName(for: model) == ListNavigatorController.autosaveName + "." + key)
  }

  // MARK: Widths (item 232611)

  /// The list, loaded but in no window: its columns and headings are AppKit's own.
  private func loadedList() -> ListNavigatorController {
    let manager = WindowManager(notifier: nil, factory: FakeSessionPaneFactory(), hosts: HostStore(fileURL: nil))
    manager.validate = { .success($0) }
    let controller = ListNavigatorController(model: manager.makeModel(), manager: manager)
    controller.view.frame = NSRect(x: 0, y: 0, width: 320, height: 400)
    controller.view.layoutSubtreeIfNeeded()
    for column in controller.outline.tableColumns { column.isHidden = false }
    return controller
  }

  private func column(_ list: ListNavigatorController, _ column: ListColumn) throws -> NSTableColumn {
    try #require(list.outline.tableColumn(withIdentifier: NSUserInterfaceItemIdentifier(column.rawValue)))
  }

  /// The keys a list saved under `name` leaves in the defaults: AppKit's, and the State
  /// column's one move (`stateAfterNameKey`).
  private func savedKeys(_ name: String) -> [String] {
    UserDefaults.standard.dictionaryRepresentation().keys.filter {
      ($0.hasPrefix("NSTableView") || $0.hasPrefix(ListNavigatorController.stateAfterNameKey)
        || $0.hasPrefix(ListNavigatorController.providerBeforeModelKey))
        && $0.hasSuffix(" " + name)
    }
  }

  /// macs-3: a list saved with the old State column (item 020920 dropped it; 232958 had
  /// left it last) opens with State back, after Name, every column shown.
  @Test func aListSavedWithTheOldStateColumnOpensWithItAfterName() throws {
    let name = "test.list-columns.\(UUID().uuidString)"
    let defaults = UserDefaults.standard
    func savedKeys() -> [String] { self.savedKeys(name) }
    defer { for key in savedKeys() { defaults.removeObject(forKey: key) } }
    // The old list's columns, State last and showing, saved under the name.
    let old = NSOutlineView()
    for id in ListColumn.allCases.filter({ $0 != .state }).map(\.rawValue) + ["state"] {
      old.addTableColumn(NSTableColumn(identifier: NSUserInterfaceItemIdentifier(id)))
    }
    old.autosaveName = name
    old.autosaveTableColumns = true
    let state = try #require(old.tableColumn(withIdentifier: NSUserInterfaceItemIdentifier("state")))
    state.isHidden = true
    state.isHidden = false
    #expect(!savedKeys().isEmpty)

    let manager = WindowManager(notifier: nil, factory: FakeSessionPaneFactory(), hosts: HostStore(fileURL: nil))
    manager.validate = { .success($0) }
    let list = ListNavigatorController(model: manager.makeModel(), manager: manager, columnsName: name)
    list.view.frame = NSRect(x: 0, y: 0, width: 320, height: 400)
    list.view.layoutSubtreeIfNeeded()
    #expect(list.outline.tableColumns.map(\.identifier.rawValue) == ListColumn.allCases.map(\.rawValue))
    for shown in ListColumn.allCases {
      #expect(try !column(list, shown).isHidden, "\(shown)")
    }
  }

  /// Item 135233: a list saved with the old columns (Close, Started By, Mail), one of
  /// them hidden and Name dragged along, opens with Name first and every column shown.
  @Test func aListSavedWithTheOldColumnsOpensWithNameFirstAndAllShown() throws {
    let name = "test.list-columns.\(UUID().uuidString)"
    let defaults = UserDefaults.standard
    func savedKeys() -> [String] {
      defaults.dictionaryRepresentation().keys.filter { $0.hasPrefix("NSTableView") && $0.hasSuffix(" " + name) }
    }
    defer { for key in savedKeys() { defaults.removeObject(forKey: key) } }
    let old = NSOutlineView()
    for id in ["name", "open", "progress", "commands", "startedBy", "mail", "time"] {
      old.addTableColumn(NSTableColumn(identifier: NSUserInterfaceItemIdentifier(id)))
    }
    old.autosaveName = name
    old.autosaveTableColumns = true
    old.moveColumn(0, toColumn: 3)
    try #require(old.tableColumn(withIdentifier: NSUserInterfaceItemIdentifier("progress"))).isHidden = true
    #expect(!savedKeys().isEmpty)

    let manager = WindowManager(notifier: nil, factory: FakeSessionPaneFactory(), hosts: HostStore(fileURL: nil))
    manager.validate = { .success($0) }
    let list = ListNavigatorController(model: manager.makeModel(), manager: manager, columnsName: name)
    list.view.frame = NSRect(x: 0, y: 0, width: 320, height: 400)
    list.view.layoutSubtreeIfNeeded()
    let ids = list.outline.tableColumns.map(\.identifier.rawValue)
    #expect(ids.first == ListColumn.name.rawValue)
    #expect(Set(ids) == Set(ListColumn.allCases.map(\.rawValue)))
    #expect(list.outline.tableColumns.allSatisfy { !$0.isHidden })
  }

  /// macs-21: a list saved before Kind, its columns dragged into an order of their own,
  /// keeps that order and gets Kind last; State (macs-3) goes after Name, once.
  @Test func aListSavedBeforeKindKeepsItsOrderAndGetsKindLast() throws {
    let name = "test.list-columns.\(UUID().uuidString)"
    let defaults = UserDefaults.standard
    func savedKeys() -> [String] { self.savedKeys(name) }
    defer { for key in savedKeys() { defaults.removeObject(forKey: key) } }
    let old = NSOutlineView()
    for id in ["name", "progress", "commands", "time"] {
      old.addTableColumn(NSTableColumn(identifier: NSUserInterfaceItemIdentifier(id)))
    }
    old.autosaveName = name
    old.autosaveTableColumns = true
    old.moveColumn(3, toColumn: 1)
    #expect(!savedKeys().isEmpty)

    let manager = WindowManager(notifier: nil, factory: FakeSessionPaneFactory(), hosts: HostStore(fileURL: nil))
    manager.validate = { .success($0) }
    let list = ListNavigatorController(model: manager.makeModel(), manager: manager, columnsName: name)
    list.view.frame = NSRect(x: 0, y: 0, width: 320, height: 400)
    list.view.layoutSubtreeIfNeeded()
    let ids = list.outline.tableColumns.map(\.identifier.rawValue)
    #expect(
      ids == ["name", "state", "time", "progress", "workingIn", "provider", "model", "kind", "role"],
      "Workers (commands) is dropped: item 111936")
    #expect(try !column(list, .kind).isHidden)
    #expect(defaults.bool(forKey: ListNavigatorController.stateAfterNameKey + name))
  }

  /// Item 102545: a list saved before Working In keeps its order and gets Working In last,
  /// shown.
  @Test func aListSavedBeforeWorkingInKeepsItsOrderAndGetsItLast() throws {
    let name = "test.list-columns.\(UUID().uuidString)"
    let defaults = UserDefaults.standard
    defer { for key in savedKeys(name) { defaults.removeObject(forKey: key) } }
    let old = NSOutlineView()
    for id in ["name", "state", "progress", "time", "kind"] {
      old.addTableColumn(NSTableColumn(identifier: NSUserInterfaceItemIdentifier(id)))
    }
    old.autosaveName = name
    old.autosaveTableColumns = true
    old.moveColumn(4, toColumn: 2)
    #expect(!savedKeys(name).isEmpty)

    let manager = WindowManager(notifier: nil, factory: FakeSessionPaneFactory(), hosts: HostStore(fileURL: nil))
    manager.validate = { .success($0) }
    let list = ListNavigatorController(model: manager.makeModel(), manager: manager, columnsName: name)
    list.view.frame = NSRect(x: 0, y: 0, width: 320, height: 400)
    list.view.layoutSubtreeIfNeeded()
    let ids = list.outline.tableColumns.map(\.identifier.rawValue)
    #expect(ids == ["name", "state", "kind", "progress", "time", "workingIn", "provider", "model", "role"])
    #expect(try !column(list, .workingIn).isHidden)
  }

  /// Item 133221: a list saved before Role keeps its order and gets Role last, shown.
  @Test func aListSavedBeforeRoleKeepsItsOrderAndGetsRoleLast() throws {
    let name = "test.list-columns.\(UUID().uuidString)"
    let defaults = UserDefaults.standard
    defer { for key in savedKeys(name) { defaults.removeObject(forKey: key) } }
    defaults.set(true, forKey: ListNavigatorController.stateAfterNameKey + name)
    defaults.set(true, forKey: ListNavigatorController.providerBeforeModelKey + name)
    let old = NSOutlineView()
    let saved = ["name", "state", "progress", "workingIn", "provider", "model", "time", "kind"]
    for id in saved {
      old.addTableColumn(NSTableColumn(identifier: NSUserInterfaceItemIdentifier(id)))
    }
    old.autosaveName = name
    old.autosaveTableColumns = true
    old.moveColumn(7, toColumn: 2)
    #expect(!savedKeys(name).isEmpty)

    let manager = WindowManager(notifier: nil, factory: FakeSessionPaneFactory(), hosts: HostStore(fileURL: nil))
    manager.validate = { .success($0) }
    let list = ListNavigatorController(model: manager.makeModel(), manager: manager, columnsName: name)
    list.view.frame = NSRect(x: 0, y: 0, width: 320, height: 400)
    list.view.layoutSubtreeIfNeeded()
    let ids = list.outline.tableColumns.map(\.identifier.rawValue)
    #expect(ids == ["name", "state", "kind", "progress", "workingIn", "provider", "model", "time", "role"], "\(ids)")
    #expect(try !column(list, .role).isHidden)
  }

  /// Item 102545: Working In opens wide enough for a short path, a saved width aside.
  @Test func workingInOpensWideEnoughForAShortPath() {
    let width = ListNavigatorController.openingWidth(of: .workingIn)
    #expect(width >= ListColumn.workingIn.width)
    #expect(width >= ListWorkingInCell.fittingWidth("$/docs/plans/"))
  }

  /// Items 023218 and 110823: Model opens wide enough for a tier and its model, Provider for
  /// the longest provider text, a saved width aside.
  @Test func modelOpensWideEnoughForAModelName() {
    let width = ListNavigatorController.openingWidth(of: .model)
    #expect(width >= ListColumn.model.width)
    #expect(width >= ListModelCell.fittingWidth("large (opus-5-5)"))
    let provider = ListNavigatorController.openingWidth(of: .provider)
    #expect(provider >= ListModelCell.fittingWidth("claude-code (anthropic2)"))
  }

  /// Item 110823: a list saved before Provider gets it just before Model, once.
  @Test func aListSavedBeforeProviderGetsItJustBeforeModel() throws {
    let name = "test.list-columns.\(UUID().uuidString)"
    let defaults = UserDefaults.standard
    defer { for key in savedKeys(name) { defaults.removeObject(forKey: key) } }
    let old = NSOutlineView()
    for id in ["name", "state", "progress", "workingIn", "model", "time", "kind"] {
      old.addTableColumn(NSTableColumn(identifier: NSUserInterfaceItemIdentifier(id)))
    }
    old.autosaveName = name
    old.autosaveTableColumns = true
    old.moveColumn(6, toColumn: 5)
    #expect(!savedKeys(name).isEmpty)

    let manager = WindowManager(notifier: nil, factory: FakeSessionPaneFactory(), hosts: HostStore(fileURL: nil))
    manager.validate = { .success($0) }
    let list = ListNavigatorController(model: manager.makeModel(), manager: manager, columnsName: name)
    list.view.frame = NSRect(x: 0, y: 0, width: 320, height: 400)
    list.view.layoutSubtreeIfNeeded()
    let ids = list.outline.tableColumns.map(\.identifier.rawValue)
    let provider = try #require(ids.firstIndex(of: "provider"))
    #expect(ids[provider + 1] == "model", "\(ids)")
    #expect(defaults.bool(forKey: ListNavigatorController.providerBeforeModelKey + name))
  }

  /// macs-3: State is put after Name once; dragged elsewhere later, it stays there.
  @Test func stateMovesAfterNameOnlyOnce() throws {
    let name = "test.list-columns.\(UUID().uuidString)"
    let defaults = UserDefaults.standard
    defer { for key in savedKeys(name) { defaults.removeObject(forKey: key) } }
    defaults.set(true, forKey: ListNavigatorController.stateAfterNameKey + name)
    let old = NSOutlineView()
    for id in ["name", "progress", "commands", "time", "kind"] {
      old.addTableColumn(NSTableColumn(identifier: NSUserInterfaceItemIdentifier(id)))
    }
    old.autosaveName = name
    old.autosaveTableColumns = true
    old.moveColumn(4, toColumn: 3)
    let manager = WindowManager(notifier: nil, factory: FakeSessionPaneFactory(), hosts: HostStore(fileURL: nil))
    manager.validate = { .success($0) }
    let list = ListNavigatorController(model: manager.makeModel(), manager: manager, columnsName: name)
    list.view.frame = NSRect(x: 0, y: 0, width: 320, height: 400)
    list.view.layoutSubtreeIfNeeded()
    // AppKit appends the columns the saved layout lacks: State, Working In, then Model (macs-39, 023218).
    let ids = list.outline.tableColumns.map(\.identifier.rawValue)
    #expect(ids.first == "name")
    #expect(
      Array(ids.suffix(5)) == ["state", "workingIn", "provider", "model", "role"],
      "already moved once: left where AppKit puts it")
  }

  /// State opens wide enough for its longest words, spinning or not.
  @Test func stateOpensWideEnoughForItsLongestWords() throws {
    let list = loadedList()
    let state = try column(list, .state)
    for words in [
      "Needs approval", "Tool running", "Held (has mail)", "Running", "Compacting",
      "Holding after turn", "AI output",
      "Waiting for your go", "At the cap till 18:00",
    ] {
      #expect(ListRowState.allWords.contains(words), "\(words)")
      #expect(state.width >= ListStateCell.fittingWidth(words), "\(words)")
    }
  }

  /// 114833: Tool running names the oldest open call, with the others counted; only that state
  /// takes the name, and the spin changes nothing.
  @Test func toolRunningNamesTheOpenCall() {
    let now = Date()
    let kick = now.timeIntervalSinceReferenceDate - 1
    let one = OpenCall(tool: "release-gate", call: "c1")
    let more = OpenCall(tool: "release-gate", call: "c1", more: 2)
    #expect(ListRowState(level3: .agent(.waitingOnWorker), kick: nil, openCall: one).words(at: now) == "Tool running: release-gate")
    #expect(ListRowState(level3: .agent(.waitingOnWorker), kick: kick, openCall: more).words(at: now) == "Tool running: release-gate and 2 more")
    #expect(ListRowState(level3: .agent(.waitingOnWorker), kick: nil).words(at: now) == "Tool running")
    #expect(ListRowState(level3: .agent(.waitingOnAI), kick: nil, openCall: one).words(at: now) == "Waiting on AI")
  }

  /// macs-3: the State column's words are the Level 3 name, the agents' or the workers'
  /// table; while the icon spins (until the decay is spent), the output words.
  @Test func theStateWordsAreLevel3AndOutputWhileSpinning() {
    let now = Date()
    let kick = now.timeIntervalSinceReferenceDate - 1
    let ai = ListRowState(level3: .agent(.waitingOnAI), kick: kick)
    #expect(ai.words(at: now) == "AI output")
    #expect(ai.words(at: now.addingTimeInterval(SpinnerPhysics.decaySpan)) == "Waiting on AI")
    #expect(ai.spinEnds == Date(timeIntervalSinceReferenceDate: kick + SpinnerPhysics.decaySpan))
    #expect(ListRowState(level3: .agent(.waitingOnAI), kick: nil).words(at: now) == "Waiting on AI")
    #expect(ListRowState(level3: .agent(.waitingOnWorker), kick: kick).words(at: now) == "Tool running")
    #expect(ListRowState(level3: .shell(.worker(.running)), kick: kick).words(at: now) == "Running")
    #expect(ListRowState(level3: .shell(.worker(.running)), kick: nil).words(at: now) == "Running")
    #expect(ListRowState(level3: .shell(.asleep), kick: kick).words(at: now) == "Asleep")
    #expect(ListRowState(level3: .agent(.idle), kick: kick).words(at: now) == AgentStatus.idle.displayName())
  }

  /// macs-3: a row with no agent or worker has a blank State cell; the cell shows the words
  /// at the time it is given.
  @Test func aRowWithNoAgentHasABlankState() {
    #expect(model().listState(of: .notes) == nil)
    let cell = ListStateCell()
    cell.show(nil)
    #expect(cell.textField?.stringValue == "")
    let now = Date()
    let state = ListRowState(level3: .shell(.worker(.running)), kick: now.timeIntervalSinceReferenceDate)
    cell.show(state, now: now)
    #expect(cell.textField?.stringValue == "Running")
    cell.show(state, now: now.addingTimeInterval(SpinnerPhysics.decaySpan + 1))
    #expect(cell.textField?.stringValue == "Running")
  }

  /// Kind opens wide enough for its longest word, "Microspace".
  @Test func kindOpensWideEnoughForMicrospace() throws {
    let list = loadedList()
    #expect(try column(list, .kind).width >= ListKindCell.fittingWidth("Microspace"))
  }

  /// Review: a fit of Kind takes the longest kind of the rows on screen (here the
  /// macrospace's and its microspaces'), not a fixed width.
  @Test func aFitOfKindTakesTheLongestKindOnScreen() throws {
    let model = macrospaceModel()
    let manager = WindowManager(notifier: nil, factory: FakeSessionPaneFactory(), hosts: HostStore(fileURL: nil))
    let list = ListNavigatorController(model: model, manager: manager)
    list.view.frame = NSRect(x: 0, y: 0, width: 320, height: 400)
    list.view.layoutSubtreeIfNeeded()
    try #require(list.outline.numberOfRows > 0)
    let kind = try column(list, .kind)
    kind.width = 300
    list.fit(kind, all: false)
    #expect(kind.width == list.fittingWidth(of: kind))
    #expect(kind.width < 300)
    let widest = max(ListKindCell.fittingWidth("Macrospace"), ListKindCell.fittingWidth("Microspace"))
    #expect(kind.width >= widest.rounded(.up))
  }

  /// The filler follows the column's width while the columns fit, down to its floor; once a
  /// column was widened past the view, the widths stay and the list scrolls sideways.
  @Test func theFillerTakesTheRoomTheOtherColumnsLeave() {
    func name(_ width: CGFloat, columns: CGFloat, _ old: CGFloat, _ new: CGFloat) -> CGFloat {
      ListNavigatorController.fillerWidth(width, minWidth: 120, columns: columns, clip: (old, new))
    }
    #expect(name(200, columns: 400, 400, 450) == 250, "fitted: grows with the view")
    #expect(name(200, columns: 400, 400, 350) == 150, "fitted: shrinks with it")
    #expect(name(200, columns: 400, 400, 300) == 120, "not below its minimum")
    #expect(name(200, columns: 500, 400, 380) == 200, "widened past the view: kept")
    #expect(name(200, columns: 500, 400, 550) == 250, "a gap at the right is closed")
    #expect(name(200, columns: 380, 400, 400) == 220, "a narrowed column's room goes to Name")
    #expect(name(240, columns: 470, .infinity, 320) == 120, "the first fill fits as far as it can")
  }

  /// 044147: Name keeps the width the human sets through any resize of the list.
  @Test func nameKeepsItsWidthThroughResizes() throws {
    let list = loadedList()
    let name = try column(list, .name)
    list.fillWidth(to: 600)
    name.width = 260
    for width: CGFloat in [700, 450, 900, 320] {
      list.fillWidth(to: width)
      #expect(name.width == 260, "at \(width)")
    }
  }

  /// 044147: a fit of Name keeps the fitted width, and the filler absorbs the change.
  @Test func aFitOfNameKeepsTheFittedWidth() throws {
    let list = loadedList()
    let name = try column(list, .name)
    list.fillWidth(to: 900)
    list.fit(name, all: false)
    #expect(name.width == list.fittingWidth(of: name))
  }

  /// 044147: dragging a column to the end makes it the filler; the old one returns to its fit.
  @Test func movingTheLastColumnChangesTheFiller() throws {
    let list = loadedList()
    let room = fitRoom(list)
    list.fillWidth(to: room)
    let columns = list.outline.tableColumns
    let oldLast = try #require(columns.last)
    let other = try #require(columns.dropFirst(2).first)
    list.outline.moveColumn(list.outline.column(withIdentifier: other.identifier), toColumn: columns.count - 1)
    list.outlineViewColumnDidMove(Notification(name: NSOutlineView.columnDidMoveNotification, object: list.outline))
    #expect(list.outline.tableColumns.last === other)
    #expect(oldLast.width == list.fittingWidth(of: oldLast))
    let used = list.outline.tableColumns.filter { !$0.isHidden }
      .reduce(CGFloat(0)) { $0 + $1.width + list.outline.intercellSpacing.width }
    #expect(abs(used - (room - ListNavigatorController.trailingGutter)) < 1.5)
  }

  /// 044147: moving a middle column leaves a hand-widened last column as it is.
  @Test func movingAMiddleColumnLeavesAWidenedLastColumn() throws {
    let list = loadedList()
    list.fillWidth(to: fitRoom(list))
    let last = try #require(list.outline.tableColumns.last)
    last.width += 60
    let widened = last.width
    list.outline.moveColumn(2, toColumn: 3)
    list.outlineViewColumnDidMove(Notification(name: NSOutlineView.columnDidMoveNotification, object: list.outline))
    #expect(list.outline.tableColumns.last === last)
    #expect(last.width == widened)
  }

  /// A list width that fits every shown column, with 200 pt to spare.
  private func fitRoom(_ list: ListNavigatorController) -> CGFloat {
    list.outline.tableColumns.filter { !$0.isHidden }
      .reduce(CGFloat(200)) { $0 + $1.width + list.outline.intercellSpacing.width }
      + ListNavigatorController.trailingGutter
  }

  /// The human: the last column couldn't be widened. Now nothing squeezes it back, and Name
  /// keeps its width while the list scrolls sideways.
  @Test func theLastColumnCanBeWidened() throws {
    let list = loadedList()
    #expect(list.outline.columnAutoresizingStyle == .noColumnAutoresizing)
    let name = try column(list, .name)
    let last = try #require(list.outline.tableColumns.last)
    list.fillWidth(to: 320)
    let nameWidth = name.width
    let before = last.width
    last.width = before + 60
    list.fillWidth(to: 320)
    list.outline.tile()
    #expect(last.width == before + 60)
    #expect(name.width == nameWidth)
  }

  @Test func aFitTakesTheWidestOfTheHeadingAndTheCells() {
    #expect(ListNavigatorController.fittedWidth(title: 40, cells: [30, 90.2, 60], minWidth: 24) == 91)
    #expect(ListNavigatorController.fittedWidth(title: 40, cells: [], minWidth: 24) == 40)
    #expect(ListNavigatorController.fittedWidth(title: 10, cells: [12], minWidth: 24) == 24)
    let short = ListRowLook(name: "a", symbol: "folder", help: "")
    let long = ListRowLook(name: "a much longer name than that", symbol: "folder", help: "")
    #expect(ListNameCell.fittingWidth(long, offset: 0) > ListNameCell.fittingWidth(short, offset: 0))
    #expect(ListNameCell.fittingWidth(short, offset: 30) == ListNameCell.fittingWidth(short, offset: 0) + 30)
    #expect(ListNameCell.fittingWidth(long, offset: 0) >= ListNameCell.title(long).size().width + 25)
  }

  /// A heading's double-click fits its column; with ⌥, every column; the divider's is the
  /// delegate's, the same widths.
  @Test func aFitSetsAColumnToItsWidestCellAndOptionFitsAll() throws {
    let list = loadedList()
    #expect(list.outline.headerView is ListHeaderView)
    let time = try column(list, .time)
    let progress = try column(list, .progress)
    time.width = 200
    progress.width = 200
    list.fit(time, all: false)
    #expect(time.width == list.fittingWidth(of: time))
    #expect(time.width < 200)
    #expect(progress.width == 200, "only the column clicked")
    time.width = 200
    list.fit(time, all: true)
    #expect(time.width < 200)
    #expect(progress.width == list.fittingWidth(of: progress))
    let index = list.outline.column(withIdentifier: progress.identifier)
    progress.width = 200
    #expect(list.outlineView(list.outline, sizeToFitWidthOfColumn: index) == list.fittingWidth(of: progress))
  }

  /// Last Active opens wide enough for its full words, "59 minutes ago" (the navigation
  /// columns design, step 2).
  @Test func lastActiveOpensWideEnoughForItsWords() throws {
    let list = loadedList()
    let time = try column(list, .time)
    #expect(ListNavigatorController.timeWordsWidth > ListColumn.time.width)
    #expect(time.width >= ListNavigatorController.timeWordsWidth)
  }

  /// Item 003908: a fit of Last Active takes its rows' words, not the opening room, so a
  /// double-click narrows it when nothing on screen needs that room (here no row has a
  /// time, so the heading's width).
  @Test func aFitOfLastActiveTakesItsRowsWords() throws {
    let list = loadedList()
    let time = try column(list, .time)
    let fitted = list.fittingWidth(of: time)
    #expect(fitted < ListNavigatorController.timeWordsWidth)
    #expect(fitted >= time.headerCell.cellSize.width.rounded(.up))
  }

  /// Item 003908: while the columns fit, the last one's divider sits inside the list, a
  /// gutter short of its edge, so a drag or a double-click reaches it; widening the panel
  /// changes only that last column (044147).
  @Test func theLastColumnsDividerSitsInsideTheList() throws {
    let list = loadedList()
    for column in list.outline.tableColumns where column.identifier.rawValue != ListColumn.time.rawValue {
      column.isHidden = column.identifier.rawValue != ListColumn.name.rawValue
    }
    let name = try column(list, .name)
    let time = try column(list, .time)
    let spacing = list.outline.intercellSpacing.width
    let room = fitRoom(list)
    list.fillWidth(to: room)
    let used = name.width + time.width + 2 * spacing
    #expect(abs(used - (room - ListNavigatorController.trailingGutter)) < 1)
    let timeWidth = time.width
    let nameWidth = name.width
    list.fillWidth(to: room + 80)
    #expect(name.width == nameWidth)
    #expect(abs(time.width - (timeWidth + 80)) < 1)
  }

  /// Review: the last column always fills, so while the columns fit, a fit of it (or of
  /// every column) leaves it filling the list rather than a gap at the right.
  @Test func theLastColumnStillFillsAfterAFit() throws {
    let list = loadedList()
    for column in list.outline.tableColumns where column.identifier.rawValue != ListColumn.time.rawValue {
      column.isHidden = column.identifier.rawValue != ListColumn.name.rawValue
    }
    let name = try column(list, .name)
    let time = try column(list, .time)
    let spacing = list.outline.intercellSpacing.width
    let gutter = ListNavigatorController.trailingGutter
    let room = fitRoom(list)
    list.fillWidth(to: room)
    let filling = room - gutter - name.width - 2 * spacing
    #expect(abs(time.width - filling) < 1)
    list.fit(time, all: false)
    #expect(abs(time.width - filling) < 1, "a fit of the last column doesn't narrow it")
    list.fit(name, all: true)
    #expect(abs(time.width - (room - gutter - name.width - 2 * spacing)) < 1, "nor does a fit of every column")
  }

  @Test func aHeadingDoubleClickOnADividerIsLeftToAppKit() {
    let rect = NSRect(x: 100, y: 0, width: 60, height: 24)
    #expect(ListHeaderView.fitsColumn(at: 130, in: rect))
    #expect(!ListHeaderView.fitsColumn(at: 102, in: rect), "the divider at its left")
    #expect(!ListHeaderView.fitsColumn(at: 158, in: rect), "the divider at its right")
  }

  // MARK: The Name cell

  @Test func theNameCellDrawsTheNameAloneAndQuietRowsInSecondary() {
    let look = ListRowLook(name: "docs", symbol: "folder", help: "")
    let title = ListNameCell.title(look)
    #expect(title.string == "docs", "no joined names before it (item 233029)")
    let nameColor = title.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor
    #expect(nameColor == .labelColor)
    var quiet = look
    quiet.isQuiet = true
    let quietColor = ListNameCell.title(quiet).attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor
    #expect(quietColor == .secondaryLabelColor)
  }

  /// Item 232540: a long name in a narrow column stays on one line, cut in the middle.
  @Test func aLongNameStaysOnOneLineCutInTheMiddle() throws {
    let look = ListRowLook(
      name: "a-very-long-folder-name-that-will-not-fit-the-column", symbol: "folder", help: "")
    let title = ListNameCell.title(look)
    for at in [0, title.length - 1] {
      let style = title.attribute(.paragraphStyle, at: at, effectiveRange: nil) as? NSParagraphStyle
      #expect(style?.lineBreakMode == .byTruncatingMiddle, "run at \(at)")
    }
    let cell = ListNameCell()
    cell.frame = NSRect(x: 0, y: 0, width: 80, height: ListNavigatorController.rowHeight)
    cell.show(look, isFolder: true)
    let field = try #require(cell.textField)
    #expect(field.maximumNumberOfLines == 1)
    #expect(field.usesSingleLineMode)
    let oneLine = ListNameCell.title(ListRowLook(name: "a", symbol: "folder", help: "")).size().height
    let height = try #require(field.cell).cellSize(forBounds: NSRect(x: 0, y: 0, width: 55, height: 1000)).height
    #expect(height < oneLine * 1.5, "one line high, not wrapped")
  }

  // MARK: Rows the list doesn't draw

  @Test func theNotesRowIsNamedAndHasNoFileToDrag() {
    let model = model()
    let notes = row("notes", 0)
    #expect(model.listFileURL(of: notes) == nil)
    let look = model.listRowLook(of: notes)
    #expect(look.name == "Notes")
  }

  // MARK: Row icons (item 232958)

  /// Notes goes solid, in the folders' blue; the macrospace's own icon wears its roll-up's
  /// state (the navigation states design).
  @Test func notesIsFilledAndBlueAndTheMacrospaceWearsItsState() throws {
    let model = model()
    let notes = model.listRowLook(of: row("notes", 0))
    #expect(notes.icon == .symbol("doc.text.fill"))
    #expect(notes.tint == .blue && notes.rowIcon == nil)
    let root = model.listRowLook(
      of: AppModel.SidebarItem(kind: .root, depth: 0, id: AnyHashable(MacroSpaceTree.rootKey)))
    // The macrospace's cubes are its roll-up: filled while on, outlined while off.
    let rootState = try #require(root.state)
    #expect(root.icon == .macrospace(rootState.look.filled ? .fill : .outline))
    #expect(root.tint == .tone(rootState.look.tone))
    let image = ListNameCell.icon(root, isFolder: true)
    #expect(image?.isTemplate == true, "tinted as a symbol is")
    #expect(image?.size == NSSize(width: 16, height: 16))
    // Column 0 and Favourites draw it outlined.
    #expect(model.macrospaceIcon == .macrospace(.outline))
  }

  /// A harness shell is its worker state's cog: running while busy, at its prompt otherwise,
  /// unknown before it is reported. The unsandboxed one's cog is the same: its triangle
  /// follows its name (101631; `SlotModelTests`).
  @Test func aHarnessShellIsItsWorkerStatesCog() {
    let busy = HarnessShell(name: "1", busy: true)
    #expect(AppModel.shellIcon(busy) == WorkerStatus.running.look)
    #expect(AppModel.shellIcon(HarnessShell(name: "1")) == WorkerStatus.idle.look)
    #expect(AppModel.shellIcon(nil) == WorkerStatus.unknown.look)
    let running = AppModel.shellIcon(HarnessShell(name: "!", sandboxed: false, busy: true))
    #expect(running == WorkerStatus.running.look && running.badge == nil)
    let ended = AppModel.shellIcon(HarnessShell(name: "!", sandboxed: false, status: .done))
    #expect(ended == WorkerStatus.done.look)
  }

  /// The Name cell draws the icon in the image's place; an outline isn't faded as well, a
  /// quiet solid one is; a symbol row hides the icon again when the cell is reused.
  @Test func theNameCellDrawsTheRowIconInTheImagesPlace() throws {
    let cell = ListNameCell()
    let sparkle = AgentStatus.idle.look()
    let stripe = RowIconHost.listStripe(1)
    cell.show(
      ListRowLook(name: "a", symbol: "sparkles", help: "", rowIcon: sparkle), isFolder: false, row: "a",
      background: stripe)
    #expect(cell.rowIcon.background == stripe, "the palette is flattened over the row's stripe")
    #expect(cell.rowIcon.icon.topSpeed == SpinnerPhysics.fullSpeed)
    #expect(!cell.rowIcon.isHidden)
    #expect(cell.imageView?.isHidden == true)
    #expect(cell.rowIcon.look == sparkle)
    #expect(cell.rowIcon.alphaValue == 1)
    let outline = AgentStatus.inactive.look()
    cell.show(
      ListRowLook(name: "a", symbol: "sparkles", isQuiet: true, help: "", rowIcon: outline),
      isFolder: false, row: "a")
    #expect(cell.rowIcon.look == outline)
    #expect(cell.rowIcon.alphaValue == 1, "an outline is quiet enough")
    cell.show(
      ListRowLook(name: "g", symbol: "sparkles", isQuiet: true, help: "", rowIcon: sparkle),
      isFolder: false, row: "g")
    #expect(cell.rowIcon.alphaValue == 0.5, "a quiet solid icon fades")
    cell.show(ListRowLook(name: "1", symbol: "gearshape", help: "", rowIcon: WorkerStatus.running.look), isFolder: false, row: "s")
    #expect(cell.rowIcon.icon.topSpeed == SpinnerPhysics.shellSpeed, "a shell's cog turns at half speed")
    cell.show(ListRowLook(name: "Notes", symbol: "doc.text.fill", help: "", tint: .blue), isFolder: false)
    #expect(cell.rowIcon.isHidden)
    #expect(cell.imageView?.isHidden == false)
    #expect(cell.imageView?.contentTintColor == RowIconPalette.folderBlue)
    cell.backgroundStyle = .emphasized
    #expect(cell.imageView?.contentTintColor == nil, "selected: white, as a template image")
    #expect(cell.rowIcon.selected)
  }

  /// Tour finding 65: a suite pane's header draws its icon in the tree row's blue.
  @Test func aSuitePanesHeaderIconIsTheRowsBlue() {
    let header = SuitePaneHeaderView(symbol: SidebarSymbols.audit, title: AuditSidebarRow.title)
    #expect(header.iconTint == RowIconPalette.folderBlue)
  }

  // MARK: The marks after the name (item 135233, findings 84 and 87)

  /// The envelopes sit right after the name, not at the cell's edge; a row without marks
  /// hides them again when the cell is reused. No X: a view closes by its tab (084222).
  @Test func theMarksFollowTheName() throws {
    let cell = ListNameCell()
    var look = ListRowLook(name: "plan.md", symbol: "doc", help: "")
    look.marks = ListNameMarks(recipient: .followed, mailWaiting: "Has mail")
    cell.frame = NSRect(x: 0, y: 0, width: 300, height: ListNavigatorController.rowHeight)
    cell.show(look, isFolder: false, row: "f")
    cell.layoutSubtreeIfNeeded()
    let field = try #require(cell.textField)
    #expect(!cell.recipientMark.isHidden && !cell.mailMark.isHidden)
    let nameEnd = field.alignmentRect(forFrame: field.frame).maxX
    let first = cell.recipientMark.convert(cell.recipientMark.bounds, to: cell)
    let last = cell.mailMark.convert(cell.mailMark.bounds, to: cell)
    #expect(abs(first.minX - nameEnd - ListNameCell.markGap) < 1, "right after the name")
    #expect(last.maxX < 200, "not at the cell's edge")
    #expect(cell.recipientMark.toolTip == MailRecipientMark.followed.help)
    #expect(cell.mailMark.toolTip == "Has mail")
    look.marks = ListNameMarks()
    cell.show(look, isFolder: false, row: "g")
    #expect(cell.recipientMark.isHidden && cell.mailMark.isHidden)
  }

  /// The unsandboxed shell's triangle sits right after its name, as an envelope does, in
  /// the caution yellow, also on a selected row (101631).
  @Test func theUnsandboxedTriangleFollowsTheName() throws {
    let cell = ListNameCell()
    var look = ListRowLook(
      name: "unsandboxed", symbol: SidebarSymbols.shell, help: "", rowIcon: WorkerStatus.idle.look)
    look.marks = ListNameMarks(unsandboxed: ListNameMarks.unsandboxedHelp)
    cell.frame = NSRect(x: 0, y: 0, width: 300, height: ListNavigatorController.rowHeight)
    cell.show(look, isFolder: false, row: "!")
    cell.layoutSubtreeIfNeeded()
    let field = try #require(cell.textField)
    #expect(!cell.unsandboxedMark.isHidden)
    #expect(cell.recipientMark.isHidden && cell.mailMark.isHidden)
    let nameEnd = field.alignmentRect(forFrame: field.frame).maxX
    let mark = cell.unsandboxedMark.convert(cell.unsandboxedMark.bounds, to: cell)
    #expect(abs(mark.minX - nameEnd - ListNameCell.markGap) < 1, "right after the name")
    #expect(cell.unsandboxedMark.toolTip == ListNameMarks.unsandboxedHelp)
    #expect(cell.unsandboxedMark.contentTintColor == .systemYellow)
    #expect(cell.rowIcon.look.badge == nil, "nothing on the cog's corner")
    #expect(
      ListNameCell.marksWidth(look.marks) == ListNameCell.markGap + ListNameCell.envelopeWidth)
    look.marks = ListNameMarks()
    cell.show(look, isFolder: false, row: "1")
    #expect(cell.unsandboxedMark.isHidden)
  }

  // MARK: The progress bar in Name, its words in Progress (item 074815)

  private static let progress = HarnessAgentProgress(done: 3, total: 7, label: "tests")

  /// A Name cell of `width`, held as the outline holds it, showing `look`.
  private func nameCell(_ look: ListRowLook, width: CGFloat) -> ListNameCell {
    let cell = ListNameCell()
    cell.frame = NSRect(x: 0, y: 0, width: width, height: ListNavigatorController.rowHeight)
    cell.widthAnchor.constraint(equalToConstant: width).isActive = true
    cell.show(look, isFolder: false, row: "a")
    cell.layoutSubtreeIfNeeded()
    return cell
  }

  /// The bar is the last thing in the cell, after the marks, by the cell's edge while there
  /// is room, so the bars line up down the list; its help gives the words.
  @Test func theProgressBarIsLastInTheNameCellByTheEdge() throws {
    var look = ListRowLook(
      name: "agent", symbol: SidebarSymbols.agent, help: "", rowIcon: AgentStatus.waitingOnAI.look())
    look.marks = ListNameMarks(mailWaiting: "Has mail")
    look.progress = Self.progress
    let cell = nameCell(look, width: 300)
    let bar = cell.progressBar.convert(cell.progressBar.bounds, to: cell)
    let mark = cell.mailMark.convert(cell.mailMark.bounds, to: cell)
    #expect(!cell.progressBar.isHidden)
    #expect(abs(bar.maxX - 298) < 1, "by the edge: \(bar)")
    #expect(abs(bar.width - RowSlot.progress.width) < 1, "whole: \(bar)")
    #expect(mark.maxX < 200, "the marks stay by the name: \(mark)")
    #expect(cell.progressBar.toolTip == Self.progress.help(now: Date()))
  }

  /// Short of room, the name gives way and truncates; the marks and the bar stay whole, the
  /// bar after the marks and by the edge.
  @Test func aNarrowNameCellKeepsItsBarWhole() throws {
    var look = ListRowLook(
      name: String(repeating: "a long name ", count: 10), symbol: SidebarSymbols.agent, help: "",
      rowIcon: AgentStatus.waitingOnAI.look())
    look.marks = ListNameMarks(starred: ListNameMarks.starHelp, mailWaiting: "Has mail")
    look.progress = Self.progress
    let cell = nameCell(look, width: 140)
    let bar = cell.progressBar.convert(cell.progressBar.bounds, to: cell)
    let mark = cell.mailMark.convert(cell.mailMark.bounds, to: cell)
    #expect(abs(bar.maxX - 138) < 1, "by the edge: \(bar)")
    #expect(abs(bar.width - RowSlot.progress.width) < 1, "whole: \(bar)")
    #expect(bar.minX >= mark.maxX + ListNameCell.barGap - 1, "after the marks: \(bar), \(mark)")
    let field = try #require(cell.textField)
    #expect(field.frame.maxX <= mark.minX, "the name gave way: \(field.frame)")
  }

  /// No bar without a fraction (a label alone), nor on a reused cell's next row, nor while
  /// renaming; the fit makes room for it only when it shows.
  @Test func aProgressWithoutAFractionDrawsNoBar() {
    var look = ListRowLook(name: "agent", symbol: SidebarSymbols.agent, help: "")
    look.progress = HarnessAgentProgress(done: 2, label: "reading")
    let cell = nameCell(look, width: 300)
    #expect(cell.progressBar.isHidden, "a label alone")
    let plain = ListNameCell.fittingWidth(look, offset: 0)
    look.progress = Self.progress
    cell.show(look, isFolder: false, row: "a")
    #expect(!cell.progressBar.isHidden)
    #expect(ListNameCell.fittingWidth(look, offset: 0) == plain + ListNameCell.barGap + RowSlot.progress.width)
    cell.beginEditing()
    #expect(cell.progressBar.isHidden, "renaming")
    look.progress = nil
    cell.show(look, isFolder: false, row: "b")
    #expect(cell.progressBar.isHidden, "another row")
  }

  /// The Progress column gives the words: the count and the label, the label alone without
  /// a total, fainter when stale, cut with "…" when narrow; blank for no progress.
  @Test func theProgressColumnGivesTheWords() {
    let cell = ListProgressCell()
    let now = Date()
    cell.show(Self.progress, now: now)
    #expect(cell.textField?.stringValue == "3 of 7 · tests")
    #expect(cell.textField?.textColor == .secondaryLabelColor)
    #expect(cell.toolTip == Self.progress.help(now: now))
    #expect(cell.textField?.lineBreakMode == .byTruncatingTail)
    cell.show(HarnessAgentProgress(done: 2, label: "reading"), now: now)
    #expect(cell.textField?.stringValue == "reading")
    let stale = HarnessAgentProgress(done: 1, total: 4, label: "files", at: now.addingTimeInterval(-3600))
    cell.show(stale, now: now)
    #expect(cell.textField?.textColor == .tertiaryLabelColor, "stale")
    cell.show(nil, now: now)
    #expect(cell.textField?.stringValue == "")
    #expect(cell.toolTip == nil)
  }

  /// Progress opens wide enough for a short count and label; a row with no agent has none.
  @Test func progressOpensWideEnoughForAShortCount() {
    let width = ListNavigatorController.openingWidth(of: .progress)
    #expect(width >= ListColumn.progress.width)
    #expect(width >= ListProgressCell.fittingWidth("10 of 10 · tests"))
    #expect(model().listProgress(of: .notes) == nil)
  }

  /// A file's agent's row shows its live attached agent's progress (103935): the bar in
  /// Name and the words in Progress, as on the agent's own row; none while none is live.
  @Test func aFilesAgentRowShowsItsLiveAgentsProgress() throws {
    let model = model()
    let microspace = try #require(model.store.microspaces.first)
    let place = AppModel.FileAgentPlace(
      fileKey: "plan.md", microspaceID: microspace.id, path: "plan.md", url: nil, viewer: nil,
      conversation: nil)
    #expect(model.listProgress(of: .fileAgent(place)) == nil, "no agent: no progress")
    let id = try #require(model.store.addSession(to: microspace.id, selecting: false)).id
    model.store.recordProgress(id, Self.progress)
    #expect(model.listProgress(of: .fileAgent(place)) == nil, "not attached to the file")
    model.store.recordAttachedFile(id, path: "plan.md")
    #expect(model.listProgress(of: .fileAgent(place)) == Self.progress)
    #expect(model.rowLook(of: .fileAgent(place)).progress == Self.progress)
  }

  /// The rows are 24 points since 1 Dec (item 20261201002827): a cell of that height keeps
  /// its icons and name centred.
  @Test func aRowIs24PointsWithItsIconsAndNameCentred() throws {
    #expect(ListNavigatorController.rowHeight == 24)
    let cell = ListNameCell()
    let look = ListRowLook(
      name: "Agent", symbol: SidebarSymbols.agent, help: "", rowIcon: AgentStatus.waitingOnAI.look())
    cell.frame = NSRect(x: 0, y: 0, width: 200, height: ListNavigatorController.rowHeight)
    cell.show(look, isFolder: false, row: "f")
    cell.layoutSubtreeIfNeeded()
    let middle = cell.bounds.midY
    let field = try #require(cell.textField)
    let image = try #require(cell.imageView)
    #expect(abs(field.frame.midY - middle) < 1, "the name: \(field.frame)")
    // A symbol's view is taller than its 16 points (it leaves room for the glyph's
    // overhang); layout centres its alignment rect, so that is what is measured.
    let icon = image.alignmentRect(forFrame: image.frame)
    #expect(abs(icon.midY - middle) < 0.5, "the icon: \(icon), its view \(image.frame)")
    #expect(abs(cell.rowIcon.frame.midY - middle) < 0.5, "the agent: \(cell.rowIcon.frame)")
  }

  /// A long name gives way to the marks: it truncates, and the envelope stays whole by the
  /// edge.
  @Test func aLongNameTruncatesBeforeTheMarks() throws {
    let cell = ListNameCell()
    var look = ListRowLook(name: String(repeating: "a long name ", count: 20), symbol: "doc", help: "")
    look.marks = ListNameMarks(mailWaiting: "Has mail")
    cell.frame = NSRect(x: 0, y: 0, width: 200, height: ListNavigatorController.rowHeight)
    cell.show(look, isFolder: false, row: "f")
    cell.layoutSubtreeIfNeeded()
    // A 1x screen (outside the sandbox) rounds to whole points, hence the 1-point tolerance.
    let mark = cell.mailMark
    let envelope = try #require(mark.superview).convert(mark.frame, to: cell)
    #expect(abs(envelope.maxX - 198) < 1, "the envelope: \(envelope)")
    #expect(abs(envelope.width - ListNameCell.envelopeWidth) < 1, "the envelope: \(envelope)")
  }

  /// A rename runs the name to the edge, the marks hidden until the next show. The cell's
  /// width is held, as the outline's window holds it: with nothing holding it, the name's
  /// hugging would narrow the cell itself.
  @Test func aRenameHidesTheMarks() throws {
    let cell = ListNameCell()
    var look = ListRowLook(name: "plan.md", symbol: "doc", help: "")
    look.marks = ListNameMarks(recipient: .nominated)
    cell.frame = NSRect(x: 0, y: 0, width: 200, height: ListNavigatorController.rowHeight)
    cell.widthAnchor.constraint(equalToConstant: 200).isActive = true
    cell.show(look, isFolder: false, row: "f")
    cell.beginEditing()
    cell.layoutSubtreeIfNeeded()
    let field = try #require(cell.textField)
    #expect(abs(field.alignmentRect(forFrame: field.frame).maxX - 198) < 0.5, "to the edge: \(field.frame) in \(cell.frame)")
    #expect(cell.recipientMark.superview?.isHidden == true)
  }

  /// The fit makes room for the marks: a gap and each mark's width.
  @Test func theFitMakesRoomForTheMarks() {
    let plain = ListRowLook(name: "plan.md", symbol: "doc", help: "")
    var marked = plain
    marked.marks = ListNameMarks(recipient: .followed, mailWaiting: "Has mail")
    let all = 2 * ListNameCell.markGap + 2 * ListNameCell.envelopeWidth
    #expect(ListNameCell.marksWidth(marked.marks) == all)
    #expect(ListNameCell.marksWidth(ListNameMarks()) == 0)
    #expect(ListNameCell.fittingWidth(marked, offset: 0) == ListNameCell.fittingWidth(plain, offset: 0) + all)
  }

  /// An agent's row: the recipient's envelope and its waiting mail.
  @Test func anAgentsRowShowsItsEnvelopes() throws {
    let model = model()
    let microspace = try #require(model.store.microspaces.first)
    let id = try #require(model.store.addSession(to: microspace.id, selecting: false)).id
    let conversation = "2026-11-29-120000+1100-x"
    model.store.recordConversation(id, conversation: conversation, stamp: "2026-11-29-120000+1100")
    #expect(model.rowLook(of: .session(id)).marks.isEmpty)
    model.reportedRecipients[microspace.id] = "2026-11-29-120000+1100"
    model.mail.stages[MailAlerts.Key(microspace: microspace.id, target: .conversation(conversation))] = .ended(id)
    let marks = model.rowLook(of: .session(id)).marks
    #expect(marks.recipient == .followed)
    #expect(marks.mailWaiting == ListNameMarks.sessionMailHelp)
    #expect(marks.count == 2)
  }

  /// Bug 230508: a starred agent's row carries the star (the AppKit list had lost it), and
  /// its favourite stays a plain link, the name alone (the human, 5 Dec).
  @Test func aStarredAgentsRowShowsTheStarAndItsFavouriteDoesNot() throws {
    let model = model()
    let microspace = try #require(model.store.microspaces.first)
    let id = try #require(model.store.addSession(to: microspace.id, selecting: false)).id
    model.store.recordConversation(
      id, conversation: "2026-12-05-080000+0800-lead", stamp: "2026-12-05-080000+0800")
    #expect(model.rowLook(of: .session(id)).marks.starred == nil, "not starred: no star")
    model.store.recordStarred(id, true)
    let marks = model.rowLook(of: .session(id)).marks
    #expect(marks.starred == ListNameMarks.starHelp)
    #expect(marks.count == 1)
    model.favourites.add(try #require(model.agentFavouriteEntry(id)))
    let row = try #require(
      model.windowFavouriteRows.first { if case .agent = $0.kind { true } else { false } })
    let title = try #require(model.store.session(id)).title
    #expect(row.kind == .agent(name: title, session: id), "the name alone: no star")
  }

  /// The star is the last of the marks (item 104831; first until then), after the cup and
  /// the envelopes, in yellow; a row without it hides it again when the cell is reused.
  @Test func theStarComesLastAmongTheMarks() throws {
    let cell = ListNameCell()
    var look = ListRowLook(name: "leadarch", symbol: SidebarSymbols.agent, help: "")
    look.marks = ListNameMarks(
      starred: ListNameMarks.starHelp, staysAwake: ListNameMarks.staysAwakeHelp, mailWaiting: "Has mail")
    cell.frame = NSRect(x: 0, y: 0, width: 300, height: ListNavigatorController.rowHeight)
    cell.show(look, isFolder: false, row: "s")
    cell.layoutSubtreeIfNeeded()
    let field = try #require(cell.textField)
    #expect(!cell.starMark.isHidden)
    let nameEnd = field.alignmentRect(forFrame: field.frame).maxX
    let star = cell.starMark.convert(cell.starMark.bounds, to: cell)
    let cup = cell.staysAwakeMark.convert(cell.staysAwakeMark.bounds, to: cell)
    let mail = cell.mailMark.convert(cell.mailMark.bounds, to: cell)
    #expect(abs(cup.minX - nameEnd - ListNameCell.markGap) < 1, "the cup right after the name")
    #expect(star.minX >= cup.maxX, "after the cup")
    #expect(star.minX >= mail.maxX, "after the envelope")
    #expect(cell.starMark.toolTip == ListNameMarks.starHelp)
    #expect(cell.starMark.contentTintColor == .systemYellow)
    look.marks = ListNameMarks()
    cell.show(look, isFolder: false, row: "t")
    #expect(cell.starMark.isHidden)
  }

  /// Item 013528: an agent set to stay awake carries a small cup after its name, "Stays
  /// awake" its tooltip, whether it runs (its summary, through the pane) or not (the listing).
  @Test func anAgentThatStaysAwakeShowsTheCup() throws {
    let model = model()
    let microspace = try #require(model.store.microspaces.first)
    let id = try #require(model.store.addSession(to: microspace.id, selecting: false)).id
    model.store.recordConversation(
      id, conversation: "2026-12-05-080000+0800-lead", stamp: "2026-12-05-080000+0800")
    #expect(model.rowLook(of: .session(id)).marks.staysAwake == nil, "not set: no cup")
    model.store.recordStaysAwake(id, true)
    let marks = model.rowLook(of: .session(id)).marks
    #expect(marks.staysAwake == ListNameMarks.staysAwakeHelp)
    #expect(marks.staysAwake == "Stays awake")
    #expect(marks.count == 1)
    #expect(SessionRowPresentation(try #require(model.store.session(id))).staysAwake)
    model.store.recordStaysAwake(id, false)
    #expect(model.rowLook(of: .session(id)).marks.staysAwake == nil, "turned off: gone")
  }

  /// The pane tells the row what its summary says, once per change.
  @Test func thePaneTellsTheRowWhetherItsAgentStaysAwake() {
    let pane = ProtocolPane()
    var told: [Bool] = []
    pane.onEvent = { if case .staysAwake(let stays) = $0 { told.append(stays) } }
    pane.receive(.stayAwake(stays: true, can: true))
    pane.receive(.stayAwake(stays: false, can: true))
    #expect(told == [true, false])
  }

  /// The cup comes before the envelopes and the star (item 104831: the star is last; it
  /// came after the star until then), quiet; a reused cell hides it.
  @Test func theCupComesBeforeTheEnvelopesAndTheStar() throws {
    let cell = ListNameCell()
    var look = ListRowLook(name: "leadarch", symbol: SidebarSymbols.agent, help: "")
    look.marks = ListNameMarks(
      starred: ListNameMarks.starHelp, staysAwake: ListNameMarks.staysAwakeHelp,
      mailWaiting: "Has mail")
    cell.frame = NSRect(x: 0, y: 0, width: 300, height: ListNavigatorController.rowHeight)
    cell.show(look, isFolder: false, row: "s")
    cell.layoutSubtreeIfNeeded()
    #expect(!cell.staysAwakeMark.isHidden)
    let star = cell.starMark.convert(cell.starMark.bounds, to: cell)
    let cup = cell.staysAwakeMark.convert(cell.staysAwakeMark.bounds, to: cell)
    let mail = cell.mailMark.convert(cell.mailMark.bounds, to: cell)
    #expect(cup.maxX <= mail.minX, "before the envelope")
    #expect(cup.maxX <= star.minX, "before the star")
    #expect(cell.staysAwakeMark.toolTip == "Stays awake")
    #expect(cell.staysAwakeMark.contentTintColor == .secondaryLabelColor)
    look.marks = ListNameMarks()
    cell.show(look, isFolder: false, row: "t")
    #expect(cell.staysAwakeMark.isHidden)
  }

  // MARK: Keys

  /// ⌘→ and ⌘← as the plain keys, ⌥ and ⌥⌘ every level (review of macs-3, item 5).
  @Test func commandArrowsAreThePlainKeysAndOptionEveryLevel() {
    func key(_ code: UInt16, _ flags: NSEvent.ModifierFlags) -> String? {
      ListNavigatorController.arrowKey(code, flags).map { "\($0.0)\($0.deep ? "+deep" : "")" }
    }
    #expect(key(124, []) == "right")
    #expect(key(123, .command) == "left")
    #expect(key(124, .command) == "right")
    #expect(key(124, .option) == "right+deep")
    #expect(key(123, [.option, .command]) == "left+deep")
    #expect(key(124, [.command, .numericPad, .function]) == "right", "arrow keys carry these")
    #expect(key(124, .shift) == nil)
    #expect(key(123, .control) == nil)
    #expect(key(125, .command) == nil, "⌘↓ is not an arrow here")
  }

  /// Type-select reaches the list: a wrong delegate signature once left it never called.
  @Test func theListAnswersTypeSelect() {
    #expect(
      ListNavigatorController.instancesRespond(
        to: #selector(NSOutlineViewDelegate.outlineView(_:typeSelectStringFor:item:))))
  }

  /// Review of macs-3, item 7: the list ends a stale multiple selection through the model,
  /// after its tracked pass, not by writing in it.
  @Test func aMultipleSelectionWhoseFirstRowLeftEnds() {
    let model = model()
    model.macroWindow.multiSelection = MultiSelection(ids: ["a", "b"], primary: "a")
    #expect(model.sidebarSelection != AnyHashable("a"))
    #expect(model.dropStaleMultiSelection())
    #expect(model.macroWindow.multiSelection == nil)
    #expect(!model.dropStaleMultiSelection(), "nothing left to end")
  }

  // MARK: Right-click menus (item 135231)

  /// Finding 94: a right-click acts on the clicked row, or on the selection the row is in,
  /// and never changes the selection.
  @Test func aRightClickActsOnTheClickedRowOrTheSelectionItIsIn() {
    let row: (Int) -> Int? = { (0..<5).contains($0) ? $0 : nil }
    #expect(ListNavigatorController.menuRows(clicked: 2, selected: [1, 2, 3], row: row) == [1, 2, 3])
    #expect(ListNavigatorController.menuRows(clicked: 4, selected: [1, 2], row: row) == [4])
    #expect(ListNavigatorController.menuRows(clicked: 0, selected: [], row: row) == [0])
    #expect(ListNavigatorController.menuRows(clicked: -1, selected: [1], row: row).isEmpty, "no row clicked")
    #expect(ListNavigatorController.menuRows(clicked: 9, selected: [], row: row).isEmpty, "no such row")
  }

  /// Finding 100: each path bar name (and its badge) has a right-click menu, filled for that
  /// name as it opens.
  @Test func aPathBarNameHasItsOwnRightClickMenu() throws {
    var filled: [AnyHashable] = []
    let bar = ListPathBar { _ in }
    bar.fillMenu = { part, menu in
      filled.append(part.key)
      menu.addItem(withTitle: "for \(part.name)", action: nil, keyEquivalent: "")
    }
    let look = { (name: String) in ListRowLook(name: name, symbol: "folder", help: "") }
    bar.items = [
      ListPathItem(key: "root", look: look("fx-agents"), isFolder: true, needsYou: 2),
      ListPathItem(key: "a", look: look("a"), isFolder: true, isListed: true),
    ]
    let menu = try #require(bar.menu(at: 1))
    #expect(!menu.autoenablesItems, "a greyed item stays greyed")
    menu.addItem(withTitle: "stale", action: nil, keyEquivalent: "")
    menu.delegate?.menuNeedsUpdate?(menu)
    #expect(menu.items.map(\.title) == ["for a"], "refilled as it opens")
    #expect(filled == [AnyHashable("a")])
    let first = try #require(bar.menu(at: 0))
    first.delegate?.menuNeedsUpdate?(first)
    #expect(first.items.map(\.title) == ["for fx-agents"])
    #expect(bar.menu(at: 2) == nil)
  }

  // MARK: The Go menu and column 0

  private func pacing(speed: String, policy: String = "finish") -> Pacing {
    let json = #"{"policy":"\#(policy)","speed":"\#(speed)","slots":6,"in_use":4,"windows":[]}"#
    let object = try? JSONSerialization.jsonObject(with: Data(json.utf8))
    return Pacing(object: object as? [String: Any] ?? [:])
  }

  /// The Pacer's mark per state, from the typed figures, not the row's words (review of
  /// macs-3, item 8; the design: green, yellow, orange, grey).
  @Test func thePacerMarkFollowsTheTypedState() {
    #expect(PacerMark(pacing(speed: "on-course")) == .onCourse)
    #expect(PacerMark(pacing(speed: "maximum")) == .onCourse)
    #expect(PacerMark(pacing(speed: "slowing")) == .slowing)
    #expect(PacerMark(pacing(speed: "stopped")) == .stopped)
    #expect(PacerMark(pacing(speed: "stopped", policy: "off")) == .stopped, "a stop wins over Off")
    #expect(PacerMark(pacing(speed: "on-course", policy: "off")) == .off)
    #expect(PacerMark(pacing(speed: "warp")) == .off, "a speed this build doesn't know")
    #expect(PacerMark(nil) == .off, "no figures yet")
    #expect(Set([PacerMark.onCourse, .slowing, .stopped, .off].map(\.symbol)).count == 4)
  }

  /// The Go menu holds Back and Forward alone, no places (the tour's finding 42; no Show at
  /// Home since macs-55; no Enclosing Folder or Go to Folder… since macs-12); the tabs went
  /// to the Window menu (umacs-4).
  @Test func theGoMenuHoldsBackAndForward() {
    let owner = ViewMenuOwner(
      manager: WindowManager(
        notifier: nil, factory: FakeSessionPaneFactory(), hosts: HostStore(fileURL: nil)))
    #expect(owner.goMenu.title == "Go")
    #expect(owner.goMenu.items.map(\.title) == [ViewMenuOwner.backTitle, ViewMenuOwner.forwardTitle])
    #expect(owner.windowTabItems.map(\.title) == ["Show Next Tab", "Show Previous Tab"])
    #expect(owner.windowTabItems.allSatisfy { $0.target === owner })
    // No window is key: nothing to go to, so every item is greyed, never hidden.
    #expect((owner.goMenu.items + owner.windowTabItems).allSatisfy { !owner.validateMenuItem($0) })
  }

  @Test func goingToTheMacrospaceMakesItTheRoot() {
    let model = model()
    #expect(model.canGo(.macrospace))
    model.applyListRoot("elsewhere")
    model.goTo(.macrospace)
    #expect(model.macroWindow.listRoot == MacroSpaceTree.rootKey)
    #expect(FavouritesColumnView.highlighted(model) == FavouritesColumnView.tag(.macrospace))
  }

  @Test func choosingTheMacrospaceRowGoesThere() {
    let model = model()
    model.applyListRoot("elsewhere")
    FavouritesColumnView.choose(FavouritesColumnView.tag(.macrospace), in: model)
    #expect(model.macroWindow.listRoot == MacroSpaceTree.rootKey)
  }

  /// A favourite that isn't in the window's list is never made the root.
  @Test func choosingAnUnknownFavouriteDoesNothing() {
    let model = model()
    FavouritesColumnView.choose("favourite:/nowhere", in: model)
    #expect(model.macroWindow.listRoot == MacroSpaceTree.rootKey)
  }

  /// Column 0 lists only the entries, in their order, and only the places the window has.
  @Test func columnZeroListsTheEntriesInOrder() {
    let model = model()
    let places = model.windowFavouriteRows.compactMap { row -> AppModel.GoPlace? in
      if case .place(let place) = row.kind { place } else { nil }
    }
    #expect(
      places == [AppModel.GoPlace.macrospace, .macromail, .pacer, .audit, .providers, .resuming].filter(model.canGo))
    model.favourites.remove(AppModel.GoPlace.macrospace.favouriteEntry)
    #expect(!model.windowFavouriteRows.contains { $0.kind == .place(.macrospace) })
    #expect(FavouritesColumnView.highlighted(model) == nil, "a removed macrospace row isn't highlighted")
    #expect(AppModel.GoPlace.resuming.favouriteEntry == "place:resuming", "Resuming is an ordinary favourite")
  }

  /// Add to Favourites takes the macrospace (the root's row, or File with nothing selected),
  /// Macromail, the Pacer and the Audit trail, as well as folders.
  @Test func addToFavouritesTakesTheSuitesPlaces() {
    let model = model()
    #expect(model.favouriteEntry(for: .root) == "place:macrospace")
    #expect(model.favouriteEntry(for: .macromail) == "place:macromail")
    #expect(model.favouriteEntry(for: .pacer) == "place:pacer")
    #expect(model.favouriteEntry(for: .audit) == "place:audit")
    #expect(model.favouriteEntry(for: .notes) == nil)
    #expect(model.selectedFavouriteEntry == "place:macrospace", "nothing selected: the root")
    #expect(model.favouriteTitle("place:macrospace") == NavbarView.removeFavouriteTitle)
    model.toggleFavourite(entry: "place:macrospace")
    #expect(model.favouriteTitle("place:macrospace") == NavbarView.addFavouriteTitle)
  }

  /// An agent's favourite is its microspace's folder and its stamp; a click selects it.
  @Test func anAgentsFavouriteSelectsIt() throws {
    let model = model()
    let microspace = try #require(model.store.microspaces.first)
    let id = try #require(model.store.addSession(to: microspace.id, selecting: false)).id
    model.store.recordConversation(id, conversation: "2026-11-29-120000+1100-x", stamp: "2026-11-29-120000+1100")
    let session = try #require(model.store.session(id))
    let stamp = try #require(session.stamp)
    let entry = try #require(model.agentFavouriteEntry(id))
    #expect(entry == FavouriteFolders.entry(agentIn: microspace.url!, stamp: stamp))
    #expect(model.favouriteEntry(for: .session(id)) == entry)
    model.favourites.add(entry)
    let row = try #require(model.windowFavouriteRows.last)
    #expect(row.kind == .agent(name: session.title, session: id))
    model.select(nil)
    FavouritesColumnView.choose(FavouritesColumnView.tag(row), in: model)
    #expect(model.store.selectedSessionID == id)
  }

  /// Item 124253 (tour finding 103): Resuming is an ordinary favourite: there by default,
  /// removed from Favourites, and added back from column 1's Resuming row, which stays.
  @Test func resumingIsRemovedAndAddedBackFromColumnOne() throws {
    let model = macrospaceModel()
    let entry = AppModel.GoPlace.resuming.favouriteEntry
    #expect(model.windowFavouriteRows.contains { $0.kind == .place(.resuming) })
    model.favourites.remove(entry)
    #expect(!model.windowFavouriteRows.contains { $0.kind == .place(.resuming) })
    let row = try #require(
      model.listItems.first { if case .resuming = $0.kind { true } else { false } }, "column 1 keeps its row")
    let manager = WindowManager(notifier: nil, factory: FakeSessionPaneFactory(), hosts: HostStore(fileURL: nil))
    let list = ListNavigatorController(model: model, manager: manager)
    let menu = NSMenu()
    list.fillRowMenu(menu, rows: [row], canRename: false)
    let add = try #require(menu.items.firstIndex { $0.title == NavbarView.addFavouriteTitle })
    // Sent straight to its target: `performActionForItem` goes through `NSApp`, which is
    // nil until some other test has made the shared application.
    let item = menu.items[add]
    _ = (item.target as AnyObject?)?.perform(item.action, with: item)
    #expect(model.windowFavouriteRows.contains { $0.kind == .place(.resuming) })
    #expect(model.listItems.contains { if case .resuming = $0.kind { true } else { false } })
  }

  // MARK: The macrospace as column 1's root row (backlog 20261129233505)

  /// A macrospace window with two microspaces, and a first launch's Favourites.
  private func macrospaceModel() -> AppModel {
    let model = AppModel(factory: FakeSessionPaneFactory(), validate: { .success($0) })
    let root = "/tmp/list-root-row-ms"
    model.openTestMacrospace(
      root, microspaces: [root + "/group/a", root + "/c"], collapsedWrites: CollapsedWrites())
    model.favourites = FavouriteFolders(defaults: UserDefaults(suiteName: "list-\(UUID())")!)
    return model
  }

  /// Every favourite of column 0 has its row in column 1: the macrospace, the suite's
  /// places, the folders and the agents (until 30 Nov the macrospace, Macromail, the Pacer,
  /// the Audit trail and Providers had none).
  @Test func everyFavouriteHasItsRowInColumnOne() throws {
    let model = macrospaceModel()
    let microspace = try #require(model.store.microspaces.first)
    let id = try #require(model.newSession(in: microspace.id))
    model.store.recordConversation(id, conversation: "2026-11-29-120000+1100-x", stamp: "2026-11-29-120000+1100")
    model.store.markStarting(id)
    model.select(nil)
    model.favourites.add(try #require(model.agentFavouriteEntry(id)))
    let favourites = model.windowFavouriteRows.map(\.entry)
    #expect(favourites.contains(AppModel.GoPlace.macrospace.favouriteEntry))
    #expect(favourites.contains(AppModel.GoPlace.providers.favouriteEntry))
    #expect(favourites.contains(AppModel.GoPlace.resuming.favouriteEntry))
    let listed = Set(model.listItems.compactMap { model.favouriteEntry(for: $0.kind) })
    for entry in favourites {
      #expect(listed.contains(entry), "\(entry) has a row in column 1")
    }
  }

  /// Item 003115 (fx-agents-arch's navigation rows design): each favourite shows the
  /// navigation's icon, still: an agent the idle sparkle, a microspace the cube, a folder
  /// Finder's icon; a place keeps its own symbol.
  @Test func eachFavouriteShowsTheNavigationsIcon() throws {
    let model = macrospaceModel()
    let microspace = try #require(model.store.microspaces.first)
    let microspaceURL = try #require(microspace.url)
    let id = try #require(model.newSession(in: microspace.id))
    model.store.recordConversation(id, conversation: "2026-11-29-120000+1100-x", stamp: "2026-11-29-120000+1100")
    let folder = URL(fileURLWithPath: "/tmp/list-root-row-ms/group", isDirectory: true)
    let agentEntry = try #require(model.agentFavouriteEntry(id))
    model.favourites.add(microspaceURL)
    model.favourites.add(folder)
    model.favourites.add(agentEntry)
    let rows = model.windowFavouriteRows
    func icon(_ entry: String) -> AppModel.FavouriteRow.Icon?? { rows.first { $0.entry == entry }.map(\.icon) }
    #expect(icon(FavouriteFolders.entry(microspaceURL)) == .microspace)
    let folderIcon = try #require(icon(FavouriteFolders.entry(folder)) ?? nil)
    guard case .finder(let url, let isFolder) = folderIcon else {
      Issue.record("a folder shows Finder's icon, not \(folderIcon)")
      return
    }
    #expect(url.path == folder.path)
    #expect(isFolder, "a folder's icon, not a file's")
    #expect(icon(agentEntry) == .agent)
    #expect(icon(AppModel.GoPlace.macrospace.favouriteEntry) == .some(nil), "a place keeps its own")
    // A guard on the constant: the agent's look must stay the idle tone, whatever its state.
    #expect(FavouritesColumnView.agentLook == AgentStatus.idle.look(), "guard: the idle tone")
  }

  /// Backlog 20261130124538: at the macrospace, the rows every macrospace shares (the Pacer,
  /// the Audit trail, Providers, MCP Servers, Location) are under the top Services group at
  /// the root's depth, as its peer; the root's own (Macromail, Resuming) are under its own
  /// group, a child of the root (the services groups design). Each group lists last among
  /// the rows beside it (item 230657), and its services by name (item 131403).
  @Test func theSharedRowsAreTheRootsPeersAndItsOwnItsChildren() throws {
    let model = macrospaceModel()
    let shared: [UUID] = [
      AppModel.pacerRowID, AppModel.auditRowID, AppModel.providersRowID, AppModel.mcpServersRowID,
      AppModel.locationRowID,
    ]
    let top = AnyHashable(ServicesGroupID(scope: .top))
    let group = AnyHashable(ServicesGroupID(scope: .macrospace))
    let rootID = AnyHashable(MacroSpaceTree.rootKey)
    func order(_ node: ListNode) -> (name: String, key: String) {
      (model.rowLook(of: node.item.kind).name, AppModel.orderKey(node.item.id))
    }
    func inOrder(_ nodes: [ListNode]) -> Bool {
      zip(nodes, nodes.dropFirst()).allSatisfy { NavOrder.compare(order($0), order($1)) }
    }
    // The outline nests them so: the top group and the root are top-level, the shared rows
    // under the group, the root's group under the root and its own rows under that.
    let tree = ListNode.tree(model.listItems)
    #expect(tree.map(\.item.id) == [rootID, top], "the root, then the top group")
    let services = try #require(tree.first { $0.item.id == top })
    #expect(Set(services.children.map(\.item.id)) == Set(shared.map { AnyHashable($0) }))
    #expect(inOrder(services.children), "its services by name")
    let root = try #require(tree.first { $0.item.id == rootID })
    #expect(root.item.isExpanded)
    let index = try #require(root.children.firstIndex { $0.item.id == group })
    #expect(index == root.children.count - 1, "the root's group after its folders")
    #expect(
      root.children[index].children.map(\.item.id)
        == [AppModel.defaultProviderRowID, AppModel.macromailRowID, AppModel.resumingRowID]
        .map { AnyHashable($0) },
      "in the root's group, Default Provider by name first; no Harness workers (item 111725)")
  }

  /// A collapsed root hides its own rows, never the shared ones beside it.
  @Test func aCollapsedRootKeepsTheSharedRows() {
    let model = macrospaceModel()
    model.setExpanded(MacroSpaceTree.rootKey, false)
    let kinds = model.listItems.map { item -> String in
      switch item.kind {
      case .services: "services"
      case .pacer: "pacer"
      case .audit: "audit"
      case .providers: "providers"
      case .mcpServers: "mcpServers"
      case .location: "location"
      case .root: "root"
      default: "other"
      }
    }
    #expect(
      kinds.sorted() == ["audit", "location", "mcpServers", "pacer", "providers", "root", "services"])
  }

  /// Selecting a shared row leaves a collapsed root collapsed; Resuming, under it, opens it.
  @Test func onlyTheRootsOwnRowsOpenIt() {
    let model = macrospaceModel()
    model.setExpanded(MacroSpaceTree.rootKey, false)
    model.selectPacer()
    model.selectLocation()
    #expect(!model.isExpanded(MacroSpaceTree.rootKey), "a peer of the root")
    model.selectResuming()
    #expect(model.isExpanded(MacroSpaceTree.rootKey), "the root's child")
  }

  /// Tour finding 51: a click on the macrospace's favourite does what a click on its row in
  /// column 1 does: the macrospace is the root, its row is selected and highlighted.
  @Test func choosingTheMacrospaceFavouriteSelectsTheRootRow() {
    let model = macrospaceModel()
    model.applyListRoot("c")
    FavouritesColumnView.choose(FavouritesColumnView.tag(.macrospace), in: model)
    #expect(model.macroWindow.listRoot == MacroSpaceTree.rootKey)
    #expect(model.macroWindow.selectedTreeKey == MacroSpaceTree.rootKey)
    #expect(FavouritesColumnView.highlighted(model) == FavouritesColumnView.tag(.macrospace))
  }

  // MARK: Every place always listed (tour findings 14, 49 and 50)

  /// The suite's rows never come and go: the Pacer, the Audit trail, Providers, Location and
  /// Resuming are listed whatever the window has.
  @Test func theSuitesRowsAreAlwaysListed() {
    let model = macrospaceModel()
    let rows = model.sharedRows(depth: 0).map(\.id)
    #expect(rows.first == AnyHashable(ServicesGroupID(scope: .top)))
    #expect(
      Set(rows.dropFirst())
        == Set(
          [
            AppModel.pacerRowID, AppModel.auditRowID, AppModel.providersRowID,
            AppModel.mcpServersRowID, AppModel.locationRowID,
          ].map { AnyHashable($0) }))
    #expect(
      model.macrospaceRows(depth: 1).suffix(1).map(\.id) == [AnyHashable(AppModel.resumingRowID)])
  }

  /// A Pacer or Audit trail the window hasn't got isn't faded (its state says it, the
  /// navigation states design), and a click on it does nothing.
  @Test func aPlaceTheWindowHasntGotIsNotSelected() throws {
    let model = macrospaceModel()
    let places: [(AppModel.GoPlace, UUID)] = [
      (.pacer, AppModel.pacerRowID), (.audit, AppModel.auditRowID),
    ]
    for (place, id) in places where !model.canGo(place) {
      let row = try #require(model.listItems.first { $0.id == AnyHashable(id) })
      #expect(!model.listRowLook(of: row).isQuiet, "\(place)")
      model.selectSidebarRow(AnyHashable(id))
      #expect(model.shownGoPlace != place, "\(place)")
    }
  }

  /// Resuming is never quiet: with nothing to resume it is Off, a still grey outline, and
  /// its State column says so (the navigation states design).
  @Test func resumingIsNeverQuiet() throws {
    let model = macrospaceModel()
    let row = try #require(model.listItems.first { $0.id == AnyHashable(AppModel.resumingRowID) })
    let look = model.listRowLook(of: row)
    #expect(!look.isQuiet)
    #expect(look.state?.level2 == .off)
    #expect(look.icon == .symbol(ResumingSidebarRow.symbol))
    #expect(look.tint == .tone(.ended) && look.motion == .still)
    #expect(model.listState(of: row.kind)?.words() == "Nothing to resume")
  }

  // MARK: Navigation states (the navigation states design)

  /// Each suite row wears its state: its colour is the state's tone, its symbol filled while
  /// on and outlined while off, never faded; the State column says the state's words.
  @Test func theSuitesRowsWearTheirStates() throws {
    let model = macrospaceModel()
    let rows: [(UUID, ListIcon, ListIcon)] = [
      (AppModel.pacerRowID, .symbol(PacerSidebarRow.symbol), .pacerDisc),
      (AppModel.auditRowID, .symbol(SidebarSymbols.audit), .symbol(SidebarSymbols.auditFill)),
      (AppModel.providersRowID, .symbol(SidebarSymbols.providers), .symbol(SidebarSymbols.providersFill)),
      (AppModel.mcpServersRowID, .symbol(SidebarSymbols.mcpServers), .symbol(SidebarSymbols.mcpServersFill)),
      (AppModel.macromailRowID, .symbol(MacromailRow.symbol), .symbol(MacromailRow.filledSymbol)),
      (AppModel.resumingRowID, .symbol(ResumingSidebarRow.symbol), .symbol(ResumingSidebarRow.filledSymbol)),
      (AppModel.locationRowID, .symbol(LocationRow.symbol), .symbol(LocationRow.filledSymbol)),
    ]
    for (id, outline, filled) in rows {
      let row = try #require(model.listItems.first { $0.id == AnyHashable(id) })
      let look = model.listRowLook(of: row)
      let state = try #require(look.state, "\(look.name)")
      #expect(state == model.navState(of: row.kind), "\(look.name)")
      #expect(look.icon == (state.look.filled ? filled : outline), "\(look.name)")
      #expect(look.tint == .tone(state.look.tone), "\(look.name)")
      #expect(look.motion == (state.look.halo || state.look.pulses ? .pulse : .still), "\(look.name)")
      #expect(!look.isQuiet, "\(look.name)")
      #expect(model.listState(of: row.kind)?.words() == state.words, "\(look.name)")
    }
  }

  /// Item 112312: a row starting pulses, as one shutting down does; the Locator's Waiting
  /// is an outline that keeps still.
  @Test func aStartingRowPulsesAndTheLocatorsWaitingKeepsStill() {
    let starting = ListRowLook(
      name: "Macrospace", outline: .symbol("circle"), filled: .symbol("circle.fill"),
      state: NavState.starting, help: "")
    #expect(starting.motion == .pulse)
    let source = PlaceSourceState(source: PlaceDevice(id: "A1", name: "iPhone 17 Pro"))
    let waiting = LocationRow.navState(source, asking: false)
    #expect(waiting == NavState.locator(hasLocation: false))
    #expect(waiting.words == "Waiting" && waiting.level2 == .off)
    let look = ListRowLook(
      name: "Locator", outline: .symbol(LocationRow.symbol),
      filled: .symbol(LocationRow.filledSymbol), state: waiting, help: "")
    #expect(look.motion == .still)
    #expect(look.icon == .symbol(LocationRow.symbol))
  }

  /// Mail waiting no longer turns Macromail's tray green: the mover's state alone does.
  @Test func macromailFollowsTheMoverNotTheMail() throws {
    let model = macrospaceModel()
    let mailRow = try #require(model.listItems.first { $0.id == AnyHashable(AppModel.macromailRowID) })
    let before = model.listRowLook(of: mailRow)
    let microspace = try #require(model.store.microspaces.first)
    model.mail.harnessMailMicrospaces = [microspace.id]
    #expect(model.listRowLook(of: mailRow) == before)
  }

  /// The app's own chain check shows Altered on the Audit trail even when no alarm says so
  /// (arch, 1 Dec); unkept, the row is Not kept whatever the check says.
  @Test func theAuditTrailIsAlteredByTheAppsOwnCheck() {
    let model = macrospaceModel()
    let state = model.auditNavState
    if model.offersAudit && model.auditNeedsAttention {
      #expect(state.name == "Altered" && state.waitingOnYou)
    } else {
      #expect(!state.waitingOnYou)
    }
  }

  /// Location's own table: no source is Off, "No source", a grey outline, not faded; a device
  /// asking to share is waiting on the human, whatever the source.
  @Test func locationWearsItsOwnTable() {
    let none = LocationRow.navState(PlaceSourceState(), asking: false)
    #expect(none.words == "No source" && none.level2 == .off)
    let asking = LocationRow.navState(PlaceSourceState(), asking: true)
    #expect(asking.words == "Has a question" && asking.waitingOnYou)
    let look = AppModel.locationRowLook(PlaceSourceState(), asking: true)
    #expect(look.icon == .symbol(LocationRow.filledSymbol))
    #expect(look.tint == .tone(.needsYou))
  }

  /// A microspace's cube is its roll-up: Off and outlined with nothing in it, Working and
  /// filled while an agent in it works; a starting agent doesn't count as working yet
  /// (item 125130).
  @Test func aMicrospaceRollsUpWhatRunsInIt() throws {
    let model = macrospaceModel()
    let microspace = try #require(model.store.microspaces.first { $0.id.hasSuffix("/c") })
    let row = try #require(
      model.listItems.first {
        if case .microspace(let id, _) = $0.kind { return id == microspace.id }
        return false
      })
    let off = model.listRowLook(of: row)
    #expect(off.state?.level2 == .off)
    #expect(off.icon == .symbol(SidebarSymbols.microspace) && off.tint == .tone(.ended))
    let id = try #require(model.store.addSession(to: microspace.id, selecting: false)?.id)
    model.store.markStarting(id)
    #expect(model.listRowLook(of: row).state?.level2 != .working)
    model.store.recordActivity(id, stated: .working)
    let working = model.listRowLook(of: row)
    #expect(working.state?.level2 == .working)
    #expect(working.icon == .symbol(SidebarSymbols.microspaceFill) && working.tint == .tone(.working))
    #expect(model.listState(of: row.kind)?.words() == "Working")
    model.store.markExited(id, code: 0)
    #expect(model.listRowLook(of: row).state?.level2 == .off)
  }

  /// An agent needing approval turns its microspace and the macrospace red (review F1).
  @Test func anAgentNeedingApprovalTurnsItsMicrospaceRed() throws {
    let model = macrospaceModel()
    let microspace = try #require(model.store.microspaces.first { $0.id.hasSuffix("/c") })
    let id = try #require(model.store.addSession(to: microspace.id, selecting: false)?.id)
    model.store.markStarting(id)
    model.store.recordActivity(id, stated: .approval)
    let state = model.microspaceNavState(microspace.id)
    #expect(state.waitingOnYou && state.level2 == .waitingOnYou)
    #expect(model.macrospaceNavState().waitingOnYou)
  }

  /// A microspace whose only agent is Held with mail, and has no session, is not red: the
  /// mail waits for a carry-on, not for the human (082040, 231843). Held with no mail is Off too.
  @Test func aHeldAgentWithMailAndNoSessionLeavesItsMicrospaceQuiet() throws {
    let model = macrospaceModel()
    model.macromail.monitor.turnedOff()  // the test's mover can't launch, which turns Macromail red
    let microspace = try #require(model.store.microspaces.first { $0.id.hasSuffix("/c") })
    let stamp = "2026-12-04-100000+1100"
    var listed = Conversation(id: stamp, lastActive: nil, lock: .free)
    listed.listedStop = AgentStop(state: .stopped, by: "felix")
    listed.listedState = ListedAgentState(mail: 2)
    model.store.reconcile(microspace.id, with: [listed])
    let agent = try #require(model.store.sessions(in: microspace.id).first { $0.kind == .microAgent })
    #expect(agent.state == .inactive && agent.harnessRun == nil)
    #expect(agent.agentState == .stoppedHasMail)
    let state = model.microspaceNavState(microspace.id)
    #expect(!state.waitingOnYou && state.level2 == .off)
    #expect(!model.macrospaceNavState().waitingOnYou)

    listed.listedState = ListedAgentState()
    model.store.reconcile(microspace.id, with: [listed])
    #expect(model.microspaceNavState(microspace.id).level2 == .off)
  }

  /// Before the harness has listed its agents, a microspace and the macrospace are Starting
  /// (blue, filled), not a red Unknown; Unknown only once 30 s have passed since connecting
  /// began, or the link failed (item 103339).
  @Test func theRowsAreStartingUntilTheHarnessListsItsAgents() throws {
    let model = AppModel(factory: FakeSessionPaneFactory(), validate: { .success($0) })
    model.makeHarness = { root in
      WindowHarness(root: root) { _, deliver in WindowHarnessTests.FakeConnection(deliver: deliver) }
    }
    let root = "/tmp/list-unknown-ms"
    model.openTestMacrospace(root, microspaces: [root + "/c"], collapsedWrites: CollapsedWrites())
    // The test's mover can't launch, which would turn Macromail red.
    model.macromail.monitor.turnedOff()
    let harness = try #require(model.windowHarness)
    try harness.start()
    #expect(model.harnessLink.connectingSince != nil)
    #expect(!harness.registry.listedSinceOpen)
    let microspace = try #require(model.store.microspaces.first)

    let began = Date()
    model.harnessConnecting(now: began)
    let starting = model.microspaceNavState(microspace.id, now: began.addingTimeInterval(29))
    #expect(starting.name == "Starting" && starting.level2 == .waking && !starting.waitingOnYou)
    #expect(starting.look == NavLook.standard(for: .waking))
    let macrospace = model.macrospaceNavState(now: began.addingTimeInterval(29))
    #expect(macrospace.name == "Starting" && !macrospace.waitingOnYou)

    // 30 s on, still no list: Unknown.
    let late = began.addingTimeInterval(NavRollUp.listWait + 1)
    #expect(model.microspaceNavState(microspace.id, now: late).level2 == .unknown)
    #expect(model.macrospaceNavState(now: late).level2 == .unknown)

    // The link failed: Unknown at once.
    model.harnessConnecting(now: began)
    harness.onLinkFailed?()
    #expect(model.microspaceNavState(microspace.id, now: began).level2 == .unknown)
    #expect(model.macrospaceNavState(now: began).level2 == .unknown)
  }

  /// The wait's own timer running out turns the rows Unknown, whatever the clock says
  /// (item 103339); the 30 s rule itself is scopekit's (`NavRollUp.unlisted`, 074105).
  @Test func theWaitsTimerRunningOutTurnsTheRowsUnknown() throws {
    let model = AppModel(factory: FakeSessionPaneFactory(), validate: { .success($0) })
    model.makeHarness = { root in
      WindowHarness(root: root) { _, deliver in WindowHarnessTests.FakeConnection(deliver: deliver) }
    }
    let root = "/tmp/list-wait-over-ms"
    model.openTestMacrospace(root, microspaces: [root + "/c"], collapsedWrites: CollapsedWrites())
    model.macromail.monitor.turnedOff()
    try #require(model.windowHarness).start()
    let microspace = try #require(model.store.microspaces.first)
    let began = Date()
    model.harnessConnecting(now: began)
    #expect(model.harnessUnlistedState(now: began) == NavState.starting)
    model.harnessLink.waitOver = true
    #expect(model.microspaceNavState(microspace.id, now: began).level2 == .unknown)
    #expect(model.macrospaceNavState(now: began).level2 == .unknown)
  }

  /// The Pacer sits outside the macrospace: Stopped for credit is red on its own row and
  /// leaves the macrospace not red (review F1, G1). The test's mover can't launch, which
  /// turns Macromail red, so the test turns it off first.
  @Test func thePacerAloneDoesNotTurnTheMacrospaceRed() {
    let model = macrospaceModel()
    model.macromail.monitor.turnedOff()
    model.usage.pacing = Pacing(policy: .finish, speed: .maximum)
    #expect(!model.macromailNavState().waitingOnYou)
    #expect(!model.macrospaceNavState().waitingOnYou)
    model.usage.pacing = Pacing(policy: .finish, speed: .stopped, reason: .credit)
    #expect(model.navState(of: .pacer)?.waitingOnYou == true)
    #expect(!model.macrospaceNavState().waitingOnYou)
  }

  /// The cell tints the symbol by the look's tint and sets its motion going; a still look
  /// stops it again when the cell is reused (findings 65 and 80); the same moving look
  /// shown again keeps its image, so the motion doesn't restart on a redraw.
  @Test func theNameCellTintsAndMovesTheSymbol() {
    let cell = ListNameCell()
    cell.show(ListRowLook(name: "Resuming", symbol: "arrow.clockwise", help: "", tint: .green, motion: .spin), isFolder: false)
    #expect(cell.imageView?.contentTintColor == .systemGreen)
    #expect(cell.shownMotion == (ListNameCell.iconsStill ? .still : .spin))
    let spinning = cell.imageView?.image
    cell.show(ListRowLook(name: "Resuming", symbol: "arrow.clockwise", help: "", tint: .green, motion: .spin), isFolder: false)
    if !ListNameCell.iconsStill {
      #expect(cell.imageView?.image === spinning, "the same image: the motion goes on")
      #expect(cell.shownMotion == .spin)
    }
    cell.show(ListRowLook(name: "Audit", symbol: "checkmark.shield", help: "", tint: .red), isFolder: false)
    #expect(cell.imageView?.contentTintColor == .systemRed)
    #expect(cell.shownMotion == .still)
    // A state's tone is the agents' palette, opaque over the row's background.
    let working = ListRowLook(
      name: "Pacer", outline: .symbol(PacerSidebarRow.symbol), filled: .pacerDisc,
      state: NavState("Working", .working), help: "")
    cell.show(working, isFolder: false, background: .textBackgroundColor)
    let ink = cell.imageView?.contentTintColor?.usingColorSpace(.sRGB)
    #expect(ink?.alphaComponent == 1)
    #expect(cell.imageView?.image?.isTemplate == true, "the disc tints as a symbol does")
  }

  /// 074105: a Starting macrospace's drawn icon pulses by a fade of its layer, at
  /// `NavMotion.pulse`'s rhythm, since a symbol effect can't move it; a still look stops it.
  /// It failed before: the cell added a symbol effect, which a drawn image ignores.
  @Test func aStartingMacrospaceRowFades() throws {
    let cell = ListNameCell()
    let starting = ListRowLook(
      name: "Macrospace", outline: .macrospace(.outline), filled: .macrospace(.fill),
      state: NavState.starting, help: "")
    #expect(starting.motion == .pulse)
    cell.show(starting, isFolder: false)
    let fade = cell.imageView?.layer?.animation(forKey: ListNameCell.fadeKey) as? CABasicAnimation
    if ListNameCell.iconsStill || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
      #expect(fade == nil, "still under Reduce Motion")
    } else {
      let fade = try #require(fade, "the macrospace's icon fades")
      #expect(fade.keyPath == "opacity")
      #expect(fade.toValue as? Double == NavMotion.pulse.lowOpacity)
      #expect(fade.duration == NavMotion.pulse.period / 2)
      #expect(fade.autoreverses && fade.repeatCount == .infinity)
    }
    let resting = ListRowLook(
      name: "Macrospace", outline: .macrospace(.outline), filled: .macrospace(.fill),
      state: NavState("Resting", .resting), help: "")
    cell.show(resting, isFolder: false)
    #expect(cell.imageView?.layer?.animation(forKey: ListNameCell.fadeKey) == nil)
  }

  /// Location isn't faded with no source: it's Off, and says so in its tooltip.
  @Test func locationIsOffWithNoSource() {
    let look = AppModel.locationRowLook(PlaceSourceState())
    #expect(!look.isQuiet)
    #expect(look.state?.level2 == .off)
    #expect(look.name == LocationRow.title)
    #expect(look.help.contains("Source: None"))
  }

  /// Location is a place: selected from its row or the Go menu, pinned as a favourite, and
  /// the session pane gives way to its own.
  @Test func locationIsAPlace() {
    let model = macrospaceModel()
    #expect(model.canGo(.location))
    model.selectSidebarRow(AnyHashable(AppModel.locationRowID))
    #expect(model.macroWindow.isLocationSelected)
    #expect(model.shownGoPlace == .location)
    #expect(model.shownSession == nil)
    #expect(model.favouriteEntry(for: .location) == "place:location")
    model.goTo(.providers)
    #expect(!model.macroWindow.isLocationSelected, "another place takes over")
    model.goTo(.location)
    #expect(model.macroWindow.isLocationSelected)
  }
}

/// Column 1's Finder geometry (tour finding 58): a 15-point level, the chevron centred 8 in,
/// the cell 14 in.
@MainActor
struct ListOutlineGeometryTests {
  @Test func eachLevelMovesByOneIndent() {
    #expect(ListOutlineView.chevronCentre(level: 0) == 8)
    #expect(ListOutlineView.chevronCentre(level: 2) == 8 + 2 * ListOutlineView.indent)
    #expect(ListOutlineView.cellStart(level: 0) == 14)
    #expect(ListOutlineView.cellStart(level: 3) == 14 + 3 * ListOutlineView.indent)
  }

  @Test func theChevronSitsLeftOfItsCell() {
    for level in 0..<5 {
      let centre = ListOutlineView.chevronCentre(level: level)
      #expect(centre + ListOutlineView.chevronSize / 2 <= ListOutlineView.cellStart(level: level))
      #expect(centre - ListOutlineView.chevronSize / 2 >= 0)
    }
  }

  @Test func aNegativeLevelCountsAsTheTop() {
    #expect(ListOutlineView.chevronCentre(level: -1) == ListOutlineView.chevronCentre(level: 0))
    #expect(ListOutlineView.cellStart(level: -1) == ListOutlineView.cellStart(level: 0))
  }

  @Test func theChevronsAreSymbols() {
    #expect(ListOutlineView.chevron(expanded: true) != nil)
    #expect(ListOutlineView.chevron(expanded: false) != nil)
  }
}

/// Column 0's Favourites, as kept (macs-3, the Finder look design's Favourites tests).
@MainActor
struct FavouriteFoldersTests {
  private func defaults() -> UserDefaults { UserDefaults(suiteName: "favourites-\(UUID())")! }

  /// The first launch adds the suite's rows once, at the top, above the saved folders.
  @Test func theFirstLaunchAddsTheSuitesRowsOnce() {
    let defaults = defaults()
    defaults.set(["/a/docs"], forKey: FavouriteFolders.defaultsKey)
    let first = FavouriteFolders(defaults: defaults)
    #expect(first.entries == FavouriteFolders.firstLaunchEntries + ["/a/docs"])
    #expect(first.paths == ["/a/docs"])
    first.remove("place:pacer")
    #expect(
      FavouriteFolders(defaults: defaults).entries
        == FavouriteFolders.firstLaunchEntries.filter { $0 != "place:pacer" } + ["/a/docs"])
  }

  /// A list seeded before Resuming was a favourite gets it once, at the end (item 124253).
  @Test func aListSeededBeforeGetsResumingOnceAtTheEnd() {
    let defaults = defaults()
    defaults.set(true, forKey: FavouriteFolders.seededKey)
    defaults.set(true, forKey: FavouriteFolders.providersSeededKey)
    defaults.set(["place:macrospace", "/a/docs"], forKey: FavouriteFolders.defaultsKey)
    let favourites = FavouriteFolders(defaults: defaults)
    #expect(favourites.entries == ["place:macrospace", "/a/docs", "place:resuming"])
    favourites.remove("place:resuming")
    #expect(!FavouriteFolders(defaults: defaults).contains("place:resuming"), "removed, it stays out")
  }

  /// Harness workers is gone (item 111725, undoing 053842): a list that pinned it loses the
  /// entry at launch, and keeps the rest in their order.
  @Test func aPinnedHarnessWorkersIsDropped() {
    let defaults = defaults()
    defaults.set(true, forKey: FavouriteFolders.seededKey)
    defaults.set(true, forKey: FavouriteFolders.providersSeededKey)
    defaults.set(true, forKey: FavouriteFolders.resumingSeededKey)
    defaults.set(
      ["place:macrospace", "place:harness-workers", "/a/docs"], forKey: FavouriteFolders.defaultsKey)
    #expect(FavouriteFolders(defaults: defaults).entries == ["place:macrospace", "/a/docs"])
    #expect(
      defaults.stringArray(forKey: FavouriteFolders.defaultsKey) == ["place:macrospace", "/a/docs"],
      "saved so")
  }

  /// A removed row isn't added back, by a relaunch or anything else.
  @Test func aRemovedRowIsNotAddedBack() {
    let defaults = defaults()
    let favourites = FavouriteFolders(defaults: defaults)
    for entry in FavouriteFolders.firstLaunchEntries { favourites.remove(entry) }
    #expect(favourites.entries.isEmpty)
    #expect(FavouriteFolders(defaults: defaults).entries.isEmpty)
  }

  /// A dragged row keeps its place, across a relaunch.
  @Test func aDraggedRowKeepsItsPlace() {
    let defaults = defaults()
    let favourites = FavouriteFolders(defaults: defaults)
    favourites.add(URL(fileURLWithPath: "/a/docs/"))
    favourites.move(["/a/docs"], before: "place:macrospace")
    let order = ["/a/docs"] + FavouriteFolders.firstLaunchEntries
    #expect(favourites.entries == order)
    favourites.move(["place:macrospace"], before: "place:macrospace")
    #expect(favourites.entries == order, "onto itself: nothing moves")
    favourites.move(["/a/docs"], before: nil)
    #expect(favourites.entries.last == "/a/docs")
    #expect(FavouriteFolders(defaults: defaults).entries == favourites.entries)
  }

  @Test func anAgentEntryReadsBack() {
    let entry = FavouriteFolders.entry(agentIn: URL(fileURLWithPath: "/m/a|b/"), stamp: "2026-11-29-120000+1100")
    #expect(FavouriteFolders.agent(of: entry)?.microspace == "/m/a|b")
    #expect(FavouriteFolders.agent(of: entry)?.stamp == "2026-11-29-120000+1100")
    #expect(FavouriteFolders.place(of: entry) == nil)
    #expect(FavouriteFolders.place(of: "place:pacer") == "pacer")
  }
}
