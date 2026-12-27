import AppKit
import FXLog
import MacsModel

// MARK: Macrospaces (restructuring 9: a macrospace is a folder)

extension WindowManager {
  /// Opens the macrospace folder `url` in its own window, or raises the window that has
  /// it; the empty window (none open yet) takes it rather than a new one. A new window
  /// lists everything inactive and puts back this Mac's saved selection. `path` (inside
  /// the macrospace) then picks a microspace or a conversation, as `macs` asks
  /// (`AppModel.openPath`). A folder that isn't a macrospace alerts.
  @discardableResult
  func openMacroSpace(
    at url: URL, path: URL? = nil, conversation: String? = nil, isKey: Bool = true
  ) -> AppModel? {
    pruneStaleEntries()
    let folder: MacroSpaceFolder
    do {
      folder = try readMacroSpace(url)
    } catch {
      presentAlert(
        AppAlert(title: "Couldn't open macrospace", message: error.localizedDescription))
      return nil
    }
    let model: AppModel
    if let open = models.first(where: { $0.macrospace?.root.path == folder.root.path }),
      let owner = frontEntry(of: open)
    {
      // Already open: its front-most window comes forward (macs-19).
      model = owner.model
      if owner.window?.isMiniaturized == true { owner.window?.deminiaturize(nil) }
      bringForward(owner)
    } else {
      model = emptyOrNewModel(isKey: isKey)
      model.open(macrospace: folder)
      excludeScratchFromWindowsMenu(model)
      model.resumeSharingIfRemembered()
      adoptFrame(of: model, key: folder.settingsKey)
      recordOpenMacroSpaces()
    }
    if let path, path.standardizedFileURL.path != folder.root.path {
      model.openPath(path, conversation: conversation)
    }
    return model
  }

  /// The empty window's model, brought forward, else a new window's.
  private func emptyOrNewModel(isKey: Bool) -> AppModel {
    if let empty = entries.first(where: { !$0.model.hasMacroSpace }) {
      bringForward(empty)
      return empty.model
    }
    let model = makeModel()
    spawn(model, isKey)
    return model
  }

  /// Reads a macrospace folder (`readFolder`, injectable for tests).
  func readMacroSpace(_ url: URL) throws -> MacroSpaceFolder {
    try readFolder(url)
  }

  // MARK: The scratch macrospace (one per machine, always in a window of its own)

  /// Whether the scratch macrospace can open: the app has set its folder (tests leave it
  /// nil unless they need one).
  var canMakeScratch: Bool { scratchFolder != nil }

  /// Leaves the scratch window out of AppKit's list in the Window menu (the tour's finding
  /// 47): Window › Scratch Macrospace lists it, open or closed, so it is listed once.
  /// Another macrospace's window stays in the list. The window was listed already when it
  /// was ordered in (or titled), and AppKit doesn't promise to drop it when the flag is set
  /// later, so it is taken out of the list too.
  func excludeScratchFromWindowsMenu(_ model: AppModel) {
    guard model.isScratchWindow,
      let window = entries.first(where: { $0.model === model })?.window
    else { return }
    window.isExcludedFromWindowsMenu = true
    NSApp?.removeWindowsItem(window)
  }

  /// Whether `main` (the app's main window) is the scratch window: Window › Scratch
  /// Macrospace's tick.
  func isScratchMain(_ main: NSWindow?) -> Bool {
    guard let main else { return false }
    return entries.contains { $0.model.isScratchWindow && $0.window === main }
  }

  /// Makes sure the scratch macrospace exists on disk (`ScratchSpace.ensureMacrospace`):
  /// the folder, and its `.macrospace/config.toml` when it has none. Launch does it, and
  /// so does every open, in case the folder was deleted meanwhile.
  func ensureScratchMacroSpace() throws {
    guard let folder = scratchFolder else { return }
    try ScratchSpace.ensureMacrospace(at: folder)
  }

