import AppKit
import MacsModel
import SwiftUI

/// Settings… (⌘,; arch's settings design, macs-a): one window of panes, the Mac's
/// settings convention, each listing the config files for its target.
///
/// - The panes, in order: User, Macrospace, Microspace, Agent (`SettingsFiles.Pane`).
/// - The target is the selected row of the macrospace window last in front, live
///   (`SettingsTarget`).
/// - The file table is MacsModel's `SettingsFiles`.
/// - The title is the pane's name; the last pane chosen is remembered (this Mac's settings).
/// - ⌘, opens it or brings it to the front; ⌘W closes it.
/// - A fixed width, a height fitting each pane, not resizable.
/// - The Agent pane lists the agent's pins, whether it never sleeps and what it runs on
///   (`SettingsAgentRows`, macs-b); it writes nothing.
@MainActor
final class SettingsWindowController: NSObject {
  static let shared = SettingsWindowController()

  /// The app menu's item.
  static let menuTitle = "Settings…"
  /// This Mac's settings key for the last pane chosen.
  static let paneDefaultsKey = "SettingsPane"

  /// The panes' live state: the target, the file table, the files on disk.
  let state: SettingsState

  /// The app's windows, whose last one in front is the target; found through the app's
  /// delegate when the window first opens, tests set their own.
  weak var manager: WindowManager? {
    didSet { state.manager = manager }
  }

  /// MICA's config directory, `$(user-config)`; tests stand in their own.
  var userDirectory: URL {
    get { state.userDirectory }
    set { state.userDirectory = newValue }
  }

  /// How a file is opened, and shown in the Finder; tests stand in their own.
  var open: @MainActor (URL) -> Void = { NSWorkspace.shared.open($0) }
  var reveal: @MainActor (URL) -> Void = { AppModel.revealInFinder($0) }
  /// Where the last pane chosen is kept; tests stand in their own.
  var defaults: UserDefaults = .standard

  /// The window, once opened; it is kept when closed, and shown again.
  private(set) var window: NSWindow?
  private var observers: [any NSObjectProtocol] = []

  override init() {
    state = SettingsState(userDirectory: MacroSpaceConfig.userDirectory())
    super.init()
    // Another window coming to the front may change the target: the panes read it again,
    // once the manager has noted the new key window.
    let center = NotificationCenter.default
    observers.append(
      center.addObserver(forName: NSWindow.didBecomeKeyNotification, object: nil, queue: .main) {
        [weak self] _ in
        DispatchQueue.main.async {
          MainActor.assumeIsolated { self?.state.refresh() }
        }
      })
  }

  /// Opens the window, or brings it to the front.
  @objc func showSettings(_ sender: Any?) {
    if manager == nil { manager = (NSApp.delegate as? AppDelegate)?.manager }
    let window = self.window ?? makeWindow()
    self.window = window
    state.refresh()
    window.makeKeyAndOrderFront(nil)
    NSApp.activate()
  }

  /// A row's Open: makes the file with its header when it is missing, then opens it.
  func openFile(_ file: SettingsFiles.File) {
    do {
      try SettingsFiles.make(file)
      open(file.url)
    } catch {
      let alert = NSAlert()
      alert.messageText = "Couldn't open the settings"
      alert.informativeText = "\(file.url.path): \(error.localizedDescription)"
      alert.runModal()
    }
    state.refresh()
  }

  /// The pane to open on: the last one chosen, else User.
  var rememberedPane: SettingsFiles.Pane {
    defaults.string(forKey: Self.paneDefaultsKey).flatMap(SettingsFiles.Pane.init(rawValue:))
      ?? .user
  }

  func remember(_ pane: SettingsFiles.Pane) {
    defaults.set(pane.rawValue, forKey: Self.paneDefaultsKey)
  }

