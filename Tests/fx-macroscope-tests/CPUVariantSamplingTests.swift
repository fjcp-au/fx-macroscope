import Foundation
import MacsTestSupport
import MicroProtocol
import Testing

@testable import fx_macroscope

/// The sampling fixture's arithmetic and the runner's reading of `sample` (21 Nov): what
/// can be checked with no window and no process.
struct CPUVariantSamplingTests {
  // MARK: The fixture's arguments

  @Test func theFixtureRunsOnlyWhenItsRowsAreAsked() {
    #expect(CPUFixture(arguments: [:]) == nil)
    #expect(CPUFixture(arguments: ["CPUFixtureOut": "/tmp/x"]) == nil)
    #expect(CPUFixture(arguments: ["CPUFixtureRows": "0"]) == nil)
    #expect(CPUFixture(arguments: ["CPUFixtureRows": "many"]) == nil)
    #expect(CPUFixture(arguments: ["CPUFixtureRows": "2001"]) == nil)
    // A saved default is a number, not an argument's text: it starts nothing.
    #expect(CPUFixture(arguments: ["CPUFixtureRows": 300]) == nil)
  }

  @Test func theFixtureReadsItsArguments() throws {
    let plain = try #require(CPUFixture(arguments: ["CPUFixtureRows": "320"]))
    #expect(plain.rows == 320)
    #expect(plain.out == nil)
    #expect(plain.seconds == 12)
    #expect(plain.events == .app)
    #expect(plain.takesFront)

    let full = try #require(
      CPUFixture(arguments: [
        "CPUFixtureRows": "50", "CPUFixtureOut": "/tmp/out", "CPUFixtureSeconds": "14",
        "CPUFixtureEvents": "cg", "CPUFixtureBackground": "yes",
      ]))
    #expect(full.rows == 50)
    #expect(full.out?.path == "/tmp/out")
    #expect(full.seconds == 14)
    #expect(full.events == .cg)
    #expect(!full.takesFront)

