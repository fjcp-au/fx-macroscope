import AppKit
import MacsModel
import SwiftUI

/// The quiet-minute fixture of 103735: the app started with `-CPUListRows N` is not the app.
/// It shows the list's own cells for made-up rows, `N` agents (`W` of them working) under
/// `S` microspaces, with no `AppModel`, harness, macrospace or store, and nothing read from or
/// written to the app's config, state or cache. The name column is the list's `ListNameCell`
/// (the working cog and its kicks, the symbol effects); the time column is one
/// `NSHostingView` per row holding the 10 s `TimelineView` around `SessionRow(only: .time)`
/// (an agent) or the microspace's `RelativeTimeLabel`, as `ListSlotHost` and `ListSlotCell`
/// do. Nobody types and nothing is output: each row's last activity is fixed, 2 to 30
/// minutes back, so the cog gets no new kick. It then measures a quiet stretch.
///
/// What it leaves out: the 7 harness events a minute of the analysis, and a microspace
/// row's navigation-state pulse (no `NavState` here).
///
/// Arguments, each `-Key value`:
/// - `CPUListRows`: agent rows (1...200); the fixture runs only when this is set
/// - `CPUListWorking`: how many of them work (default 6, at most the rows)
/// - `CPUListSpaces`: microspace rows (0...50, default 20); the agents are spread over them
/// - `CPUListSeconds`: the measured stretch (1...600; anything else gives 60)
/// - `CPUListTicks NO`: no 10 s clock in the time column (variant: ticks off)
/// - `CPUListEffects NO`: every row icon still, as under Reduce Motion (variant: symbol
///   effects off)
/// - `CPUListBackground YES`: the window is shown but the app is not brought to the front
/// - `CPUListFloat YES`: the window floats above other apps' windows, so it stays visible
/// - `CPUListOut`: a directory for `result.json` (else standard output)
struct CPUListFixture: Equatable, Sendable {
  var rows: Int
  var working = 6
  var spaces = 20
  var seconds = 60
  var ticks = true
  var effects = true
  var takesFront = true
  var floats = false
  var out: URL?

  static let rowsRange = 1...200
  static let spacesRange = 0...50
  static let secondsRange = 1...600

  static var launch: CPUListFixture? {
    CPUListFixture(arguments: UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain))
  }

  /// From the launch arguments alone (text values), never the saved defaults.
  init?(arguments: [String: Any]) {
    func text(_ key: String) -> String? { arguments[key] as? String }
    guard let rows = text("CPUListRows").flatMap(Int.init), Self.rowsRange.contains(rows)
    else { return nil }
    self.rows = rows
    working = min(max(text("CPUListWorking").flatMap(Int.init) ?? 6, 0), rows)
    if let spaces = text("CPUListSpaces").flatMap(Int.init), Self.spacesRange.contains(spaces) {
      self.spaces = spaces
    }
    if let seconds = text("CPUListSeconds").flatMap(Int.init), Self.secondsRange.contains(seconds) {
      self.seconds = seconds
    }
    ticks = text("CPUListTicks")?.uppercased() != "NO"
    effects = text("CPUListEffects")?.uppercased() != "NO"
    takesFront = text("CPUListBackground")?.uppercased() != "YES"
    floats = text("CPUListFloat")?.uppercased() == "YES"
    if let path = text("CPUListOut"), !path.isEmpty { out = URL(fileURLWithPath: path, isDirectory: true) }
  }

  struct Result: Codable, Equatable, Sendable {
    var rows: Int
    var working: Int
    var spaces: Int
    var ticks: Bool
    var effects: Bool
    /// Whether the app was active and the window visible, at the start and end of the stretch:
    /// a window that is not drawn costs nothing, so a run that was not is not a measurement.
    var activeAtStart = false
    var activeAtEnd = false
    var visibleAtStart = false
    var visibleAtEnd = false
    var floats = false
    var background: Bool
    var seconds: Double
    /// Mean CPU over the stretch, as a share of one core.
    var processPercent: Double
    var mainPercent: Double
    var pid: Int32
  }
}

