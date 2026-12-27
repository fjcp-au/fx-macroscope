import Foundation

@testable import fx_macroscope

/// The automated sampling of the transcript's CPU (rounds 7 and 8, 21 Nov;
/// `scripts/cpu-variants`): the yardstick. For each case (a list, a transcript size, a flag
/// set), the debug build is started as the fixture (`CPUFixture`), which drives and measures
/// itself; `sample` records each of its phases; the process is ended by its pid; and one
/// table says what each case cost. Nobody drives anything.
///
/// It lives with the tests because the host is reached through them: the sandbox can
/// neither start a windowed process nor run `sample`, and the `swift-test` tool runs on the
/// host. `OutsideCPUVariantSamplingTests` runs it, and only when asked (`CPUSamplingRun.request`).

/// One flag set to measure: a name for its row, and the launch arguments that set it.
struct CPUFlagSet: Equatable, Sendable {
  var name: String
  var arguments: [String]

  init(_ name: String, _ arguments: [String] = []) {
    self.name = name
    self.arguments = arguments
  }

  private static func on(_ keys: CPUVariants.Key...) -> [String] {
    keys.flatMap { ["-\($0.rawValue)", "YES"] }
  }

  private static func number(_ key: CPUVariants.Key, _ value: Int) -> [String] {
    ["-\(key.rawValue)", "\(value)"]
  }

  /// Every set (arch's round 7 request), the control first. The sets of the SwiftUI rows'
  /// variants (`plain-disclosure`, `no-pointer-takers`, `hover-suspend`,
  /// `suspend-and-skip`, `bare-scroll`, `likely`) went with those rows (macs-5, 23 Nov).
  static let all: [CPUFlagSet] = [
    CPUFlagSet("control"),
    CPUFlagSet("row-cap-150", number(.rowCap, 150)),
    CPUFlagSet("row-cap-100", number(.rowCap, 100)),
    CPUFlagSet("row-cap-50", number(.rowCap, 50)),
    CPUFlagSet("skip-while-scrolling", on(.mouseSkipWhileScrolling)),
    CPUFlagSet("no-forward", on(.mouseNoForward)),
    CPUFlagSet("deck-hit-test", on(.mouseDeckHitTest)),
    CPUFlagSet("rate-30", number(.mouseRate, 30)),
    // The static transcript without the mouse variants it turns on.
    CPUFlagSet("static-mouse-off", on(.staticMouseAsSet)),
  ]

  /// The short sweep (round 8, arch's `20261121082259-arch-macs`): the yardstick need not
  /// choose the fix, so a run measures these unless it names others.
  static let sweep = ["control", "skip-while-scrolling", "no-forward", "row-cap-100"]

  /// The set as a launch states it: its own flags, and every other flag off, so a flag
  /// saved in the build's defaults is never on by accident (an argument wins over a saved
  /// default). A number out of its range reads as not set.
  var launchArguments: [String] {
    let own = Set(stride(from: 0, to: arguments.count, by: 2).map { arguments[$0] })
    let numbers: Set<CPUVariants.Key> = [.rowCap, .mouseRate]
    // The lists' flags are the case's (`CPUSampledList.arguments`), never a set's, and no
    // longer keys: a build from macs-5 on reads neither.
    return arguments
      + CPUVariants.Key.allCases.filter { !own.contains("-\($0.rawValue)") }
      .flatMap { ["-\($0.rawValue)", numbers.contains($0) ? "0" : "NO"] }
  }
}

/// Which list draws the transcript. From macs-5 (23 Nov) the static transcript is the only
/// one, and a build reads neither flag: every case draws it, and only `static` is right
/// (the fixture says which list drew the rows, and the table notes a mismatch). The other
/// cases stay for measuring an older build against it.
enum CPUSampledList: String, Codable, CaseIterable, Sendable {
  /// An older build's SwiftUI list, with both flags stated off, so a stray default in the
  /// dev bundle can't draw another list in its row.
  case current
  /// An older build's AppKit list (round 8), by its launch flag.
  case appkit
  /// The static transcript: by its launch flag (`StaticTranscript`) in an older build,
  /// always from macs-5.
  case `static`

