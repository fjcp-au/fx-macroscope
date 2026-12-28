import AppKit
import MacroHarness
import MicroProtocol
import Observation
import SwiftTerm
import FXLog

extension HarnessShell {
  /// A shell's name derived from its id (fx-agents-arch `docs/2026-12-01-shell-names-design.md`):
  /// the first of a kind is plain, a later one has its number (item 141117, as MICA 3.75.0
  /// names them): shell `1` is `sandboxed`, shell `N` from 2 is `sandboxed-N`, and `!` is
  /// `unsandboxed`; the tools take it as a handle. The wire carries ids only, so the old
  /// `sandboxed-1` and `unsandboxed-1` are never read; a label in that form shows as given.
  package static func derivedName(_ id: String) -> String {
    switch id {
    case unsandboxedName: "unsandboxed"
    case "1": "sandboxed"
    default: "sandboxed-\(id)"
    }
  }

  /// What a front end shows for a shell: its label, else its derived name; `!` is never
  /// labelled, so it is always `unsandboxed`.
  package static func shownName(_ id: String, label: String?) -> String {
    id == unsandboxedName ? derivedName(id) : (label ?? derivedName(id))
  }
}

/// The reveal's path through the views, at debug level, for a reveal that didn't show
/// (B1, 23 Nov): `log show --predicate 'category == "shell-reveal"' --debug`.
private let revealLog = FXLog.Logger(category: "shell-reveal")