    let odd = try #require(
      CPUFixture(arguments: [
        "CPUFixtureRows": "50", "CPUFixtureSeconds": "0", "CPUFixtureEvents": "telepathy",
      ]))
    #expect(odd.seconds == 12)
    #expect(odd.events == .app)
  }

  @Test func aPhaseStatesItsMeanCPUAsAShareOfOneCore() {
    let phase = CPUFixture.Phase(name: "mouse", seconds: 10, processCPU: 4.5, mainCPU: 4)
    #expect(phase.processPercent == 45)
    #expect(phase.mainPercent == 40)
    #expect(CPUFixture.Phase(name: "none", seconds: 0, processCPU: 1, mainCPU: 1).processPercent == 0)
  }

  // MARK: The list fixture's arguments (103735)

  @Test func theListFixtureRunsOnlyWhenItsRowsAreAsked() {
    #expect(CPUListFixture(arguments: [:]) == nil)
    #expect(CPUListFixture(arguments: ["CPUListOut": "/tmp/x"]) == nil)
    #expect(CPUListFixture(arguments: ["CPUListRows": "0"]) == nil)
    #expect(CPUListFixture(arguments: ["CPUListRows": "201"]) == nil)
    #expect(CPUListFixture(arguments: ["CPUListRows": "x"]) == nil)
    // A value that is not text starts nothing.
    #expect(CPUListFixture(arguments: ["CPUListRows": 20]) == nil)
  }

  @Test func theListFixtureDefaults() throws {
    let plain = try #require(CPUListFixture(arguments: ["CPUListRows": "30"]))
    #expect(plain.rows == 30)
    #expect(plain.working == 6)
    #expect(plain.spaces == 20)
    #expect(plain.seconds == 60)
    #expect(plain.ticks && plain.effects && plain.takesFront && !plain.floats)
    #expect(plain.out == nil)
  }

  @Test func theListFixtureReadsItsArguments() throws {
    let clamped = try #require(CPUListFixture(arguments: ["CPUListRows": "4", "CPUListWorking": "9"]))
    #expect(clamped.working == 4)
    let late = try #require(CPUListFixture(arguments: ["CPUListRows": "4", "CPUListSeconds": "601"]))
    #expect(late.seconds == 60)
    let variant = try #require(
      CPUListFixture(arguments: [
        "CPUListRows": "8", "CPUListSeconds": "30", "CPUListSpaces": "3", "CPUListTicks": "NO",
        "CPUListEffects": "NO", "CPUListBackground": "YES", "CPUListFloat": "YES",
        "CPUListOut": "/tmp/list",
      ]))
    #expect(variant.seconds == 30)
    #expect(variant.spaces == 3)
    #expect(!variant.ticks && !variant.effects && !variant.takesFront && variant.floats)
    #expect(variant.out == URL(fileURLWithPath: "/tmp/list", isDirectory: true))
  }

  @Test func theListFixtureMakesAMicrospaceRowThenItsAgents() throws {
    let fixture = try #require(
      CPUListFixture(arguments: ["CPUListRows": "5", "CPUListSpaces": "2", "CPUListWorking": "2"]))
    let rows = CPUListFixtureApp.makeRows(fixture)
    #expect(rows.count == 7)
    var agents = 0
    for row in rows { if case .agent = row.kind { agents += 1 } }
    #expect(agents == 5)
    if case .space = rows[0].kind {} else { Issue.record("the first row is a microspace") }
  }

  // MARK: The fixture's transcript and events

  @Test func theTranscriptHasEveryKindOfRow() {
    let messages = (0..<6).flatMap(CPUFixture.messages(at:))
    let answers = messages.compactMap { message -> String? in
      if case .answer(let text) = message { text } else { nil }
    }
    #expect(answers.contains { $0.contains("](https://") })
    #expect(answers.contains { $0.contains("```swift") })
    #expect(answers.contains { $0.contains("|---") })
    #expect(answers.contains { $0.contains("\n- ") })
    let banners = messages.filter { if case .toolBanner = $0 { true } else { false } }
    let results = messages.filter { if case .toolResult = $0 { true } else { false } }
    #expect(banners.count == 3)
    #expect(results.count == banners.count)
    #expect(messages.contains { if case .toolOutput = $0 { true } else { false } })
    // The cycle repeats, with its own text each time.
    #expect(CPUFixture.messages(at: 6) != CPUFixture.messages(at: 0))
    #expect(CPUFixture.messages(at: 6).count == CPUFixture.messages(at: 0).count)
  }

  @Test func aGestureIsADragItsReleaseAndItsMomentum() throws {
    typealias Wheel = CPUFixture.Wheel
    #expect(Wheel.at(tick: 0, up: true) == Wheel(dy: 0, phase: 1, momentum: 0))
    #expect(Wheel.at(tick: 1, up: true) == Wheel(dy: 12, phase: 2, momentum: 0))
    #expect(Wheel.at(tick: 29, up: false) == Wheel(dy: -12, phase: 2, momentum: 0))
    #expect(Wheel.at(tick: 30, up: true) == Wheel(dy: 0, phase: 4, momentum: 0))
    #expect(Wheel.at(tick: 31, up: true) == Wheel(dy: 10, phase: 0, momentum: 1))
    let fading = try #require(Wheel.at(tick: 40, up: false))
    #expect(fading.momentum == 2)
    #expect(fading.dy < 0 && fading.dy > -10)
    #expect(Wheel.at(tick: 60, up: true) == Wheel(dy: 0, phase: 0, momentum: 3))
    #expect(Wheel.at(tick: 61, up: true) == nil)
    #expect(Wheel.at(tick: 74, up: true) == nil)
    // Every gesture ends: one began, one ended, one momentum begin, one momentum end.
    let events = (0..<Wheel.cycleTicks).compactMap { Wheel.at(tick: $0, up: true) }
    #expect(events.filter { $0.phase == 1 }.count == 1)
    #expect(events.filter { $0.phase == 4 }.count == 1)
    #expect(events.filter { $0.momentum == 1 }.count == 1)
    #expect(events.filter { $0.momentum == 3 }.count == 1)
    #expect((0..<8).map(Wheel.goesUp(cycle:)) == [true, true, false, false, true, true, false, false])
  }

  @Test func thePointerStaysInsideItsRect() {
    let rect = CGRect(x: 100, y: 50, width: 800, height: 500)
    var places = Set<Int>()
    for step in 0..<600 {
      let place = CPUFixture.pointerPlace(at: Double(step) / 60, in: rect)
      #expect(rect.insetBy(dx: 39, dy: 39).contains(place))
      places.insert(Int(place.x) * 10_000 + Int(place.y))
    }
    #expect(places.count > 400)
    #expect(CPUFixture.pointerPlace(at: 0, in: rect) == CGPoint(x: 500, y: 300))
  }

  @Test func theStreamedReplyGrowsInPiecesAndParagraphs() {
    #expect(CPUFixture.streamDelta(at: 0) == "piece 0 follows the last one and ")
    #expect(CPUFixture.streamDelta(at: 24).hasSuffix("ends the paragraph.\n\n"))
    #expect(!CPUFixture.streamDelta(at: 25).contains("\n"))
    #expect(CPUFixture.streamEvery == 3)
  }

  @Test func theDebugBuildIsKnownByItsOwnIdentifier() {
    #expect(DevBuild.isDev(bundleID: "au.fjcp.fx-macroscope.dev"))
    #expect(!DevBuild.isDev(bundleID: "au.fjcp.fx-macroscope1"))
    #expect(!DevBuild.isDev(bundleID: nil))
    // The tests are not the debug bundle: nothing here is refused a start.
    #expect(!DevBuild.isRunning)
  }

  // MARK: The flag sets

  @Test func theFlagSetsAreTheOnesAskedFor() {
    let sets = CPUFlagSet.all
    #expect(sets.first == CPUFlagSet("control"))
    #expect(Set(sets.map(\.name)).count == sets.count)
    #expect(sets.first { $0.name == "row-cap-100" }?.arguments == ["-CPURowCap", "100"])
    #expect(
      sets.first { $0.name == "skip-while-scrolling" }?.arguments
        == ["-CPUMouseMoveSkipWhileScrolling", "YES"])
    #expect(sets.first { $0.name == "rate-30" }?.arguments == ["-CPUMouseMoveRate", "30"])
    // The SwiftUI rows' sets went with those rows (macs-5).
    for gone in ["plain-disclosure", "suspend-and-skip", "bare-scroll", "likely"] {
      #expect(!sets.contains { $0.name == gone }, "\(gone)")
    }
    #expect(CPUFlagSet.sweep.allSatisfy { name in sets.contains { $0.name == name } })
  }

  @Test func everyFlagSetReadsBackAsItsFlags() throws {
    // The arguments as the launch reads them: each set must turn something on, the control
    // nothing, and no two sets the same thing.
    var seen = Set<[String]>()
    for set in CPUFlagSet.all {
      let name = "fx-macroscope-tests.cpu-sampling.\(UUID().uuidString)"
      let defaults = try #require(UserDefaults(suiteName: name))
      defer { defaults.removePersistentDomain(forName: name) }
      // The arguments as a launch gets them: the set's flags, and every other flag off; the
      // list's are the case's (`CPUSampledList.arguments`).
      let arguments = set.launchArguments
      #expect(arguments.count == CPUVariants.Key.allCases.count * 2, "\(set.name)")
      #expect(!arguments.contains("-\(CPUSampledList.staticFlag)"), "\(set.name)")
      #expect(!arguments.contains("-\(CPUSampledList.appKitFlag)"), "\(set.name)")
      for pair in stride(from: 0, to: arguments.count, by: 2) {
        defaults.set(arguments[pair + 1], forKey: String(arguments[pair].dropFirst()))
      }
      let summary = CPUVariants(defaults: defaults).summary
      #expect(summary.isEmpty == (set.name == "control"), "\(set.name): \(summary)")
      #expect(summary.count == set.arguments.count / 2, "\(set.name): \(summary)")
      #expect(seen.insert(summary).inserted, "\(set.name) repeats another set")
    }
  }

  @Test func aRequestChoosesItsCases() {
    let plain = CPUSamplingRequest("")
    #expect(plain.sets.map(\.name).sorted() == CPUFlagSet.sweep.sorted())
    #expect(plain.sets.first?.name == "control")
    #expect(plain.rows == [50, 300])
    #expect(plain.lists == [.static], "the only list since macs-5")
    #expect(plain.app == "tmp/FXMacroscope-dev.app")
    #expect(plain.events == .app)
    #expect(plain.unknown.isEmpty)
    #expect(plain.cases.count == CPUFlagSet.sweep.count * 2)
    #expect(plain.cases.first == CPUSamplingCase(list: .static, rows: 50, set: "control"))
    #expect(plain.cases.first?.name == "static-50-control")

    #expect(CPUSamplingRequest("all\n").sets == CPUFlagSet.all)
    #expect(CPUSamplingRequest("sweep rate-30").sets.count == CPUFlagSet.sweep.count + 1)
    #expect(CPUSamplingRequest("likely").unknown == ["likely"], "a set that went")
    // Settings alone leave the sweep.
    #expect(CPUSamplingRequest("rows=50").sets.map(\.name).sorted() == CPUFlagSet.sweep.sorted())

    let some = CPUSamplingRequest(
      "rate-30 control\nrows=300 list=both app=tmp/Other.app events=cg nonsense")
    #expect(some.sets.map(\.name) == ["control", "rate-30"])
    #expect(some.rows == [300])
    #expect(some.lists == [.current, .appkit])
    #expect(some.app == "tmp/Other.app")
    #expect(some.events == .cg)
    #expect(some.unknown == ["nonsense"])
    #expect(
      some.cases.map(\.name) == [
        "current-300-control", "current-300-rate-30", "appkit-300-control", "appkit-300-rate-30",
      ])

    let wrong = CPUSamplingRequest("control rows=0,50 list=uikit events=mind speed=9")
    #expect(wrong.unknown == ["rows=0,50", "list=uikit", "events=mind", "speed=9"])
    #expect(wrong.rows == [50, 300])
  }

  @Test func aCaseIsLaunchedWithItsSizeItsListAndEveryFlag() {
    let out = URL(fileURLWithPath: "/tmp/out")
    let set = CPUFlagSet("no-forward", ["-CPUMouseMoveNoForward", "YES"])
    let run = CPUSamplingRun()
    let current = run.arguments(
      for: CPUSamplingCase(list: .current, rows: 50, set: set.name), set: set, out: out,
      events: .app)
    #expect(
      Array(current.prefix(10)) == [
        "-CPUFixtureRows", "50", "-CPUFixtureOut", "/tmp/out", "-CPUFixtureSeconds", "14",
        "-CPUFixtureEvents", "app", "-ApplePersistenceIgnoreState", "YES",
      ])
    #expect(current.contains("-CPUMouseMoveNoForward"))
    #expect(Array(current.suffix(2)) == ["-CPUAppKitList", "NO"])
    #expect(current.filter { $0 == "-CPUAppKitList" }.count == 1)
    let appkit = run.arguments(
      for: CPUSamplingCase(list: .appkit, rows: 300, set: set.name), set: set, out: out,
      events: .cg)
    #expect(Array(appkit.suffix(2)) == ["-CPUAppKitList", "YES"])
    #expect(appkit.count == current.count)
  }

  @Test func aRequestIsTakenOnceAndOnlyWhileFresh() throws {
    let directory = FileManager.default.temporaryDirectory
      .appendingPathComponent("cpu-sampling-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    let file = directory.appendingPathComponent("request")
    #expect(CPUSamplingRun.takeRequest(at: file) == nil)

    try "control".write(to: file, atomically: true, encoding: .utf8)
    #expect(CPUSamplingRun.takeRequest(at: file) == "control")
    #expect(!FileManager.default.fileExists(atPath: file.path))
    #expect(CPUSamplingRun.takeRequest(at: file) == nil)

    // A stale one starts nothing, and goes.
    try "all".write(to: file, atomically: true, encoding: .utf8)
    #expect(CPUSamplingRun.takeRequest(at: file, now: Date() + CPUSamplingRun.freshFor + 60) == nil)
    #expect(!FileManager.default.fileExists(atPath: file.path))
  }

  @Test func onlyTheDebugBundleIsStarted() throws {
    let directory = FileManager.default.temporaryDirectory
      .appendingPathComponent("cpu-sampling-\(UUID().uuidString)", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    func bundle(_ name: String, id: String) throws -> String {
      let contents = directory.appendingPathComponent("\(name).app/Contents", isDirectory: true)
      let binary = contents.appendingPathComponent("MacOS/fx-macroscope")
      try FileManager.default.createDirectory(
        at: binary.deletingLastPathComponent(), withIntermediateDirectories: true)
      try Data("#!/bin/sh\n".utf8).write(to: binary)
      try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: binary.path)
      let info = try PropertyListSerialization.data(
        fromPropertyList: ["CFBundleIdentifier": id], format: .xml, options: 0)
      try info.write(to: contents.appendingPathComponent("Info.plist"))
      return contents.deletingLastPathComponent().path
    }
    let dev = try bundle("Dev", id: "au.fjcp.fx-macroscope.dev")
    let binary = try CPUSamplingRun.binary(of: dev)
    #expect(binary.path.hasSuffix("Dev.app/Contents/MacOS/fx-macroscope"))
    let installed = try bundle("Installed", id: "au.fjcp.fx-macroscope1")
    #expect(throws: CPUSamplingRun.Failure.self) { try CPUSamplingRun.binary(of: installed) }
    #expect(throws: CPUSamplingRun.Failure.self) {
      try CPUSamplingRun.binary(of: directory.appendingPathComponent("None.app").path)
    }
  }

  // MARK: Reading `sample`

  /// A report as `sample` writes one, cut down: the main thread and one other.
  static let report = """
    Analysis of sampling fx-macroscope (pid 123) every 1 millisecond
    Process:         fx-macroscope [123]

    Call graph:
        1000 Thread_111   DispatchQueue_1: com.apple.main-thread  (serial)
        + 1000 start  (in dyld) + 6076  [0x18f0d2b98]
        +   1000 main  (in fx-macroscope) + 40  [0x100a1c2d4]
        +     1000 NSApplicationMain  (in AppKit) + 880  [0x192f0a2c4]
        +       600 mach_msg2_trap  (in libsystem_kernel.dylib) + 8  [0x18f412c34]
        +       300 -[NSWindow sendEvent:]  (in AppKit) + 200  [0x192f1a2c4]
        +       ! 250 -[NSView hitTest:]  (in AppKit) + 300  [0x192f2a2c4]
        +       ! : 200 -[NSView hitTest:]  (in AppKit) + 320  [0x192f2a2d8]
        +       ! : | 120 ViewGraph.hitTest(_:)  (in SwiftUICore) + 60  [0x1b2f2a2c4]
        +       ! : | 80 TranscriptRow.body.getter  (in fx-macroscope) + 90  [0x100b1c2d4]
        +       ! : |   30 closure #1 in Row.layout()  (in fx-macroscope) + 12  [0x100b2c2d4]
        +       ! 50 CPUFixtureApp.move(to:in:)  (in fx-macroscope) + 44  [0x100c1c2d4]
        +       100 CA::Transaction::commit()  (in QuartzCore) + 700  [0x19a01a2c4]
        +         100 StackLayout.sizeThatFits(_:)  (in SwiftUICore) + 16  [0x1b2f3a2c4]
        900 Thread_222
        + 900 start_wqthread  (in libsystem_pthread.dylib) + 8  [0x18f44d0f0]
        +   900 __workq_kernreturn  (in libsystem_kernel.dylib) + 8  [0x18f414a64]

    Total number in stack (recursive counted multiple, when >=5):

    Sort by top of stack, same collapsed (when >= 5):
            mach_msg2_trap  (in libsystem_kernel.dylib)        600
    """

  @Test func aReportIsReadAsTheMainThreadsFrames() {
    let profile = SampleProfile(report: Self.report)
    func frame(_ symbol: String, _ binary: String) -> SampleProfile.Frame {
      SampleProfile.Frame(symbol: symbol, binary: binary)
    }
    #expect(profile.total == 1000)
    // Recursion counts once; the other thread not at all.
    #expect(profile.inclusive[frame("-[NSView hitTest:]", "AppKit")] == 250)
    #expect(profile.inclusive[frame("start_wqthread", "libsystem_pthread.dylib")] == nil)
    #expect(profile.selfTime[frame("-[NSView hitTest:]", "AppKit")] == 50)
    #expect(profile.selfTime[frame("ViewGraph.hitTest(_:)", "SwiftUICore")] == 120)
    #expect(profile.selfTime[frame("TranscriptRow.body.getter", "fx-macroscope")] == 50)
    #expect(profile.selfTime[frame("NSApplicationMain", "AppKit")] == nil)
  }

  @Test func theTopFramesLeaveOutIdleTheEntryAndTheFixture() {
    let profile = SampleProfile(report: Self.report)
    #expect(
      profile.topOwn(3).map(\.frame.symbol)
        == ["TranscriptRow.body.getter", "closure #1 in Row.layout()"])
    #expect(profile.topOwn(1).map(\.samples) == [80])
    #expect(
      profile.topSystem(2).map(\.frame.symbol)
        == ["ViewGraph.hitTest(_:)", "StackLayout.sizeThatFits(_:)"])
    #expect(!profile.topSystem(10).contains { $0.frame.symbol == "mach_msg2_trap" })
    #expect(profile.percent(profile.topOwn(1)[0]) == 8)
  }

  @Test func aShareIsOfTheSamplesUnderAFrameCountedOnce() {
    let profile = SampleProfile(report: Self.report)
    #expect(profile.share(under: "hitTest") == 25)
    // Any case: the row's `layout()` and SwiftUI's `StackLayout`.
    #expect(profile.share(under: "layout") == 13)
    #expect(profile.share(under: "sizeThatFits") == 10)
    #expect(profile.share(under: "nothing of the kind") == 0)
    #expect(SampleProfile(report: "").share(under: "hitTest") == 0)
    #expect(SampleProfile(report: "no graph here").total == 0)
  }

  // MARK: The table

  private func result(flags: [String]) -> CPUFixture.Result {
    CPUFixture.Result(
      flags: flags, rows: 320, entries: 321, events: .app, eventsNote: "", windowWasKey: true,
      windowWasVisible: true, screenWasLocked: false,
      phases: [
        CPUFixture.Phase(name: "idle", seconds: 2, processCPU: 0.01, mainCPU: 0.01),
        CPUFixture.Phase(name: "mouse", seconds: 10, processCPU: 4.56, mainCPU: 4),
        CPUFixture.Phase(
          name: "stream", seconds: 10, processCPU: 2.5, mainCPU: 2, clipSteps: 90,
          clipTravel: 1800.2),
        CPUFixture.Phase(
          name: "scroll", seconds: 10, processCPU: 7.81, mainCPU: 7, clipSteps: 400,
          clipTravel: 5200.4),
      ], movesPosted: 600, movesArrived: 598, scrollEvents: 480, scrollArrived: 480,
      streamDeltas: 200, build: "debug", version: "1.161.0 build 900")
  }

  private func sampled(_ set: String, rows: Int = 300) -> CPUSamplingCase {
    CPUSamplingCase(list: .current, rows: rows, set: set)
  }

  @Test func aRowStatesWhatACaseCost() {
    let profile = SampleProfile(report: Self.report)
    let row = CPUSamplingRow(
      sampled: sampled("control"), result: result(flags: []),
      profiles: ["mouse": profile, "stream": profile, "scroll": profile])
    let cells = CPUSamplingTable.cells(row)
    #expect(cells.count == CPUSamplingTable.headers.count)
    #expect(Array(cells[0...4]) == ["current", "300", "control", "none", "0.5"])
    #expect(cells[5] == "45.6")
    #expect(cells[6] == "25.0")
    #expect(cells[7].hasPrefix("TranscriptRow.body.getter (fx-macroscope) 8.0%; "))
    #expect(cells[8].hasPrefix("ViewGraph.hitTest(_:) (SwiftUICore) 12.0%; "))
    #expect(cells[9] == "25.0")
    #expect(cells[10] == "13.0")
    #expect(cells[13] == "78.1")
    #expect(cells[14] == "25.0")
    #expect(cells[15] == "13.0")
    #expect(cells[18] == "app")
    #expect(
      cells[19]
        == "321 rows; moves 598/600; wheel 480/480; 200 deltas; stream 90 steps, 1800 pt; "
        + "scroll 400 steps, 5200 pt")
    #expect(row.movesReachedTheViews == true)
  }

  @Test func aRowSaysWhatWentWrong() {
    var poor = result(flags: ["CPURowCap=100"])
    poor.windowWasKey = false
    poor.screenWasLocked = true
    poor.realPointerInside = true
    poor.scrollThroughWindow = false
    poor.phases[3].clipSteps = 0
    poor.eventsNote = "cg asked for"
    let cells = CPUSamplingTable.cells(
      CPUSamplingRow(sampled: sampled("row-cap-100"), result: poor, problem: "mouse: sample exited 1"))
    #expect(cells[3] == "CPURowCap=100")
    #expect(cells[6] == "-")
    #expect(cells[7] == "-")
    #expect(
      cells[19].hasPrefix(
        "mouse: sample exited 1; cg asked for; window not key; screen locked; "
          + "the real pointer was over the window; scroll events went straight to the scroll "
          + "view: its hit test is not the real cost; the scroll moved nothing; 321 rows"))
    let none = CPUSamplingTable.cells(CPUSamplingRow(sampled: sampled("control"), problem: "never ready"))
    #expect(none[3...18].allSatisfy { $0 == "-" })
    #expect(none[19] == "never ready")
  }

  /// A window that was not key when the moves began fails the mouse phase, whatever its
  /// CPU; the wheel's route is in the notes.
  @Test func aWindowNotKeyAtTheMovesFailsTheMousePhase() {
    let profile = SampleProfile(report: Self.report)
    var unkeyed = result(flags: [])
    unkeyed.keyAtMoves = false
    unkeyed.scrollRoute = "moveMade (window: no window)"
    let row = CPUSamplingRow(
      sampled: sampled("control"), result: unkeyed, profiles: ["mouse": profile])
    #expect(row.movesReachedTheViews == false)
    let notes = CPUSamplingTable.cells(row)[19]
    #expect(notes.contains("window not key when the moves began: the mouse phase failed"))
    #expect(notes.contains("wheel route moveMade (window: no window)"))
    unkeyed.keyAtMoves = true
    #expect(
      CPUSamplingRow(sampled: sampled("control"), result: unkeyed, profiles: ["mouse": profile])
        .movesReachedTheViews == true)
  }

  /// A build that does not read `CPUAppKitList` must not pass as the AppKit list.
  @Test func anAppKitRowSaysWhichListWasDrawn() {
    let asked = CPUSamplingCase(list: .appkit, rows: 300, set: "control")
    var drawn = result(flags: ["CPUAppKitList"])
    let silent = CPUSamplingTable.cells(CPUSamplingRow(sampled: asked, result: drawn))
    #expect(silent[19].hasPrefix("NOT the AppKit list"))
    drawn.list = "current"
    #expect(
      CPUSamplingTable.cells(CPUSamplingRow(sampled: asked, result: drawn))[19]
        .hasPrefix("NOT the AppKit list"))
    drawn.list = "appkit"
    #expect(
      !CPUSamplingTable.cells(CPUSamplingRow(sampled: asked, result: drawn))[19]
        .contains("NOT the AppKit list"))
    let current = CPUSamplingTable.cells(
      CPUSamplingRow(sampled: sampled("control"), result: drawn))[19]
    #expect(!current.contains("NOT the AppKit list"))
    #expect(current.hasPrefix("NOT the current list"), "a current row that drew the AppKit list")
    drawn.list = "current"
    #expect(
      !CPUSamplingTable.cells(CPUSamplingRow(sampled: sampled("control"), result: drawn))[19]
        .contains("NOT the"))
  }

  @Test func aControlWhoseMovesMissedMarksItsRows() {
    let profile = SampleProfile(report: Self.report)
    var flat = result(flags: [])
    flat.phases[1].processCPU = 0.2
    let good = CPUSamplingRow(
      sampled: sampled("control"), result: result(flags: []), profiles: ["mouse": profile])
    let missed = CPUSamplingRow(
      sampled: sampled("control", rows: 50), result: flat, profiles: ["mouse": profile])
    #expect(missed.movesReachedTheViews == false)
    // No hit testing on the stacks is a miss too; no measurement is no verdict.
    #expect(
      CPUSamplingRow(
        sampled: sampled("control"), result: result(flags: []),
        profiles: ["mouse": SampleProfile(report: "")]
      ).movesReachedTheViews == false)
    #expect(CPUSamplingRow(sampled: sampled("control")).movesReachedTheViews == nil)

    let rows = CPUSamplingTable.checked([
      good, CPUSamplingRow(sampled: sampled("likely")),
      missed, CPUSamplingRow(sampled: sampled("likely", rows: 50), problem: "never ready"),
      CPUSamplingRow(sampled: CPUSamplingCase(list: .appkit, rows: 50, set: "likely")),
    ])
    #expect(
      rows.map(\.problem) == [
        "", "", "moves did not reach the views", "moves did not reach the views; never ready", "",
      ])
  }

  @Test func theTableIsAlignedMarkdown() {
    let profile = SampleProfile(report: Self.report)
    let table = CPUSamplingTable.markdown([
      CPUSamplingRow(sampled: sampled("control"), result: result(flags: []), profiles: ["mouse": profile]),
      CPUSamplingRow(sampled: sampled("likely"), problem: "never ready"),
    ])
    let lines = table.split(separator: "\n")
    #expect(lines.count == 4)
    #expect(Set(lines.map(\.count)).count == 1)
    #expect(lines[0].hasPrefix("| List    | Rows | Flag set | Flags | Idle CPU % |"))
    #expect(lines[1].allSatisfy { $0 == "|" || $0 == "-" })
    #expect(lines.allSatisfy { $0.filter { $0 == "|" }.count == CPUSamplingTable.headers.count + 1 })
    #expect(CPUSamplingTable.short("a|b") == "a/b")
    #expect(CPUSamplingTable.short(String(repeating: "x", count: 80)).count == 70)
  }

  @Test func aFixtureProcessGetsAHomeOfItsOwn() {
    let home = URL(fileURLWithPath: "/tmp/fixture-home")
    let environment = CPUSamplingRun.environment(home: home)
    #expect(environment["HOME"] == "/tmp/fixture-home")
    #expect(environment["CFFIXED_USER_HOME"] == "/tmp/fixture-home")
    #expect(environment["XDG_CONFIG_HOME"] == "/tmp/fixture-home/.config")
    #expect(environment["XDG_STATE_HOME"] == "/tmp/fixture-home/.local/state")
    #expect(environment["XDG_CACHE_HOME"] == "/tmp/fixture-home/.cache")
  }
}