  /// The older builds' flags that chose the list, by their names (no longer keys).
  static let staticFlag = "StaticTranscript"
  static let appKitFlag = "CPUAppKitList"

  /// Both flags, stated; the AppKit list's last.
  var arguments: [String] {
    [
      "-\(Self.staticFlag)", self == .static ? "YES" : "NO",
      "-\(Self.appKitFlag)", self == .appkit ? "YES" : "NO",
    ]
  }
}

/// One launch to measure.
struct CPUSamplingCase: Codable, Equatable, Sendable {
  var list: CPUSampledList
  var rows: Int
  var set: String

  var name: String { "\(list.rawValue)-\(rows)-\(set)" }
}

/// What a run is asked to measure, as the request file's words say it: flag set names
/// (`sweep`, the default, or `all`, or any by name), `rows=50,300`, `list=static` (the
/// default since macs-5; `current`, `appkit`, `both` for those two, `all`, for an older
/// build), `app=PATH` (the bundle to start, from the repo's root) and
/// `events=app` (`cg`).
struct CPUSamplingRequest: Equatable, Sendable {
  var sets: [CPUFlagSet]
  var rows = [50, 300]
  var lists = [CPUSampledList.static]
  var app = "tmp/FXMacroscope-dev.app"
  var events = CPUFixture.Events.app
  /// Words that mean nothing: the run refuses them.
  var unknown: [String] = []

  init(_ text: String) {
    var names: [String] = []
    for word in text.split(whereSeparator: \.isWhitespace).map(String.init) {
      let parts = word.split(separator: "=", maxSplits: 1).map(String.init)
      guard parts.count == 2 else {
        names.append(word)
        continue
      }
      switch parts[0] {
      case "rows":
        let numbers = parts[1].split(separator: ",").map { Int($0) }
        let fits = numbers.allSatisfy { number in number.map { CPUFixture.rowsRange.contains($0) } == true }
        if numbers.isEmpty || !fits {
          unknown.append(word)
        } else {
          rows = numbers.compactMap { $0 }
        }
      case "list":
        if parts[1] == "both" {
          lists = [.current, .appkit]
        } else if parts[1] == "all" {
          lists = CPUSampledList.allCases
        } else if let list = CPUSampledList(rawValue: parts[1]) {
          lists = [list]
        } else {
          unknown.append(word)
        }
      case "app": app = parts[1]
      case "events":
        if let events = CPUFixture.Events(rawValue: parts[1]) {
          self.events = events
        } else {
          unknown.append(word)
        }
      default: unknown.append(word)
      }
    }
    let known = Set(CPUFlagSet.all.map(\.name))
    unknown += names.filter { !known.contains($0) && $0 != "all" && $0 != "sweep" }
    var wanted = Set(names)
    if names.contains("sweep") || wanted.isDisjoint(with: known.union(["all"])) {
      wanted.formUnion(CPUFlagSet.sweep)
    }
    sets = CPUFlagSet.all.filter { wanted.contains("all") || wanted.contains($0.name) }
  }

  /// Every launch of the run: each list, at each size, with each set.
  var cases: [CPUSamplingCase] {
    lists.flatMap { list in
      rows.flatMap { rows in sets.map { CPUSamplingCase(list: list, rows: rows, set: $0.name) } }
    }
  }
}

/// A `sample` report's main thread, as counts by frame: how often a frame was on the stack
/// (`inclusive`) and how often it was the top of it (`selfTime`).
struct SampleProfile: Equatable, Sendable {
  struct Frame: Equatable, Hashable, Sendable {
    var symbol: String
    var binary: String
  }

  struct Count: Equatable, Sendable {
    var frame: Frame
    var samples: Int
  }

  /// The app's own binary, as `sample` names it.
  static let ownBinary = "fx-macroscope"
  /// Tops of stack that are waiting, not work.
  static let idleSymbols: Set<String> = [
    "mach_msg2_trap", "mach_msg_trap", "mach_msg_overwrite_trap", "semaphore_wait_trap",
    "__psynch_cvwait", "kevent_id", "__workq_kernreturn", "__semwait_signal",
  ]