/// An agent's shells (v1.105.0; fx-agents-arch's `docs/folder-terminal-design.md`, the wire
/// in fx-microprotocol's `docs/shells.md`; out of the panes in macs-9, fx-agents-arch's
/// `docs/background-tasks-design.md`): the shells the harness runs for an agent session,
/// where the agent's commands and the human's `$` and `$$` lines run. One per `ProtocolPane`,
/// fed by its channel: the summary's `shells` for the sidebar's shell rows, and each
/// shell's frames for its terminal.
///
/// Each shell has one terminal view in each window (`ShellTerminal.hostView(in:)`, macs-21),
/// which the window moves to where it shows the shell: the main column or a side slot, one
/// place at a time in that window. The human
/// types his commands in the composer, never at the prompt: a terminal takes his keys
/// only while a command runs (for a prompt, a pager or a ^C). His `$` lines run in the
/// shell he last showed, else `1` (L2).
@MainActor
@Observable
package final class FolderShells {
  package init() {}

  /// The folder a cmd-clicked relative path in a shell resolves against: the session's
  /// microspace on this Mac; nil for a remote session, where no local file can be meant.
  @ObservationIgnored package var workingDirectory: () -> String? = { nil }

  /// The session's shells, in order (`1`, `2`, ..., then `!`), as its summary lists them.
  package private(set) var list: [HarnessShell] = []
  /// The session has a terminal: its summary lists shells (even none yet). False for
  /// a direct MICA.
  package private(set) var isFolderSession = false
  /// The session runs: its summary lists shells, and it hasn't ended since. An ended
  /// session keeps its rows, but no shell opens.
  package private(set) var isRunning = false
  /// The shell the human last showed (in the main column or a slot): where `$` lines run.
  package private(set) var lastShown: String?

  /// Sends a frame up, through the session's channel; set by the pane.
  @ObservationIgnored package var send: ((ShellInput) -> Void)?
  /// A row led to a command in the shell it names: the window shows that shell where it
  /// is, else in a side slot (`SlotRules.revealIndex`); set by the app.
  @ObservationIgnored package var onReveal: ((String) -> Void)?
  /// Shells that closed, or all of them when the session ended (nil): the window empties
  /// their places (L4); set by the app.
  @ObservationIgnored package var onGone: ((String?) -> Void)?
  /// Shells newly listed (a start, a restart, a new shell): a column waiting for one can
  /// take its slot again (macs-4 part 1); set by the app.
  @ObservationIgnored package var onListed: (() -> Void)?

  @ObservationIgnored private var terminals: [String: ShellTerminal] = [:]
  /// The shells the summary has listed: one that goes from it has closed.
  @ObservationIgnored private var listed: Set<String> = []
  /// Moves when a row's way to its command may have changed (a shell listed or closed, a
  /// command begun or ended), so the rows that ask `canReveal` draw again. Not on every
  /// byte: a command that scrolled out of the kept lines is noticed at the next of these.
  package private(set) var revision = 0
  /// When each shell last printed, moved at most once per
  /// `MicaTranscript.pulseRedrawInterval` step: its row's cog spins on it (tour finding 91,
  /// item 135232), and the rows look again no more often than that.
  package private(set) var outputAt: [String: Date] = [:]

  /// Whether New Shell (sandboxed) or New Unsandboxed Shell can open one now: the session
  /// runs, and it has fewer than `HarnessShell.maxSandboxed` sandboxed shells, or no `!`.
  package func canOpen(sandboxed: Bool) -> Bool {
    guard isRunning else { return false }
    if sandboxed { return list.filter(\.sandboxed).count < HarnessShell.maxSandboxed }
    return !list.contains { $0.name == HarnessShell.unsandboxedName }
  }

  /// The summary's `shells`, as they change.
  package func update(_ shells: [HarnessShell]?) {
    isFolderSession = shells != nil
    isRunning = shells != nil
    let shells = shells ?? []
    list = shells
    let newLabels = Self.labels(of: shells)
    if newLabels != labels { labels = newLabels }
    let names = Set(shells.map(\.name))
    let gone = listed.subtracting(names)
    let appeared = !names.subtracting(listed).isEmpty
    for name in gone { drop(name) }
    if listed != names { revision += 1 }
    listed = names
    for shell in shells { terminal(shell.name).busy = shell.busy }
    if let last = lastShown, !names.isEmpty, !names.contains(last) { lastShown = nil }
    for name in gone.sorted() { onGone?(name) }
    if appeared { onListed?() }
  }

  /// A frame about one of the shells.
  package func receive(_ event: ShellEvent, at now: Date = Date()) {
    terminal(event.shell).receive(event)
    switch event {
    case .command, .done: revision += 1
    case .output(let shell, let data):
      // Control-only bytes (the toolbox's marks, prompt hooks, cursor or title sequences)
      // show nothing, so they don't kick the cog (110710).
      if ShellOutputLook.shows(data),
        outputAt[shell].map({ Self.step(of: $0) != Self.step(of: now) }) ?? true
      {
        outputAt[shell] = now
      }
    case .size: break
    }
  }

  /// The hub's `output-ticks` named these workers (the agent and worker states design,
  /// macs-1): each listed shell whose `worker` is one of them had output, so its row's cog
  /// turns, stepped as `receive` steps it.
  package func noteOutput(workers: Set<String>, at now: Date = Date()) {
    for shell in list {
      guard let worker = shell.worker, workers.contains(worker) else { continue }
      if outputAt[shell.name].map({ Self.step(of: $0) != Self.step(of: now) }) ?? true {
        outputAt[shell.name] = now
      }
    }
  }

  /// The `MicaTranscript.pulseRedrawInterval` step a moment falls in.
  private static func step(of date: Date) -> Double {
    (date.timeIntervalSinceReferenceDate / MicaTranscript.pulseRedrawInterval).rounded(.down)
  }

  /// The session's shells have ended with it: their rows stay (none busy), their slots
  /// empty (`onGone(nil)`), and the terminals stay readable until the next start.
  package func sessionEnded() {
    list = list.map {
      HarnessShell(name: $0.name, sandboxed: $0.sandboxed, busy: false, label: $0.label)
    }
    isRunning = false
    for terminal in terminals.values { terminal.busy = false }
    onGone?(nil)
  }

  /// Back to no terminal, for a new start.
  package func reset() {
    let had = !terminals.isEmpty
    list = []
    if !labels.isEmpty { labels = [:] }
    isFolderSession = false
    isRunning = false
    lastShown = nil
    for name in Array(terminals.keys) { drop(name) }
    listed = []
    revision += 1
    if had { onGone?(nil) }
  }

  /// A shell's terminal goes: its views leave their hosts and stop drawing it.
  private func drop(_ name: String) {
    terminals[name]?.dropHostViews()
    terminals[name] = nil
    if outputAt[name] != nil { outputAt[name] = nil }
  }

  /// A window has closed (macs-21): each shell's view in it goes. Another window's view
  /// sizes the terminal from now on, if this one did and the Mac holds control.
  package func dropViews(in window: UUID) {
    for terminal in terminals.values { terminal.dropHostView(in: window) }
  }

  /// The shell named `name`'s terminal, made on first use.
  package func terminal(_ name: String) -> ShellTerminal {
    if let terminal = terminals[name] { return terminal }
    let terminal = ShellTerminal(name: name) { [weak self] input in self?.send?(input) }
    terminal.directory = { [weak self] in self?.workingDirectory() }
    terminals[name] = terminal
    return terminal
  }

  /// The `line`'s `shell` for what the composer sends, in a folder session: the shell last
  /// shown, else `1` (the transcript names it only on a `$` or `$$` line, and never
  /// shell 1).
  package var lineShell: String? {
    isFolderSession ? Self.lineShell(lastShown: lastShown, listed: list.map(\.name)) : nil
  }

  /// Where `$` lines run: the shell last shown while it is listed, else `1` (L2).
  package static func lineShell(lastShown: String?, listed: [String]) -> String {
    guard let lastShown, listed.isEmpty || listed.contains(lastShown) else {
      return HarnessShell.firstName
    }
    return lastShown
  }

  /// The window showed shell `name` (the main column or a slot): `$` lines run there now.
  package func shown(_ name: String) {
    if lastShown != name { lastShown = name }
  }

  /// Opens a new shell (New Shell, New Unsandboxed Shell): it comes as a sidebar row, not
  /// placed anywhere.
  package func open(sandboxed: Bool) {
    send?(.open(sandboxed: sandboxed))
  }

  /// Hangs a shell up; never shell 1.
  package func close(_ name: String) {
    guard name != HarnessShell.firstName else { return }
    send?(.close(shell: name))
  }

  /// Stop (macs-10; fx-agents-arch's `docs/background-tasks-design.md`, S5): a ^C to the
  /// shell's running command, named by its id, so a Stop that crosses the command's end
  /// never lands on the next one. Only while the summary says it can stop
  /// (`HarnessShell.canStop`: a harness that takes `shell-stop`, and a command running or
  /// in the background).
  package func stop(_ name: String) {
    guard let shell = shell(name), shell.canStop, let id = shell.command?.id else { return }
    send?(.stop(shell: name, id: id))
  }

  /// Whether Close Shell asks first: a command runs in it (S7), by its `command` or, from
  /// an older harness, by `busy`; or a background command's output waits to be collected
  /// (`backgroundCount`), which closing would lose.
  package func closeNeedsAsking(_ name: String) -> Bool {
    guard let shell = shell(name) else { return false }
    return shell.busy || shell.canStop || shell.backgroundCount > 0
  }

  /// A command runs in some shell now (111100): `busy`, not queued or uncollected ones. The
  /// Active filter keeps the agent listed while it holds.
  package var hasRunningShell: Bool {
    list.contains { $0.busy }
  }

  /// The agent row's badge (S7): its background commands, over every shell (a
  /// `background` one, an ended one not yet collected, and `uncollected`); 0 for none.
  package var backgroundCommandCount: Int {
    list.reduce(0) { $0 + $1.backgroundCount }
  }

  /// The shell named `name`, as the summary lists it.
  package func shell(_ name: String) -> HarnessShell? {
    list.first { $0.name == name }
  }

  /// Each labelled shell's label, by name: apart from `list`, so what reads only the labels
  /// (the transcript's shell rows) is not told of every command's start and end.
  package private(set) var labels: [String: String] = [:]

  package static func labels(of shells: [HarnessShell]) -> [String: String] {
    Dictionary(
      shells.compactMap { shell in shell.label.map { (shell.name, $0) } },
      uniquingKeysWith: { first, _ in first })
  }

  /// What a front end shows for the shell `name` (scki 7.2.0, backlog 123327): its label,
  /// else its derived name (`HarnessShell.shownName`); `name` stays the id every command to
  /// it carries.
  package func displayName(_ name: String) -> String {
    HarnessShell.shownName(name, label: shell(name)?.label)
  }

  /// Whether a row can lead to `run`'s command: its shell is open and the command's
  /// first line is still in the lines the terminal keeps. (A closed shell's terminal is
  /// gone; a command from an earlier start never had a mark.)
  package func canReveal(_ run: ShellRun) -> Bool {
    _ = revision
    return terminals[run.shell]?.canReveal(run.id) ?? false
  }

  /// A transcript row's way to its command: its shell shown (where it is, else in a side
  /// slot), scrolled to where it began, and its lines flashed.
  package func reveal(_ run: ShellRun) {
    guard canReveal(run) else { return }
    shown(run.shell)
    onReveal?(run.shell)
    terminal(run.shell).reveal(run.id)
  }
}

