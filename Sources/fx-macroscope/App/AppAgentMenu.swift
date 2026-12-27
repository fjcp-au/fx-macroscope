import AppKit
import MacroHarness
import MacsModel
import MacsTerminal

/// The Agent menu (the human, 22 Nov, backlog `20261122050650`; it replaced the Tools menu;
/// laid out in the human's order by fx-agents-arch's `docs/2026-12-06-menus-redesign-design.md`,
/// item 153440, macs-14), owned by `AgentMenuOwner` (each item's target, via
/// `NSMenuItemValidation`, as the File menu's owner). Its lines, a divider between each
/// (`lines`):
/// - New Agent (on the selected microspace or folder), New Scratch Agent, New Shell (⌥ for
///   New Unsandboxed Shell)
/// - Start, Restart, Sleep, Wake, Stop the Turn (Deny at an approval), Stop After This Turn,
///   Carry On, Stop Now, on what is in front (`Target`; Stop the Turn on the key window's
///   transcript)
/// - Sleep Idle Agents, which reaches across every window
/// - Keep Awake, Receive Mail, as ticks
/// - Attach to File…, Attach Agent ▸ (a file row's; greyed for any other), Detach from File
///
/// Rename, the bin and Archive are the File menu's; Use Emergency Provider, Move to New Window
/// and Make a New Agent from This Copy are gone from the menu bar. Shortcuts: ⌘T, ⌥⌘N, ⇧⌘R on
/// both Start and Restart (only one is ever enabled; a hidden item takes the key and fires
/// that one, see `startOrRestart`), ⌘. on Stop the Turn and ⌥⌘. on Stop Now (see
/// `stopTheTurnKey`).
@MainActor
final class AgentMenuOwner: NSObject, NSMenuItemValidation, NSMenuDelegate {
  private weak var manager: WindowManager?
  let menu = NSMenu(title: "Agent")
  /// The divider before each line of agent items, by line: hidden with a line whose items
  /// are all hidden.
  private var dividers: [Int: NSMenuItem] = [:]
  /// Attach Agent ▸: live only while a file row is selected (`adoptableFile`), greyed
  /// otherwise.
  private let adopt = NSMenuItem(title: AgentMenuOwner.adoptTitle, action: nil, keyEquivalent: "")

  /// The agent items' lines, in the human's order (the menus redesign); Attach Agent ▸ goes
  /// after Attach to File…, and Sleep Idle Agents in a line of its own after the first.
  static let lines: [[AgentItem]] = [
    [.start, .restart, .putToSleep, .wake, .stopAfterTurn, .carryOn, .stop],
    [.keepAwake, .receiveMail],
    [.attachToFile, .detach],
  ]

  /// What the agent items act on: an agent (the selected row's);
  /// a shell (its window, or its selected row); or several selected rows, whatever they are
  /// (macs-d: `AppModel.menuBarCan`).
  enum Target {
    case agent(AppModel, AgentSubject)
    case shell(AppModel, ShellPlace)
    case several(AppModel)
  }