  /// The main thread's samples in all.
  var total = 0
  var inclusive: [Frame: Int] = [:]
  var selfTime: [Frame: Int] = [:]
  private var lines: [Line] = []

  /// One line of the call graph: its indentation, its samples, its frame.
  private struct Line: Equatable, Sendable {
    var depth: Int
    var samples: Int
    var frame: Frame
  }

  /// A frame on the walk's stack.
  private struct Open {
    var depth: Int
    var index: Int
    var matches = false
  }

  /// Reads the call graph of `sample`'s report: the first thread's, which is the main one.
  init(report: String) {
    var inGraph = false
    var threads = 0
    for line in report.split(separator: "\n", omittingEmptySubsequences: false) {
      if !inGraph {
        inGraph = line.hasPrefix("Call graph:")
        continue
      }
      if line.hasPrefix("Total number in stack") || line.hasPrefix("Sort by top of stack") { break }
      if let header = line.wholeMatch(of: #/\s+(\d+)\s+Thread_.*/#) {
        threads += 1
        if threads == 1 { total = Int(header.1) ?? 0 }
        continue
      }
      guard threads == 1,
        let match = line.firstMatch(of: #/^([ +!:|]*?)(\d+) (.+?)  \(in ([^)]*)\)/#),
        let samples = Int(match.2)
      else { continue }
      lines.append(
        Line(
          depth: match.1.count, samples: samples,
          frame: Frame(symbol: String(match.3), binary: String(match.4))))
    }
    tally()
  }

  /// Walks the frames as a tree, by their indentation: a frame's own time is its samples
  /// less its children's, and a frame under itself (recursion) is counted once.
  private mutating func tally() {
    let lines = self.lines
    var stack: [Open] = []
    var own = lines.map { $0.samples }
    for (index, line) in lines.enumerated() {
      while let last = stack.last, last.depth >= line.depth { stack.removeLast() }
      if let parent = stack.last { own[parent.index] -= line.samples }
      if !stack.contains(where: { lines[$0.index].frame == line.frame }) {
        inclusive[line.frame, default: 0] += line.samples
      }
      stack.append(Open(depth: line.depth, index: index))
    }
    for (index, line) in lines.enumerated() where own[index] > 0 {
      selfTime[line.frame, default: 0] += own[index]
    }
  }

  private func sorted(_ counts: [Frame: Int]) -> [Count] {
    counts.map { Count(frame: $0.key, samples: $0.value) }
      .sorted { ($0.samples, $1.frame.symbol) > ($1.samples, $0.frame.symbol) }
  }

  /// The heaviest frames of the app's own code, by time on the stack: not the frames every
  /// sample is under (`main` and what runs the app), and not the fixture's own driving.
  func topOwn(_ limit: Int) -> [Count] {
    Array(
      sorted(
        inclusive.filter {
          $0.key.binary == Self.ownBinary && !$0.key.symbol.contains("CPUFixture")
            && $0.value * 100 < total * 95
        }
      ).prefix(limit))
  }

  /// The heaviest tops of stack outside the app's code (SwiftUI, AppKit and below), idle
  /// left out.
  func topSystem(_ limit: Int) -> [Count] {
    Array(
      sorted(
        selfTime.filter {
          $0.key.binary != Self.ownBinary && !Self.idleSymbols.contains($0.key.symbol)
        }
      ).prefix(limit))
  }

  /// The share of the main thread's samples, in percent, with a frame whose symbol holds
  /// `term` (any case) on the stack.
  func share(under term: String) -> Double {
    guard total > 0 else { return 0 }
    var stack: [Open] = []
    var samples = 0
    for (index, line) in lines.enumerated() {
      while let last = stack.last, last.depth >= line.depth { stack.removeLast() }
      let matches = line.frame.symbol.range(of: term, options: .caseInsensitive) != nil
      if matches, !stack.contains(where: { $0.matches }) { samples += line.samples }
      stack.append(Open(depth: line.depth, index: index, matches: matches))
    }
    return 100 * Double(samples) / Double(total)
  }

  func percent(_ count: Count) -> Double {
    total > 0 ? 100 * Double(count.samples) / Double(total) : 0
  }
}

/// One case's row of the table.
struct CPUSamplingRow: Equatable, Sendable {
  var sampled: CPUSamplingCase
  var result: CPUFixture.Result?
  /// Each sampled phase's profile, by the phase's name.
  var profiles: [String: SampleProfile] = [:]
  /// What went wrong, when something did.
  var problem = ""