  /// Opens the scratch macrospace in its own window, or brings that window forward (a
  /// minimised one too): Window › Scratch Macrospace. It exists first, made when it's
  /// missing; a folder that can't be made alerts.
  @discardableResult
  func openScratchMacroSpace(isKey: Bool = true) -> AppModel? {
    guard let folder = scratchFolder else { return nil }
    do {
      try ensureScratchMacroSpace()
    } catch {
      presentAlert(
        AppAlert(
          title: "Couldn't open the scratch macrospace", message: error.localizedDescription))
      return nil
    }
    return openMacroSpace(at: folder, isKey: isKey)
  }

  /// "New Scratch Conversation" from the menu, its shortcut or the Dock: the session
  /// starts in the scratch macrospace, whose window comes on screen first (opened when
  /// it was closed).
  func newScratchConversation() {
    openScratchMacroSpace()?.newScratchConversation()
  }

  /// New Scratch Note from the File menu, ⇧⌥⌘N or the Dock (macs-6): the note is made in
  /// the scratch macrospace's shared microspace and opens in an editor in its window,
  /// which comes on screen first (opened when it was closed).
  func newScratchNote() {
    openScratchMacroSpace()?.newScratchNote()
  }

  // MARK: The anonymous macrospace (no macrospace, step 2)

  /// Opens the "(no macrospace)" window, or raises it: the empty window takes it rather
  /// than a new one, and a new one lists its saved microspaces, everything inactive,
  /// and puts back this Mac's saved selection.
  @discardableResult
  func openAnonymousMacroSpace(isKey: Bool = true) -> AppModel {
    pruneStaleEntries()
    if let open = models.first(where: { $0.anonymous != nil }), let owner = frontEntry(of: open) {
      bringForward(owner)
      return owner.model
    }
    let model = emptyOrNewModel(isKey: isKey)
    model.openAnonymous()
    model.resumeSharingIfRemembered()
    adoptFrame(of: model, key: AnonymousMacroSpace.settingsKey)
    recordOpenMacroSpaces()
    return model
  }

  /// Opens the microspace `microspace`, outside every macrospace, in the "(no
  /// macrospace)" window (added to it, saved), and there `path` (the microspace or
  /// below; nil is the microspace) as `macs` asks: its work resumes, or a conversation
  /// starts (`AppModel.openPath`).
  @discardableResult
  func openLoneMicroSpace(
    _ microspace: URL, path: URL? = nil, conversation: String? = nil
  ) -> AppModel {
    let model = openAnonymousMacroSpace()
    model.addLoneMicroSpace(microspace)
    model.openPath(path ?? microspace, conversation: conversation)
    return model
  }

  /// Opens the plain folder `folder` (in no macrospace and no microspace) in the "(no
  /// macrospace)" window as `openLoneMicroSpace` does, unless a folder already there
  /// holds it: then `path` opens in that one.
  @discardableResult
  func openPlainFolder(
    _ folder: URL, path: URL? = nil, conversation: String? = nil
  ) -> AppModel {
    let model = openAnonymousMacroSpace()
    if model.microspace(containing: folder) == nil { model.addLoneMicroSpace(folder) }
    model.openPath(path ?? folder, conversation: conversation)
    return model
  }

