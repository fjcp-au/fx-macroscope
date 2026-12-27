import AppKit
import Testing

@testable import fx_macroscope
import MacsModel
import MacsTestSupport

/// The menu-bar items' shortcuts, as text: ⌃⌥⇧⌘ then the key (↓ and ⌫ as drawn); ">"
/// is ⇧. on the keyboard.
@MainActor
func menuShortcut(_ menu: NSMenu, _ title: String) -> String? {
  guard let item = menu.items.first(where: { $0.title == title }) else { return nil }
  let mask = item.keyEquivalentModifierMask
  var text = ""
  if item.keyEquivalent.isEmpty { return "" }
  if mask.contains(.control) { text += "⌃" }
  if mask.contains(.option) { text += "⌥" }
  if mask.contains(.shift) { text += "⇧" }
  if mask.contains(.command) { text += "⌘" }
  // ">" is ⇧. on the keyboard: Show Hidden Files' ⇧⌘. (AppKit matches what the key types).
  if item.keyEquivalent == ">" { return "⇧" + text + "." }
  if item.keyEquivalent == "\u{F701}" { return text + "↓" }
  if item.keyEquivalent == "\u{8}" { return text + "⌫" }
  return text + item.keyEquivalent.uppercased()
}

/// The File menu (the human, 22 Nov, backlog `20261122050650`): the macrospace and its files,
/// the agents gone to the Agent menu. The modifier grammar: plain ⌘ = the macrospace level
/// and each group's first, ⇧⌘ and ⌥⌘ = the other flavours, ⌥⌘P for Print's sake; ⌘ on
/// every shortcut (a bare mask once showed "O" for Open Microspace… instead of ⌘O).
@MainActor
struct AppFileMenuTests {
  let owner = FileMenuOwner(
    manager: WindowManager(
      notifier: nil, factory: FakeSessionPaneFactory(), hosts: HostStore(fileURL: nil)))
  var menu: NSMenu { owner.menu }

  @Test func everyShortcutFollowsTheGrammar() {
    let expected: [String: String] = [
      "New Macrospace…": "⌘N", "New Microspace…": "⇧⌘N", "New Window": "⌃⌘N",
      NavbarView.newFolderTitle: "", NavbarView.newTextFileTitle: "", "New Scratch Note": "⌥⇧⌘N",
      "Open Macrospace or Microspace…": "⌘O", "Refresh Macrospace": "⌘R",
      // Finder's keys (073438).
      "Open in Navigation Panel": "⌘↓", "Open in Content Panel": "",
      "Open Panel in New Window": "",
      "Open With": "", "Show in Finder": "", "Show Original": "",
      "Rename…": "", "Duplicate": "⌘D",
      NavbarView.addFavouriteTitle: "", "Move to Bin": "⌘⌫", "Archive": "",
      "Remove from Window": "",
      "Share Macrospace…": "⌥⌘P", "Close Column": "", "Close Macrospace": "⌘W",
    ]
    let titled = menu.items.filter { !$0.isSeparatorItem }
    #expect(titled.count == expected.count)
    for (title, keys) in expected { #expect(menuShortcut(menu, title) == keys, "\(title)") }
  }

  /// The human's layout (the menus redesign, 153440), exactly: New; Open and close; the
  /// macrospace; the selected item, in Finder's order; Favourites; Removing.
  @Test func theItemsRunInHumansOrder() {
    let titles = menu.items.map { $0.isSeparatorItem ? "—" : $0.title }
    #expect(
      titles == [
        "New Macrospace…", "New Microspace…", "New Window",
        NavbarView.newFolderTitle, NavbarView.newTextFileTitle, "New Scratch Note", "—",
        "Open Macrospace or Microspace…", "Open in Navigation Panel", "Open in Content Panel",
        "Open Panel in New Window", "Open With", "Close Column",
        "Close Macrospace", "—",
        "Refresh Macrospace", "Share Macrospace…", "—",
        "Show in Finder", "Show Original", "Rename…", "Duplicate", "—",
        NavbarView.addFavouriteTitle, "—",
        "Move to Bin", "Archive", "Remove from Window",
      ])
  }