  /// Whether the posted moves reached the views: the mouse phase clearly above the idle
  /// one, and hit testing on its stacks. Asked of a control row; nil where it was not
  /// measured.
  var movesReachedTheViews: Bool? {
    guard let idle = result?.phase("idle"), let mouse = result?.phase("mouse"),
      let profile = profiles["mouse"]
    else { return nil }
    // A window that was not key when the moves began failed the phase, whatever the CPU.
    if result?.keyAtMoves == false { return false }
    return mouse.processPercent >= idle.processPercent + CPUSamplingTable.clearlyAbove
      && profile.share(under: "hitTest") > 0
  }
}

enum CPUSamplingTable {
  static let headers = [
    "List", "Rows", "Flag set", "Flags", "Idle CPU %",
    "Mouse CPU %", "Mouse: hit test %", "Mouse: our frames", "Mouse: system frames",
    "Stream CPU %", "Stream: layout %", "Stream: our frames", "Stream: system frames",
    "Scroll CPU %", "Scroll: hit test %", "Scroll: layout %", "Scroll: our frames",
    "Scroll: system frames", "Events", "Notes",
  ]
  /// How far, in points of CPU %, a control's mouse phase must be above its idle phase for
  /// the moves to count as having reached the views.
  static let clearlyAbove = 3.0
  static let movesMissed = "moves did not reach the views"

  /// The rows, each marked where its control (same list, same size) shows the moves did
  /// not reach the views: its numbers then say nothing about the pointer.
  static func checked(_ rows: [CPUSamplingRow]) -> [CPUSamplingRow] {
    rows.map { row in
      let control = rows.first {
        $0.sampled.set == "control" && $0.sampled.list == row.sampled.list
          && $0.sampled.rows == row.sampled.rows
      }
      guard control?.movesReachedTheViews == false else { return row }
      var marked = row
      marked.problem = ([movesMissed] + (row.problem.isEmpty ? [] : [row.problem]))
        .joined(separator: "; ")
      return marked
    }
  }

  private static func number(_ value: Double?) -> String {
    value.map { String(format: "%.1f", $0) } ?? "-"
  }

  /// A symbol short enough for a cell, with nothing that breaks a table.
  static func short(_ symbol: String) -> String {
    let clean = symbol.replacingOccurrences(of: "|", with: "/")
    return clean.count > 70 ? String(clean.prefix(67)) + "..." : clean
  }

  private static func frames(_ counts: [SampleProfile.Count], of profile: SampleProfile) -> String {
    counts.isEmpty
      ? "-"
      : counts.map {
        "\(short($0.frame.symbol)) (\($0.frame.binary)) \(number(profile.percent($0)))%"
      }.joined(separator: "; ")
  }

