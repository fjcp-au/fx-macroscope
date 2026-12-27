import AppKit
import MacsEditor

/// The Edit ▸ Paste target: `NSText.paste` greys out whenever an image-only pasteboard
/// is in and a SwiftUI field editor (strings only) would be the responder — so ⌘V died
/// at the disabled item and images never reached the composer (the human, 21 Oct). The
/// coordinator is the menu item's target instead: image payloads go to the key
/// window's composer (registered per window via `PasteWindowWiring`); anything else is
/// handed to the responder chain's native paste (the field editor, the terminal view).
/// Enabled whenever any window is key — a paste with nowhere to go refuses visibly,
/// never eats.
@MainActor
final class PasteCoordinator: NSObject, NSMenuItemValidation {
  static let shared = PasteCoordinator()

  /// One sink per window, keyed by the window itself; a window's own view detaches
  /// its sink on teardown (viewDidMoveToWindow with a nil window).
  private var sinks: [ObjectIdentifier: PasteSink] = [:]

  func wire(_ sink: PasteSink, to window: NSWindow) {
    sinks[ObjectIdentifier(window)] = sink
  }

  func forget(_ sink: PasteSink) {
    sinks = sinks.filter { $0.value !== sink }
  }

  func validateMenuItem(_ item: NSMenuItem) -> Bool { NSApp.mainWindow != nil }

  @objc func paste(_ sender: Any?) {
    // The navigation list focused: its rows' paste (item 103850), before any image branch.
    if let list = NSApp.keyWindow?.firstResponder as? ListOutlineView {
      list.paste(sender)
      return
    }
    let board = NSPasteboard.general
    if board.data(forType: .png) != nil || board.data(forType: .tiff) != nil {
      guard
        let window = NSApp.keyWindow,
        let composer = sinks[ObjectIdentifier(window)]
      else {
        refuse("This column has no composer to take an image.")
        return
      }
      composer.pasteImages()
    } else if !NSApp.sendAction(#selector(NSText.paste(_:)), to: nil, from: sender) {
      refuse("Nothing here accepts a paste.")
    }
  }

  /// The visible refusal (half-1's rule: never a silent eat).
  private func refuse(_ why: String) {
    let alert = NSAlert()
    alert.messageText = "Can't paste here"
    alert.informativeText = why
    alert.runModal()
  }
}

/// What a composer view offers the coordinator.
@MainActor
protocol PasteSink: AnyObject { func pasteImages() }

/// The Edit ▸ Copy Whole Transcript target (Copy's alternate, with ⌥ held): puts the selected session's whole
/// transcript on the pasteboard as text — the saved entries' substance (what a row's
/// Copy grabs, banked text included), not what the on-screen rows summarize. The
/// transcript view registers a text provider per window — a SwiftUI struct can't sit
/// in the responder chain, so this follows the PasteCoordinator's pattern (per-window
/// registry, own item target and validation). Also the basis of the transcript's text
/// view, which shows the same text selectable.
@MainActor
final class TranscriptCopyCoordinator: NSObject, NSMenuItemValidation {
  static let shared = TranscriptCopyCoordinator()

  /// One text provider per window, keyed by the window itself; the view detaches on
  /// teardown (viewDidMoveToWindow with a nil window).
  private var providers: [ObjectIdentifier: () -> String?] = [:]

  func wire(_ provider: @escaping () -> String?, to window: NSWindow) {
    providers[ObjectIdentifier(window)] = provider
  }

  func forget(window: NSWindow) {
    providers.removeValue(forKey: ObjectIdentifier(window))
  }

  func validateMenuItem(_ item: NSMenuItem) -> Bool {
    guard let window = NSApp.keyWindow else { return false }
    return canCopy(in: window)
  }

  /// Whether the window has a live provider — the validation seam, testable without
  /// an active app (NSApp.keyWindow is nil in a test run).
  func canCopy(in window: NSWindow) -> Bool {
    providers[ObjectIdentifier(window)] != nil
  }

  @objc func copyWholeTranscript(_ sender: Any?) {
    guard let window = NSApp.keyWindow else { return }
    copy(from: window)
  }

  /// The action's body, parameterised by the window — the testable seam. The board
  /// is injectable: tests use a private named pasteboard, the app the general one
  /// (the one board is global state; two suites writing it concurrently would race).
  func copy(from window: NSWindow, board: NSPasteboard = .general) {
    guard let text = providers[ObjectIdentifier(window)]?(), !text.isEmpty else { return }
    Self.putOnPasteboard(text, board: board)
  }

  /// The write, shared with the text view's Copy button: true when text went on the
  /// board; an empty grab copies nothing, changes nothing (the row menu's rule).
  @discardableResult
  static func putOnPasteboard(_ text: String, board: NSPasteboard = .general) -> Bool {
    guard !text.isEmpty else { return false }
    board.clearContents()
    board.setString(text, forType: .string)
    return true
  }
}