  private func makeWindow() -> NSWindow {
    let tabs = SettingsTabsController()
    tabs.tabStyle = .toolbar
    for pane in SettingsFiles.Pane.allCases {
      let view = SettingsPaneView(
        pane: pane, state: state, openFile: { [weak self] in self?.openFile($0) },
        reveal: { [weak self] in self?.reveal($0) })
      let host = NSHostingController(rootView: view)
      host.sizingOptions = [.preferredContentSize]
      // The tab view controller gives the window its chosen pane's title.
      host.title = pane.title
      let item = NSTabViewItem(viewController: host)
      item.label = pane.title
      item.identifier = pane.rawValue
      item.image = Self.image(for: pane)
      tabs.addTabViewItem(item)
    }
    tabs.selectedTabViewItemIndex =
      SettingsFiles.Pane.allCases.firstIndex(of: rememberedPane) ?? 0
    tabs.onSelect = { [weak self] identifier in
      guard let raw = identifier as? String, let pane = SettingsFiles.Pane(rawValue: raw) else {
        return
      }
      self?.remember(pane)
      self?.window?.title = pane.title
    }
    let window = SettingsPanelWindow(contentViewController: tabs)
    window.styleMask = [.titled, .closable, .miniaturizable]
    window.isReleasedWhenClosed = false
    window.title = rememberedPane.title
    window.center()
    return window
  }

  /// Each pane's toolbar icon: the one its row has in the navigation column.
  static func image(for pane: SettingsFiles.Pane) -> NSImage? {
    switch pane {
    case .user: NSImage(systemSymbolName: "person.crop.circle", accessibilityDescription: pane.title)
    case .macrospace: ListIcon.macrospace(.outline).image(side: 18)
    case .microspace:
      NSImage(systemSymbolName: SidebarSymbols.microspace, accessibilityDescription: pane.title)
    case .agent: NSImage(systemSymbolName: SidebarSymbols.agent, accessibilityDescription: pane.title)
    }
  }

  /// The app menu's item, its target this controller.
  static func menuItem() -> NSMenuItem {
    let item = NSMenuItem(
      title: menuTitle, action: #selector(showSettings(_:)), keyEquivalent: ",")
    item.keyEquivalentModifierMask = .command
    item.target = shared
    return item
  }
}

/// The settings window's tabs, telling the controller which pane was chosen.
final class SettingsTabsController: NSTabViewController {
  var onSelect: ((Any?) -> Void)?

  override func tabView(_ tabView: NSTabView, didSelect tabViewItem: NSTabViewItem?) {
    super.tabView(tabView, didSelect: tabViewItem)
    onSelect?(tabViewItem?.identifier)
  }
}

/// The settings window: ⌘W closes it here, before the File menu's Close Macrospace (whose
/// ⌘W would act on the macrospace window last in front) sees the key.
final class SettingsPanelWindow: NSWindow {
  override func performKeyEquivalent(with event: NSEvent) -> Bool {
    // Only the four modifiers count, so Caps Lock (in the device-independent mask) can't
    // let ⌘W fall through to File › Close Macrospace.
    let flags = event.modifierFlags.intersection([.command, .shift, .option, .control])
    if flags == .command, event.charactersIgnoringModifiers == "w" {
      performClose(nil)
      return true
    }
    return super.performKeyEquivalent(with: event)
  }
}

/// The settings panes' live state: the target, read from the macrospace window last in
/// front as it or its selection changes, and the files on disk.
@MainActor
@Observable
final class SettingsState {
  /// The app's windows; the target is their last one in front.
  @ObservationIgnored weak var manager: WindowManager? {
    didSet { refresh() }
  }
  /// MICA's config directory, `$(user-config)`.
  var userDirectory: URL
  /// Bumped when a file may have been made, or another window came to the front: what
  /// reads it reads the disk and the target again.
  private(set) var generation = 0
  @ObservationIgnored var fileManager: FileManager = .default
  /// Reads the agent's pins; the disk in production, a stand-in in tests.
  @ObservationIgnored var readPins: SettingsTarget.PinsReader = AgentPins.read(
    root:package:conversation:)