  /// Gone from the File menu (153440): Open in Viewer and Edit (View › Viewer and Editor do
  /// it), Quick Look (macs-5), and Share Macrospace…'s own group.
  @Test func theRemovedItemsAreGone() {
    let titles = Set(menu.items.map(\.title))
    #expect(!menu.items.contains { $0.keyEquivalent == "y" }, "⌘Y is free")
    for gone in ["Open", "Open in Viewer", "Edit", "Quick Look"] { #expect(!titles.contains(gone), "\(gone)") }
  }

  /// Open With ▸ (macs-6) is a submenu built as it opens, and greyed, with nothing in it,
  /// while no row is selected; `/file-open-with` still finds it by its own action.
  @Test func openWithIsASubmenuBuiltAsItOpens() throws {
    let item = try #require(menu.items.first { $0.title == AppModel.openWithTitle })
    let sub = try #require(item.submenu)
    #expect(sub === owner.openWithMenu)
    #expect(sub.delegate === owner.openWithFiller, "its own delegate, never the File menu's")
    #expect(item.action != nil && item.target === owner)
    #expect(!owner.validateMenuItem(item))
    owner.openWithFiller.menuNeedsUpdate(sub)
    #expect(sub.items.isEmpty)
  }

  /// Remove from Window is only the anonymous window's: greyed, not hidden, anywhere else
  /// (153440).
  @Test func removeFromWindowIsGreyedNotHidden() throws {
    let remove = try #require(menu.items.first { $0.title == "Remove from Window" })
    #expect(!remove.isHidden)
    #expect(!owner.validateMenuItem(remove))
    #expect(remove.toolTip == AppModel.removeFromWindowNote, "greyed with its reason")
  }

  /// Open in Navigation Panel greyed with one row or none says what it is for; several rows
  /// say "Select one row" (`note`).
  @Test func openInNavigationPanelGreyedSaysWhatItIsFor() throws {
    let open = try #require(menu.items.first { $0.title == "Open in Navigation Panel" })
    #expect(!owner.validateMenuItem(open))
    #expect(open.toolTip == AppModel.openInNavigationPanelNote)
  }

  /// New Macrospace…, Open and Share work with no macrospace open (the empty window);
  /// the rest need one, or a selected row.
  @Test func theMacrospaceItemsNeedNothingOpen() throws {
    for title in ["New Macrospace…", "Open Macrospace or Microspace…", "Share Macrospace…"] {
      let item = try #require(menu.items.first { $0.title == title })
      #expect(owner.validateMenuItem(item), "\(title)")
    }
    for title in [
      "New Microspace…", NavbarView.newTextFileTitle, NavbarView.newFolderTitle,
      "Open With", "Show in Finder", "Refresh Macrospace",
      NavbarView.addFavouriteTitle,
      // A test manager knows no scratch macrospace (as the Dock's item).
      "New Scratch Note",
      // No window, so no selected row (macs-14), and no panel to open (102328).
      "Open in Navigation Panel", "Open in Content Panel", "Open Panel in New Window", "Show Original",
      "Duplicate", "Rename…", "Move to Bin", "Archive",
      "Remove from Window", "Close Column",
    ] {
      let item = try #require(menu.items.first { $0.title == title })
      #expect(!owner.validateMenuItem(item), "\(title)")
    }
  }

  // MARK: The key rule (073438)

  /// A key press: ↓ and Delete as the keyboard sends them (↓ with its function and keypad
  /// flags, Delete typing DEL).
  static func press(_ characters: String, _ keyCode: UInt16, _ flags: NSEvent.ModifierFlags)
    -> NSEvent
  {
    NSEvent.keyEvent(
      with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0,
      context: nil, characters: characters, charactersIgnoringModifiers: characters,
      isARepeat: false, keyCode: keyCode)!
  }

  /// The list's keys, by their items' titles: ⌘↓, ⌘D and ⌘⌫.
  static let listKeys: [(title: String, event: NSEvent)] = [
    ("Open in Navigation Panel", press("\u{F701}", 125, [.command, .numericPad, .function])),
    ("Duplicate", press("d", 2, .command)),
    ("Move to Bin", press("\u{7F}", 51, .command)),
  ]

  func item(_ title: String) throws -> NSMenuItem {
    try #require(menu.items.first { $0.title == title })
  }

  /// Each list key is its own item's press, and no other item's.
  @Test func eachListKeyPressesItsOwnItem() throws {
    for (title, event) in Self.listKeys {
      for (other, _) in Self.listKeys {
        let otherItem = try item(other)
        #expect(
          FileMenuOwner.isKeyPress(event, of: otherItem) == (other == title),
          "\(title)'s key on \(other)")
      }
    }
  }