/// The sampling run itself, on the host and only when asked: `scripts/cpu-variants` (or
/// anyone) writes `tmp/cpu-variants/request`, and this takes it away as it starts, so the
/// regression run, which finds no request, samples nothing.
///
/// It is here because the host is reached through the `swift-test` tool: the sandbox can
/// neither start a windowed process nor run `sample`. The fixture's window takes the front
/// while each case runs.
@Suite(
  .serialized, .outsideWindows,
  .enabled(if: outsideTestsEnabled, "starts the sampling build; run via swift-test-outside"))
struct OutsideCPUVariantSamplingTests {
  @Test func samplesTheRequestedCases() throws {
    guard let text = CPUSamplingRun.takeRequest() else { return }
    let request = CPUSamplingRequest(text)
    // A request with a word that means nothing runs nothing: a typo must not cost a run.
    try #require(request.unknown.isEmpty, "not understood: \(request.unknown)")
    guard !screenIsLocked else { throw CPUSamplingRun.Failure.screenLocked }
    let done = try CPUSamplingRun().run(request)
    print(done.table)
    #expect(done.unrun.isEmpty, "out of time, ask again for: \(done.unrun.map(\.name))")
    for sampled in request.cases where !done.unrun.contains(sampled) {
      let row = try #require(CPUSamplingRun.row(named: sampled.name))
      #expect(row.problem.isEmpty, "\(sampled.name): \(row.problem)")
      #expect(row.result != nil, "\(sampled.name): no result")
    }
    for row in CPUSamplingTable.checked(request.cases.compactMap { CPUSamplingRun.row(named: $0.name) })
    where row.sampled.set == "control" {
      #expect(row.movesReachedTheViews != false, "\(row.sampled.name): \(CPUSamplingTable.movesMissed)")
    }
  }
}
