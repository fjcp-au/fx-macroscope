import AppKit
import MacsModel
import MacsSharedCore

/// The View and Go menus, owned by `ViewMenuOwner` (each item's target, via
/// `NSMenuItemValidation`, as the File and Agent menus' owners): how the key window shows
/// its macrospace (View), and moving through its places and the shown agent's tabs (Go).
@MainActor
final class ViewMenuOwner: NSObject, NSMenuItemValidation, NSMenuDelegate {
  private weak var manager: WindowManager?
  let menu = NSMenu(title: "View")
  /// The Go menu (the tour's findings 32, 37 and 42): Back and Forward alone (macs-12);
  /// after View in the menu bar, as in Finder.
  let goMenu = NSMenu(title: "Go")
  /// Show Next Tab and Show Previous Tab, aimed here, for the Window menu (umacs-4).
  let windowTabItems: [NSMenuItem]

  init(manager: WindowManager) {
    self.manager = manager
    windowTabItems = Self.tabItems()
    super.init()
    for item in Self.goItems() {
      item.target = self
      goMenu.addItem(item)
    }
    for item in windowTabItems { item.target = self }
    // One flat menu, a group per line of the design, a divider between each (macs-12,
    // fx-agents-arch's `docs/2026-12-06-menus-redesign-design.md`): a panel's item says
    // Show or Hide; a mode or an option is ticked. A divider last, so the Enter Full
    // Screen item AppKit adds below it, with the system's key, sits apart (finding 41).
    for (index, group) in Self.viewGroups().enumerated() {
      if index > 0 { menu.addItem(.separator()) }
      for item in group { menu.addItem(item) }
    }
    menu.addItem(.separator())
    Self.aim(menu, at: self)
    for item in menu.items where item.submenu != nil && Self.splitAxis(of: item) != nil {
      item.submenu?.delegate = self
    }
  }

  static let splitRightTitle = "Split Right"
  static let splitDownTitle = "Split Down"
  static let closeLeafTitle = "Close Leaf"
  static let resetLayoutTitle = "Reset Layout"

  /// The axis a Split holder stands for (its title).
  static func splitAxis(of item: NSMenuItem) -> ContentTree.Axis? {
    switch item.title {
    case splitRightTitle: .row
    case splitDownTitle: .column
    default: nil
    }
  }