/// The whole menu bar, built once at launch and never touched again: no SwiftUI scene
/// shares it, so nothing can rebuild it out from under us. Items other than File's, View's,
/// Go's, Agent's, Settings…, the Window menu's Scratch Macrospace and the Help menu's (each
/// owned by its own target) use the standard AppKit actions with a nil target, so the responder chain (the
/// terminal view, a text field, the window, NSApp) answers and validates them as in any Mac
/// app. No Provider or Claude Account menu, and no Location item: the navigation column has
/// them (the tour's findings 14, 45 and 46).
@MainActor
enum MainMenu {
  /// `scratch` is the Window menu's Scratch Macrospace item (`WindowMenuOwner`, which then
  /// places it at the head of the window list); without one the menu still has the item,
  /// inert, last. `go` is the Go menu (`ViewMenuOwner.goMenu`),
  /// after View, as in Finder. `tabs` are Show Next Tab and Show Previous Tab
  /// (`ViewMenuOwner.windowTabItems`), in the Window menu after Zoom (umacs-4).
  static func build(
    file: NSMenu, view: NSMenu? = nil, go: NSMenu? = nil, agent: NSMenu? = nil,
    tabs: [NSMenuItem] = [], scratch: NSMenuItem? = nil, restart: NSMenuItem? = nil
  ) -> NSMenu {
    let bar = NSMenu(title: "Main Menu")
    let menus = [
      appMenu(restart: restart), file, editMenu(), view, go, agent,
      windowMenu(tabs: tabs, scratch: scratch), helpMenu(),
    ]
      .compactMap(\.self)
    for menu in menus {
      let item = NSMenuItem(title: menu.title, action: nil, keyEquivalent: "")
      item.submenu = menu
      bar.addItem(item)
    }
    // Each item's symbol (062014), the system's left where it draws its own.
    MenuSymbols.decorate(bar)
    return bar
  }

  /// Makes `bar` the app's menu bar and tells AppKit which of its menus are the
  /// Services, Window and Help menus (AppKit fills those in itself).
  static func install(_ bar: NSMenu, in app: NSApplication) {
    // No Start Dictation or Emoji & Symbols in Edit (the tour's finding 29): AppKit reads
    // these keys when the main menu is set, and adds neither. Registered, not set, so
    // nothing is written to the user's preferences.
    UserDefaults.standard.register(defaults: [
      "NSDisabledDictationMenuItem": true, "NSDisabledCharacterPaletteMenuItem": true,
    ])
    app.mainMenu = bar
    // AutoFill may be added with the menu bar: trimmed now, and again as Edit opens.
    if let edit = bar.item(withTitle: "Edit")?.submenu { EditMenuTrimmer.shared.trim(edit) }
    func submenu(_ title: String) -> NSMenu? { bar.item(withTitle: title)?.submenu }
    app.servicesMenu = bar.items.first?.submenu?.item(withTitle: "Services")?.submenu
    app.windowsMenu = submenu("Window")
    app.helpMenu = submenu("Help")
  }

  /// The app's display name, as the app menu's items say it.
  static var appName: String {
    Bundle.main.object(forInfoDictionaryKey: "CFBundleName") as? String ?? "FXMacroscope"
  }

