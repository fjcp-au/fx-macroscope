import AppKit
import EditorCore
import MacroHarness
import MacsModel
import MacsShared
import MacsSharedCore
import MacsTerminal

/// The AppKit drawing of a row's right-click menu (`AppModel.rowMenuPlan`): its groups, a
/// divider between two, each entry an `NSMenuItem` aimed at this builder (021502, moved out
/// of `ListNavigatorController`).
///
/// - **Who draws with it:** column 1's tree and its path bar (`ListNavigatorController`);
///   a transcript's link menu draws the link's plan with it too (`fillLinkMenu`).
/// - **Keep it alive:** an item holds its target weakly, so the owner of the menu holds
///   the builder for as long as the menu can show.
/// - **Close Shell** asks as a sheet on `window()`'s window, or as a dialogue without one.
/// - **Its window** (macs-19): the plan is read, and every item runs, within `macroWindow`,
///   the window whose list drew the menu; nil runs them on the active window.
@MainActor
final class RowMenuBuilder: NSObject {
  let model: AppModel
  let macroWindow: MacroWindow?
  private let window: @MainActor () -> NSWindow?
  /// Where Copy Command and Copy Link put their text: the general pasteboard, unless the
  /// owner has its own (a transcript's).
  private let copyText: @MainActor (String) -> Void

  init(
    model: AppModel, macroWindow: MacroWindow? = nil, window: @escaping @MainActor () -> NSWindow? = { nil },
    copyText: @escaping @MainActor (String) -> Void = { ShellCommandLook.copy($0) }
  ) {
    self.model = model
    self.macroWindow = macroWindow
    self.window = window
    self.copyText = copyText
  }

  /// A selection action's item: the action, and the rows it acts on (never the selection
  /// read when it is chosen).
  struct ActionChoice {
    let action: SelectionAction
    let targets: [SidebarTarget]
  }

  /// The rows' menu: their plan, every item hidden where it can't act. A link's menu
  /// passes its `line`, where the file's Open opens it.
  func fillRowMenu(
    _ menu: NSMenu, rows: [AppModel.SidebarItem], canRename: Bool, line: EditorPlace? = nil
  ) {
    guard !rows.isEmpty else { return }
    let plan = here {
      let targets = rows.map(model.target(of:))
      // What no row can do now is hidden, not greyed (the agent-menus design, decision 2).
      let row = rows.count == 1 ? rows.first : nil
      return model.rowMenuPlan(for: targets, row: row, canRename: canRename, line: line)
    }
    add(plan, to: menu)
    // Several rows: a greyed count line first (D8), and when no action is common one greyed
    // line saying so (D7).
    if rows.count > 1 {
      let hasActions = !menu.items.isEmpty
      menu.insertItem(Self.greyLine(Self.countLine(rows.count)), at: 0)
      if hasActions {
        menu.insertItem(.separator(), at: 1)
      } else {
        menu.addItem(Self.greyLine(Self.nothingInCommonLine(rows.count)))
      }
    }
  }

  /// "3 rows selected".
  static func countLine(_ count: Int) -> String { "\(count) rows selected" }

  /// "Nothing applies to all 3 rows".
  static func nothingInCommonLine(_ count: Int) -> String { "Nothing applies to all \(count) rows" }

  private static func greyLine(_ title: String) -> NSMenuItem {
    let line = NSMenuItem(title: title, action: nil, keyEquivalent: "")
    line.isEnabled = false
    return line
  }

  /// A link's menu (`AppModel.linkMenuPlan`): its row's items for that row alone, or the
  /// menu of a link with no row, then the Link group.
  func fillLinkMenu(_ menu: NSMenu, to url: URL?, line: EditorPlace?, copyText: String) {
    add(here { model.linkMenuPlan(to: url, line: line, copyText: copyText) }, to: menu)
  }

  /// Runs `body` within this menu's window (leadarch's condition 1: an item runs later,
  /// outside any view's `within`).
  @discardableResult
  private func here<Result>(_ body: () throws -> Result) rethrows -> Result {
    try model.within(macroWindow, body)
  }

  /// A plan's groups at the end of `menu`, a divider between two.
  func add(_ plan: [[RowMenuEntry]], to menu: NSMenu) {
    for (index, group) in plan.enumerated() {
      if index > 0 { menu.addItem(.separator()) }
      for entry in group { menu.addItem(menuItem(for: entry)) }
    }
  }