  /// Split Right and Split Down, each a submenu of the contents to put in the new leaf
  /// (filled when it opens), and Close Leaf: on the active column's leaf (050702).
  static func splitItems() -> [NSMenuItem] {
    let holders = [splitRightTitle, splitDownTitle].map { title in
      let holder = NSMenuItem(title: title, action: nil, keyEquivalent: "")
      holder.submenu = NSMenu(title: title)
      return holder
    }
    let close = NSMenuItem(
      title: closeLeafTitle, action: #selector(ViewMenuOwner.closeActiveLeaf(_:)), keyEquivalent: "")
    let reset = NSMenuItem(
      title: resetLayoutTitle, action: #selector(ViewMenuOwner.resetLayout(_:)), keyEquivalent: "")
    return holders + [close, reset]
  }

  /// Drops the selected item's own tree, so its kind's default shows again (050702).
  @objc func resetLayout(_ item: NSMenuItem) {
    manager?.keyModel?.resetLayout()
  }

  /// Fills a Split submenu with the contents the active leaf's neighbour can show.
  func menuNeedsUpdate(_ menu: NSMenu) {
    menu.removeAllItems()
    guard let model = manager?.keyModel, model.hasMacroSpace, model.activeLeafAnchor != nil,
      let axis = menu.title == Self.splitRightTitle ? ContentTree.Axis.row
        : menu.title == Self.splitDownTitle ? .column : nil
    else { return }
    for choice in model.splitChoices {
      let entry = NSMenuItem(
        title: RowColumnLook.title(of: choice, in: model),
        action: #selector(splitActiveLeaf(_:)), keyEquivalent: "")
      entry.target = self
      entry.representedObject = RowColumnMenuView.SplitRequest(axis: axis, content: choice)
      menu.addItem(entry)
    }
  }

  @objc func splitActiveLeaf(_ item: NSMenuItem) {
    guard let model = manager?.keyModel, let anchor = model.activeLeafAnchor,
      let request = item.representedObject as? RowColumnMenuView.SplitRequest
    else { return }
    model.splitLeaf(holding: anchor, along: request.axis, showing: request.content)
  }

  @objc func closeActiveLeaf(_ item: NSMenuItem) {
    guard let model = manager?.keyModel, let anchor = model.activeLeafAnchor else { return }
    model.closeLeaf(holding: anchor)
  }

  /// The View menu's groups, top to bottom, with no target.
  static func viewGroups() -> [[NSMenuItem]] {
    [
      favouritesItems(), navigationItems(), arrangementItems(), splitItems(), fileKindItems(),
      [conversationItem()], transcriptModeItems(), [wrapItem()],
    ]
  }

  /// A submenu's item: `title`, holding `items`, each one with an action aimed at `target`,
  /// a nested submenu's too (nil leaves them as they are).
  static func holder(_ title: String, items: [NSMenuItem], target: AnyObject?) -> NSMenuItem {
    let submenu = NSMenu(title: title)
    for item in items {
      submenu.addItem(item)
    }
    if let target { aim(submenu, at: target) }
    let holder = NSMenuItem(title: title, action: nil, keyEquivalent: "")
    holder.submenu = submenu
    return holder
  }

  /// Aims every item of `menu` with an action, and of its submenus, at `target`; a submenu's
  /// own item keeps AppKit's `submenuAction:` and its target.
  private static func aim(_ menu: NSMenu, at target: AnyObject) {
    for item in menu.items {
      if item.action != nil, item.submenu == nil { item.target = target }
      if let submenu = item.submenu { aim(submenu, at: target) }
    }
  }

  /// Column 0 shown or hidden (macs-3, AppKit 4), with no key (the tour's finding 33).
  static func favouritesItems() -> [NSMenuItem] {
    [
      NSMenuItem(
        title: favouritesTitle(hidden: false), action: #selector(ViewMenuOwner.toggleFavourites(_:)),
        keyEquivalent: "")
    ]
  }

  /// Column 1 shown or hidden, in the key window alone (macs-21), on ⌃⌘S, the Mac's key for
  /// a sidebar; Omniservices and Macroservices shown or hidden (item 133730), no key; then
  /// Visible Items ▸ (the agent filters and the hidden files).
  static func navigationItems() -> [NSMenuItem] {
    let navigation = NSMenuItem(
      title: navigationTitle(hidden: false), action: #selector(ViewMenuOwner.toggleNavigation(_:)),
      keyEquivalent: "s")
    navigation.keyEquivalentModifierMask = [.control, .command]
    let services = NSMenuItem(
      title: servicesTitle(shown: true), action: #selector(ViewMenuOwner.toggleServices(_:)),
      keyEquivalent: "")
    return [navigation, services, holder(visibleItemsTitle, items: filterItems(), target: nil)]
  }

  /// Wrap Lines (backlog 20261123002746), ticked while the shown panel that has the choice
  /// wraps, disabled, never hidden, when no panel on screen has one.
  static func wrapItem() -> NSMenuItem {
    NSMenuItem(
      title: wrapLinesTitle, action: #selector(ViewMenuOwner.toggleLineWrap(_:)), keyEquivalent: "")
  }

  /// View › Viewer and Editor (macs-10, `AppModel+FlipFile.swift`), with no target or key:
  /// the file in front flips to the one chosen, the one it shows ticked. Holding ⌥ turns
  /// each into Open in Viewer or Open in Editor, a new column.
  static func fileKindItems() -> [NSMenuItem] {
    [ViewerSession.Kind.viewer, .editor].flatMap { kind -> [NSMenuItem] in
      let plain = NSMenuItem(
        title: kind == .viewer ? AppModel.viewerTitle : AppModel.editorTitle,
        action: #selector(ViewMenuOwner.showFileInFront(_:)), keyEquivalent: "")
      plain.keyEquivalentModifierMask = []
      let open = NSMenuItem(
        title: kind == .viewer ? AppModel.openInViewerTitle : AppModel.openInEditorTitle,
        action: #selector(ViewMenuOwner.openFileInFront(_:)), keyEquivalent: "")
      open.keyEquivalentModifierMask = .option
      open.isAlternate = true
      for item in [plain, open] { item.representedObject = fileKindName(kind) }
      return [plain, open]
    }
  }

  /// The kind a file kind item stands for, by its `representedObject`.
  static func fileKind(of item: NSMenuItem) -> ViewerSession.Kind? {
    switch item.representedObject as? String {
    case fileKindName(.viewer): .viewer
    case fileKindName(.editor): .editor
    default: nil
    }
  }

  private static func fileKindName(_ kind: ViewerSession.Kind) -> String {
    kind == .viewer ? "viewer" : "editor"
  }

  /// The shown file agent's conversation shown or hidden beside its file (v1.104.0; no key
  /// since 2 Dec, item 091434).
  static func conversationItem() -> NSMenuItem {
    NSMenuItem(
      title: FileSessionLayout.menuTitle(shown: true),
      action: #selector(ViewMenuOwner.toggleFileTranscript(_:)), keyEquivalent: "")
  }

  /// The shown agent's transcript Formatted or Plain Text (S9), the one in force ticked, on
  /// ⌥⌘1 and ⌥⌘2 (free: ⌘1 to ⌘4 are the tabs).
  static func transcriptModeItems() -> [NSMenuItem] {
    [TranscriptViewMode.rendered, .text].map { mode in
      let item = NSMenuItem(
        title: title(mode), action: #selector(ViewMenuOwner.showTranscriptMode(_:)),
        keyEquivalent: key(mode))
      item.keyEquivalentModifierMask = [.command, .option]
      item.representedObject = key(mode)
      return item
    }
  }

  static let backTitle = "Back"
  static let forwardTitle = "Forward"

  /// An arrangement's item title: the arrangement it chooses.
  static func arrangementTitle(_ arrangement: PanelArrangement) -> String {
    arrangement == .tabs ? "Tab View" : "Column View"
  }

  /// The arrangement an item chooses.
  static func arrangement(of item: NSMenuItem) -> PanelArrangement? {
    (item.representedObject as? String).flatMap(PanelArrangement.init(rawValue:))
  }

  static let nextPanelTitle = "Show Next Tab"
  static let previousPanelTitle = "Show Previous Tab"

  /// The arrangements' items, with no target: Tab View and Column View, no key.
  static func arrangementItems() -> [NSMenuItem] {
    [PanelArrangement.tabs, .columns].map { arrangement in
      let item = NSMenuItem(
        title: arrangementTitle(arrangement),
        action: #selector(ViewMenuOwner.showPanelArrangement(_:)), keyEquivalent: "")
      item.representedObject = arrangement.rawValue
      return item
    }
  }

  /// The Go menu's items, with no target: Back and Forward through the places the window
  /// has shown (backlog 20261121081842), on Safari's and Xcode's ⌘[ and ⌘] (Edit's Indent
  /// and Outdent share them, enabled only in an editor, which keeps them there). Enclosing
  /// Folder and Go to Folder… are gone (macs-12): the path bar's parents and Back are the
  /// way up.
  static func goItems() -> [NSMenuItem] {
    [
      (backTitle, #selector(ViewMenuOwner.goBack(_:)), "["),
      (forwardTitle, #selector(ViewMenuOwner.goForward(_:)), "]"),
    ].map { title, action, key in
      let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
      item.keyEquivalentModifierMask = .command
      return item
    }
  }

  /// The Visible Items submenu's items, with no target: the agent filter (macs-8), as its
  /// segmented control, one ticked, Selected, Attention, Active, All Agents and All Files on
  /// ⌘0 to ⌘4 (items 034051, 145201); then a divider and Show or Hide Hidden Files on ⇧⌘., as
  /// the Finder's, spelt ">" with plain ⌘ (`AgentMenuOwner.stopTheTurnKey` says why; 034812,
  /// macs-2).
  static func filterItems() -> [NSMenuItem] {
    var items: [NSMenuItem] = ListFilterControl.filters.map { filter in
      let item = NSMenuItem(
        title: filter.title, action: #selector(ViewMenuOwner.showAgentFilter(_:)),
        keyEquivalent: key(filter))
      item.keyEquivalentModifierMask = .command
      item.representedObject = filter.rawValue
      return item
    }
    items.append(.separator())
    let hidden = NSMenuItem(
      title: hiddenFilesTitle(shown: false), action: #selector(ViewMenuOwner.toggleHiddenFiles(_:)),
      keyEquivalent: ">")
    hidden.keyEquivalentModifierMask = .command
    items.append(hidden)
    // Show or Hide Idle Agents on ⇧⌘I (003050).
    let idle = NSMenuItem(
      title: idleAgentsTitle(shown: false), action: #selector(ViewMenuOwner.toggleIdleAgents(_:)),
      keyEquivalent: "i")
    idle.keyEquivalentModifierMask = [.command, .shift]
    items.append(idle)
    return items
  }

  /// The Window menu's tab items, with no target (umacs-4; they were Go's): the shown
  /// agent's next and previous tab on ⇧⌘] and ⇧⌘[, as `}` and `{` with ⌘ alone, which is
  /// how AppKit matches the shifted brackets on any layout.
  static func tabItems() -> [NSMenuItem] {
    var items: [NSMenuItem] = []
    for (title, action, key) in [
      (nextPanelTitle, #selector(ViewMenuOwner.showNextPanel(_:)), "}"),
      (previousPanelTitle, #selector(ViewMenuOwner.showPreviousPanel(_:)), "{"),
    ] {
      let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
      item.keyEquivalentModifierMask = .command
      items.append(item)
    }
    return items
  }

  /// A transcript mode's title in the View menu.
  static func title(_ mode: TranscriptViewMode) -> String {
    switch mode {
    case .rendered: "Formatted Transcript"
    case .text: "Plain Text Transcript"
    }
  }

  /// A transcript mode's key with ⌥⌘.
  static func key(_ mode: TranscriptViewMode) -> String {
    switch mode {
    case .rendered: "1"
    case .text: "2"
    }
  }

  /// The mode an item chooses.
  static func mode(of item: NSMenuItem) -> TranscriptViewMode? {
    switch item.representedObject as? String {
    case "1": .rendered
    case "2": .text
    default: nil
    }
  }

  /// Wrap Lines's title.
  static let wrapLinesTitle = "Wrap Lines"

  /// The submenu of which rows the navigation panel shows (Sidebar until v1.171.0, then
  /// Navigation Bar, then Navigation Column until the tour's finding 34, then Filter until
  /// item 140632), in the View menu and the title bar's overflow menu.
  static let visibleItemsTitle = "Visible Items"

  /// Show or Hide Hidden Files, by whether they are shown now: in Visible Items ▸ and the
  /// title bar's overflow menu.
  static func hiddenFilesTitle(shown: Bool) -> String {
    shown ? "Hide Hidden Files" : "Show Hidden Files"
  }

  /// Show or Hide Idle Agents, by whether Active lists them now (003050): in Visible Items ▸
  /// and the title bar's overflow menu.
  static func idleAgentsTitle(shown: Bool) -> String {
    shown ? "Hide Idle Agents" : "Show Idle Agents"
  }

  /// Show or Hide Services, by whether Omniservices and Macroservices are shown now (item
  /// 133730): in the View menu and the title bar's overflow menu. "Services" names both
  /// groups in plain words (item 230658).
  static func servicesTitle(shown: Bool) -> String {
    shown ? "Hide Services" : "Show Services"
  }

  /// Hide or Show Favourites, by whether column 0 is hidden now.
  static func favouritesTitle(hidden: Bool) -> String {
    hidden ? "Show Favourites" : "Hide Favourites"
  }

  /// Hide or Show Navigation, by whether column 1 is hidden now (macs-21).
  static func navigationTitle(hidden: Bool) -> String {
    hidden ? "Show Navigation" : "Hide Navigation"
  }

  /// The key window's split, when it is a macrospace window.
  private var keySplit: MainSplitViewController? {
    NSApp?.keyWindow?.contentViewController as? MainSplitViewController
  }

  /// A filter's key with ⌘: its number.
  static func key(_ filter: AgentFilter) -> String { String(filter.number) }

  func validateMenuItem(_ item: NSMenuItem) -> Bool {
    switch item.action {
    case #selector(goBack(_:)): return placesModel?.macroWindow.places.canGoBack ?? false
    case #selector(goForward(_:)): return placesModel?.macroWindow.places.canGoForward ?? false
    case #selector(showAgentFilter(_:)):
      guard let model = manager?.keyModel, model.hasMacroSpace else {
        item.state = .off
        return false
      }
      item.state = Self.filter(of: item) == model.macroWindow.agentFilter ? .on : .off
      return true
    case #selector(toggleHiddenFiles(_:)):
      guard let model = manager?.keyModel, model.hasMacroSpace else {
        item.title = Self.hiddenFilesTitle(shown: false)
        return false
      }
      item.title = Self.hiddenFilesTitle(shown: model.macroWindow.showsHiddenFiles)
      return true
    case #selector(toggleIdleAgents(_:)):
      guard let model = manager?.keyModel, model.hasMacroSpace else {
        item.title = Self.idleAgentsTitle(shown: false)
        return false
      }
      item.title = Self.idleAgentsTitle(shown: model.macroWindow.showsIdleAgents)
      return true
    case #selector(toggleServices(_:)):
      guard let model = manager?.keyModel, model.hasMacroSpace else {
        item.title = Self.servicesTitle(shown: true)
        return false
      }
      item.title = Self.servicesTitle(shown: model.macroWindow.showsServices)
      return true
    case #selector(toggleFavourites(_:)):
      guard let item0 = keySplit?.favouritesItem else {
        item.title = Self.favouritesTitle(hidden: false)
        return false
      }
      item.title = Self.favouritesTitle(hidden: item0.isCollapsed)
      return true
    case #selector(toggleNavigation(_:)):
      guard let item1 = keySplit?.navigationItem else {
        item.title = Self.navigationTitle(hidden: false)
        return false
      }
      item.title = Self.navigationTitle(hidden: item1.isCollapsed)
      return true
    case #selector(toggleFileTranscript(_:)):
      guard let viewer = shownFileSession else {
        item.title = FileSessionLayout.menuTitle(shown: true)
        return false
      }
      item.title = FileSessionLayout.menuTitle(
        shown: FileSessionLayout.shared.isTranscriptShown(viewer.kind))
      // In Tabs nothing is beside anything: the setting waits for Columns.
      return shownPanels?.hasConversation == true && shownPanels?.arrangement != .tabs
    case #selector(showPanelArrangement(_:)):
      guard let panels = shownPanels, panels.hasConversation else {
        item.state = .off
        return false
      }
      item.state = Self.arrangement(of: item) == panels.arrangement ? .on : .off
      return true
    case #selector(closeActiveLeaf(_:)):
      guard let model = manager?.keyModel, model.hasMacroSpace, let anchor = model.activeLeafAnchor
      else { return false }
      return model.canCloseLeaf(holding: anchor)
    case #selector(resetLayout(_:)):
      return manager?.keyModel?.canResetLayout ?? false
    case #selector(showNextPanel(_:)), #selector(showPreviousPanel(_:)):
      return shownPanels?.canStep ?? false
    case #selector(showTranscriptMode(_:)):
      guard let pane = shownTranscriptPane else {
        item.state = .off
        return false
      }
      item.state = Self.mode(of: item) == pane.transcriptViewMode ? .on : .off
      return true
    case #selector(toggleLineWrap(_:)):
      guard let target = wrapTarget else {
        item.state = .off
        return false
      }
      item.state = target.wraps ? .on : .off
      return true
    case #selector(showFileInFront(_:)):
      guard let model = manager?.keyModel, let kind = Self.fileKind(of: item) else { return false }
      item.state = model.fileInFront?.kind == kind ? .on : .off
      return model.canShowFileInFront(as: kind)
    case #selector(openFileInFront(_:)):
      guard let model = manager?.keyModel, let kind = Self.fileKind(of: item) else { return false }
      return model.canOpenFileInFront(as: kind)
    default: return false
    }
  }

  @objc func showFileInFront(_ item: NSMenuItem) {
    guard let kind = Self.fileKind(of: item) else { return }
    manager?.keyModel?.flipFileInFront(to: kind)
  }

  @objc func openFileInFront(_ item: NSMenuItem) {
    guard let kind = Self.fileKind(of: item) else { return }
    manager?.keyModel?.openFileInFront(as: kind)
  }

  @objc func goBack(_ item: NSMenuItem) { placesModel?.goBack() }

  @objc func goForward(_ item: NSMenuItem) { placesModel?.goForward() }

  /// The model whose history Back and Forward walk: the key macrospace window's.
  private var placesModel: AppModel? { manager?.keyModel }

  @objc func toggleFavourites(_ item: NSMenuItem) { keySplit?.toggleFavourites() }

  @objc func toggleNavigation(_ item: NSMenuItem) { keySplit?.toggleNavigation() }

  @objc func showAgentFilter(_ item: NSMenuItem) {
    guard let filter = Self.filter(of: item) else { return }
    manager?.keyModel?.setAgentFilter(filter)
  }

  @objc func toggleHiddenFiles(_ item: NSMenuItem) {
    guard let model = manager?.keyModel else { return }
    model.setShowsHiddenFiles(!model.macroWindow.showsHiddenFiles)
  }

  @objc func toggleIdleAgents(_ item: NSMenuItem) {
    guard let model = manager?.keyModel else { return }
    model.setShowsIdleAgents(!model.macroWindow.showsIdleAgents)
  }

  @objc func toggleServices(_ item: NSMenuItem) {
    guard let model = manager?.keyModel else { return }
    model.setShowsServices(!model.macroWindow.showsServices)
  }

  @objc func toggleFileTranscript(_ item: NSMenuItem) {
    guard let viewer = shownFileSession else { return }
    FileSessionLayout.shared.toggleTranscript(viewer.kind)
  }

  @objc func showTranscriptMode(_ item: NSMenuItem) {
    guard let mode = Self.mode(of: item), let pane = shownTranscriptPane else { return }
    pane.transcriptViewMode = mode
  }

  /// The agent whose transcript is on screen: the shown folder session's, else the shown
  /// file session's agent while its transcript is beside the file.
  private var shownTranscriptPane: ProtocolPane? {
    if let pane = shownFolderSession { return pane }
    guard let viewer = shownFileSession, FileSessionLayout.shared.isTranscriptShown(viewer.kind)
    else { return nil }
    return shownFileModel?.filePane(of: viewer)
  }

  @objc func toggleLineWrap(_ item: NSMenuItem) {
    guard let target = wrapTarget else { return }
    target.setWraps(!target.wraps)
  }

  /// The panel Wrap Lines acts on: of the shown agent's panels on screen that have the
  /// choice (`LineWrapPanel.choose`), the transcript (rendered or As Text, whichever is
  /// shown) and the file's editor.
  private var wrapTarget: LineWrapTarget? {
    let panels = shownPanels
    // In Tabs a file agent's conversation is a tab of its own, whether or not Columns
    // shows it beside the file.
    let pane = shownTranscriptPane ?? (panels?.arrangement == .tabs ? panels?.pane : nil)
    var transcriptShown = pane != nil
    let rendered = pane?.transcriptViewMode != .text
    var editor: ViewerSession?
    if let panels {
      let shown = PanelFront.visible(arrangement: panels.arrangement, front: panels.front)
      transcriptShown = transcriptShown && shown.conversation
      if shown.right, case .file(.editor)? = panels.rightFront,
        let file = panels.files.first(where: { $0.kind == .editor }), let document = file.editor,
        document.hasText, document.merge == nil || !document.isWriter
      {
        editor = file
      }
    }
    let responder = NSApp?.keyWindow?.firstResponder
    let focused = responder is PlainTranscriptTextView || responder is StaticTranscriptDocument
    switch LineWrapPanel.choose(
      transcriptShown: transcriptShown, editorShown: editor != nil,
      transcriptFocused: focused, rendered: rendered)
    {
    case .transcriptRendered: return pane.map(LineWrapTarget.rendered)
    case .transcriptText: return pane.map(LineWrapTarget.transcript)
    case .editor: return editor.map(LineWrapTarget.editor)
    case nil: return nil
    }
  }

  @objc func showPanelArrangement(_ item: NSMenuItem) {
    guard let arrangement = Self.arrangement(of: item) else { return }
    manager?.keyModel?.setArrangement(arrangement.view)
  }

  @objc func showNextPanel(_ item: NSMenuItem) { shownPanels?.step(1) }

  @objc func showPreviousPanel(_ item: NSMenuItem) { shownPanels?.step(-1) }

  /// The panels of the item the key window has selected: the one `selectedPanels` the toolbar
  /// reads too (101616).
  private var shownPanels: AgentPanels? { manager?.keyModel?.selectedPanels }

  /// The key window's shown agent session.
  private var shownFolderSession: ProtocolPane? { manager?.keyModel?.shownAgentPane }

  /// The key window's selected file session.
  private var shownFileSession: ViewerSession? { manager?.keyModel?.selectedViewer }

  /// The model whose file session is on screen: the key window's.
  private var shownFileModel: AppModel? { manager?.keyModel }

  /// The agent filter an item chooses.
  static func filter(of item: NSMenuItem) -> AgentFilter? {
    (item.representedObject as? String).flatMap(AgentFilter.init(rawValue:))
  }
}

extension WindowManager {
  /// The model the menus act on: the key window's, else the last key one's, else the
  /// newest. With the key window's part active (macs-19), so the menus act on that window
  /// even before AppKit's key notification has come.
  var keyModel: AppModel? {
    // `NSApp?`: there is no application object in a test process.
    if let key = NSApp?.keyWindow,
      let entry = entries.first(where: { $0.window === key && !$0.isHeadless })
    {
      entry.model.activate(entry.macroWindow)
      return entry.model
    }
    return lastKeyModel ?? entries.last?.model
  }
}