  /// The macrospace's windows come back as its layout file keeps them (macs-22,
  /// `restoreMacroWindows`): each with its frame, a frame on a display that has gone
  /// coming back onto a screen there is (M1). With no file (the tests) or no window in
  /// it, the window takes the frame and selection this Mac last gave the macrospace, saved
  /// under its name (a record's selection comes back with it, `apply`). Each window's
  /// columns take their widths (`keepSidebarWidth`). The old sub windows come back as
  /// windows of their own, behind the rest (macs-31, `retireAgentWindows`).
  private func adoptFrame(of model: AppModel, key: String) {
    guard let window = entries.first(where: { $0.model === model })?.window else {
      // Headless (the tests): no layout file, so the settings' selection.
      if let saved = settings.selection(for: key) { model.restoreSelection(saved) }
      return
    }
    window.title = model.displayName
    attachLayouts(of: model, key: key)
    if model.layouts.store != nil { model.layouts.retireAgentWindows() }
    if model.layouts.store == nil || !restoreMacroWindows(of: model) {
      let name = MacroSpaceSettings.frameName(for: key)
      if window.setFrameUsingName(name) { fitOnScreen(window) }
      if model.layouts.store == nil { takeAutosaveName(name, for: window) }
      if let part = model.macroWindows.first { recordFrame(of: window, into: part) }
      if let saved = settings.selection(for: key) { model.restoreSelection(saved) }
    }
    for entry in entries where entry.model === model {
      if let window = entry.window { keepSidebarWidth(of: window, key: key, model: model) }
    }
    // What the open found, to read against what the close saved (item 074020).
    let expanded = model.macroWindows.reduce(0) { $0 + $1.expandedFolders.count }
    windowLog.info(
      "restored \(model.displayName): selection=\(Self.describe(model.selectionToSave)) expanded=\(expanded)"
    )
  }

  /// Opens the macrospace's saved windows again (macs-22; the windows design's "Saving and
  /// restoring"): the first record goes to the window already open, the rest open behind
  /// it, back to front, so they stack as they were. A window that showed nothing with its
  /// navigation hidden isn't opened. An agent or an editor two records place in a column
  /// comes back in each (macs-18, macs-22); one whose view has one host comes back once
  /// (`restoreColumns`). The records then take the new windows' ids. Returns
  /// false when there was no record to open. Works headless: the tests' `spawnAnother`
  /// registers a window-less part.
  @discardableResult
  func restoreMacroWindows(of model: AppModel) -> Bool {
    let records = model.layouts.windows.filter { !$0.isEmptyAndHidden }
    guard let first = records.first, let main = model.macroWindows.first else { return false }
    var parts: [MacroWindow] = Array(repeating: main, count: records.count)
    model.within(main) { model.apply(first) }
    placeWindow(of: main, at: first)
    for (index, record) in records.enumerated().dropFirst().reversed() {
      let part = model.addWindow()
      model.within(part) { model.apply(record) }
      spawnAnother(model, part, false)
      placeWindow(of: part, at: record)
      parts[index] = part
    }
    model.layouts.windows = zip(records, parts).map { record, part in
      var renamed = record
      renamed.id = part.id.uuidString
      return renamed
    }
    return true
  }

  /// Puts `part`'s window where its record says (macs-23, `WindowPlacement.restore`): on
  /// its monitor when that is attached, else centred on the main screen; then back into
  /// full screen if it was, once shown. Nothing headless.
  private func placeWindow(of part: MacroWindow, at record: WindowRecord) {
    guard let window = entries.first(where: { $0.macroWindow === part })?.window else { return }
    let saved = record.rect.flatMap { $0.width > 0 && $0.height > 0 ? $0 : nil }
    if let rect = WindowPlacement.restore(
      display: record.display, relative: record.relativeRect, frame: saved, screens: screens())
    {
      window.setFrame(rect, display: false)
    }
    part.fullScreen = false
    recordFrame(of: window, into: part)
    guard record.fullScreen else { return }
    DispatchQueue.main.async { [weak window] in
      guard let window, !window.styleMask.contains(.fullScreen) else { return }
      window.toggleFullScreen(nil)
    }
  }

