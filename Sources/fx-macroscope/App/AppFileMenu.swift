import AppKit
import MacsModel

/// The File menu, owned by `FileMenuOwner` (each item's target, via
/// `NSMenuItemValidation`). AppKit revalidates every item each time the menu opens or a
/// shortcut fires, so enablement is decided from the live model at that moment —
/// staleness is impossible by construction. `MainMenu` puts the menu in the bar once at
/// launch; nothing else touches the bar. The layout is the human's (the menus redesign,
/// fx-agents-arch's `docs/2026-12-06-menus-redesign-design.md`, 153440), in groups:
///
/// - **New:** New Macrospace…, New Microspace…, New Window, New Folder, New Text File, New
///   Scratch Note
/// - **Open and close:** Open Macrospace or Microspace…, Open in Navigation Panel (⌘↓), the
///   other Opens, Close Macrospace
/// - **The macrospace:** Refresh Macrospace, Share Macrospace…
/// - **The selected item,** in the Finder's order: Show in Finder, Show Original, Rename…,
///   Duplicate
/// - **Favourites:** Add to Favourites, or Remove from Favourites
/// - **Removing:** Move to Bin, Archive, Remove from Window (greyed outside the anonymous
///   window)
///
/// The modifier grammar is the human's (6 Nov): plain ⌘ is the macrospace level and the first of
/// each group (⌘N, ⌘O, ⌘R, ⌘W); ⇧⌘ and ⌥⌘ are the other flavours. The exception is Share
/// Macrospace…, ⌥⌘P: ⌘P is too firmly Print in people's minds. The selected row's homes are
/// in `AppModel+MenuBarHomes`. A greyed item's tooltip says why, while rows are selected. The
/// list's keys (⌘↓, ⌘D, ⌘⌫) pass by their items unless the list has the focus
/// (`keyRuleDisables`), so an editor or the rename field still gets them.
@MainActor
final class FileMenuOwner: NSObject, NSMenuItemValidation, NSMenuDelegate {
  private weak var manager: WindowManager?
  let menu = NSMenu(title: "File")
  /// Open With ▸'s apps, built as it opens (`fillOpenWith`, through its own delegate).
  let openWithMenu = NSMenu(title: AppModel.openWithTitle)
  /// Open With ▸'s delegate: never this owner (see `OpenWithMenuFiller`).
  let openWithFiller = OpenWithMenuFiller()

  init(manager: WindowManager) {
    self.manager = manager
    super.init()
    buildItems()
    menu.delegate = self
  }

  // MARK: Items