/// One row's made-up content.
struct CPUListRow {
  enum Kind {
    case space
    case agent(Session)
  }

  var kind: Kind
  var name: String
  var lastActivity: Date
}

/// The time column's cell: the list's slot, with its 10 s tick unless the variant drops it.
struct CPUListTimeView: View {
  let row: CPUListRow
  let ticks: Bool

  var body: some View {
    if ticks {
      TimelineView(.periodic(from: .now, by: 10)) { context in content(now: context.date) }
    } else {
      content(now: Date())
    }
  }

  @ViewBuilder private func content(now: Date) -> some View {
    switch row.kind {
    case .space:
      RelativeTimeLabel(date: row.lastActivity, now: now)
        .monospacedDigit()
        .lineLimit(1)
        .font(.caption)
        .foregroundStyle(.secondary)
        .frame(maxWidth: .infinity, alignment: .trailing)
    case .agent(let session):
      SessionRow(
        presentation: SessionRowPresentation(session, now: now), lastActivity: row.lastActivity,
        cogKick: nil, now: now, only: .time)
    }
  }
}

/// A time cell, as `ListSlotHost` is: one hosting view that publishes no size.
final class CPUListTimeHost: NSTableCellView {
  static let identifier = NSUserInterfaceItemIdentifier("cpu-list-time")
  private var host: NSHostingView<CPUListTimeView>?

  func show(_ content: CPUListTimeView) {
    if let host {
      host.rootView = content
      return
    }
    let made = NSHostingView(rootView: content)
    made.sizingOptions = []
    made.frame = bounds
    made.autoresizingMask = [.width, .height]
    addSubview(made)
    host = made
  }
}