  /// The window's layouts come from its macrospace's file in `layoutsDirectory` (macs-4
  /// part 1), and are written there from now on; nothing while it is nil (the tests). With
  /// no file yet, the old settings migrate into a new one: each agent in Tabs
  /// (`panels.tabsAgents`) and each old sub window, an agent's or a viewer's
  /// (`macrospaces.windows.`). A file part 1 or 2 wrote takes the viewers' windows those
  /// left in the settings (macs-4 part 3). They leave the settings only once the file is
  /// written. A file without the macrospace's windows (no `windows` key, or none yet) takes the
  /// window as the old settings keep it (macs-22, `legacyWindow`): its frame, selection,
  /// rows, root, filter, hidden files and columns, which then leave the settings too.
  func attachLayouts(of model: AppModel, key: String) {
    guard let directory = layoutsDirectory, model.layouts.store == nil else { return }
    let root = model.macrospace?.root.path ?? key
    let store = LayoutFileStore(directory: directory, name: model.displayName, settingsKey: key)
    if let defaults = defaultsDirectory { model.layouts.loadDefaults(in: defaults) }
    let windows = settings.windows(for: key)
    // Read only on the way from the old settings.
    let legacy = { self.settings.legacyWindow(for: key, id: model.macroWindow.id.uuidString) }
    switch model.layouts.attach(store, macrospace: root) {
    case .missing:
      let tabs = settings.tabsAgents
      let local = model.macrospace?.root.path ?? ""
      let migrated = LayoutMigration.migrate(
        root: root, tabsAgents: tabs, windows: windows,
        belongs: { model.store.microspace($0) != nil || LayoutMigration.lies($0, under: local) })
      var file = migrated.file
      file.windows = [legacy()]
      if (try? model.layouts.adopt(file)) != nil {
        if !migrated.took.isEmpty || tabs.isEmpty {
          settings.tabsAgents = tabs.filter { !migrated.took.contains($0.key) }
        }
        if !windows.isEmpty { settings.setWindows([], for: key) }
        settings.removeLegacyWindow(for: key)
      }
    case .file(let read) where !read.hasWindowsKey || !windows.isEmpty:
      var file = model.layouts.file
      LayoutMigration.carry(windows, into: &file)
      let fromBefore = !read.hasWindowsKey
      if fromBefore {
        file.windows = [legacy()]
        file.hasWindowsKey = true
      }
      if (try? model.layouts.adopt(file)) != nil {
        if !windows.isEmpty { settings.setWindows([], for: key) }
        if fromBefore { settings.removeLegacyWindow(for: key) }
      }
    default: break
    }
    model.reloadItemLayout()
  }

  /// Puts back the sidebar's width this Mac last gave the macrospace (the window's own
  /// first, macs-22), and records each drag of its divider from now on: in the window's
  /// record once the macrospace's layout file is attached, else in the settings too.
  func keepSidebarWidth(of window: NSWindow, key: String, model: AppModel? = nil) {
    let keeper = SidebarWidthKeeper(
      key: key, settings: settings, writesSettings: model?.layouts.store == nil)
    sidebarKeepers[ObjectIdentifier(window)] = keeper
    keeper.attach(to: window)
  }

  /// Saves which macrospaces are open, in window order, for the next launch: a folder's
  /// path, or the anonymous one's entry. Not while quitting: the windows going then
  /// mustn't empty the list.
  func recordOpenMacroSpaces() {
    guard !isTerminating else { return }
    settings.openRoots = models.compactMap { model in
      model.macrospace?.root.path
        ?? (model.anonymous != nil ? AnonymousMacroSpace.openRootsEntry : nil)
    }
  }

  /// Saves a window's selection for the next time its macrospace opens: each window's,
  /// in its record, once the layout file is attached (macs-22); else the active one's,
  /// in the settings.
  func recordSelection(of model: AppModel) {
    guard let key = model.settingsKey else { return }
    if model.layouts.store == nil {
      settings.setSelection(model.selectionToSave, for: key)
    } else {
      model.saveWindowRecords()
    }
    model.flushLayouts()
  }

  /// Launch: the macrospaces open at the last quit open again, the first one key, each
  /// with everything inactive. Unreadable ones are skipped quietly (moved, say).
  func reopenMacroSpaces() {
    for (index, root) in settings.openRoots.enumerated() {
      if root == AnonymousMacroSpace.openRootsEntry {
        openAnonymousMacroSpace(isKey: index == 0)
        continue
      }
      let url = URL(fileURLWithPath: root, isDirectory: true)
      guard (try? readMacroSpace(url)) != nil else { continue }
      openMacroSpace(at: url, isKey: index == 0)
    }
  }