  init(manager: WindowManager) {
    self.manager = manager
    super.init()
    // One kind of agent session: `/provider claude-code-…` moves a conversation onto
    // Claude Code. ⌥⌘N for a scratch agent: the other flavour of ⌘N, and free.
    add("New Agent", key: "t", action: #selector(newAgentSession))
    add("New Scratch Agent", key: "n", also: .option, action: #selector(newScratchConversation))
    // New Shell, and New Unsandboxed Shell as its alternate while ⌥ is held: no key, as on
    // an agent's row (macs-9).
    let shell = NSMenuItem(
      title: SlotHeader.newShellTitle, action: #selector(newShell(_:)), keyEquivalent: "")
    shell.target = self
    menu.addItem(shell)
    let unsandboxed = NSMenuItem(
      title: SlotHeader.newUnsandboxedShellTitle, action: #selector(newUnsandboxedShell(_:)),
      keyEquivalent: "")
    unsandboxed.keyEquivalentModifierMask = .option
    unsandboxed.isAlternate = true
    unsandboxed.target = self
    menu.addItem(unsandboxed)
    // A file row's Attach Agent: its agents are listed as the menu opens. Its own action,
    // set after the submenu (which would set `submenuAction:`), greys it through
    // `validateMenuItem`, as File › Open With ▸ is.
    adopt.submenu = NSMenu(title: Self.adoptTitle)
    adopt.target = self
    adopt.action = #selector(attachAgentMenu(_:))
    menu.addItem(.separator())
    // ⇧⌘R: AppKit gives a key to the first item that has it, even a greyed or hidden one,
    // and fires nothing then; so this hidden item, ahead of Start and Restart (which show the
    // key), takes it and fires whichever of the two is enabled (`OutsideAgentMenuKeyTests`).
    let startOrRestart = NSMenuItem(
      title: Self.startOrRestartTitle, action: #selector(startOrRestart(_:)), keyEquivalent: "r")
    startOrRestart.keyEquivalentModifierMask = [.command, .shift]
    startOrRestart.isHidden = true
    startOrRestart.allowsKeyEquivalentWhenHidden = true
    startOrRestart.target = self
    menu.addItem(startOrRestart)
    for (index, line) in Self.lines.enumerated() {
      if index > 0 {
        let divider = NSMenuItem.separator()
        menu.addItem(divider)
        dividers[index] = divider
      }
      for agentItem in line {
        if agentItem == .stopAfterTurn { menu.addItem(stopTheTurnItem()) }
        menu.addItem(item(for: agentItem))
        if agentItem == .attachToFile { menu.addItem(adopt) }
      }
      if index == 0 {
        menu.addItem(.separator())
        let pause = NSMenuItem(
          title: Self.pauseIdleTitle, action: #selector(pauseInactiveSessions), keyEquivalent: "")
        pause.target = self
        menu.addItem(pause)
      }
    }
    menu.delegate = self
  }

  /// Before the menu opens (and before its items are validated, which a hidden item may
  /// not be): `showOffered`, and Attach Agent's agents.
  func menuNeedsUpdate(_ menu: NSMenu) {
    showOffered()
    fillAdopt()
  }

  /// Attach Agent ▸ for the selected file: one item per agent of its microspace that
  /// can adopt it (`adoptTargets`), else one greyed line saying there is none; empty, and
  /// the item greyed, unless a file row is selected.
  func fillAdopt() {
    guard let submenu = adopt.submenu else { return }
    submenu.removeAllItems()
    guard let model = resolvedModel, let file = adoptableFile(in: model) else { return }
    let sessions = model.adoptTargets(for: file)
    for session in sessions {
      let item = NSMenuItem(
        title: session.title, action: #selector(adoptFile(_:)), keyEquivalent: "")
      item.representedObject = session.id
      item.target = self
      submenu.addItem(item)
    }
    if sessions.isEmpty {
      submenu.addItem(NSMenuItem(title: Self.noAdopterNote, action: nil, keyEquivalent: ""))
    }
  }

  nonisolated static let adoptTitle = "Attach Agent"
  nonisolated static let noAdopterNote = "No running agent in its microspace"

  /// Hides each agent item the target doesn't offer (`AppModel.offers`), and a line's
  /// divider when none of the line is offered (Attach Agent ▸ is always there); shows the
  /// rest.
  func showOffered() {
    let target = self.target
    let offered: (AgentItem) -> Bool = { item in Self.offers(item, on: target) }
    for item in menu.items {
      guard let agentItem = item.representedObject as? AgentItem else { continue }
      item.isHidden = !offered(agentItem)
    }
    for (index, line) in Self.lines.enumerated() {
      dividers[index]?.isHidden = !(line.contains(where: offered) || line.contains(.attachToFile))
    }
  }

  /// The item is in the menu for this target. With nothing in front, Carry On and Stop
  /// After This Turn are hidden: neither is known to be offered before an agent's harness
  /// says `agent-stop`. A shell has no turns, so the same two are hidden on one; the rest
  /// follow its agent's.
  private static func offers(_ item: AgentItem, on target: Target?) -> Bool {
    switch target {
    case .agent(let model, let subject): model.offers(item, for: subject)
    case .shell(let model, let place):
      item != .carryOn && item != .stopAfterTurn
        && model.offers(item, for: model.shellAgent(place.owner))
    case .several(let model):
      // Shown when some selected agent offers it (greyed unless all do); else as on nothing.
      if let agents = model.selectedAgents, !agents.isEmpty {
        agents.contains { model.offers(item, for: $0) }
      } else {
        item != .carryOn && item != .stopAfterTurn
      }
    case nil: item != .carryOn && item != .stopAfterTurn
    }
  }

  nonisolated static let pauseIdleTitle = "Sleep Idle Agents"
  nonisolated static let startOrRestartTitle = "Start or Restart"

  /// Start and Restart, as the menu holds them.
  private var startAndRestart: [NSMenuItem] {
    menu.items.filter {
      guard let agentItem = $0.representedObject as? AgentItem else { return false }
      return agentItem == .start || agentItem == .restart
    }
  }

  /// Whether the item's target enables it now.
  private static func isEnabled(_ item: NSMenuItem) -> Bool {
    (item.target as? NSMenuItemValidation)?.validateMenuItem(item) ?? false
  }

  /// ⇧⌘R: whichever of Start and Restart is enabled, as if it were chosen.
  @objc func startOrRestart(_ sender: NSMenuItem) {
    guard let item = startAndRestart.first(where: Self.isEnabled) else { return }
    menu.performActionForItem(at: menu.index(of: item))
  }

  /// ⌘. is the transcript's: Stop the Turn, or Deny at an approval (034812, macs-2). The
  /// menu bar sees a key before the window, so this item does what the transcript's ⌘.
  /// buttons do (`ProtocolPane.stopTheTurn`). Greyed, it still takes the key (AppKit gives a
  /// key to the first item that has it, greyed or not), and nothing runs.
  /// Stop Now is on ⌥⌘. (⇧⌘. went to Show Hidden Files, the Finder's key). A shifted
  /// key is spelt by what it types, as Show Hidden Files' ⇧⌘. is ">": spelt "." with ⇧ in
  /// the mask, an item matches a plain ⌘. and never ⇧⌘. (v1.29.3 to v1.30.19; arch
  /// backlog 20261107055449-interrupt-key-not-working). ⌥ is not like ⇧: AppKit matches it
  /// in the mask, by the key's unmodified character.
  static let stopTheTurnKey = "."
  static let stopNowMask: NSEvent.ModifierFlags = [.command, .option]

  nonisolated static let stopTheTurnTitle = "Stop the Turn"
  nonisolated static let denyTitle = "Deny"

  /// Stop the Turn (⌘.): titled Deny while an approval waits, greyed with nothing to stop.
  private func stopTheTurnItem() -> NSMenuItem {
    let item = NSMenuItem(
      title: Self.stopTheTurnTitle, action: #selector(stopTheTurn(_:)),
      keyEquivalent: Self.stopTheTurnKey)
    item.keyEquivalentModifierMask = .command
    item.target = self
    return item
  }

  /// The agent in the key window's transcript, as the transcript's own ⌘. finds it: the
  /// shown agent, else the selected file's attached agent beside it (103935). Nil when the
  /// key window is no macrospace's (Settings, a sheet, an alert), so Stop the Turn is greyed:
  /// it still takes ⌘., as a greyed item does, and nothing runs. The key window is the
  /// manager's `currentKeyWindow`, as the other menus see it: a test process never has one,
  /// and stands in for it (021401). A test may set its own pane.
  lazy var keyWindowPane: () -> ProtocolPane? = { [weak self] in
    guard let manager = self?.manager, let key = manager.currentKeyWindow(),
      let entry = manager.entries.first(where: { $0.window === key && !$0.isHeadless })
    else { return nil }
    let model = entry.model
    model.activate(entry.macroWindow)
    return model.shownAgentPane ?? model.selectedViewer.flatMap { model.filePane(of: $0) }
  }

  /// ⌘.: the key window's agent's turn stopped, or its approval denied.
  @objc func stopTheTurn(_ sender: Any?) {
    keyWindowPane()?.stopTheTurn()
  }

  private func item(for agentItem: AgentItem) -> NSMenuItem {
    let item = NSMenuItem(
      title: AppModel.title(of: agentItem), action: #selector(performAgentItem(_:)),
      keyEquivalent: "")
    switch agentItem {
    // Both show the key; the hidden Start or Restart item takes it (see `init`).
    case .start, .restart:
      item.keyEquivalent = "r"
      item.keyEquivalentModifierMask = [.command, .shift]
    case .stop:
      item.keyEquivalent = Self.stopTheTurnKey
      item.keyEquivalentModifierMask = Self.stopNowMask
    default: break
    }
    item.representedObject = agentItem
    item.target = self
    return item
  }

  /// Every shortcut includes ⌘; `also` adds the tier's modifier on top.
  private func add(
    _ title: String, key: String, also: NSEvent.ModifierFlags = [], action: Selector
  ) {
    let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
    item.keyEquivalentModifierMask = also.union(.command)
    item.target = self
    menu.addItem(item)
  }

  /// Every open window's model.
  private var models: [AppModel] { manager?.models ?? [] }

  /// The model whose menu is being shown: the key window's, else the most recently key one.
  private var resolvedModel: AppModel? { manager?.keyModel }

  /// The file Attach Agent acts on, if any.
  private func adoptableFile(in model: AppModel) -> URL? { model.adoptableFile() }

  /// What the agent items act on: several selected rows (whichever was selected first),
  /// else the selected shell row, else the selected row's agent.
  var target: Target? {
    guard let model = resolvedModel else { return nil }
    if model.hasMultiSelection { return .several(model) }
    if let place = model.macroWindow.panels.selectedShell { return .shell(model, place) }
    guard let subject = model.selectedAgent else { return nil }
    return .agent(model, subject)
  }

  /// Whose shells New Shell opens one of: the agent's, or the shell's own agent's.
  private var shellOwner: (AppModel, UUID)? {
    switch target {
    case .agent(let model, .session(let id)): (model, id)
    case .shell(let model, let place): (model, place.owner)
    case .several, nil: nil
    }
  }

  func validateMenuItem(_ item: NSMenuItem) -> Bool {
    switch item.action {
    case #selector(newAgentSession):
      item.toolTip = nil
      guard let model = resolvedModel else { return false }
      let enabled = model.canNewAgentOnSelection()
      if !enabled, model.hasMultiSelection {
        item.toolTip = model.menuBarNote(SelectionAction.newSession)
      }
      return enabled
    case #selector(newScratchConversation):
      return manager?.canMakeScratch == true
    case #selector(startOrRestart(_:)):
      return startAndRestart.contains(where: Self.isEnabled)
    case #selector(stopTheTurn(_:)):
      let stop = keyWindowPane()?.turnStop
      if case .deny = stop {
        item.title = Self.denyTitle
      } else {
        item.title = Self.stopTheTurnTitle
      }
      return stop != nil
    case #selector(newShell(_:)), #selector(newUnsandboxedShell(_:)):
      guard let (model, owner) = shellOwner else { return false }
      let sandboxed = item.action == #selector(newShell(_:))
      return model.shells(of: owner)?.canOpen(sandboxed: sandboxed) == true
    case #selector(performAgentItem(_:)):
      guard let agentItem = item.representedObject as? AgentItem else { return false }
      let (enabled, tip, mark) = Self.validate(agentItem, on: target)
      item.state = mark
      item.toolTip = tip
      return enabled
    case #selector(adoptFile(_:)), #selector(attachAgentMenu(_:)):
      guard let model = resolvedModel else { return false }
      return adoptableFile(in: model) != nil
    case #selector(pauseInactiveSessions):
      if let (model, ids) = selectedMicrospaces {
        return ids.contains { !model.inactiveSessionIDs(in: $0).isEmpty }
      }
      return models.contains { !$0.inactiveSessionIDs().isEmpty }
    default: return false
    }
  }

  /// Whether the item is enabled on the target, its tooltip, and its mark: a tick, a dash
  /// (Receive Mail on a recipient by default), or none.
  /// Several selected rows go by the lot (`AppModel.menuBarCan`), as Finder's menu bar does,
  /// with no mark: one agent's would not be true of them all.
  private static func validate(
    _ agentItem: AgentItem, on target: Target?
  ) -> (enabled: Bool, tip: String?, mark: NSControl.StateValue) {
    switch target {
    case .agent(let model, let subject):
      let mark: NSControl.StateValue =
        model.isChosen(agentItem, for: subject)
        ? .on : model.isDashed(agentItem, for: subject) ? .mixed : .off
      return (model.canDo(agentItem, on: subject), model.tip(for: agentItem, on: subject), mark)
    case .several(let model):
      return (model.menuBarCan(agentItem), model.menuBarNote(agentItem), .off)
    case .shell(let model, let place):
      // Stop Now stops the shell's running command (macs-14); the rest are an agent's.
      switch agentItem {
      case .stop:
        return (model.shells(of: place.owner)?.shell(place.name)?.canStop == true, nil, .off)
      default:
        return (false, AppModel.notForShellNote, .off)
      }
    case nil:
      return (false, nil, .off)
    }
  }

  // MARK: Actions

  @objc private func newAgentSession() {
    resolvedModel?.newAgentOnSelection()
  }

  /// The selected file becomes the chosen agent's (Attach Agent ▸).
  @objc private func adoptFile(_ sender: NSMenuItem) {
    guard let model = resolvedModel, let file = adoptableFile(in: model),
      let id = sender.representedObject as? Session.ID
    else { return }
    model.adopt(file, into: id)
  }

  /// Attach Agent ▸ itself: its agents are its submenu's; this action only lets
  /// `validateMenuItem` grey it.
  @objc private func attachAgentMenu(_ sender: NSMenuItem) {}

  @objc private func newScratchConversation() { manager?.newScratchConversation() }

  @objc private func newShell(_ sender: NSMenuItem) { openShell(sandboxed: true) }

  @objc private func newUnsandboxedShell(_ sender: NSMenuItem) { openShell(sandboxed: false) }

  /// A new shell under its agent, as the row's New Shell makes one (macs-9).
  private func openShell(sandboxed: Bool) {
    guard let (model, owner) = shellOwner, let shells = model.shells(of: owner),
      shells.canOpen(sandboxed: sandboxed)
    else { return }
    shells.open(sandboxed: sandboxed)
    model.setShellsExpanded(owner, true)
  }

  @objc func performAgentItem(_ sender: NSMenuItem) {
    guard let agentItem = sender.representedObject as? AgentItem else { return }
    switch target {
    case .agent(let model, let subject):
      model.perform(agentItem, on: subject)
    case .several(let model):
      model.menuBarPerform(agentItem)
    case .shell(let model, let place):
      if agentItem == .stop { model.shells(of: place.owner)?.stop(place.name) }
    case nil: break
    }
  }

  /// Three blank Enters for every session idle at its prompt (the human, 28 Oct): in the
  /// selected microspaces when any are selected, as their rows' own item does (macs-d), else
  /// in every window. Working sessions, open asks and agents that never sleep are left alone.
  @objc func pauseInactiveSessions() {
    if let (model, ids) = selectedMicrospaces {
      for id in ids { model.pauseInactiveSessions(in: id) }
      return
    }
    for model in models { model.pauseInactiveSessions() }
  }

  /// The selected microspaces of the window in front, when any are selected. A microspace row that shares its one session is that session's row, so
  /// it isn't counted here: the item then acts on every window, though the row's own menu
  /// puts that microspace's idle agents to sleep (a rare case).
  private var selectedMicrospaces: (AppModel, [MicroSpace.ID])? {
    guard let model = resolvedModel else { return nil }
    let ids = model.selectedMicrospaceIDs
    return ids.isEmpty ? nil : (model, ids)
  }
}