@MainActor
final class CPUListFixtureApp: NSObject, NSApplicationDelegate, NSTableViewDataSource,
  NSTableViewDelegate
{
  private static var kept: CPUListFixtureApp?
  private let fixture: CPUListFixture
  private var window: NSWindow?
  private var rows: [CPUListRow] = []

  init(_ fixture: CPUListFixture) { self.fixture = fixture }

  static func run(_ fixture: CPUListFixture) -> Never {
    let app = NSApplication.shared
    let delegate = CPUListFixtureApp(fixture)
    kept = delegate
    app.delegate = delegate
    app.run()
    exit(0)
  }

  /// Made-up rows: each microspace, then its agents; the first `working` agents work.
  nonisolated static func makeRows(_ fixture: CPUListFixture, now: Date = Date()) -> [CPUListRow] {
    var made: [CPUListRow] = []
    let spaces = max(fixture.spaces, 0)
    for space in 0..<max(spaces, 1) {
      if spaces > 0 {
        made.append(
          CPUListRow(kind: .space, name: "space\(space)", lastActivity: now.addingTimeInterval(-120)))
      }
      for index in stride(from: space, to: fixture.rows, by: max(spaces, 1)) {
        var session = Session(
          id: UUID(), microspaceID: "/fixture/space\(space)", ordinal: index, createdAt: now)
        session.state = .running
        session.terminalTitle = "agent \(index)"
        session.statedActivity = index < fixture.working ? .working : .idle
        made.append(
          CPUListRow(
            kind: .agent(session), name: "agent \(index)",
            lastActivity: now.addingTimeInterval(-Double(120 + (index * 97) % 1680))))
      }
    }
    return made
  }

  func applicationDidFinishLaunching(_ notification: Notification) {
    AppAppearance.apply(to: NSApp)
    NSApp.setActivationPolicy(.regular)
    ListNameCell.iconsStill = !fixture.effects
    rows = Self.makeRows(fixture)

    let table = NSTableView()
    table.headerView = nil
    table.rowHeight = 22
    table.usesAutomaticRowHeights = false
    table.dataSource = self
    table.delegate = self
    let name = NSTableColumn(identifier: ListNameCell.identifier)
    name.width = 340
    let time = NSTableColumn(identifier: CPUListTimeHost.identifier)
    time.width = 140
    table.addTableColumn(name)
    table.addTableColumn(time)
    let scroll = NSScrollView()
    scroll.documentView = table
    scroll.hasVerticalScroller = true

    let window = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: 520, height: 640),
      styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.isRestorable = false
    window.title = "FXMacroscope list CPU fixture"
    window.contentView = scroll
    if fixture.floats { window.level = .floating }
    window.center()
    if fixture.takesFront {
      window.makeKeyAndOrderFront(nil)
      NSApp.activate()
    } else {
      window.orderFront(nil)
    }
    self.window = window
    Task { await measure() }
  }

  func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

  // MARK: The table

  func numberOfRows(in tableView: NSTableView) -> Int { rows.count }

  func tableView(_ tableView: NSTableView, viewFor column: NSTableColumn?, row index: Int) -> NSView? {
    let row = rows[index]
    if column?.identifier == ListNameCell.identifier {
      let cell = tableView.makeView(withIdentifier: ListNameCell.identifier, owner: nil) as? ListNameCell
        ?? ListNameCell()
      cell.identifier = ListNameCell.identifier
      switch row.kind {
      case .space:
        cell.show(
          ListRowLook(name: row.name, symbol: SidebarSymbols.microspace, help: ""), isFolder: false,
          row: AnyHashable(index), background: RowIconHost.listStripe(index))
      case .agent(let session):
        let presentation = SessionRowPresentation(session)
        cell.show(
          ListRowLook(
            name: row.name, symbol: SessionRowPresentation.kindSymbol(session.kind), help: "",
            rowIcon: presentation.rowIcon, kick: SessionRowPresentation.cogKick(row.lastActivity)),
          isFolder: false, row: AnyHashable(index), background: RowIconHost.listStripe(index))
      }
      return cell
    }
    let cell = tableView.makeView(withIdentifier: CPUListTimeHost.identifier, owner: nil)
      as? CPUListTimeHost ?? CPUListTimeHost()
    cell.identifier = CPUListTimeHost.identifier
    cell.show(CPUListTimeView(row: row, ticks: fixture.ticks))
    return cell
  }

  // MARK: The run

  private func measure() async {
    // Let the window settle, then measure.
    try? await Task.sleep(for: .seconds(3))
    let active = { NSApp.isActive }
    let visible = { self.window?.occlusionState.contains(.visible) ?? false }
    let (activeAtStart, visibleAtStart) = (active(), visible())
    let clock = ContinuousClock()
    let start = clock.now
    let process = ProcessCPUTime.process()
    let main = ProcessCPUTime.mainThread()
    try? await clock.sleep(until: start + .seconds(fixture.seconds))
    let elapsed = clock.now - start
    let seconds = Double(elapsed.components.seconds) + Double(elapsed.components.attoseconds) / 1e18
    let processUsed: Double = ProcessCPUTime.process() - process
    let mainUsed: Double = ProcessCPUTime.mainThread() - main
    let processPercent: Double = 100 * processUsed / seconds
    let mainPercent: Double = 100 * mainUsed / seconds
    let activeAtEnd: Bool = active()
    let visibleAtEnd: Bool = visible()
    let background: Bool = !fixture.takesFront
    let pid: Int32 = getpid()
    let result = CPUListFixture.Result(
      rows: fixture.rows, working: fixture.working, spaces: fixture.spaces, ticks: fixture.ticks,
      effects: fixture.effects,
      activeAtStart: activeAtStart, activeAtEnd: activeAtEnd, visibleAtStart: visibleAtStart,
      visibleAtEnd: visibleAtEnd, floats: fixture.floats, background: background,
      seconds: seconds, processPercent: processPercent,
      mainPercent: mainPercent, pid: pid)
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    if let data = try? encoder.encode(result) {
      if let out = fixture.out {
        try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        try? data.write(to: out.appendingPathComponent("result.json"), options: .atomic)
      } else {
        FileHandle.standardOutput.write(data + Data("\n".utf8))
      }
    }
    exit(0)
  }
}
