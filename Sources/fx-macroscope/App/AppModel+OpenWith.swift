import AppKit
import MacsModel
import UniformTypeIdentifiers

/// Open With ▸ (the menus redesign, fx-agents-arch's
/// `docs/2026-12-06-menus-redesign-design.md`, macs-6): the apps that can open the item,
/// the default first and marked so, then a divider and Other…, as the Finder's has it.
///
/// - **Where:** the File menu, every row's right-click, a link's menu, the viewer's header
///   and its too-large file's notice (macs-23), and a favourite's menu; it replaces Open
///   with Default App in each.
/// - **Built as the menu opens:** the plan asks the Mac for the apps each time
///   (`NSWorkspace.urlsForApplications(toOpen:)`), so a newly installed app shows.
/// - **Several items:** the apps that can open every one of them; the default only when
///   they share it.
/// - **Other…** asks for an app in an open panel, starting in Applications.
@MainActor
struct OpenWithApps {
  /// The apps that can open the file or folder.
  var apps: (URL) -> [URL]
  /// Its default app, if it has one.
  var defaultApp: (URL) -> URL?
  /// An app's name, as the Finder shows it.
  var name: (URL) -> String
  /// An app's bundle identifier: two copies of one app show once.
  var bundleID: (URL) -> String?
  /// Opens the items with the app.
  var open: ([URL], URL) -> Void
  /// Other…'s question: the app chosen, or nil.
  var pickApp: () -> URL?

  /// The Mac's own answers.
  static var mac: OpenWithApps {
    // A test run (not the app bundle) lists no real apps and opens nothing (085937).
    guard AppModel.runsHarnesses() else {
      return OpenWithApps(
        apps: { _ in [] }, defaultApp: { _ in nil }, name: { $0.lastPathComponent },
        bundleID: { _ in nil }, open: { _, _ in }, pickApp: { nil })
    }
    return OpenWithApps(
      apps: { NSWorkspace.shared.urlsForApplications(toOpen: $0) },
      defaultApp: { NSWorkspace.shared.urlForApplication(toOpen: $0) },
      name: { app in
        let name = (try? app.resourceValues(forKeys: [.localizedNameKey]))?.localizedName
          ?? app.lastPathComponent
        return name.hasSuffix(".app") ? String(name.dropLast(4)) : name
      },
      bundleID: { Bundle(url: $0)?.bundleIdentifier },
      open: { items, app in
        NSWorkspace.shared.open(
          items, withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration())
      },
      pickApp: {
        let panel = NSOpenPanel()
        panel.directoryURL = URL(fileURLWithPath: "/Applications", isDirectory: true)
        panel.allowedContentTypes = [.application]
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.prompt = "Open"
        panel.message = "Choose an app to open it with"
        return panel.runModal() == .OK ? panel.url : nil
      })
  }
}

/// One app in Open With ▸: the app, and its title ("TextEdit (default)").
struct OpenWithChoice: Equatable {
  let app: URL
  let title: String
  let isDefault: Bool
}

extension AppModel {
  nonisolated static let openWithTitle = "Open With"
  nonisolated static let openWithOtherTitle = "Other…"
  nonisolated static let openWithDefaultMark = " (default)"

  /// The apps for `items`: the shared default first, marked; then the rest by name, each
  /// app once.
  func openWithChoices(for items: [URL]) -> [OpenWithChoice] {
    guard let first = items.first else { return [] }
    let mac = openWithApps
    var apps = mac.apps(first).map(\.standardizedFileURL)
    for item in items.dropFirst() {
      let these = Set(mac.apps(item).map(\.standardizedFileURL))
      apps = apps.filter { these.contains($0) }
    }
    let defaults = Set(items.map { mac.defaultApp($0)?.standardizedFileURL })
    let shared = defaults.count == 1 ? defaults.first ?? nil : nil
    var seen = Set<String>()
    var choices: [OpenWithChoice] = []
    if let shared {
      seen.insert(mac.bundleID(shared) ?? shared.path)
      choices.append(
        OpenWithChoice(app: shared, title: mac.name(shared) + Self.openWithDefaultMark, isDefault: true))
    }
    var rest: [OpenWithChoice] = []
    for app in apps where seen.insert(mac.bundleID(app) ?? app.path).inserted {
      rest.append(OpenWithChoice(app: app, title: mac.name(app), isDefault: false))
    }
    rest.sort { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    return choices + rest
  }

  /// Open With ▸'s items for `items`, in groups: the apps, then Other…; nothing for none.
  func openWithGroups(for items: [URL]) -> [[RowMenuEntry]] {
    guard !items.isEmpty else { return [] }
    let apps = openWithChoices(for: items).map {
      RowMenuEntry(command: .openWith, title: $0.title, run: .openWithApp(items, app: $0.app))
    }
    let other = [
      RowMenuEntry(command: .openWith, title: Self.openWithOtherTitle, run: .openWithApp(items, app: nil))
    ]
    return apps.isEmpty ? [other] : [apps, other]
  }

  /// Open With ▸ itself, a submenu of `openWithGroups`; nil for no items.
  func openWithEntry(for items: [URL]) -> RowMenuEntry? {
    guard !items.isEmpty else { return nil }
    return RowMenuEntry(
      command: .openWith, title: Self.openWithTitle, run: .submenu(openWithGroups(for: items)))
  }

  /// Opens `items` with `app`; with no app, Other…'s question first.
  func openWith(_ items: [URL], app: URL?) {
    guard !items.isEmpty, let app = app ?? openWithApps.pickApp() else { return }
    openWithApps.open(items, app)
  }

  /// What Open With ▸ opens for a row: what Open with Default App opened (a microspace's
  /// or an agent's folder, a file, an open file); nil for a remote one.
  func openWithItem(of target: SidebarTarget) -> URL? {
    guard canPerform(.openInDefaultApp, on: target) else { return nil }
    switch target {
    case .microspace(let id):
      guard let url = store.microspace(id)?.url, url.isFileURL else { return nil }
      return url
    case .folder(let node): return sidebarURL(of: node)
    case .file(let file): return file.url
    case .session(let id): return finderTarget(for: id)
    case .viewer(let id): return viewer(id)?.fileURL
    case .dormant, .other: return nil
    }
  }

  /// The rows' items for Open With ▸: each row's that has one, as Open with Default App
  /// opened each row that could.
  func openWithItems(of targets: [SidebarTarget]) -> [URL] {
    targets.compactMap(openWithItem(of:))
  }
}