  /// A plan entry's menu item: its title, what it runs, its mark, and its reason when greyed.
  func menuItem(for entry: RowMenuEntry) -> NSMenuItem {
    let item: NSMenuItem
    switch entry.run {
    case .selection(let action, let targets):
      item = menuItem(entry.title, #selector(performAction(_:)), ActionChoice(action: action, targets: targets))
    case .agent(let agentItem, let subject):
      item = menuItem(entry.title, #selector(performAgentItem(_:)), AgentChoice(item: agentItem, subject: subject))
    case .newShell(let owner, let sandboxed):
      item = menuItem(entry.title, #selector(newShell(_:)), NewShellChoice(owner: owner, sandboxed: sandboxed))
    case .shell(let place):
      item = menuItem(entry.title, shellSelector(for: entry.command), place)
    case .copy(let text):
      item = menuItem(entry.title, #selector(copyShellCommand(_:)), text)
    case .adopt(let file, let choices):
      item = NSMenuItem(title: entry.title, action: nil, keyEquivalent: "")
      let submenu = NSMenu(title: entry.title)
      for choice in choices {
        submenu.addItem(
          menuItem(choice.title, #selector(adoptFile(_:)), AdoptChoice(file: file, session: choice.session)))
      }
      item.submenu = submenu
    case .submenu(let groups):
      // Open With ▸ (macs-6): its groups, a divider between two.
      item = NSMenuItem(title: entry.title, action: nil, keyEquivalent: "")
      let submenu = NSMenu(title: entry.title)
      add(groups, to: submenu)
      item.submenu = submenu
    case .dormantAgent, .newAgentHere, .url, .column, .file, .rename, .favourite,
      .renameFavourite, .newWindow, .showOriginal, .openWithApp, .listRoot, .process:
      item = menuItem(entry.title, #selector(performEntry(_:)), entry)
    }
    item.state = entry.state
    MenuSymbols.decorate(item, symbol: MenuSymbols.symbol(for: entry))
    if let reason = entry.disabledReason {
      item.isEnabled = false
      item.toolTip = reason
    }
    return item
  }

  /// A shell row's item's handler, by its command.
  private func shellSelector(for command: RowCommand) -> Selector {
    switch command {
    case .stopNow: #selector(stopShell(_:))
    case .closeShell: #selector(closeShell(_:))
    default: #selector(openShellInNewColumn(_:))
    }
  }

  /// A plan entry the model runs as it is.
  @objc private func performEntry(_ sender: NSMenuItem) {
    guard let entry = sender.representedObject as? RowMenuEntry else { return }
    here { model.perform(entry) }
  }

  @objc private func performAction(_ sender: NSMenuItem) {
    guard let choice = sender.representedObject as? ActionChoice else { return }
    here { model.performSelection(choice.action, on: choice.targets) }
  }

  /// An agent item on a row: the item, and the agent it acts on.
  private struct AgentChoice {
    let item: AgentItem
    let subject: AgentSubject
  }

  /// New Shell's or New Unsandboxed Shell's choice: the agent, and which kind.
  private struct NewShellChoice {
    let owner: UUID
    let sandboxed: Bool
  }

  @objc private func performAgentItem(_ sender: NSMenuItem) {
    guard let choice = sender.representedObject as? AgentChoice else { return }
    here { model.perform(choice.item, on: choice.subject) }
  }

  @objc private func newShell(_ sender: NSMenuItem) {
    guard let choice = sender.representedObject as? NewShellChoice,
      let shells = model.shells(of: choice.owner)
    else { return }
    shells.open(sandboxed: choice.sandboxed)
    here { model.setShellsExpanded(choice.owner, true) }
  }

  @objc private func stopShell(_ sender: NSMenuItem) {
    guard let place = sender.representedObject as? ShellPlace else { return }
    model.shells(of: place.owner)?.stop(place.name)
  }

  @objc private func copyShellCommand(_ sender: NSMenuItem) {
    guard let text = sender.representedObject as? String else { return }
    copyText(text)
  }

  @objc private func openShellInNewColumn(_ sender: NSMenuItem) {
    guard let place = sender.representedObject as? ShellPlace else { return }
    here { model.openInNewColumn(place) }
  }

  /// Close Shell: at once, or after the same question as the shell's header asks while its
  /// command runs (`FolderShells.closeNeedsAsking`), as a sheet on the window.
  @objc private func closeShell(_ sender: NSMenuItem) {
    guard let place = sender.representedObject as? ShellPlace,
      let shells = model.shells(of: place.owner)
    else { return }
    guard shells.closeNeedsAsking(place.name) else {
      shells.close(place.name)
      return
    }
    let alert = NSAlert()
    alert.alertStyle = .warning
    alert.messageText = ShellCommandLook.closeQuestion(place.name)
    alert.informativeText = ShellCommandLook.closeMessage
    alert.addButton(withTitle: SlotHeader.closeShellTitle).hasDestructiveAction = true
    alert.addButton(withTitle: "Cancel")
    guard let window = window() else {
      if alert.runModal() == .alertFirstButtonReturn { shells.close(place.name) }
      return
    }
    alert.beginSheetModal(for: window) { [weak self] response in
      guard response == .alertFirstButtonReturn else { return }
      self?.model.shells(of: place.owner)?.close(place.name)
    }
  }

  /// A file's Attach Agent ▸ choice: the file, and the folder agent it joins.
  private struct AdoptChoice {
    let file: URL
    let session: Session.ID
  }

  @objc private func adoptFile(_ sender: NSMenuItem) {
    guard let choice = sender.representedObject as? AdoptChoice else { return }
    here { model.adopt(choice.file, into: choice.session) }
  }

  /// A row menu's item, aimed at this builder, carrying `object`.
  private func menuItem(_ title: String, _ action: Selector, _ object: Any) -> NSMenuItem {
    let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
    item.target = self
    item.representedObject = object
    return item
  }
}