  /// File › New Macrospace… (⌘N, the human, 6 Nov: replaced New Window): a folder picker that
  /// can make a new folder, then `newMacroSpace(at:)`.
  func newMacroSpacePanel() {
    let panel = NSOpenPanel()
    panel.title = "New Macrospace"
    panel.message = "Choose or make a folder: it becomes a macrospace and opens."
    panel.prompt = "Create"
    panel.canChooseDirectories = true
    panel.canChooseFiles = false
    panel.canCreateDirectories = true
    panel.allowsMultipleSelection = false
    guard FolderPanel.run(panel) == .OK, let url = panel.url else { return }
    newMacroSpace(at: url)
  }

  /// Makes `url` a macrospace with the default config, then opens it. A folder that has a
  /// `.macrospace` already just opens. One inside a macrospace, or holding one below it,
  /// asks first (`confirm`) rather than nesting silently; a refusal writes nothing.
  @discardableResult
  func newMacroSpace(
    at url: URL,
    confirm: @escaping @MainActor (NestMacroSpaceQuestion) -> Bool = confirmNest
  ) -> AppModel? {
    let root = url.standardizedFileURL.resolvingSymlinksInPath()
    if MacroSpaceFolder.hasMarker(root) { return openMacroSpace(at: root) }
    if let question = Self.nestQuestion(for: root), !confirm(question) { return nil }
    do {
      try MacroSpaceFolder.create(at: root)
    } catch {
      presentAlert(
        AppAlert(title: "Couldn't make a macrospace", message: error.localizedDescription))
      return nil
    }
    return openMacroSpace(at: root)
  }

  /// The question a new macrospace at `root` needs, if it would nest: inside one first
  /// (the nearest), else around one.
  static func nestQuestion(for root: URL) -> NestMacroSpaceQuestion? {
    let name = root.lastPathComponent
    if let outer = MacroSpaceFolder.root(above: root) {
      return .inside(name, macrospace: outer.lastPathComponent)
    }
    if let inner = MacroSpaceFolder.macrospace(below: root) {
      let relative = inner.path.dropFirst(root.path.count).drop { $0 == "/" }
      return .holding(name, macrospace: String(relative))
    }
    return nil
  }

  /// File › Open Macrospace or Microspace… (was Open…, and before that Open Macrospace…;
  /// renamed again on the tour, the human, 30 Nov): a folder picker, several at once (v1.30.29), then
  /// `handleFolders`. In a window whose harness has viewers or editors, files can be
  /// chosen too (the human, 22 Nov: one Open…, Open for Editing… gone): one inside a
  /// microspace of that window opens there, in a viewer or an editor as the panel's
  /// "Open in" popup says (`OpenInChoice`), and any other means its folder, as it always
  /// has.
  func openPanel() {
    let files = keyModel.flatMap { $0.offersViewers || $0.offersEditors ? $0 : nil }
    let panel = NSOpenPanel()
    panel.title = "Open Macrospace or Microspace"
    panel.message =
      files == nil
      ? "Choose a macrospace or a microspace to open."
      : "Choose a macrospace or a microspace to open, or a file in this window."
    panel.prompt = "Open"
    panel.canChooseDirectories = true
    panel.canChooseFiles = files != nil
    panel.allowsMultipleSelection = true
    let accessory = files.map { OpenInAccessory(model: $0) }
    if let accessory {
      panel.accessoryView = accessory.view
      panel.isAccessoryViewDisclosed = true
      panel.delegate = accessory
    }
    guard FolderPanel.run(panel) == .OK else { return }
    let choice = accessory?.choice ?? .viewer
    if accessory != nil { OpenInChoice.remembered = choice }
    handleFolders(panel.urls.filter { files?.open($0, in: choice) != true })
  }