  /// With the list focused, a list key's own press leaves its item to the model's rule.
  @Test func aListKeyFiresItsItemWithTheListFocused() throws {
    let list = ListOutlineView()
    owner.firstResponder = { list }
    for (title, event) in Self.listKeys {
      let listItem = try item(title)
      owner.currentEvent = { event }
      #expect(!owner.keyRuleDisables(listItem), "\(title)")
    }
  }

  /// With an editor focused, each list key passes its item by, for the editor (⌘↓ and ⌘⌫
  /// are its own).
  @Test func aListKeyPassesByForAnEditor() throws {
    let editor = NSTextView()
    owner.firstResponder = { editor }
    for (title, event) in Self.listKeys {
      let listItem = try item(title)
      owner.currentEvent = { event }
      #expect(owner.keyRuleDisables(listItem), "\(title)")
      #expect(!owner.validateMenuItem(listItem), "\(title)")
    }
  }

  /// The rename field: its field editor has the focus, and ⌘⌫ must reach it.
  @Test func deleteReachesTheRenameField() throws {
    let fieldEditor = NSTextView()
    fieldEditor.isFieldEditor = true
    let bin = try item("Move to Bin")
    owner.currentEvent = { Self.press("\u{7F}", 51, .command) }
    owner.firstResponder = { fieldEditor }
    #expect(owner.keyRuleDisables(bin))
    owner.firstResponder = { NSTextField() }
    #expect(owner.keyRuleDisables(bin))
    owner.firstResponder = { fieldEditor }
    for (title, event) in Self.listKeys {
      let listItem = try item(title)
      owner.currentEvent = { event }
      #expect(owner.keyRuleDisables(listItem), "\(title)")
    }
  }

  /// The menu opened from the keyboard (⌃F2), a click, or no event at all: not a list key's
  /// press, so no item is disabled by the rule, whatever has the focus.
  @Test func aMenuOpenedFromTheKeyboardLeavesTheItemsEnabled() throws {
    owner.firstResponder = { NSTextView() }
    let click = NSEvent.mouseEvent(
      with: .leftMouseUp, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0,
      context: nil, eventNumber: 0, clickCount: 1, pressure: 0)
    let events: [NSEvent?] = [Self.press("\u{F705}", 120, [.control, .function]), click, nil]
    for event in events {
      owner.currentEvent = { event }
      for (title, _) in Self.listKeys {
        let listItem = try item(title)
        #expect(!owner.keyRuleDisables(listItem), "\(title), \(String(describing: event?.type))")
      }
    }
  }

  /// The rule is only the list keys': Refresh Macrospace's ⌘R, pressed in an editor, is
  /// left to the model.
  @Test func theRuleIsOnlyTheListKeys() throws {
    owner.firstResponder = { NSTextView() }
    owner.currentEvent = { Self.press("r", 15, [.command]) }
    let refresh = try item("Refresh Macrospace")
    #expect(FileMenuOwner.isKeyPress(owner.currentEvent()!, of: refresh))
    #expect(!owner.keyRuleDisables(refresh))
  }

  /// The one Open's choice is remembered, a viewer until one is chosen.
  @Test func openInRemembersItsChoice() {
    let defaults = UserDefaults.standard
    let was = defaults.object(forKey: OpenInChoice.defaultsKey)
    defer { defaults.set(was, forKey: OpenInChoice.defaultsKey) }
    defaults.removeObject(forKey: OpenInChoice.defaultsKey)
    #expect(OpenInChoice.remembered == .viewer)
    OpenInChoice.remembered = .editor
    #expect(OpenInChoice.remembered == .editor)
    #expect(OpenInChoice.allCases.map(\.title) == ["Viewer", "Editor"])
  }
}

/// The Agent menu (the human, 22 Nov, backlog `20261122050650`; it replaced Tools; laid out
/// in the human's order by the menus redesign, macs-14): new agents and shells, the open
/// agent's run items, Sleep Idle Agents, the ticks, then attaching (`AgentMenuOwner.lines`).
@MainActor
struct AppAgentMenuTests {
  let owner = AgentMenuOwner(
    manager: WindowManager(
      notifier: nil, factory: FakeSessionPaneFactory(), hosts: HostStore(fileURL: nil)))
  var menu: NSMenu { owner.menu }