  private static func notes(_ row: CPUSamplingRow) -> String {
    var notes: [String] = []
    if !row.problem.isEmpty { notes.append(row.problem) }
    guard let result = row.result else { return notes.joined(separator: "; ") }
    // A build without the flag draws the current list whatever it was asked: the row is
    // then not the AppKit list's, and says so first; and a current row that drew the
    // AppKit list (the flag not read as stated) says so too.
    if row.sampled.list == .appkit, result.list != CPUSampledList.appkit.rawValue {
      notes.append("NOT the AppKit list: this build drew the current one")
    }
    if row.sampled.list == .current, result.list == CPUSampledList.appkit.rawValue {
      notes.append("NOT the current list: this build drew the AppKit one")
    }
    if row.sampled.list == .static, result.list != CPUSampledList.static.rawValue {
      notes.append("NOT the static transcript: this build drew \(result.list ?? "the current list")")
    }
    if row.sampled.list != .static, result.list == CPUSampledList.static.rawValue {
      notes.append("NOT the \(row.sampled.list.rawValue) list: this build drew the static transcript")
    }
    if !result.eventsNote.isEmpty { notes.append(result.eventsNote) }
    if result.keyAtMoves == false {
      notes.append("window not key when the moves began: the mouse phase failed")
    } else if !result.windowWasKey {
      notes.append("window not key")
    }
    if let route = result.scrollRoute { notes.append("wheel route \(route)") }
    if !result.windowWasVisible { notes.append("window not visible") }
    if result.screenWasLocked { notes.append("screen locked") }
    if result.realPointerInside { notes.append("the real pointer was over the window") }
    if !result.scrollThroughWindow {
      notes.append("scroll events went straight to the scroll view: its hit test is not the real cost")
    }
    if result.phase("scroll")?.clipSteps == 0 { notes.append("the scroll moved nothing") }
    if result.phase("stream")?.clipSteps == 0 { notes.append("the stream was not followed") }
    func moved(_ name: String) -> String {
      let phase = result.phase(name)
      return "\(name) \(phase?.clipSteps ?? 0) steps, \(Int(phase?.clipTravel ?? 0)) pt"
    }
    notes.append(
      "\(result.entries) rows; moves \(result.movesArrived)/\(result.movesPosted); "
        + "wheel \(result.scrollArrived)/\(result.scrollEvents); "
        + "\(result.streamDeltas) deltas; \(moved("stream")); \(moved("scroll"))")
    return notes.joined(separator: "; ")
  }

  static func cells(_ row: CPUSamplingRow) -> [String] {
    let result = row.result
    func cpu(_ phase: String) -> String { number(result?.phase(phase)?.processPercent) }
    func share(_ phase: String, _ term: String) -> String {
      number(row.profiles[phase].map { $0.share(under: term) })
    }
    func own(_ phase: String) -> String {
      row.profiles[phase].map { frames($0.topOwn(3), of: $0) } ?? "-"
    }
    func system(_ phase: String) -> String {
      row.profiles[phase].map { frames($0.topSystem(3), of: $0) } ?? "-"
    }
    return [
      row.sampled.list.rawValue, "\(row.sampled.rows)", row.sampled.set,
      result.map { $0.flags.isEmpty ? "none" : $0.flags.joined(separator: " ") } ?? "-",
      cpu("idle"),
      cpu("mouse"), share("mouse", "hitTest"), own("mouse"), system("mouse"),
      cpu("stream"), share("stream", "layout"), own("stream"), system("stream"),
      cpu("scroll"), share("scroll", "hitTest"), share("scroll", "layout"), own("scroll"),
      system("scroll"), result?.events.rawValue ?? "-", notes(row),
    ]
  }

  /// The table, as aligned markdown.
  static func markdown(_ rows: [CPUSamplingRow]) -> String {
    let lines = [headers] + rows.map(cells)
    let widths = headers.indices.map { column in lines.map { $0[column].count }.max() ?? 0 }
    func line(_ cells: [String]) -> String {
      "| "
        + zip(cells, widths).map { $0.padding(toLength: $1, withPad: " ", startingAt: 0) }
        .joined(separator: " | ") + " |"
    }
    let rule = "|" + widths.map { String(repeating: "-", count: $0 + 2) }.joined(separator: "|") + "|"
    return lines.enumerated().flatMap { $0.offset == 0 ? [line($0.element), rule] : [line($0.element)] }
      .joined(separator: "\n") + "\n"
  }
}

/// A run of cases on the host.
struct CPUSamplingRun {
  enum Failure: Error, CustomStringConvertible {
    case noBuild(String)
    case installedIdentity(String)
    case screenLocked

    var description: String {
      switch self {
      case .noBuild(let path): "no build at \(path): build it with the make-app tool (debug)"
      case .installedIdentity(let path):
        "\(path) is not the debug build (\(DevBuild.bundleID)): a bundle under the installed "
          + "app's identifier is never started from here"
      case .screenLocked: "the screen is locked: synthesised scroll events are dropped"
      }
    }
  }

