import AppKit
import MacsModel
import MacsSharedCore

/// A scope command typed in an agent's composer (arch's 022606, the menu audit's "Scope
/// commands"): FXMacroscope acts on it itself, and it never reaches the agent, so no agent
/// can run one. The family is the suite's, shared with FXIsoscope.
///
/// - **One action, two ways in:** each command performs its menu item (`ScopeMenu`), so the
///   menu's rules hold for both: when it is enabled, and what it acts on (the key window's
///   shown agent or selected row)
/// - **The rest:** a command FXMacroscope has no menu item for (a row's own, or the phone's)
///   is still kept from the agent, with a note saying so
enum ScopeCommand: Equatable {
  /// Perform the menu item this picks: the command's name, for its note.
  case menu(String, ScopeMenuItem)
  /// One the composer doesn't act on: its name.
  case elsewhere(String)
  /// Typed wrong: what to type instead.
  case usage(String)

  /// Every scope command, as the suite names them.
  static let family: Set<String> = [
    "/view-column", "/view-side", "/view-reveal", "/view-side-close", "/view-close",
    "/view-layout", "/view-transcript", "/view-wrap-on", "/view-wrap-off", "/view-text-size",
    "/view-window", "/view-home", "/view-remove", "/view-scratch",
    "/copy-transcript", "/copy-address", "/copy-command",
    "/file-open-with", "/file-show-in-finder", "/shell-open-terminal",
    "/favorite-on", "/favorite-off",
  ]

  /// The command `text` is, if it is one: a single line whose first word is in the family
  /// (any case). Nil sends the text to the agent as before.
  @MainActor static func parse(_ text: String) -> ScopeCommand? {
    guard let words = words(of: text), let name = words.first else { return nil }
    let arguments = Array(words.dropFirst())
    if let modes = modes[name] {
      // A mode is one word or two (`all agents`), keyed with the space taken out.
      guard (1...2).contains(arguments.count), let item = modes[arguments.joined()] else {
        return .usage("Type \(name) and one of: \(modeNames[name] ?? "").")
      }
      return .menu(name, item)
    }
    guard let item = items[name] else { return .elsewhere(name) }
    return arguments.isEmpty ? .menu(name, item) : .usage("Type \(name) on its own.")
  }

  /// The command's name, if `text` is one (whatever its arguments).
  static func name(in text: String) -> String? { words(of: text)?.first }

  /// `text`'s words, lower-cased, when it is a single line whose first word is in the family.
  private static func words(of text: String) -> [String]? {
    let line = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard line.hasPrefix("/"), !line.contains(where: \.isNewline) else { return nil }
    let words = line.split(whereSeparator: \.isWhitespace).map { $0.lowercased() }
    guard let name = words.first, family.contains(name) else { return nil }
    return words
  }

  /// What the composer says for one it doesn't act on.
  static func elsewhereNote(_ name: String) -> String {
    "FXMacroscope doesn't act on \(name) from the composer yet."
  }

  /// What the composer says for one typed with an image pasted: it sends nothing, so the
  /// command never reaches the agent with the image.
  static func withImageNote(_ name: String) -> String {
    "\(name) is FXMacroscope's, not the agent's: send the image on its own."
  }

  /// The names of the commands that take a mode, each with its modes (for the menu check).
  @MainActor static var modeCommands: [String: [String]] {
    modes.mapValues { Array($0.keys) }
  }