  @Test func theItemsRunInHumansOrder() {
    let titles = menu.items.map { $0.isSeparatorItem ? "—" : $0.title }
    #expect(
      titles == [
        "New Agent", "New Scratch Agent", "New Shell", "New Unsandboxed Shell",
        "—", AgentMenuOwner.startOrRestartTitle,
        "Start", "Restart", "Sleep", "Wake", "Stop the Turn", "Stop After This Turn",
        "Carry On", "Stop Now", "—",
        "Sleep Idle Agents", "—",
        "Keep Awake", "Receive Mail", "—",
        "Attach to File…", "Attach Agent", "Detach from File",
      ])
  }

  /// Gone from the menu bar (the menus redesign): Rename and the bin are File's, Archive is
  /// File › Archive, and the rest have no menu bar home.
  @Test func theRemovedItemsAreGone() {
    let titles = Set(menu.items.map(\.title))
    for gone in [
      "Rename Agent…", "Move Agent to Bin…", "Archive Agent", EmergencyStatus.useTitle,
      "Move to New Window", AppModel.openInNewWindowTitle, "Make a New Agent from This Copy",
    ] {
      #expect(!titles.contains(gone), "\(gone)")
    }
  }

  /// Attach Agent ▸ is greyed, never hidden, with no file row selected.
  @Test func attachAgentIsGreyedNotHidden() throws {
    let adopt = try #require(menu.items.first { $0.title == AgentMenuOwner.adoptTitle })
    owner.menuNeedsUpdate(menu)
    #expect(!adopt.isHidden)
    #expect(adopt.submenu != nil)
    #expect(!owner.validateMenuItem(adopt))
  }

  /// macs-5 step 1: `[macroharness] resume` is set by asking an agent, not from the menu.
  @Test func noResumeAfterRelaunch() {
    #expect(!menu.items.contains { $0.title == "Resume After Relaunch" })
  }

  @Test func theShortcuts() {
    #expect(menuShortcut(menu, "New Agent") == "⌘T")
    #expect(menuShortcut(menu, "New Scratch Agent") == "⌥⌘N")
    // Both: only one is ever enabled (`OutsideAgentMenuKeyTests`).
    #expect(menuShortcut(menu, "Start") == "⇧⌘R")
    #expect(menuShortcut(menu, "Restart") == "⇧⌘R")
    #expect(menuShortcut(menu, "Stop the Turn") == "⌘.")
    #expect(menuShortcut(menu, "Stop Now") == "⌥⌘.")
    #expect(menuShortcut(menu, "New Shell") == "")
    // New Claude Session went in v1.38.0 (`/provider claude-code` does it): ⇧⌘T is free.
    #expect(!menu.items.contains { $0.keyEquivalent == "t" && $0.keyEquivalentModifierMask == [.command, .shift] })
  }

  /// New Unsandboxed Shell is New Shell's alternate while ⌥ is held (macs-9's row items).
  @Test func newUnsandboxedShellIsTheAlternate() throws {
    let shell = try #require(menu.items.first { $0.title == SlotHeader.newShellTitle })
    let unsandboxed = try #require(
      menu.items.first { $0.title == SlotHeader.newUnsandboxedShellTitle })
    #expect(!shell.isAlternate)
    #expect(unsandboxed.isAlternate)
    #expect(unsandboxed.keyEquivalentModifierMask == .option)
    #expect(menu.index(of: unsandboxed) == menu.index(of: shell) + 1)
  }

  /// Stop Now is on ⌥⌘. (034812, macs-2: ⇧⌘. went to Show Hidden Files), ⌘. on Stop the
  /// Turn. `CommandPeriodKeysTests` presses the keys at the menu bar,
  /// `OutsideInterruptKeyTests` in a real window.
  @Test func stopNowIsOptionCommandPeriod() throws {
    let item = try #require(menu.items.first { $0.title == "Stop Now" })
    #expect(item.keyEquivalent == ".")
    #expect(item.keyEquivalentModifierMask == [.command, .option])
  }

  /// With nothing open, every agent item and New Shell greys out.
  @Test func nothingOpenGreysTheAgentItems() {
    for item in menu.items where item.action == #selector(AgentMenuOwner.performAgentItem(_:)) {
      #expect(!owner.validateMenuItem(item), "\(item.title)")
    }
    for item in menu.items where item.title.hasPrefix("New") && item.title.hasSuffix("Shell") {
      #expect(!owner.validateMenuItem(item), "\(item.title)")
    }
  }

  /// One set of titles, the same on a row and in the menu bar: no item changes its name
  /// between two states (the agent menus design's decision 7).
  @Test func theTitlesAreOneSet() {
    #expect(AgentItem.allCases.map { AppModel.title(of: $0) } == [
      "Start", "Restart", "Sleep", "Wake", "Stop After This Turn", "Carry On", "Stop Now",
      "Keep Awake", "Receive Mail", "Attach to File…", "Detach from File",
      "Move to Bin", "Archive",
    ])
  }

  /// The settings are ticks; no agent item has an icon (the cup and the bed went with
  /// Never Sleep and Allow Sleep).
  @Test func theSettingsAreTicksAndNoItemHasAnIcon() {
    #expect(AgentItem.allCases.filter(\.isTick) == [.keepAwake, .receiveMail])
    let items = menu.items.filter { $0.action == #selector(AgentMenuOwner.performAgentItem(_:)) }
    #expect(items.allSatisfy { $0.image == nil })
  }

  /// The row menus' order: `AgentItem.groups`, by `MenuGroup` (the menus redesign's merged
  /// order). The menu bar has its own.
  @Test func theGroups() {
    #expect(
      AgentItem.groups == [
        [.start, .restart, .putToSleep, .wake, .stopAfterTurn, .carryOn, .stop],
        [.keepAwake, .receiveMail], [.attachToFile, .detach], [.delete, .archive],
      ])
    #expect(AgentItem.groups.map { $0.first?.group } == [.run, .settings, .attach, .removing])
  }

  /// Built offscreen: the agent items run in `AgentMenuOwner.lines`' order, a divider
  /// between each line, with Sleep Idle Agents alone after the first.
  @Test func theMenuRunsItsLinesInOrder() {
    var runs: [[NSMenuItem]] = [[]]
    for item in menu.items {
      if item.isSeparatorItem { runs.append([]) } else { runs[runs.count - 1].append(item) }
    }
    #expect(runs.allSatisfy { !$0.isEmpty }, "no empty line")
    #expect(runs.first?.first?.title == "New Agent")
    #expect(runs.map { $0.compactMap { $0.representedObject as? AgentItem } }.filter { !$0.isEmpty }
      == AgentMenuOwner.lines)
    #expect(runs[2].map(\.title) == [AgentMenuOwner.pauseIdleTitle])
  }
}