  static let notMadeYet = "not made yet"

  /// A file's small line (003724): its reach, and "not made yet" at the end while it isn't,
  /// so the heading beside the buttons never needs more than its own width.
  static func smallLine(_ file: SettingsFiles.File, exists: Bool) -> String {
    exists ? file.reach.rawValue : file.reach.rawValue + " · " + notMadeYet
  }

  init(userDirectory: URL) {
    self.userDirectory = userDirectory
  }

  func refresh() { generation += 1 }

  /// What the panes show now.
  var target: SettingsTarget {
    _ = generation
    return SettingsTarget.of(manager?.lastKeyModel, readPins: readPins)
  }

  /// The pane's files, in order; nil for a pane with no target, and for the Agent pane.
  func files(for pane: SettingsFiles.Pane, target: SettingsTarget) -> [SettingsFiles.File]? {
    switch pane {
    case .user: SettingsFiles.user(directory: userDirectory)
    case .macrospace: target.macrospace.value.map { SettingsFiles.macrospace(root: $0.root) }
    case .microspace: target.microspace.value.map { SettingsFiles.microspace(root: $0.root) }
    case .agent: nil
    }
  }

  /// Whether the file is there yet.
  func exists(_ file: SettingsFiles.File) -> Bool {
    _ = generation
    return fileManager.fileExists(atPath: file.url.path)
  }

  /// A pane's first line: its target's name, and its path or address; or why it has none.
  struct Headline: Equatable {
    var title: String
    var detail: String?
    /// The pane has a target, so its files and footer show.
    var isSet: Bool
  }

  func headline(for pane: SettingsFiles.Pane, target: SettingsTarget) -> Headline {
    func space(_ slot: SettingsTarget.Slot<SettingsTarget.Space>) -> Headline {
      switch slot {
      case .set(let found): Headline(title: found.name, detail: Self.shown(found.root), isSet: true)
      case .unset(let why): Headline(title: why, detail: nil, isSet: false)
      }
    }
    switch pane {
    case .user:
      return Headline(title: "This Mac's user", detail: Self.shown(userDirectory), isSet: true)
    case .macrospace: return space(target.macrospace)
    case .microspace: return space(target.microspace)
    case .agent:
      switch target.agent {
      case .set(let agent):
        return Headline(title: agent.name, detail: agent.address ?? "No mail address", isSet: true)
      case .unset(let why): return Headline(title: why, detail: nil, isSet: false)
      }
    }
  }

  /// A folder as the panes show it: under the home folder as `~/…`.
  static func shown(_ url: URL) -> String {
    (url.path as NSString).abbreviatingWithTildeInPath
  }

  // MARK: The Agent pane (macs-b)

  /// One of the Agent pane's rows: what it shows, and what it says.
  struct AgentRow: Equatable {
    var label: String
    var value: String
  }

  /// A pin the agent hasn't made.
  static let followsConfig = "follows the config"
  /// A live row while the agent isn't running.
  static let notRunning = "—"
  static let on = "On"
  static let off = "Off"
  /// Where to change what the rows show: the Agent menu's items, and the agent's commands.
  static let whereToChange = [
    "Never Sleep, Allow Sleep and the emergency provider are in the Agent menu.",
    "For the tier, provider or model, ask the agent, or type `/tier`, `/provider` or `/model` in its composer.",
  ]
  static let showPackage = "Show Package in Finder"
  /// An old-store or anonymous agent, with no `<name>.agent/`.
  static let noPackage = "This agent has no package"