  /// The commands that take a mode, by mode.
  @MainActor private static let modes: [String: [String: ScopeMenuItem]] = [
    "/view-column": columnModes,
    "/view-layout": [
      // View › Tab View and Column View, the one shown ticked.
      "columns": ScopeMenuItem(
        match: .action(
          #selector(ViewMenuOwner.showPanelArrangement(_:)),
          represented: PanelArrangement.columns.rawValue),
        wants: .on),
      "tabs": ScopeMenuItem(
        match: .action(
          #selector(ViewMenuOwner.showPanelArrangement(_:)),
          represented: PanelArrangement.tabs.rawValue),
        wants: .on),
    ],
    "/view-transcript": [
      "rendered": ScopeMenuItem(
        match: .action(#selector(ViewMenuOwner.showTranscriptMode(_:)), represented: "1"),
        wants: .on),
      "text": ScopeMenuItem(
        match: .action(#selector(ViewMenuOwner.showTranscriptMode(_:)), represented: "2"),
        wants: .on),
    ],
  ]

  /// The navigation column's agent filters, each by its name (`allAgents`) and its title
  /// (`All Agents`), lower-cased with no space, as `parse` joins the words it was given (macs-8).
  @MainActor private static var columnModes: [String: ScopeMenuItem] {
    var modes: [String: ScopeMenuItem] = [:]
    for filter in ListFilterControl.filters {
      let item = ScopeMenuItem(
        match: .action(#selector(ViewMenuOwner.showAgentFilter(_:)), represented: filter.rawValue),
        wants: .on)
      modes[filter.rawValue.lowercased()] = item
      modes[filter.title.lowercased().filter { !$0.isWhitespace }] = item
    }
    return modes
  }

  /// The modes each takes, as its usage lists them.
  private static let modeNames: [String: String] = [
    "/view-column": ListFilterControl.filters.map { $0.title.lowercased() }.joined(separator: ", "),
    "/view-layout": "columns, tabs",
    "/view-transcript": "rendered, text",
  ]

  /// The commands that take no argument, with the item each performs.
  @MainActor private static let items: [String: ScopeMenuItem] = [
    "/view-wrap-on": ScopeMenuItem(
      match: .action(#selector(ViewMenuOwner.toggleLineWrap(_:)), represented: nil), wants: .on),
    "/view-wrap-off": ScopeMenuItem(
      match: .action(#selector(ViewMenuOwner.toggleLineWrap(_:)), represented: nil), wants: .off),
    "/view-scratch": ScopeMenuItem(match: .title(WindowMenuOwner.scratchTitle)),
    // File › Open Panel in New Window (102328): the content panel in a new window.
    "/view-window": ScopeMenuItem(match: .title(AppModel.openPanelInNewWindowTitle)),
    "/copy-transcript": ScopeMenuItem(
      match: .action(
        #selector(TranscriptCopyCoordinator.copyWholeTranscript(_:)), represented: nil)),
    "/file-open-with": ScopeMenuItem(match: .title(AppModel.openWithTitle)),
    "/file-show-in-finder": ScopeMenuItem(match: .title(RevealItems.showInFinderTitle)),
  ]
}

/// The menu item a scope command performs, and when it has nothing to do.
struct ScopeMenuItem: Equatable {
  /// How the item is found in the menu bar.
  enum Match: Equatable {
    /// By its action, and its `representedObject` when it is one of several.
    case action(Selector, represented: String?)
    /// By its title (an owner's private action).
    case title(String)
  }

  let match: Match
  /// The state the command wants (a ticked mode, Wrap Lines on): nothing to do when the
  /// validated item already shows it; nil performs it always.
  var wants: NSControl.StateValue?
  /// Performed only when the validated item has this title (an item titled with what it
  /// switches to); otherwise it already is so.
  var whenTitled: String?

  init(match: Match, wants: NSControl.StateValue? = nil, whenTitled: String? = nil) {
    self.match = match
    self.wants = wants
    self.whenTitled = whenTitled
  }

  /// Whether `item` is this one.
  func matches(_ item: NSMenuItem) -> Bool {
    switch match {
    case .action(let action, let represented):
      item.action == action
        && (represented == nil || item.representedObject as? String == represented)
    case .title(let title):
      item.title == title && item.action != nil
    }
  }
}

/// Performs a scope command's menu item as the menu bar would: found, validated by its
/// owner, then sent to it.
@MainActor
enum ScopeMenu {
  /// What came of it.
  enum Outcome: Equatable {
    /// The item ran.
    case done
    /// It already is as the command asks.
    case already
    /// The item is greyed out or hidden now (nothing shown or selected that it acts on).
    case unavailable(title: String)
    /// No such item in the menu bar.
    case missing
  }

  /// Finds `want`'s item in `menu` (its submenus included), validates it, and performs it
  /// unless it already is as asked.
  static func perform(_ want: ScopeMenuItem, in menu: NSMenu?) -> Outcome {
    guard let menu, let item = find(want, in: menu) else { return .missing }
    guard let action = item.action, let target = owner(of: item, action: action),
      validate(item, target: target), !item.isHidden
    else { return .unavailable(title: item.title) }
    if let state = want.wants, item.state == state { return .already }
    if let title = want.whenTitled, item.title != title { return .already }
    _ = (target as AnyObject).perform(action, with: item)
    return .done
  }

  /// What the composer says, if anything: nil when the command ran or had nothing to do.
  static func note(_ outcome: Outcome, command: String) -> String? {
    switch outcome {
    case .done, .already: nil
    case .unavailable(let title): "\(command) can't act now: \(title) is greyed out in the menu."
    case .missing: "FXMacroscope can't find the menu item for \(command)."
    }
  }

  /// The first item in `menu`, depth first, that is `want`'s; a menu built as it opens is
  /// built first.
  static func find(_ want: ScopeMenuItem, in menu: NSMenu) -> NSMenuItem? {
    menu.delegate?.menuNeedsUpdate?(menu)
    for item in menu.items {
      if want.matches(item) { return item }
      if let submenu = item.submenu, let found = find(want, in: submenu) { return found }
    }
    return nil
  }

  /// Who answers the item: its target, else the responder chain's (`NSApp` is nil in a
  /// test process).
  private static func owner(of item: NSMenuItem, action: Selector) -> Any? {
    if let target = item.target { return target }
    return NSApp?.target(forAction: action, to: nil, from: item)
  }

  /// The owner's validation, as the menu runs it before showing the item; an owner with
  /// none leaves it enabled.
  private static func validate(_ item: NSMenuItem, target: Any) -> Bool {
    if let validator = target as? NSMenuItemValidation { return validator.validateMenuItem(item) }
    return item.isEnabled
  }
}