/// Settings… (⌘,): its item in the app menu, which opens the settings window (its panes
/// are `SettingsPaneTests`'); and the menu bar's menus.
@MainActor
struct SettingsWindowTests {
  @Test func theAppMenuHasSettingsOnCommandComma() throws {
    let manager = WindowManager(
      notifier: nil, factory: FakeSessionPaneFactory(), hosts: HostStore(fileURL: nil))
    let bar = MainMenu.build(file: FileMenuOwner(manager: manager).menu)
    let app = try #require(bar.items.first?.submenu)
    let item = try #require(app.items.first { $0.title == SettingsWindowController.menuTitle })
    #expect(item.keyEquivalent == ",")
    #expect(item.keyEquivalentModifierMask == .command)
    #expect(item.target === SettingsWindowController.shared)
  }

  /// The User pane's first row is the file Settings… used to open, at the same path.
  @Test func theUserPaneStartsWithTheUsersMacrospaceToml() {
    let controller = SettingsWindowController()
    let first = SettingsFiles.user(directory: controller.userDirectory).first
    #expect(first?.url == EditorContextSetting.userFile(userDirectory: controller.userDirectory))
  }

  /// No Provider or Claude Account menu (the tour's findings 45 and 46).
  @Test func theMenuBarRunsAppFileEditViewGoAgentWindowHelp() {
    let manager = WindowManager(
      notifier: nil, factory: FakeSessionPaneFactory(), hosts: HostStore(fileURL: nil))
    let view = ViewMenuOwner(manager: manager)
    let bar = MainMenu.build(
      file: FileMenuOwner(manager: manager).menu, view: view.menu, go: view.goMenu,
      agent: AgentMenuOwner(manager: manager).menu)
    #expect(
      Array(bar.items.map(\.title).dropFirst())
        == ["File", "Edit", "View", "Go", "Agent", "Window", "Help"])
  }

  /// No Location item under Settings… (the tour's finding 14).
  @Test func theAppMenuHasNoLocationItem() throws {
    let bar = MainMenu.build(file: NSMenu(title: "File"))
    let app = try #require(bar.items.first?.submenu)
    #expect(!app.items.contains { $0.title == "Location" || $0.title == LocationRow.title })
  }
}