  /// The Agent pane's rows, in order: tier, provider and model as `meta.json` pins them,
  /// then whether it never sleeps and what it runs on, live.
  static func agentRows(_ agent: SettingsTarget.Agent) -> [AgentRow] {
    let staysAwake = agent.staysAwake.map { $0 ? Self.on : Self.off } ?? notRunning
    return [
      AgentRow(label: "Tier", value: agent.pins.tier ?? followsConfig),
      AgentRow(label: "Provider", value: agent.pins.provider ?? followsConfig),
      AgentRow(label: "Model", value: agent.pins.model ?? followsConfig),
      AgentRow(label: "Stays awake", value: staysAwake),
      AgentRow(label: "Running now", value: agent.runningNow ?? notRunning),
    ]
  }
}

/// One pane: its target's line, its files, and when a change applies.
struct SettingsPaneView: View {
  let pane: SettingsFiles.Pane
  let state: SettingsState
  let openFile: (SettingsFiles.File) -> Void
  let reveal: (URL) -> Void

  /// Every pane's width; each is as tall as its content.
  static let width: CGFloat = 560

  var body: some View {
    let target = state.target
    let headline = state.headline(for: pane, target: target)
    VStack(alignment: .leading, spacing: 14) {
      VStack(alignment: .leading, spacing: 2) {
        Text(headline.title).font(.headline)
          .foregroundStyle(headline.isSet ? HierarchicalShapeStyle.primary : .secondary)
        if let detail = headline.detail {
          Text(detail).font(.callout).foregroundStyle(.secondary).textSelection(.enabled)
        }
      }
      if headline.isSet, let files = state.files(for: pane, target: target) {
        Divider()
        ForEach(files, id: \.url) { file in
          SettingsFileRow(
            file: file, exists: state.exists(file), open: { openFile(file) },
            reveal: { reveal(file.url) })
        }
      }
      if headline.isSet, pane == .agent, let agent = target.agent.value {
        Divider()
        SettingsAgentRows(agent: agent, reveal: reveal)
      }
      if headline.isSet, let footer = pane.footer {
        Divider()
        Text(footer).font(.callout).foregroundStyle(.secondary)
          .fixedSize(horizontal: false, vertical: true)
      }
    }
    .padding(20)
    .frame(width: Self.width, alignment: .leading)
    .fixedSize(horizontal: false, vertical: true)
  }
}

/// The Agent pane's rows (macs-b): its pins, whether it never sleeps and what it runs on;
/// where to change them; and Show Package in Finder, or why there's none.
struct SettingsAgentRows: View {
  let agent: SettingsTarget.Agent
  let reveal: (URL) -> Void

  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 12, verticalSpacing: 6) {
        ForEach(SettingsState.agentRows(agent), id: \.label) { row in
          GridRow {
            Text(row.label).foregroundStyle(.secondary).gridColumnAlignment(.trailing)
            Text(row.value).textSelection(.enabled)
          }
        }
      }
      VStack(alignment: .leading, spacing: 4) {
        ForEach(SettingsState.whereToChange, id: \.self) { line in
          Text(LocalizedStringKey(line)).font(.callout).foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
        }
      }
      if let package = agent.package {
        Button(SettingsState.showPackage) { reveal(package) }
      } else {
        Text(SettingsState.noPackage).font(.callout).foregroundStyle(.secondary)
      }
    }
  }
}

/// A file's row: its name, then one small line (its reach, and the shipped notice where it
/// has one); Open and Show in Finder.
struct SettingsFileRow: View {
  let file: SettingsFiles.File
  let exists: Bool
  let open: () -> Void
  let reveal: () -> Void

  var body: some View {
    HStack(alignment: .top, spacing: 12) {
      VStack(alignment: .leading, spacing: 2) {
        Text(file.name).font(.body.monospaced())
          .fixedSize(horizontal: true, vertical: false)
        Text(SettingsState.smallLine(file, exists: exists))
          .font(.caption).foregroundStyle(.secondary)
        if let note = file.note {
          Text(note).font(.caption).foregroundStyle(.secondary)
        }
      }
      Spacer(minLength: 8)
      if !file.shipped {
        Button("Open", action: open)
      }
      Button("Show in Finder", action: reveal).disabled(!exists)
    }
  }
}
