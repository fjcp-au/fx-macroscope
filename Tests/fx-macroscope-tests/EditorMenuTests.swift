import EditorCore
import AppKit
@testable import MacsEditor
import Testing

@testable import fx_macroscope
import MacsModel

/// The editor's keys against the app's menu bar: these need `MainMenu` and `WindowManager`,
/// so they live with the app, not in the editor module's tests. (They were in
/// `EditorCommandsTests`, `EditorFindTests` and `EditorPlacesTests` before the split.)
@MainActor
struct EditorMenuTests {

  @Test func theEditMenuHasThemWithHumansKeys() throws {
    let bar = MainMenu.build(file: NSMenu(title: "File"))
    let edit = try #require(bar.items.first { $0.title == "Edit" }?.submenu)
    #expect(!edit.items.contains { $0.title == "Transformations" }, "no submenu (finding 30)")
    // The case changes are the menu's last section, after a divider.
    let last = Array(edit.items.suffix(3))
    #expect(last[0].isSeparatorItem)
    let cases = Array(last.dropFirst())
    let items = cases.map { ($0.title, $0.keyEquivalent, $0.keyEquivalentModifierMask) }
    #expect(items.map(\.0) == ["Make Upper Case", "Make Lower Case"])
    #expect(items[0].1 == "u" && items[0].2 == [.command, .shift])
    #expect(items[1].1 == "l" && items[1].2 == .command)
    #expect(cases.allSatisfy { $0.target === EditorCommands.shared })
  }

  @Test func copyWholeTranscriptIsCopysOptionAlternate() throws {
    let bar = MainMenu.build(file: NSMenu(title: "File"))
    let edit = try #require(bar.items.first { $0.title == "Edit" }?.submenu)
    let copy = try #require(edit.items.firstIndex { $0.title == "Copy" })
    let whole = edit.items[copy + 1]
    #expect(whole.title == MainMenu.copyWholeTranscriptTitle)
    #expect(whole.isAlternate)
    #expect(whole.keyEquivalent == "c" && whole.keyEquivalentModifierMask == [.command, .option])
    #expect(whole.target === TranscriptCopyCoordinator.shared)
  }

  /// Finding 29: what AppKit adds to Edit (AutoFill, Dictation, Emoji & Symbols) comes
  /// out as the menu opens, with the divider it would leave last.
  @Test func theEditMenuTrimsWhatAppKitAdds() throws {
    let bar = MainMenu.build(file: NSMenu(title: "File"))
    let edit = try #require(bar.items.first { $0.title == "Edit" }?.submenu)
    #expect(edit.delegate === EditMenuTrimmer.shared)
    let before = edit.items.map(\.title)
    edit.addItem(.separator())
    for title in ["AutoFill", "Start Dictation…", "Emoji & Symbols"] {
      edit.addItem(NSMenuItem(title: title, action: nil, keyEquivalent: ""))
    }
    EditMenuTrimmer.shared.menuNeedsUpdate(edit)
    #expect(edit.items.map(\.title) == before)
  }

  @Test func noOtherItemTakesTheirKeys() {
    let manager = WindowManager(
      notifier: nil, factory: FakeSessionPaneFactory(), hosts: HostStore(fileURL: nil))
    let view = ViewMenuOwner(manager: manager)
    let bar = MainMenu.build(
      file: FileMenuOwner(manager: manager).menu, view: view.menu, go: view.goMenu,
      agent: AgentMenuOwner(manager: manager).menu, tabs: view.windowTabItems)
    func all(_ menu: NSMenu) -> [NSMenuItem] {
      menu.items.flatMap { [$0] + ($0.submenu.map(all) ?? []) }
    }
    let items = all(bar).filter { !$0.keyEquivalent.isEmpty }
    let byKey = Dictionary(grouping: items) {
      "\($0.keyEquivalentModifierMask.rawValue)-\($0.keyEquivalent)"
    }
    // Shared on purpose (M7, 22 Nov): Go's Back and Forward take Safari's and Xcode's
    // ⌘[ and ⌘], which Edit's Outdent and Indent keep, enabled only in an editor.
    // Agent's Start and Restart share ⇧⌘R: only one is enabled at a time, and a hidden
    // item ahead of them takes the key and fires that one (`AgentMenuOwner.startOrRestart`;
    // `OutsideAgentMenuKeyTests`).
    let shared: Set<Set<String>> = [
      [ViewMenuOwner.backTitle, "Outdent"], [ViewMenuOwner.forwardTitle, "Indent"],
      [
        AgentMenuOwner.startOrRestartTitle, AppModel.title(of: .start),
        AppModel.title(of: .restart),
      ],
    ]
    let twice = byKey.filter { $0.value.count > 1 && !shared.contains(Set($0.value.map(\.title))) }
      .map { "\($0.key): \($0.value.map(\.title))" }
    #expect(twice.isEmpty, "every key in the menu bar is used once: \(twice.sorted())")
  }