  static let repo = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
  /// Everything the run writes: the request, each case's files, the table.
  static let directory = repo.appendingPathComponent("tmp/cpu-variants", isDirectory: true)
  /// Written to ask for a run (`scripts/cpu-variants`; `CPUSamplingRequest` reads it). The
  /// run takes it away as it starts, so a later test run does not sample again.
  static let request = directory.appendingPathComponent("request")
  static let results = directory.appendingPathComponent("results", isDirectory: true)
  static let table = directory.appendingPathComponent("table.md")

  /// A phase is longer than its sample, which starts a second in: `sample` takes a while
  /// to write its report, and the next phase's must not start late for it.
  var phaseSeconds = 14
  var sampleSeconds = 10
  /// No case starts later than this into a run: the `swift-test` tool gives a run 1200
  /// seconds, its build included, and a run cut off leaves no table.
  var budget: TimeInterval = 780
  var log: (String) -> Void = { print($0) }

  /// A request is honoured for this long after it was written.
  static let freshFor: TimeInterval = 15 * 60

  /// Takes the request at `file` away and returns its text, when it was written within
  /// `freshFor`; a stale one (a run that never got here: a compile error, a refused call)
  /// is deleted and starts nothing, so a later regression run samples nothing.
  static func takeRequest(at file: URL = request, now: Date = Date()) -> String? {
    guard let text = try? String(contentsOf: file, encoding: .utf8) else { return nil }
    let written =
      (try? FileManager.default.attributesOfItem(atPath: file.path))?[.modificationDate] as? Date
    try? FileManager.default.removeItem(at: file)
    guard let written, abs(now.timeIntervalSince(written)) <= freshFor else { return nil }
    return text
  }

  /// The binary of the bundle a request names, which must be the debug build: its own
  /// identifier, never the installed app's.
  static func binary(of app: String) throws -> URL {
    let bundle = URL(fileURLWithPath: app, relativeTo: repo).standardizedFileURL
    let binary = bundle.appendingPathComponent("Contents/MacOS/fx-macroscope")
    guard FileManager.default.isExecutableFile(atPath: binary.path) else {
      throw Failure.noBuild(bundle.path)
    }
    let info = NSDictionary(contentsOf: bundle.appendingPathComponent("Contents/Info.plist"))
    guard DevBuild.isDev(bundleID: info?["CFBundleIdentifier"] as? String) else {
      throw Failure.installedIdentity(bundle.path)
    }
    return binary
  }

  /// Runs the request's cases one after another, then writes the table from every case
  /// that has results (so cases run in several goes make one table). Returns the table,
  /// and the cases the budget left unrun.
  func run(_ request: CPUSamplingRequest) throws -> (table: String, unrun: [CPUSamplingCase]) {
    let binary = try Self.binary(of: request.app)
    let start = Date()
    var unrun: [CPUSamplingCase] = []
    for sampled in request.cases {
      guard let set = request.sets.first(where: { $0.name == sampled.set }) else { continue }
      guard Date().timeIntervalSince(start) < budget else {
        log("cpu-variants: \(sampled.name): not run, out of time; ask for it again")
        unrun.append(sampled)
        continue
      }
      log("cpu-variants: \(sampled.name)")
      let problem = sample(sampled, set: set, binary: binary, events: request.events)
      if !problem.isEmpty { log("cpu-variants: \(sampled.name): \(problem)") }
      let directory = Self.results.appendingPathComponent(sampled.name, isDirectory: true)
      try? Data(problem.utf8).write(to: directory.appendingPathComponent("problem.txt"))
    }
    let text = Self.writtenUp()
    try text.write(to: Self.table, atomically: true, encoding: .utf8)
    return (text, unrun)
  }