  static func appMenu(restart: NSMenuItem? = nil) -> NSMenu {
    let menu = NSMenu(title: appName)
    menu.addItem(
      item(
        "About \(appName)",
        #selector(NSApplication.orderFrontStandardAboutPanel(_:))))
    menu.addItem(.separator())
    menu.addItem(SettingsWindowController.menuItem())
    menu.addItem(.separator())
    let services = NSMenu(title: "Services")
    let servicesItem = item("Services", nil)
    servicesItem.submenu = services
    menu.addItem(servicesItem)
    menu.addItem(.separator())
    menu.addItem(item("Hide \(appName)", #selector(NSApplication.hide(_:)), "h"))
    menu.addItem(
      item(
        "Hide Others", #selector(NSApplication.hideOtherApplications(_:)), "h",
        [.command, .option]))
    menu.addItem(item("Show All", #selector(NSApplication.unhideAllApplications(_:))))
    menu.addItem(.separator())
    if let restart { menu.addItem(restart) }
    menu.addItem(item("Quit \(appName)", #selector(NSApplication.terminate(_:)), "q"))
    return menu
  }

  private static func editMenu() -> NSMenu {
    let menu = NSMenu(title: "Edit")
    // AutoFill has no key to turn it off: the trimmer takes it out as the menu opens.
    menu.delegate = EditMenuTrimmer.shared
    menu.addItem(item("Undo", Selector(("undo:")), "z"))
    menu.addItem(item("Redo", Selector(("redo:")), "z", [.command, .shift]))
    menu.addItem(.separator())
    // Cut and Copy go through the editor's target: with nothing selected, an editor's
    // whole line (`EditorCommands`); anywhere else, the responder chain as before.
    let cut = item("Cut", #selector(NSText.cut(_:)), "x")
    cut.target = EditorCommands.shared
    menu.addItem(cut)
    let copy = item("Copy", #selector(NSText.copy(_:)), "c")
    copy.target = EditorCommands.shared
    menu.addItem(copy)
    // Copy's alternate, shown while ⌥ is held (the tour's finding 31). An alternate must
    // share its item's key, so it answers ⌥⌘C too; in an editor the find bar's Match
    // Case takes that key first, the editor pane answering it before the menu bar.
    let whole = item(
      copyWholeTranscriptTitle, #selector(TranscriptCopyCoordinator.copyWholeTranscript(_:)), "c",
      [.command, .option])
    whole.isAlternate = true
    menu.addItem(whole)
    menu.addItem(item("Paste", #selector(PasteCoordinator.paste(_:)), "v"))
    // Paste's alternate, with ⌥ held (item 103850): in the navigation list, the pasted
    // files move, as in the Finder. No target of its own: the list answers it.
    let moveHere = item(moveItemHereTitle, #selector(ListOutlineView.moveItemHere(_:)), "v", [.command, .option])
    moveHere.isAlternate = true
    menu.addItem(moveHere)
    menu.addItem(item("Select All", #selector(NSText.selectAll(_:)), "a"))
    menu.addItem(.separator())
    for spec in EditorCommands.indenting { menu.addItem(EditorCommands.item(spec)) }
    // The case changes, a section of their own (the tour's finding 30).
    menu.addItem(.separator())
    for spec in EditorCommands.transformations { menu.addItem(EditorCommands.item(spec)) }
    return menu
  }

  /// Paste's alternate's title.
  static let moveItemHereTitle = "Move Item Here"

  /// Copy's alternate's title.
  static let copyWholeTranscriptTitle = "Copy Whole Transcript"

  /// The items AppKit adds to Edit that FXMacroscope has no use for (finding 29), by title.
  static let unwantedEditTitles: Set<String> = ["AutoFill", "Start Dictation…", "Emoji & Symbols"]

  private static func windowMenu(tabs: [NSMenuItem], scratch: NSMenuItem?) -> NSMenu {
    let menu = NSMenu(title: "Window")
    menu.addItem(item("Minimize", #selector(NSWindow.performMiniaturize(_:)), "m"))
    menu.addItem(item("Zoom", #selector(NSWindow.performZoom(_:))))
    // The shown agent's tabs, after Zoom, as Safari and Terminal keep theirs (umacs-4).
    if !tabs.isEmpty {
      menu.addItem(.separator())
      for tab in tabs { menu.addItem(tab) }
    }
    menu.addItem(.separator())
    menu.addItem(item("Bring All to Front", #selector(NSApplication.arrangeInFront(_:))))
    // The scratch macrospace's window, always one click away (opened when it's closed),
    // heading AppKit's window list (the tour's finding 47): its owner places it now, so
    // `/view-scratch` finds it before the menu first opens, and again at each update.
    if let scratch, let owner = scratch.target as? WindowMenuOwner {
      menu.delegate = owner
      owner.place(in: menu)
    } else {
      menu.addItem(.separator())
      menu.addItem(scratch ?? item(WindowMenuOwner.scratchTitle, nil))
    }
    return menu
  }

  /// macOS puts its menu search first (`install` sets `NSApp.helpMenu`); then the app's
  /// own items (the tour's finding 48).
  private static func helpMenu() -> NSMenu {
    let menu = NSMenu(title: "Help")
    for item in HelpMenuOwner.shared.items() { menu.addItem(item) }
    return menu
  }

  private static func item(
    _ title: String, _ action: Selector?, _ key: String = "",
    _ modifiers: NSEvent.ModifierFlags = .command
  ) -> NSMenuItem {
    let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
    item.keyEquivalentModifierMask = modifiers
    // AppKit defaults to enabling any item whose action any object answers; with a
    // nil target the responder chain decides, and validation needs a target of the
    // item's own — every other item here answers via the responder chain (AppKit's
    // own targets for the standard actions), so the coordinator takes its own item
    // and validates it itself.
    item.target =
      action == #selector(PasteCoordinator.paste(_:))
      ? PasteCoordinator.shared
      : action == #selector(TranscriptCopyCoordinator.copyWholeTranscript(_:))
        ? TranscriptCopyCoordinator.shared
        : nil
    return item
  }
}

/// The Edit menu's delegate (the tour's finding 29): takes out the items AppKit adds that
/// FXMacroscope has no use for. Dictation and Emoji & Symbols have defaults keys
/// (`MainMenu.install`); AutoFill has none, so it goes here, whenever AppKit adds it.
@MainActor
final class EditMenuTrimmer: NSObject, NSMenuDelegate {
  static let shared = EditMenuTrimmer()

  /// Removes every item of `menu` titled as `MainMenu.unwantedEditTitles`, and a divider
  /// left last or doubled by that.
  func trim(_ menu: NSMenu) {
    for item in menu.items.reversed() where MainMenu.unwantedEditTitles.contains(item.title) {
      menu.removeItem(item)
    }
    while let last = menu.items.last, last.isSeparatorItem { menu.removeItem(last) }
    var previousWasSeparator = false
    for item in menu.items.reversed() {
      if item.isSeparatorItem, previousWasSeparator { menu.removeItem(item) }
      previousWasSeparator = item.isSeparatorItem
    }
  }

  func menuNeedsUpdate(_ menu: NSMenu) { trim(menu) }

  func menuWillOpen(_ menu: NSMenu) { trim(menu) }
}