  /// Several folders handed over at once (File › Open…, a Dock drop): each opens as one
  /// alone does (`handleFolder`), in order, each folder once (`OpenRequest.folders`: a
  /// file means its folder). Several in one macrospace open its window once: the
  /// first opens it and the rest find it open.
  func handleFolders(_ urls: [URL]) {
    for folder in OpenRequest.folders(urls) { handleFolder(folder) }
  }

  /// Folders dropped from Finder on `model`'s sidebar (v1.30.30): one already in that
  /// window selects its row there (`AppModel.selectDroppedFolder`), opening nothing
  /// new; any other opens as a Dock drop of it does (`handleFolder`). Each folder once,
  /// a file as its folder.
  func handleDrop(_ urls: [URL], on model: AppModel) {
    // A file of one of the window's microspaces opens in a viewer (when its harness
    // has them); the rest go on as folders.
    let urls = urls.filter { !model.openViewer(of: $0) }
    for folder in OpenRequest.folders(urls) {
      if FileManager.default.fileExists(atPath: folder.path), model.selectDroppedFolder(folder) {
        continue
      }
      handleFolder(folder)
    }
  }

  /// Files handed over to edit (Finder's Edit in FXMacroscope): each in an editor in
  /// the window of its microspace, that window opened first when none lists it; the
  /// editor opens once the window's harness offers editors.
  func editFiles(_ files: [URL]) {
    for file in files {
      if windowListing(file) == nil { handleFolder(file.deletingLastPathComponent()) }
      guard let entry = windowListing(file) else {
        presentWindowlessAlert(
          AppAlert(
            title: "Can't edit “\(file.lastPathComponent)”",
            message: "An editor opens files inside a microspace."))
        continue
      }
      bringForward(entry)
      if entry.model.offersEditors {
        entry.model.openEditor(of: file)
      } else {
        entry.model.pendingEditorFiles.append(file)
      }
    }
  }

  /// The window listing the microspace `file` is in.
  private func windowListing(_ file: URL) -> WindowEntry? {
    models.first { $0.viewerPlace(of: file) != nil }.flatMap(frontEntry(of:))
  }

  /// A folder handed over from outside: File › Open…, Finder, a Dock drop, `open -a`.
  /// Where it opens is `OpenRequest.place`: a macrospace (or a folder inside one) opens
  /// its macrospace there, as `macs` does; outside every macrospace, a microspace (or a
  /// folder inside one) or else a plain folder opens in the "(no macrospace)" window;
  /// the home folder, or one holding it, alerts.
  func handleFolder(_ url: URL) {
    switch OpenRequest.place(of: url, macrospaceRoot: findMacroSpaceRoot) {
    case .macrospace(let root):
      openMacroSpace(at: root, path: url)
    case .loneMicroSpace(let microspace):
      openLoneMicroSpace(microspace, path: url)
    case .plainFolder(let folder):
      openPlainFolder(folder, path: url)
    case .missing(let path):
      presentAlert(Self.missing(path))
    case .holdsHome(let folder):
      presentAlert(Self.holdsHome(folder))
    }
  }

  static func missing(_ url: URL) -> AppAlert {
    AppAlert(title: "No such file or folder", message: "“\(url.path)” doesn't exist.")
  }

  /// The home folder, or one holding it (`/` included), isn't opened anonymously.
  static func holdsHome(_ url: URL) -> AppAlert {
    AppAlert(
      title: "Can't open “\(url.path == "/" ? "/" : url.lastPathComponent)”",
      message: AnonymousMacroSpace.holdsHomeMessage(url))
  }

  /// An alert in the window used most recently, or on its own when there's none.
  func presentAlert(_ alert: AppAlert) {
    if let model = lastKeyModel ?? entries.last?.model, !entries.isEmpty {
      model.alert = alert
    } else {
      presentWindowlessAlert(alert)
    }
  }
}