  /// The table and what goes with it, from the results on disk.
  static func writtenUp() -> String {
    let names = (try? FileManager.default.contentsOfDirectory(atPath: results.path)) ?? []
    let order = CPUFlagSet.all.map(\.name)
    func place(_ row: CPUSamplingRow) -> (Int, Int, Int) {
      (
        CPUSampledList.allCases.firstIndex(of: row.sampled.list) ?? 0, row.sampled.rows,
        order.firstIndex(of: row.sampled.set) ?? order.count
      )
    }
    let rows = CPUSamplingTable.checked(names.compactMap(row(named:)).sorted { place($0) < place($1) })
    let builds = Set(rows.compactMap(\.result).map { "\($0.build), \($0.version)" }).sorted()
    return """
      # CPU by list, transcript size and flag set

      Each row is one launch of the sampling build as the fixture (`CPUFixture`): one window, one made-up transcript, driven by itself (the pointer moved over it, a reply streamed into it, then scrolled). CPU % is the process's mean over the phase, as a share of one core. The hit test and layout columns are the share of the main thread's samples with such a frame on the stack. Our frames are by time on the stack; system frames are by time at the top of it.

      - **Build:** \(builds.isEmpty ? "none measured" : builds.joined(separator: "; "))
      - **Events:** `app` events are made in the process and go through its event queue and the window's dispatch; where a row's notes say the scroll events went straight to the scroll view, its scroll hit test column is not the real cost
      - **Validity:** a row marked "\(CPUSamplingTable.movesMissed)" has a control (same list, same size) whose mouse phase was not clearly above its idle phase, or showed no hit testing: its pointer numbers mean nothing
      - **Settings:** each launch has a home of its own, but defaults are found by the user and the bundle's identifier, not the home: the sampling build reads its own domain and, as every app does, the human's global one (appearance, accent colour); every CPU flag is passed on the command line
      - **`home.txt`** (in each case's directory) lists what the launch left in its own home: evidence of where its writes went, not proof that nothing was written elsewhere

      \(CPUSamplingTable.markdown(rows))
      """
  }

  /// The row of a case that has been run, from its files; nil where there is none.
  static func row(named name: String) -> CPUSamplingRow? {
    let directory = results.appendingPathComponent(name, isDirectory: true)
    func data(_ file: String) -> Data? { try? Data(contentsOf: directory.appendingPathComponent(file)) }
    guard
      let sampled = data("case.json")
        .flatMap({ try? JSONDecoder().decode(CPUSamplingCase.self, from: $0) })
    else { return nil }
    var row = CPUSamplingRow(sampled: sampled)
    row.result = data("result.json")
      .flatMap { try? JSONDecoder().decode(CPUFixture.Result.self, from: $0) }
    for phase in ["mouse", "stream", "scroll"] {
      guard let report = data("\(phase).sample.txt") else { continue }
      row.profiles[phase] = SampleProfile(report: String(decoding: report, as: UTF8.self))
    }
    row.problem = data("problem.txt").map { String(decoding: $0, as: UTF8.self) } ?? ""
    return row
  }

  /// The environment of a fixture process: a home of its own, so whatever AppKit keeps for
  /// a process (saved state, caches) lands there and not in the human's.
  static func environment(home: URL) -> [String: String] {
    var environment = ProcessInfo.processInfo.environment
    environment["HOME"] = home.path
    environment["CFFIXED_USER_HOME"] = home.path
    environment["XDG_CONFIG_HOME"] = home.appendingPathComponent(".config").path
    environment["XDG_STATE_HOME"] = home.appendingPathComponent(".local/state").path
    environment["XDG_CACHE_HOME"] = home.appendingPathComponent(".cache").path
    return environment
  }

  /// The fixture's launch arguments for a case.
  func arguments(
    for sampled: CPUSamplingCase, set: CPUFlagSet, out: URL, events: CPUFixture.Events
  ) -> [String] {
    [
      "-\(CPUFixture.rowsKey)", "\(sampled.rows)", "-\(CPUFixture.outKey)", out.path,
      "-\(CPUFixture.secondsKey)", "\(phaseSeconds)", "-\(CPUFixture.eventsKey)", events.rawValue,
      "-ApplePersistenceIgnoreState", "YES",
    ] + set.launchArguments + sampled.list.arguments
  }

  private func wait(for file: URL, until deadline: Date, while process: Process) -> Bool {
    while !FileManager.default.fileExists(atPath: file.path) {
      guard process.isRunning, Date() < deadline else { return false }
      Thread.sleep(forTimeInterval: 0.1)
    }
    return true
  }