  private func buildItems() {
    // Picks (or makes) a folder, writes its .macrospace/config.toml and opens it.
    add("New Macrospace…", key: "n", action: #selector(newMacrospace))
    // Picks (or makes) a folder of the window's macrospace, asks its mail address, and
    // has the harness make it a microspace (fx-macroharness 1.6.0; the human, 12 Nov). ⇧⌘N:
    // the other flavour of ⌘N.
    add("New Microspace…", key: "n", also: .shift, action: #selector(newMicrospace))
    // Another window on the key window's macrospace, with its own selection (macs-19);
    // with no window open, what the Dock's reopen does. ⌃⌘N: ⌘N is New Macrospace….
    add(Self.newWindowTitle, key: "n", also: .control, action: #selector(newWindow))
    // The navigator's, in the selected row's folder (`selectedNewFileFolder`).
    add(NavbarView.newFolderTitle, action: #selector(newFolder))
    add(NavbarView.newTextFileTitle, action: #selector(newTextFile))
    // An empty markdown note in the shared scratch microspace, in an editor in the scratch
    // window (macs-6): New Scratch Agent's (⌥⌘N) other flavour, so ⇧⌥⌘N.
    add(Self.newScratchNoteTitle, key: "n", also: [.shift, .option], action: #selector(newScratchNote))
    menu.addItem(.separator())
    // Open and close.
    // Macrospaces, folders and files, one panel (`WindowManager.openPanel`); a file opens
    // in a viewer or an editor, as the panel's "Open in" popup says.
    add(Self.openTitle, key: "o", action: #selector(openFolder))
    // A folder or microspace row becomes the list's root, as its double-click (Finder's ⌘↓).
    add(Self.openSelectionTitle, key: Self.downArrowKey, action: #selector(openSelection))
    // Each selected row in a column of its own at the far right, or its shell in a slot;
    // one already showing it comes forward instead (macs-7).
    add(AppModel.openInContentPanelTitle, action: #selector(openInContentPanel))
    // The content panel in a new window (102328); the first window keeps its own.
    add(AppModel.openPanelInNewWindowTitle, action: #selector(openPanelInNewWindow))
    // The selected rows' files or folders: the apps that open them, then Other… (macs-6).
    addOpenWith()
    // The active column, never the selection (macs-8); Close Tab for a slot shown as a tab.
    add(AppModel.closeColumnTitle, action: #selector(closeColumn))
    // Close Macrospace runs the close button's own flow (the end-sessions question).
    add("Close Macrospace", key: "w", action: #selector(closeMacrospace))
    menu.addItem(.separator())
    // The macrospace. Refresh walks the folder again and re-lists every conversation.
    add("Refresh Macrospace", key: "r", action: #selector(refreshMacrospace))
    add(Self.shareTitle, key: "p", also: .option, action: #selector(shareWithPhone))
    menu.addItem(.separator())
    // The selected item, in the Finder's order.
    add(RevealItems.showInFinderTitle, action: #selector(showInFinder))
    // A link's row (macs-22): its original's row.
    add(AppModel.showOriginalTitle, action: #selector(showOriginal))
    add(Self.renameTitle, action: #selector(rename))
    add(NavbarView.duplicateTitle, key: "d", action: #selector(duplicate))
    menu.addItem(.separator())
    // Column 0's (macs-3): the place shown, else the selected row, else the root. Retitled
    // Remove from Favourites on a favourite (`favouriteTitle`).
    add(NavbarView.addFavouriteTitle, action: #selector(toggleFavourite))
    menu.addItem(.separator())
    // Removing.
    add(
      SelectionAction.moveToBin.title(for: []), key: Self.deleteKey, action: #selector(moveToBin))
    // A folder agent's row (was Agent › Archive Agent).
    add(AppModel.archiveTitle, action: #selector(archive))
    // The anonymous window's; greyed, not hidden, in every other window.
    add(SelectionAction.removeFromWindow.title(for: []), action: #selector(removeFromWindow))
  }

  static let openTitle = "Open Macrospace or Microspace…"
  /// A folder or microspace row's Open, ⌘↓ (073438; renamed by 153440).
  static let openSelectionTitle = AppModel.openInNavigationPanelTitle
  /// The key equivalents of ↓ and ⌫: the arrow's function-key character, and backspace,
  /// which AppKit matches to the Delete key's press (it types DEL).
  static let downArrowKey = "\u{F701}"
  static let deleteKey = "\u{8}"
  static let shareTitle = "Share Macrospace…"
  static let newScratchNoteTitle = "New Scratch Note"
  static let newWindowTitle = "New Window"
  static let renameTitle = "Rename…"

  /// Open With ▸ (macs-6). Its own action, set after the submenu (which would set
  /// `submenuAction:`), greys it through `validateMenuItem`; `/file-open-with` performs it,
  /// opening the default app.
  private func addOpenWith() {
    let item = NSMenuItem(title: AppModel.openWithTitle, action: nil, keyEquivalent: "")
    item.submenu = openWithMenu
    item.target = self
    item.action = #selector(openInDefaultApp)
    openWithFiller.fill = { [weak self] menu in self?.fillOpenWith(menu) }
    openWithMenu.delegate = openWithFiller
    menu.addItem(item)
  }

  /// Builds Open With ▸ for the selected rows as it opens.
  func fillOpenWith(_ menu: NSMenu) {
    menu.removeAllItems()
    guard let model = selectionModel() else { return }
    for (index, group) in model.openWithGroups(for: openWithItems(in: model)).enumerated() {
      if index > 0 { menu.addItem(.separator()) }
      for entry in group {
        menu.addItem(MarkdownMenuItem(title: entry.title) { [weak model] in model?.perform(entry) })
      }
    }
  }

  /// What Open With ▸ opens: the root's folder, the selected row's item, or the items of
  /// the selected rows; nothing while it is greyed.
  func openWithItems(in model: AppModel) -> [URL] {
    guard revealable(.openInDefaultApp, in: model) else { return [] }
    if model.hasMultiSelection { return model.openWithItems(of: model.selectedTargets) }
    if case .root = model.selectedSidebarItem?.kind { return model.macrospaceRootFolder.map { [$0] } ?? [] }
    return model.selectedRevealTarget.map { model.openWithItems(of: [$0]) } ?? []
  }

  /// Every shortcut includes ⌘; `also` adds the tier's modifier on top. An NSMenuItem's
  /// mask REPLACES its default ⌘, so an empty mask showed (and answered) a bare key —
  /// "O", not "⌘O" (the human, 21 Oct). No key, no shortcut.
  private func add(
    _ title: String, key: String = "", also: NSEvent.ModifierFlags = [],
    action: Selector
  ) {
    let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
    if !key.isEmpty { item.keyEquivalentModifierMask = also.union(.command) }
    // An explicit target: validation and actions come here, never via the responder
    // chain's default rules.
    item.target = self
    menu.addItem(item)
  }

  // MARK: The key rule (073438)

  /// The event being handled; a stand-in in tests. `NSApp` is nil in a test process until
  /// something makes the shared application.
  var currentEvent: () -> NSEvent? = { NSApp?.currentEvent }

  /// The key window's first responder; a stand-in in tests.
  var firstResponder: () -> NSResponder? = { NSApp?.keyWindow?.firstResponder }

  /// The items whose keys are the list's, and a text view's too (⌘↓ and ⌘⌫ are an
  /// editor's and the rename field's).
  private static let listKeyActions: Set<Selector> = [
    #selector(openSelection), #selector(duplicate), #selector(moveToBin),
  ]

  /// The key rule: the main menu sees a key before the focused view does, so a list key's
  /// item is disabled while its own key is being pressed and the list's outline isn't the
  /// first responder; the key then goes on to the focused view. A click, or the menu opened
  /// from the keyboard (⌃F2, VoiceOver), is not that key press, so the item stays enabled.
  func keyRuleDisables(_ item: NSMenuItem) -> Bool {
    guard let action = item.action, Self.listKeyActions.contains(action),
      let event = currentEvent(), Self.isKeyPress(event, of: item)
    else { return false }
    return !(firstResponder() is ListOutlineView)
  }

  /// Whether `event` presses `item`'s key with its modifiers, and no others.
  static func isKeyPress(_ event: NSEvent, of item: NSMenuItem) -> Bool {
    guard event.type == .keyDown, !item.keyEquivalent.isEmpty else { return false }
    let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
      .subtracting([.numericPad, .function, .capsLock])
    guard flags == item.keyEquivalentModifierMask else { return false }
    let key = event.charactersIgnoringModifiers?.lowercased() ?? ""
    // The Delete key types DEL (0x7F); its menu key equivalent is backspace.
    return key == item.keyEquivalent || (key == "\u{7F}" && item.keyEquivalent == deleteKey)
  }

  // MARK: NSMenuItemValidation — decided at open time, from the live model

  func validateMenuItem(_ item: NSMenuItem) -> Bool {
    if keyRuleDisables(item) { return false }
    let model = resolvedModel()
    let hasMicroSpace = model?.menuState.hasMicroSpace == true
    if let enabled = validateSelectionItem(item) { return enabled }
    switch item.action {
    case #selector(newMacrospace), #selector(openFolder), #selector(shareWithPhone),
      #selector(newWindow):
      return true
    case #selector(newTextFile), #selector(newFolder):
      return model?.selectedNewFileFolder != nil
    case #selector(openInDefaultApp):
      item.toolTip = severalNote(.openInDefaultApp, in: model)
      return revealable(.openInDefaultApp, in: model)
    case #selector(showInFinder):
      item.toolTip = severalNote(.openInFinder, in: model)
      return revealable(.openInFinder, in: model)
    case #selector(toggleFavourite):
      let entry = model?.selectedFavouriteEntry
      if let entry, let model {
        item.title = model.favouriteTitle(entry)
        MenuSymbols.decorate(item, symbol: MenuSymbols.symbol(for: item))
      }
      return entry != nil
    case #selector(refreshMacrospace):
      return model?.hasMacroSpace == true
    case #selector(newMicrospace):
      return model?.canMakeMicrospaces == true
    case #selector(newScratchNote):
      return manager?.canMakeScratch == true
    case #selector(closeMacrospace):
      // ⌘W in Settings closes that window, not the macrospace.
      let inOtherWindow = NSApp.keyWindow is SettingsPanelWindow
      item.title = inOtherWindow ? "Close Window" : "Close Macrospace"
      return inOtherWindow || hasMicroSpace
    default:
      return item.isEnabled
    }
  }

  /// The model whose menu is being shown: the key window's, else the most recently key
  /// one — the same rule the routing uses. Weakly-referenced entries are pruned first.
  private func resolvedModel() -> AppModel? { manager?.keyModel }

  /// The model whose selected row the selection items act on.
  private func selectionModel() -> AppModel? { resolvedModel() }

  /// The selection items' enablement, titles and tooltips (macs-14); nil for any other
  /// item.
  private func validateSelectionItem(_ item: NSMenuItem) -> Bool? {
    let model = selectionModel()
    switch item.action {
    case #selector(openSelection):
      let enabled = note(item, model?.canOpenSelectionInNavigationPanel, in: model)
      if !enabled, item.toolTip == nil { item.toolTip = AppModel.openInNavigationPanelNote }
      return enabled
    case #selector(showOriginal):
      let enabled = note(item, model?.canShowSelectedOriginal, in: model)
      if !enabled, let why = model?.showSelectedOriginalNote { item.toolTip = why }
      return enabled
    case #selector(archive):
      let enabled = note(item, model?.canArchiveSelection, in: model)
      if !enabled, let why = model?.archiveSelectionNote { item.toolTip = why }
      return enabled
    case #selector(openInContentPanel):
      let enabled = note(item, model?.canOpenSelectionInContentPanel, in: model)
      if !enabled, model?.hasMultiSelection == true { item.toolTip = AppModel.openInContentPanelNote }
      if !enabled, item.toolTip == nil { item.toolTip = AppModel.openInContentPanelOneRowNote }
      return enabled
    case #selector(openPanelInNewWindow):
      return note(item, model?.canOpenPanelInNewWindow, in: model)
    case #selector(duplicate):
      return note(item, model.map { $0.selectedDuplicateURL != nil }, in: model)
    case #selector(rename):
      let enabled = note(item, model.map { $0.selectedRenameItem != nil }, in: model)
      // An agent's row says why it can't be renamed (the harness, a file's agent).
      if !enabled, let why = model?.selectedRenameNote { item.toolTip = why }
      return enabled
    case #selector(moveToBin):
      let action = model?.menuBarBinAction ?? .moveToBin
      return note(item, model?.menuBarCan(action), rows: action, in: model)
    case #selector(removeFromWindow):
      let enabled = note(
        item, model?.menuBarCan(.removeFromWindow), rows: .removeFromWindow, in: model)
      if !enabled, model?.anonymous == nil { item.toolTip = AppModel.removeFromWindowNote }
      return enabled
    case #selector(closeColumn):
      item.title = model?.closeActiveColumnTitle ?? AppModel.closeColumnTitle
      let enabled = model?.canCloseActiveColumn ?? false
      item.toolTip = enabled ? nil : AppModel.closeColumnNote
      return enabled
    default:
      return nil
    }
  }

  /// Sets a greyed item's tooltip and returns whether it is enabled. While several rows are
  /// selected, an item that acts on them (`rows`) says why it can't (`menuBarNote`), and a
  /// one-row item says "Select one row"; with one row or none, a greyed item has no note.
  private func note(
    _ item: NSMenuItem, _ enabled: Bool?, rows action: SelectionAction? = nil, in model: AppModel?
  ) -> Bool {
    let enabled = enabled ?? false
    item.toolTip = nil
    guard !enabled, let model, model.hasMultiSelection else { return enabled }
    if let action {
      item.toolTip = model.menuBarNote(action)
    } else {
      item.toolTip = AppModel.selectOneRowNote
    }
    return enabled
  }

  /// The selected row has a file or folder here to reveal: the root's folder, or what the
  /// row's own menu would reveal. Several selected rows go by the lot (`menuBarCan`, macs-d).
  private func revealable(_ action: SelectionAction, in model: AppModel?) -> Bool {
    guard let model else { return false }
    if model.hasMultiSelection { return model.menuBarCan(action) }
    if case .root = model.selectedSidebarItem?.kind { return model.macrospaceRootFolder != nil }
    guard let target = model.selectedRevealTarget else { return false }
    return model.canPerform(action, on: target)
  }

  /// Why the item is greyed out on several selected rows; nil for one row.
  private func severalNote(_ action: SelectionAction, in model: AppModel?) -> String? {
    guard let model, model.hasMultiSelection else { return nil }
    return model.menuBarNote(action)
  }

  private func reveal(_ action: SelectionAction) {
    guard let model = resolvedModel(), revealable(action, in: model) else { return }
    if model.hasMultiSelection {
      model.menuBarPerform(action)
      return
    }
    if case .root = model.selectedSidebarItem?.kind, let root = model.macrospaceRootFolder {
      if action == .openInFinder { AppModel.revealInFinder(root) } else { model.openInDefaultApp(root) }
      return
    }
    guard let target = model.selectedRevealTarget else { return }
    model.performSelection(action, on: [target])
  }

  // MARK: Actions

  @objc private func newMacrospace() { manager?.newMacroSpacePanel() }

  @objc private func newMicrospace() { resolvedModel()?.newMicrospaceWithPicker() }

  @objc private func newWindow() { manager?.newWindowOnMacroSpace() }

  @objc private func newTextFile() {
    guard let model = resolvedModel() else { return }
    model.askNewTextFile(in: model.selectedNewFileFolder)
  }

  @objc private func newFolder() {
    guard let model = resolvedModel() else { return }
    model.askNewFolder(in: model.selectedNewFileFolder)
  }

  @objc private func newScratchNote() { manager?.newScratchNote() }

  @objc private func openFolder() { manager?.openPanel() }

  @objc private func openInDefaultApp() { reveal(.openInDefaultApp) }
  @objc private func showInFinder() { reveal(.openInFinder) }

  @objc private func openSelection() { selectionModel()?.openSelectionInNavigationPanel() }

  @objc private func showOriginal() { selectionModel()?.showSelectedOriginal() }

  @objc private func archive() { selectionModel()?.archiveSelection() }

  @objc private func openInContentPanel() { selectionModel()?.openSelectionInContentPanel() }

  @objc private func openPanelInNewWindow() {
    guard let model = selectionModel() else { return }
    model.openPanelInNewWindow(from: model.macroWindow)
  }

  @objc private func duplicate() {
    guard let model = selectionModel(), let url = model.selectedDuplicateURL else { return }
    model.duplicateItem(at: url)
  }

  @objc private func rename() {
    guard let model = selectionModel(), let item = model.selectedRenameItem else { return }
    model.beginRename(item)
  }

  @objc private func moveToBin() {
    guard let model = selectionModel() else { return }
    model.menuBarPerform(model.menuBarBinAction)
  }

  @objc private func removeFromWindow() { selectionModel()?.menuBarPerform(.removeFromWindow) }

  @objc private func closeColumn() { resolvedModel()?.closeActiveColumn() }

  @objc private func toggleFavourite() {
    guard let model = resolvedModel(), let entry = model.selectedFavouriteEntry
    else { return }
    model.toggleFavourite(entry: entry)
  }

  @objc private func refreshMacrospace() { resolvedModel()?.refresh() }

  @objc private func shareWithPhone() { manager?.shareMenuAction() }

  @objc private func closeMacrospace() {
    if let settings = NSApp.keyWindow as? SettingsPanelWindow {
      settings.performClose(nil)
      return
    }
    resolvedModel()?.closeMacroSpace()
  }
}

/// Open With ▸'s delegate (macs-6): fills the submenu as it opens, and tells AppKit's
/// key-equivalent search that it holds no keys.
///
/// - **Why:** without `menuHasKeyEquivalent`, AppKit fills a delegate-built menu on every
///   ⌘ key to search it, and filling asks Launch Services about every selected row.
/// - **Its own object:** were `FileMenuOwner` to answer `menuHasKeyEquivalent`, AppKit would
///   ask it for the File menu too, and ⌘N, ⌘D and the rest would stop working.
@MainActor
final class OpenWithMenuFiller: NSObject, NSMenuDelegate {
  /// Fills the menu: the File menu's owner sets it.
  var fill: ((NSMenu) -> Void)?

  func menuNeedsUpdate(_ menu: NSMenu) { fill?(menu) }

  func menuHasKeyEquivalent(
    _ menu: NSMenu, for event: NSEvent, target: AutoreleasingUnsafeMutablePointer<AnyObject?>,
    action: UnsafeMutablePointer<Selector?>
  ) -> Bool {
    false
  }
}