/// One shell's terminal: what it printed, kept to replay into each view that shows it
/// (a tab switch, a second window), its size and who sizes it, and where each command
/// began. A headless emulator follows the bytes to place the commands, so a row leads
/// to its command though no view showed it then.
@MainActor
package final class ShellTerminal {
  let name: String
  /// A command runs: the human's keys go to it. Idle, they go nowhere.
  package var busy = false
  /// The terminal's size, as the harness last said it.
  package private(set) var grid: (rows: Int, cols: Int)?
  /// This Mac sizes the terminal (the harness's `control`).
  package private(set) var controlsSize = false
  /// Where each command began: its scroll-invariant row, by its id.
  package private(set) var marks: [String: Int] = [:]

  private var log = TerminalReplayLog(cap: ShellTerminal.logCap)
  private let headless: Terminal
  private let headlessDelegate = HeadlessDelegate()
  private let send: (ShellInput) -> Void
  private var views: [ShellTerminalView] = []
  /// The Mac's view that sizes the terminal while the Mac controls it: the one that last
  /// took control, else the first on screen (the first window to show the shell, macs-21).
  /// It keeps sizing while it exists; once it goes (its window closed, or its view dropped
  /// because no host of it showed the shell, 225958), the next view on screen takes over
  /// and may send a resize to the harness. A rebuilt view sizes only once on screen.
  private weak var owner: ShellTerminalView?
  /// A row asked for a command before a view of it was shown (a tab switch): the next
  /// view scrolls there.
  private var pendingReveal: String?
  /// The keyboard was asked for before a view of it was shown: the next view takes it.
  private var pendingFocus = false
  /// Where each finished command's output ended: the scroll-invariant row after its
  /// last line, by its id. A running command's end is the cursor's row now.
  package private(set) var ends: [String: Int] = [:]

  /// 1 MiB of a shell's bytes, colours included, for a view shown late.
  static let logCap = 1 << 20

  /// Where a cmd-clicked relative path resolves (`FolderShells.workingDirectory`).
  var directory: () -> String? = { nil }

  package init(name: String, send: @escaping (ShellInput) -> Void) {
    self.name = name
    self.send = send
    var options = TerminalOptions.default
    options.scrollback = Scrollback.lines
    headless = Terminal(delegate: headlessDelegate, options: options)
  }

  package var isUnsandboxed: Bool { name == HarnessShell.unsandboxedName }

  package func receive(_ event: ShellEvent) {
    switch event {
    case .output(_, let data):
      log.append(data)
      headless.feed(byteArray: [UInt8](data))
      for view in views { view.feed(data) }
    case .size(_, let rows, let cols, let control):
      grid = (rows, cols)
      controlsSize = control
      log.sized(rows: rows, cols: cols)
      resizeHeadless(cols: cols, rows: rows)
      layOut()
    case .command(_, let id, _, _, _):
      marks[id] = Self.cursorRow(of: headless)
    case .done(_, let id, _, _, _):
      ends[id] = Self.endRow(of: headless)
    }
  }

  /// The scroll-invariant row after the cursor's line, or the cursor's own when it is at
  /// the start of a line (the output ended with its newline).
  static func endRow(of terminal: Terminal) -> Int {
    cursorRow(of: terminal) + (terminal.getCursorLocation().x > 0 ? 1 : 0)
  }

  /// Command `id`'s first line is among the lines kept (its row wasn't scrolled out of
  /// the scrollback).
  package func canReveal(_ id: String) -> Bool {
    guard let row = marks[id] else { return false }
    return row >= headless.buffer.totalLinesTrimmed
  }

  /// The rows of command `id` in the headless emulator's buffer lines: from its mark to
  /// where its output ended (a running command's: to the cursor).
  package func lines(of id: String) -> Range<Int>? {
    lines(of: id, in: headless)
  }

  /// The rows of command `id` in `emulator`'s buffer lines (as a view's `scroll` counts
  /// them), found by their places (`ShellLinePlace`), not their row numbers (T1, 23 Nov):
  /// a view replays only the last of the bytes, so it may hold fewer lines than the
  /// headless emulator, and it may be another width. Nil when the view's lines don't
  /// reach back to the command, or either shows a full-screen program.
  package func lines(of id: String, in emulator: Terminal) -> Range<Int>? {
    guard canReveal(id), let start = marks[id],
      !headless.isCurrentBufferAlternate, !emulator.isCurrentBufferAlternate
    else { return nil }
    let end = max(ends[id] ?? Self.endRow(of: headless), start + 1)
    let places = ShellLinePlace.places(of: [start, end], in: headless)
    guard let startPlace = places[start], let endPlace = places[end] else { return nil }
    let rows = ShellLinePlace.rows(of: [startPlace, endPlace], in: emulator)
    guard let first = rows[startPlace], let last = rows[endPlace] else { return nil }
    let trimmed = emulator.buffer.totalLinesTrimmed
    return (first - trimmed)..<(max(last, first + 1) - trimmed)
  }

  /// The cursor's scroll-invariant row in `terminal`: its line counted from the very
  /// first, past those the scrollback has dropped.
  static func cursorRow(of terminal: Terminal) -> Int {
    ShellLinePlace.cursorRow(of: terminal)
  }

  /// Resizes the headless emulator, and moves each command's mark and end to where its
  /// line went (T1, 23 Nov): a change of width reflows the lines, so the rows after a
  /// long line move, and a mark kept by its row would point at earlier output.
  /// Under a full-screen program SwiftTerm defers the normal buffer's reflow until the
  /// program exits, when the places can't be taken any more: a change of width then
  /// drops the marks, as no link is better than one to the wrong lines.
  private func resizeHeadless(cols: Int, rows: Int) {
    if headless.isCurrentBufferAlternate, cols != headless.cols {
      marks.removeAll()
      ends.removeAll()
    }
    guard !headless.isCurrentBufferAlternate, !(marks.isEmpty && ends.isEmpty) else {
      headless.resize(cols: cols, rows: rows)
      return
    }
    let places = ShellLinePlace.places(of: Set(marks.values).union(ends.values), in: headless)
    headless.resize(cols: cols, rows: rows)
    let moved = ShellLinePlace.rows(of: Set(places.values), in: headless)
    func remap(_ row: Int) -> Int? { places[row].flatMap { moved[$0] } }
    marks = marks.compactMapValues(remap)
    ends = ends.compactMapValues(remap)
  }

  /// The text the terminal shows, for tests.
  package func headlessText() -> String {
    String(decoding: headless.getBufferAsData(), as: UTF8.self)
  }

  /// The text of the headless emulator's buffer line `row` (as `lines(of:)` counts), for
  /// tests.
  package func headlessLineText(_ row: Int) -> String? {
    headless.getScrollInvariantLine(row: headless.buffer.totalLinesTrimmed + row)?
      .translateToString(trimRight: true)
  }

  // MARK: Views

  /// The shell's view in `window` (macs-9; one per window since macs-21), by the window's
  /// key (`WindowPanels.id`). Made on first use and drawing the shell from
  /// then on: a host (`ShellTerminalHost`) moves it into its place with `addSubview`, which
  /// keeps the emulator's screen and scrollback, so within a window there is never a second
  /// view to catch up. A window's new view replays the shell's log (`register`).
  package func hostView(in window: UUID) -> ShellTerminalView {
    if let made = hosted[window] { return made }
    let view = ShellTerminalView(shell: self)
    hosted[window] = view
    view.attach()
    return view
  }

  /// The window's view if it has one; never makes one (a hidden host uses it, 225958).
  package func hostedView(in window: UUID) -> ShellTerminalView? { hosted[window] }

  private var hosted: [UUID: ShellTerminalView] = [:]

  /// The window has closed: its view leaves its host and stops drawing.
  package func dropHostView(in window: UUID) {
    guard let view = hosted.removeValue(forKey: window) else { return }
    view.view.removeFromSuperview()
    view.detach()
  }

  /// The shell has gone: every window's view leaves its host and stops drawing.
  package func dropHostViews() {
    for view in hosted.values {
      view.view.removeFromSuperview()
      view.detach()
    }
    hosted = [:]
  }

  /// How many windows have a view of the shell; for tests.
  package var hostViewCount: Int { hosted.count }

  func register(_ view: ShellTerminalView) {
    guard !views.contains(where: { $0 === view }) else { return }
    views.append(view)
    if let grid { view.resizeGrid(rows: grid.rows, cols: grid.cols) }
    for entry in log.replay {
      switch entry {
      case .bytes(let data): view.feed(data)
      case .size(let rows, let cols): view.resizeGrid(rows: rows, cols: cols)
      }
    }
    layOut()
    let (count, pending) = (views.count, pendingReveal != nil)
    revealLog.debug("register: \(count) views, reveal pending \(pending)")
    if let id = pendingReveal {
      scroll(view, to: id)
      holdReveal()
    }
    if pendingFocus {
      pendingFocus = false
      // Not yet in its window: it is, once SwiftUI has placed it.
      DispatchQueue.main.async { view.focus() }
    }
  }

  /// The keyboard to the terminal (its tab came to the front in Tabs): the view in the key
  /// window, else the next view shown.
  package func focus() {
    if let view = keyWindowView {
      view.focus()
    } else {
      // Its view may be made but not yet in its window: look again a turn later.
      pendingFocus = true
      DispatchQueue.main.async { [weak self] in self?.takePendingFocus() }
    }
  }

  private var keyWindowView: ShellTerminalView? {
    views.first { $0.view.window?.isKeyWindow == true }
  }

  /// A turn after `focus`: the view in the key window takes it; with a view elsewhere
  /// only, the request lapses; with none yet, the next registered takes it.
  private func takePendingFocus() {
    guard pendingFocus, !views.isEmpty else { return }
    pendingFocus = false
    keyWindowView?.focus()
  }

  func unregister(_ view: ShellTerminalView) {
    views.removeAll { $0 === view }
    if owner === view { owner = nil }
    let (count, pending) = (views.count, pendingReveal != nil)
    revealLog.debug("unregister: \(count) views, reveal pending \(pending)")
    layOut()
  }

  /// The human's keys, from a view: to the shell while a command runs, else nowhere.
  package func keys(_ bytes: ArraySlice<UInt8>) {
    guard busy, !bytes.isEmpty else { return }
    send(.input(shell: name, data: Data(bytes)))
  }

  /// Whether keys typed now reach the shell.
  package var takesKeys: Bool { busy }

  /// A view's panel gave it `rows` by `cols`: the terminal follows, when that view
  /// sizes it.
  func viewSized(_ view: ShellTerminalView, rows: Int, cols: Int) {
    // A view not yet on screen has no panel to size from: it tells its size once laid out.
    guard controlsSize, view === sizingView, view.isOnScreen, rows > 0, cols > 0 else { return }
    owner = view
    guard grid.map({ $0 != (rows, cols) }) ?? true else { return }
    grid = (rows, cols)
    log.sized(rows: rows, cols: cols)
    resizeHeadless(cols: cols, rows: rows)
    send(.resize(shell: name, rows: rows, cols: cols))
    for other in views where other !== view { other.follow(grid: (rows, cols), sizedBy: .otherWindow) }
  }

  /// Take Control in a view: it sizes the terminal from now on, fitted to its panel.
  package func takeControl(from view: ShellTerminalView) {
    owner = view
    let size = view.fillDimensions()
    send(.takeControl(shell: name, rows: size.rows, cols: size.cols))
    if controlsSize {
      grid = (size.rows, size.cols)
      log.sized(rows: size.rows, cols: size.cols)
      resizeHeadless(cols: size.cols, rows: size.rows)
      layOut()
    }
  }

  /// The view that sizes the terminal while the Mac controls it: its owner, else the first
  /// on screen, else the first made (which sizes once it is shown).
  private var sizingView: ShellTerminalView? {
    if let owner, views.contains(where: { $0 === owner }) { return owner }
    return views.first(where: \.isOnScreen) ?? views.first
  }

  /// Each view fills its panel (the one sizing it) or draws the terminal at its size.
  private func layOut() {
    let sizing = controlsSize ? sizingView : nil
    if let sizing {
      let size = sizing.fill()
      guard sizing.isOnScreen else { return followAll(except: sizing) }
      // Only a view on screen becomes the owner: a window's view made but not yet shown
      // never keeps another window from sizing (macs-21).
      owner = sizing
      if grid.map({ $0 != (size.rows, size.cols) }) ?? true, size.rows > 0, size.cols > 0 {
        viewSized(sizing, rows: size.rows, cols: size.cols)
      }
    }
    followAll(except: sizing)
  }

  /// Every view but `sizing` draws the terminal at its size.
  private func followAll(except sizing: ShellTerminalView?) {
    guard let grid else { return }
    for view in views where view !== sizing {
      view.follow(grid: grid, sizedBy: controlsSize ? .otherWindow : .anotherWatcher)
    }
  }

  /// Scrolls every view to where command `id` began, and flashes its lines. Every click
  /// does it, not only the first (B1, 23 Nov): the click's tab or panel change may make
  /// SwiftUI swap the view for a new one after this turn (`.id`, `active`), which opened
  /// at the end, unflashed. So the reveal stays pending for `revealHold` after a view
  /// has taken it: each view registered meanwhile scrolls and flashes, and so does one
  /// first sized on screen (its layout moves the lines). With no view shown, it waits
  /// for the first, then holds as well.
  package func reveal(_ id: String) {
    guard canReveal(id) else { return }
    // A new reveal outlives any earlier hold, even one it waits for a view to start.
    revealGeneration &+= 1
    pendingReveal = id
    let count = views.count
    revealLog.debug("reveal \(id): \(count) views")
    guard !views.isEmpty else { return }
    for view in views { scroll(view, to: id) }
    holdReveal()
  }

  /// How long a reveal a view has taken stays pending for views SwiftUI swaps in.
  static let revealHold: Duration = .seconds(1)

  /// Counts holds, so only the latest one's end clears the reveal.
  private var revealGeneration = 0

  /// Keeps the pending reveal for `revealHold` from now (a later hold replaces it).
  private func holdReveal() {
    revealGeneration &+= 1
    let generation = revealGeneration
    Task { @MainActor [weak self] in
      try? await Task.sleep(for: Self.revealHold)
      guard let self, generation == self.revealGeneration else { return }
      let count = self.views.count
      revealLog.debug("reveal held to its end: \(count) views")
      self.pendingReveal = nil
    }
  }

  /// A view's terminal changed size: while a reveal is pending, a view on screen scrolls
  /// to it again, since its first layout may have moved the lines after its first scroll.
  func viewResized(_ view: ShellTerminalView) {
    guard let id = pendingReveal, view.isOnScreen else { return }
    revealLog.debug("reveal \(id) again after a resize")
    scroll(view, to: id)
  }

  /// A view came into a window (a tab brought to the front, T1): while a reveal is
  /// pending, it scrolls and flashes now that it can be seen, and the hold starts again,
  /// so its first layout's resize finds the reveal still pending.
  func viewShown(_ view: ShellTerminalView) {
    guard let id = pendingReveal, view.isOnScreen else { return }
    revealLog.debug("reveal \(id) again: its view is shown")
    scroll(view, to: id)
    holdReveal()
  }

  private func scroll(_ view: ShellTerminalView, to id: String) {
    // Found in the view's own lines, by place: see `lines(of:in:)`.
    guard let emulator = view.emulator, let rows = lines(of: id, in: emulator) else {
      revealLog.debug("reveal \(id): not in the view's lines")
      return
    }
    let (first, end) = (rows.lowerBound, rows.upperBound)
    revealLog.debug("reveal \(id): rows \(first)..<\(end)")
    view.scroll(toRow: rows.lowerBound)
    view.flash(rows: rows)
  }
}

/// The headless emulator's delegate: it answers nothing, since the views (and the
/// shell's own end) are what the shell talks to.
private final class HeadlessDelegate: TerminalDelegate {
  package func send(source: Terminal, data: ArraySlice<UInt8>) {}
}