  /// `sample`s `pid` in the phase that starts at `start`: from a second in, for
  /// `sampleSeconds` or what is left of the phase. Returns what went wrong, or nothing.
  private func record(_ pid: Int32, from start: Double, into file: URL) -> String {
    let delay = start + 1 - Date().timeIntervalSince1970
    if delay > 0 { Thread.sleep(forTimeInterval: delay) }
    let left = Int(start + Double(phaseSeconds) - Date().timeIntervalSince1970)
    guard left >= 2 else { return "too late to sample" }
    let sample = Process()
    sample.executableURL = URL(fileURLWithPath: "/usr/bin/sample")
    sample.arguments = ["\(pid)", "\(min(sampleSeconds, left))", "-mayDie", "-file", file.path]
    sample.standardOutput = FileHandle.nullDevice
    sample.standardError = FileHandle.nullDevice
    do {
      try sample.run()
    } catch {
      return "sample did not start: \(error.localizedDescription)"
    }
    sample.waitUntilExit()
    return sample.terminationStatus == 0 ? "" : "sample exited \(sample.terminationStatus)"
  }

  /// One case: start, wait until ready, sample each phase, wait for the result, end the
  /// process by its pid. Returns what went wrong, or nothing.
  private func sample(
    _ sampled: CPUSamplingCase, set: CPUFlagSet, binary: URL, events: CPUFixture.Events
  ) -> String {
    let directory = Self.results.appendingPathComponent(sampled.name, isDirectory: true)
    let home = directory.appendingPathComponent("home", isDirectory: true)
    try? FileManager.default.removeItem(at: directory)
    do {
      try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
      try JSONEncoder().encode(sampled).write(to: directory.appendingPathComponent("case.json"))
    } catch {
      return "no results directory: \(error.localizedDescription)"
    }
    let process = Process()
    process.executableURL = binary
    process.arguments = arguments(for: sampled, set: set, out: directory, events: events)
    process.environment = Self.environment(home: home)
    process.currentDirectoryURL = home
    let output = directory.appendingPathComponent("output.log")
    FileManager.default.createFile(atPath: output.path, contents: nil)
    if let handle = try? FileHandle(forWritingTo: output) {
      process.standardOutput = handle
      process.standardError = handle
    }
    do {
      try process.run()
    } catch {
      return "the build did not start: \(error.localizedDescription)"
    }
    let pid = process.processIdentifier
    defer { end(process) }

    let readyFile = directory.appendingPathComponent("ready.json")
    guard wait(for: readyFile, until: Date() + 90, while: process),
      let ready = (try? Data(contentsOf: readyFile))
        .flatMap({ try? JSONDecoder().decode(CPUFixture.Ready.self, from: $0) })
    else { return "never ready (see output.log)" }
    var problems: [String] = []
    for phase in ready.phases {
      let problem = record(
        pid, from: phase.at, into: directory.appendingPathComponent("\(phase.name).sample.txt"))
      if !problem.isEmpty { problems.append("\(phase.name): \(problem)") }
    }
    let done = Date(timeIntervalSince1970: ready.doneAt) + 20
    if !wait(for: directory.appendingPathComponent("result.json"), until: done, while: process) {
      problems.append("no result (see output.log)")
    }
    // What the process left in its home: the evidence of where its writes went.
    let left = FileManager.default.enumerator(atPath: home.path)?.compactMap { $0 as? String } ?? []
    try? Data(left.sorted().joined(separator: "\n").utf8)
      .write(to: directory.appendingPathComponent("home.txt"))
    return problems.joined(separator: "; ")
  }

  /// Ends the process this run started, by its pid: asked first, then killed.
  private func end(_ process: Process) {
    guard process.isRunning else { return }
    process.terminate()
    let deadline = Date() + 5
    while process.isRunning, Date() < deadline { Thread.sleep(forTimeInterval: 0.1) }
    if process.isRunning { kill(process.processIdentifier, SIGKILL) }
    process.waitUntilExit()
  }
}
