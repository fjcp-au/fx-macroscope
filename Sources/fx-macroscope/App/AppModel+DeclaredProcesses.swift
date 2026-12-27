import Foundation
import MacroHarness
import MacsSharedCore

/// The declared processes (fx-agents-arch's `docs/2026-12-02-app-owned-processes-design.md`,
/// item 074504): the long-running scripts a microspace declares in `.microspace/services.toml`,
/// which the window's harness runs as its children. It sends every one, whole, on each change
/// (`processes`, scopekit 23.1.0); `AppModel+Harness` keeps the last list in `declaredProcesses`.
///
/// - **The rows:** one per process, in the macrospace's Services group, sorted by label among
///   Macromail and Resuming (item 131403), labelled with the declaration's `title` (`FXIsoscope
///   install page`, item 231716), or without one `<microspace> <name>` (`isos install-page`).
/// - **The icon:** two cogs in the state's colour: Running green, Restarting blue and pulsing,
///   Failed dark red, Elsewhere (another harness of the macrospace runs it) a grey outline.
/// - **A click** opens the log in a viewer when it lies in one of the window's microspaces.
///   maha writes it under `~/.local/state`, outside them all, so a click opens it in the Mac's
///   app for it instead; a selection by the keys opens nothing outside the app.
/// - **The tooltip** is the log's path, and the pid while this harness runs it.
/// - **Stop or Start** (081634): the row's menu shows Stop on a process that runs, restarts or
///   failed, and Start on a stopped one, only while the harness's hello names `process-control`.
///   Elsewhere and unknown rows show neither. A stopped process stays so until Start.
/// - **No pane:** the harness retries a failed process itself.
extension AppModel {
  /// A process's row id: its microspace's location, as the harness names it, and its name.
  struct ProcessPlace: Hashable {
    let microspace: String
    let name: String
  }

  /// Keeps the harness's latest list.
  func keepDeclaredProcesses(_ items: [HarnessDeclaredProcess]) {
    guard items != declaredProcesses else { return }
    declaredProcesses = items
  }

  /// The process a row stands for; nil once the harness no longer lists it.
  func declaredProcess(_ place: ProcessPlace) -> HarnessDeclaredProcess? {
    declaredProcesses.first { $0.microspace == place.microspace && $0.name == place.name }
  }

  /// The rows, in the harness's order.
  func processItems(depth: Int) -> [SidebarItem] {
    declaredProcesses.map { process in
      let place = ProcessPlace(microspace: process.microspace, name: process.name)
      return SidebarItem(kind: .process(place), depth: depth, id: place)
    }
  }

  /// A row's name: the declaration's title when it has one (item 231716; scopekit has
  /// already dropped control characters); else its microspace's folder name, then the
  /// process's (`isos install-page`), or the name alone for a process of the macrospace's own
  /// folder.
  nonisolated static func processTitle(_ place: ProcessPlace, title: String? = nil) -> String {
    if let title = title?.trimmingCharacters(in: .whitespaces), !title.isEmpty { return title }
    let folder = (place.microspace as NSString).lastPathComponent
    return folder.isEmpty || folder == "." ? place.name : "\(folder) \(place.name)"
  }

  /// A row's label: its process's title, while the harness lists it, else its name.
  func processLabel(_ place: ProcessPlace) -> String {
    Self.processTitle(place, title: declaredProcess(place)?.title)
  }

  static let stopProcessTitle = "Stop"
  static let startProcessTitle = "Start"

  /// A process row's Stop or Start entry, by its state; none without `process-control`, or on a
  /// row another harness runs or whose state is unknown.
  func processControlEntries(_ place: ProcessPlace) -> [RowMenuEntry] {
    guard windowHarness?.offersProcessControl == true, let process = declaredProcess(place) else { return [] }
    switch process.state {
    case .running, .restarting, .failed:
      return [RowMenuEntry(command: .stopNow, title: Self.stopProcessTitle, run: .process(place, start: false))]
    case .stopped:
      return [RowMenuEntry(command: .start, title: Self.startProcessTitle, run: .process(place, start: true))]
    case .elsewhere, .unknown:
      return []
    }
  }

  /// Sends the Stop or Start a row's menu chose.
  func performProcess(_ place: ProcessPlace, start: Bool) {
    if start {
      windowHarness?.startProcess(location: place.microspace, name: place.name)
    } else {
      windowHarness?.stopProcess(location: place.microspace, name: place.name)
    }
  }

  /// A row's tooltip: the log's path, then the pid while this harness runs it.
  func processHelp(_ place: ProcessPlace) -> String {
    guard let process = declaredProcess(place), !process.log.isEmpty else { return processLabel(place) }
    return process.log + (process.pid.map { "\npid \($0)" } ?? "")
  }

  /// A row's state, from the harness's word for it.
  nonisolated static func processNavState(_ state: HarnessProcessState) -> NavState {
    switch state {
    case .running: NavState("Running", .working)
    case .restarting: NavState("Restarting", .waking)
    case .failed: NavState("Failed", .waitingOnYou)
    case .elsewhere: NavState("Elsewhere", .off)
    case .stopped: NavState("Stopped", .off)
    case .unknown(let word): NavState(StateLevel2.unknown.name, .unknown, words: word)
    }
  }

  /// Opens a process's log: in a viewer when one can open it here; otherwise, on a click or
  /// File › Open, in the Mac's app for it. False when nothing opened.
  @discardableResult
  func openProcessLog(_ place: ProcessPlace, byClick: Bool) -> Bool {
    guard let process = declaredProcess(place), !process.log.isEmpty else { return false }
    let log = URL(fileURLWithPath: process.log)
    if openViewer(of: log) { return true }
    guard byClick, FileManager.default.fileExists(atPath: log.path) else { return false }
    openInDefaultApp(log)
    return true
  }
}
