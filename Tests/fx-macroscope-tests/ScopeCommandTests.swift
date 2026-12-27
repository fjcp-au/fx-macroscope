import AppKit
import Foundation
import Testing

@testable import fx_macroscope
import MacsModel

/// Scope commands (022606): the composer keeps them from the agent, and each performs its
/// menu-bar item, so the menu's rules hold for both ways in.
@MainActor
struct ScopeCommandTests {
  /// A menu item's owner that records what it was asked, and validates as told.
  final class Owner: NSObject, NSMenuItemValidation {
    var enabled = true
    var performed: [String] = []
    func validateMenuItem(_ item: NSMenuItem) -> Bool { enabled }
    @objc func act(_ item: NSMenuItem) { performed.append(item.title) }
  }

  /// A menu bar holding one submenu with `items`, each targeting `owner`.
  private func menuBar(_ owner: Owner, _ items: [(String, String?, NSControl.StateValue)]) -> NSMenu {
    let sub = NSMenu(title: "View")
    for (title, represented, state) in items {
      let item = NSMenuItem(title: title, action: #selector(Owner.act(_:)), keyEquivalent: "")
      item.target = owner
      item.representedObject = represented
      item.state = state
      sub.addItem(item)
    }
    let bar = NSMenu(title: "Main")
    let top = NSMenuItem(title: "View", action: nil, keyEquivalent: "")
    top.submenu = sub
    bar.addItem(top)
    return bar
  }

  private func want(_ represented: String?, _ state: NSControl.StateValue? = nil) -> ScopeMenuItem {
    ScopeMenuItem(match: .action(#selector(Owner.act(_:)), represented: represented), wants: state)
  }

  @Test func plainTextAndOtherSlashCommandsGoToTheAgent() {
    #expect(ScopeCommand.parse("hello") == nil)
    #expect(ScopeCommand.parse("/stay-awake-on") == nil)
    #expect(ScopeCommand.parse("/view-wrap-on\nand more") == nil)
  }

  @Test func modesParseByTitleOrNameAnyCase() throws {
    guard case .menu(let name, let item) = try #require(ScopeCommand.parse(" /VIEW-COLUMN Active ")) else {
      Issue.record("not a menu command")
      return
    }
    #expect(name == "/view-column")
    #expect(ScopeCommand.parse("/view-column active") == .menu(name, item))
    #expect(ScopeCommand.parse("/view-column inactive") != .menu(name, item), "gone in macs-8")
    #expect(item.wants == .on)
  }

  /// A two-word filter parses by its title (`all agents`) or its name (`allAgents`), any case.
  @Test func aTwoWordModeParsesByTitleOrName() throws {
    let item = try #require(ScopeCommand.parse("/view-column all agents"))
    guard case .menu("/view-column", _) = item else {
      Issue.record("/view-column all agents parsed as \(item)")
      return
    }
    #expect(ScopeCommand.parse("/view-column allAgents") == item)
    #expect(ScopeCommand.parse("/View-Column All Agents") == item)
    #expect(ScopeCommand.parse("/view-column all files") != item)
    #expect(
      ScopeCommand.parse("/view-column all")
        == .usage("Type /view-column and one of: selected, attention, active, all agents, all files."))
  }

  @Test func wrongArgumentsGiveUsage() {
    #expect(ScopeCommand.parse("/view-layout") == .usage("Type /view-layout and one of: columns, tabs."))
    #expect(ScopeCommand.parse("/view-wrap-on now") == .usage("Type /view-wrap-on on its own."))
  }

  @Test func rowOnlyCommandsAreKeptWithANote() {
    #expect(ScopeCommand.parse("/favorite-on") == .elsewhere("/favorite-on"))
    // Reveal in Files and Close Content Column left the View menu (finding 35).
    #expect(ScopeCommand.parse("/view-reveal") == .elsewhere("/view-reveal"))
    #expect(ScopeCommand.parse("/view-side-close") == .elsewhere("/view-side-close"))
    #expect(ScopeCommand.elsewhereNote("/copy-address") == "FXMacroscope doesn't act on /copy-address from the composer yet.")
    #expect(ScopeMenu.note(.missing, command: "/view-reveal") == "FXMacroscope can't find the menu item for /view-reveal.")
  }

  @Test func performsTheMatchingItem() {
    let owner = Owner()
    let bar = menuBar(owner, [("Active", "active", .off), ("Files", "files", .off)])
    #expect(ScopeMenu.perform(want("files", .on), in: bar) == .done)
    #expect(owner.performed == ["Files"])
  }

  @Test func alreadySoDoesNothing() {
    let owner = Owner()
    let bar = menuBar(owner, [("Wrap Lines", nil, .on)])
    #expect(ScopeMenu.perform(want(nil, .on), in: bar) == .already)
    #expect(ScopeMenu.perform(want(nil, .off), in: bar) == .done)
    #expect(owner.performed == ["Wrap Lines"])
  }

  @Test func titledItemActsOnlyWhenItSwitchesTheWayAsked() {
    let owner = Owner()
    let bar = menuBar(owner, [("Column View", nil, .off)])
    var columns = want(nil)
    columns.whenTitled = "Column View"
    var tabs = want(nil)
    tabs.whenTitled = "Tab View"
    #expect(ScopeMenu.perform(tabs, in: bar) == .already)
    #expect(ScopeMenu.perform(columns, in: bar) == .done)
  }

  @Test func greyedOutItemIsNotPerformed() {
    let owner = Owner()
    owner.enabled = false
    let bar = menuBar(owner, [("Reveal in Files", nil, .off)])
    let outcome = ScopeMenu.perform(want(nil), in: bar)
    #expect(outcome == .unavailable(title: "Reveal in Files"))
    #expect(owner.performed.isEmpty)
    #expect(ScopeMenu.note(outcome, command: "/view-reveal") != nil)
  }

  @Test func missingItemIsMissing() {
    #expect(ScopeMenu.perform(want("x"), in: NSMenu(title: "Main")) == .missing)
    #expect(ScopeMenu.perform(want("x"), in: nil) == .missing)
  }

  /// Every command the composer acts on, and every mode, finds its item in the real menu
  /// bar, as `AppDelegate` builds it (the title-matched ones included).
  @Test func everyMenuCommandFindsItsItemInTheRealMenuBar() {
    let manager = WindowManager(
      notifier: nil, factory: FakeSessionPaneFactory(), hosts: HostStore(fileURL: nil))
    let file = FileMenuOwner(manager: manager)
    let view = ViewMenuOwner(manager: manager)
    let agent = AgentMenuOwner(manager: manager)
    let window = WindowMenuOwner(manager: manager)
    let bar = MainMenu.build(
      file: file.menu, view: view.menu, go: view.goMenu, agent: agent.menu,
      scratch: window.scratchItem)
    let modes = ScopeCommand.modeCommands
    var typed: [String] = []
    for name in ScopeCommand.family {
      guard let names = modes[name] else {
        typed.append(name)
        continue
      }
      typed += names.map { "\(name) \($0)" }
    }
    var checked: Set<String> = []
    for line in typed {
      switch ScopeCommand.parse(line) {
      case .menu(let name, let item):
        #expect(ScopeMenu.find(item, in: bar) != nil, "\(line) has no item in the menu bar")
        checked.insert(name)
      case .elsewhere: break
      case let other: Issue.record("\(line) parsed as \(String(describing: other))")
      }
    }
    // The title-matched ones, and the arrangement's represented items, are among those checked.
    for name in ["/view-scratch", "/view-window", "/file-open-with", "/file-show-in-finder", "/view-layout"] {
      #expect(checked.contains(name), "\(name) was not checked")
    }
  }

  @Test func aCommandWithAnImageGetsANote() {
    #expect(ScopeCommand.withImageNote("/view-reveal") == "/view-reveal is FXMacroscope's, not the agent's: send the image on its own.")
  }
}