  @Test func theEditMenuHasIndentAndOutdentAndOwnsCutAndCopy() throws {
    let bar = MainMenu.build(file: NSMenu(title: "File"))
    let edit = try #require(bar.items.first { $0.title == "Edit" }?.submenu)
    let indent = try #require(edit.items.first { $0.title == "Indent" })
    let outdent = try #require(edit.items.first { $0.title == "Outdent" })
    #expect(indent.keyEquivalent == "]" && indent.keyEquivalentModifierMask == .command)
    #expect(outdent.keyEquivalent == "[" && outdent.keyEquivalentModifierMask == .command)
    for title in ["Cut", "Copy", "Indent", "Outdent"] {
      #expect(edit.items.first { $0.title == title }?.target === EditorCommands.shared, "\(title)")
    }
  }

  @Test func theKeysAreHumansAndFreeInTheMenuBar() {
    let manager = WindowManager(
      notifier: nil, factory: FakeSessionPaneFactory(), hosts: HostStore(fileURL: nil))
    let view = ViewMenuOwner(manager: manager)
    let bar = MainMenu.build(
      file: FileMenuOwner(manager: manager).menu, view: view.menu, go: view.goMenu,
      agent: AgentMenuOwner(manager: manager).menu, tabs: view.windowTabItems)
    func all(_ menu: NSMenu) -> [NSMenuItem] {
      menu.items.flatMap { [$0] + ($0.submenu.map(all) ?? []) }
    }
    func id(_ key: String, _ flags: NSEvent.ModifierFlags) -> String {
      "\(flags.intersection([.command, .shift, .option, .control]).rawValue)-\(key.lowercased())"
    }
    let keys = EditorFindKey.allCases.map { id(String($0.key), $0.modifiers) }
    #expect(Set(keys).count == keys.count)
    // The clashes allowed, as the editor pane takes the key first while it has text: Copy's
    // ⌥ alternate, Copy Whole Transcript (finding 31), since an alternate must share Copy's
    // key, so it is ⌥⌘C, as Match Case is.
    let clashes = all(bar).filter {
      !$0.keyEquivalent.isEmpty
        && keys.contains(id($0.keyEquivalent, $0.keyEquivalentModifierMask))
    }
    #expect(
      clashes.map(\.title) == [MainMenu.copyWholeTranscriptTitle],
      "none of find's keys is a menu item's, but Copy Whole Transcript's")
    #expect(EditorFindKey.allCases.map(\.symbols) == [
      "⌘F", "⌥⌘F", "⌘E", "⇧⌘E", "⌘G", "⇧⌘G", "⌥⌘C", "⌥⌘W", "⌥⌘R",
    ])
  }

  @Test func goToLineIsFreeInTheMenuBar() {
    let manager = WindowManager(
      notifier: nil, factory: FakeSessionPaneFactory(), hosts: HostStore(fileURL: nil))
    let bar = MainMenu.build(
      file: FileMenuOwner(manager: manager).menu, view: ViewMenuOwner(manager: manager).menu,
      agent: AgentMenuOwner(manager: manager).menu)
    func all(_ menu: NSMenu) -> [NSMenuItem] {
      menu.items.flatMap { [$0] + ($0.submenu.map(all) ?? []) }
    }
    let taken = all(bar).contains {
      $0.keyEquivalent.lowercased() == String(EditorJump.key)
        && $0.keyEquivalentModifierMask.intersection([.command, .shift, .option, .control]) == .command
    }
    #expect(!taken)
    #expect(!EditorFindKey.allCases.contains { $0.key == EditorJump.key && $0.modifiers == .command })
  }

  private func key(_ typed: String, _ flags: NSEvent.ModifierFlags) throws -> NSEvent {
    try #require(
      NSEvent.keyEvent(
        with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0,
        context: nil, characters: typed, charactersIgnoringModifiers: typed, isARepeat: false,
        keyCode: 5))
  }

  /// A key matches its exact modifiers, Shift's capital and Caps Lock aside (review of
  /// macs-5, item 113359).
  @Test func aKeyEquivalentMatchesExactlyItsModifiers() throws {
    let shiftG = try key("G", [.command, .shift])
    let commandG = try key("g", .command)
    let capsG = try key("G", [.command, .capsLock])
    #expect(EditorKeyEquivalent.matches(shiftG, key: "g", modifiers: [.command, .shift]))
    #expect(!EditorKeyEquivalent.matches(shiftG, key: "g", modifiers: .command))
    #expect(!EditorKeyEquivalent.matches(commandG, key: "g", modifiers: [.command, .shift]))
    #expect(EditorKeyEquivalent.matches(commandG, key: "g", modifiers: .command))
    #expect(EditorKeyEquivalent.matches(capsG, key: "g", modifiers: .command))
    #expect(EditorFindKey.key(for: shiftG) == .previous)
  }
}
