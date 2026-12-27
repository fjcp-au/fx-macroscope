import AppKit
import Darwin
import MacsEditor
import MacsModel
import MacsTerminal
import MicroProtocol

/// The sampling fixture (round 7 of the CPU item, 21 Nov): the app started with
/// `-CPUFixtureRows N` is not the app. It makes no `WindowManager`, opens no macrospace,
/// starts no harness and resumes no agent: it shows one window holding one transcript pane
/// of `N` made-up rows in the app's own `PaneDeck`, moves the pointer over it, streams a
/// reply into it and scrolls it by itself, measures what each cost, writes that down and
/// waits to be ended.
///
/// So a variant (`CPUVariants`) is measured with nobody at the Mac, and with no state of
/// the installed app in reach: nothing here reads or writes the app's config, state or
/// cache, and the runner (`scripts/cpu-variants`) gives the process a home of its own for
/// whatever AppKit itself keeps.
///
/// Arguments, each `-Key value`:
/// - `CPUFixtureRows`: the transcript's rows; the fixture runs only when this is set
/// - `CPUFixtureOut`: a directory for `ready.json` and `result.json` (else standard output)
/// - `CPUFixtureSeconds`: how long each of the mouse, stream and scroll phases lasts
///   (default 12)
/// - `CPUFixtureEvents`: `app` (default: events made and delivered inside the process, which
///   needs no permission and leaves the real pointer alone) or `cg` (real `CGEvent`s posted to
///   the session, which moves the real pointer and needs the Accessibility permission)
/// - `CPUFixtureBackground YES`: do not take the front (the pointer's cost is then not the
///   app's: its tracking areas are active in the key window only)
struct CPUFixture: Equatable, Sendable {
  enum Events: String, Codable, Sendable {
    case app
    case cg
  }

  static let rowsKey = "CPUFixtureRows"
  static let outKey = "CPUFixtureOut"
  static let secondsKey = "CPUFixtureSeconds"
  static let eventsKey = "CPUFixtureEvents"
  static let backgroundKey = "CPUFixtureBackground"

  static let rowsRange = 1...2000
  static let secondsRange = 1...120
  /// The idle stretch measured before the phases.
  static let idleSeconds = 2.0
  /// Between the phases, and after the last: a scroll's momentum ends, the hover settles.
  static let gapSeconds = 1.0

  var rows: Int
  var out: URL?
  var seconds = 12
  var events = Events.app
  var takesFront = true

  /// The fixture this launch's arguments ask for, or nil: the app starts as itself.
  static var launch: CPUFixture? {
    CPUFixture(arguments: UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain))
  }

  /// From the launch arguments alone (`UserDefaults.argumentDomain`, where every value is
  /// text), never the saved defaults: a `defaults write` must not be able to turn the
  /// installed app into the fixture.
  init?(arguments: [String: Any]) {
    func text(_ key: String) -> String? { arguments[key] as? String }
    guard let rows = text(Self.rowsKey).flatMap(Int.init), Self.rowsRange.contains(rows)
    else { return nil }
    self.rows = rows
    if let path = text(Self.outKey), !path.isEmpty {
      out = URL(fileURLWithPath: path, isDirectory: true)
    }
    if let seconds = text(Self.secondsKey).flatMap(Int.init), Self.secondsRange.contains(seconds) {
      self.seconds = seconds
    }
    if let events = text(Self.eventsKey).flatMap(Events.init(rawValue:)) { self.events = events }
    takesFront = text(Self.backgroundKey)?.uppercased() != "YES"
  }

  /// When the phases start, written once the window has settled: the runner starts its
  /// `sample` by these. Times are seconds since 1970.
  struct Ready: Codable, Equatable, Sendable {
    struct Start: Codable, Equatable, Sendable {
      var name: String
      var at: Double
    }

    var pid: Int32
    /// The phases to sample, in order.
    var phases: [Start]
    var doneAt: Double
    var phaseSeconds: Int
  }

  /// One measured stretch: the process's CPU time over it and the main thread's, and how
  /// the transcript's clip view moved in it (times, and points in all): the evidence that a
  /// scroll scrolled and that a streaming reply was followed.
  struct Phase: Codable, Equatable, Sendable {
    var name: String
    var seconds: Double
    var processCPU: Double
    var mainCPU: Double
    var clipSteps = 0
    var clipTravel = 0.0

    /// Mean CPU over the stretch, as a share of one core.
    var processPercent: Double { seconds > 0 ? 100 * processCPU / seconds : 0 }
    var mainPercent: Double { seconds > 0 ? 100 * mainCPU / seconds : 0 }
  }

  /// What a run measured, and the evidence that the events did something.
  struct Result: Codable, Equatable, Sendable {
    var flags: [String]
    var rows: Int
    var entries: Int
    /// The events as delivered: `cg` falls back to `app` without the permission.
    var events: Events
    var eventsNote: String
    var windowWasKey: Bool
    /// Whether the window was key when the moves began, after the fixture made it so; a
    /// window that is not gets no hit testing from them, and the mouse phase has failed.
    /// Nil from a build before this was asked.
    var keyAtMoves: Bool?
    var windowWasVisible: Bool
    var screenWasLocked: Bool
    var phases: [Phase]
    var movesPosted: Int
    /// Mouse moves that came off the app's event queue (before any round 7 gate).
    var movesArrived: Int
    var scrollEvents: Int
    /// Scroll events that came off the app's event queue: the ones that went through the
    /// window's dispatch, as a real one does.
    var scrollArrived = 0
    /// False when a scroll event could not be given to the window and went straight to the
    /// scroll view: the scroll's hit testing is then not the real cost.
    var scrollThroughWindow = true
    /// How the scroll events were made so that the window took them (`window`: the event
    /// made from a CGEvent named the window; `moveMade`: made from a move event of the
    /// window, retyped), or `direct` when neither did; and why the first try failed.
    var scrollRoute: String?
    /// Whether the real pointer was over the window at some point: it then sent moves of
    /// its own.
    var realPointerInside = false
    /// The pieces of the streamed reply.
    var streamDeltas: Int
    /// The build that ran: its configuration and the bundle's version.
    var build = ""
    var version = ""
    /// The list that drew the rows, found in the window, not taken from the flags:
    /// `static`, or `current` for anything else (an older build's AppKit or SwiftUI list,
    /// both deleted in macs-5, report `appkit` and `current`). Nil from a build older than
    /// the AppKit list.
    var list: String?

    func phase(_ name: String) -> Phase? { phases.first { $0.name == name } }
  }

  /// The made-up transcript's messages, in order: answers with links, lists, code blocks and
  /// tables, and tool calls (the disclosure rows), until a pane holds `rows` entries.
  static func messages(at index: Int) -> [MicaMessage] {
    let call = "call-\(index)"
    switch index % 6 {
    case 0:
      return [
        .answer(
          text: """
            Reply \(index): a paragraph with `inline code`, **bold** words and a link to \
            [the docs](https://example.com/docs/\(index)), then `Sources/App/main.swift`.

            - one point, with [another link](https://example.com/a/\(index))
            - another point

            A closing line.
            """)
      ]
    case 1:
      return [
        .toolBanner(
          name: "READ FILE", args: "Sources/file\(index).swift", attention: .plain, call: call),
        .toolResult(tool: "read-file", ok: true, summary: "42 lines", call: call),
      ]
    case 2:
      return [
        .toolBanner(
          name: "RUN SHELL", args: "swift build --build-tests", attention: .plain, call: call),
        .toolOutput(call: call, stream: .stdout, text: "Building for debugging...\nBuild complete!\n"),
        .toolResult(tool: "run-shell", ok: true, summary: "exit code 0", call: call),
      ]
    case 3:
      return [
        .answer(
          text: """
            The change, in `Views/Row\(index).swift`:

            ```swift
            struct Row\(index): View {
              let title: String
              @State private var hovering = false

              var body: some View {
                Text(title)
                  .underline(hovering)
                  .onHover { hovering = $0 }
              }
            }
            ```

            It compiles.
            """)
      ]
    case 4:
      return [
        .toolBanner(
          name: "EDIT FILE", args: "docs/notes\(index).md", attention: .plain, call: call),
        .toolResult(tool: "edit-file", ok: false, summary: "old_string not found", call: call),
      ]
    default:
      return [
        .answer(
          text: """
            | Variant | Hit test | Scroll |
            |---------|----------|--------|
            | shipped | 1.1 ms   | 3.7 ms |
            | plain   | 1.0 ms   | 2.2 ms |

            See [the report](https://example.com/report/\(index)).
            """)
      ]
    }
  }

  /// Sixtieths of a second between two pieces of the streamed reply: twenty a second.
  static let streamEvery = 3

  /// Piece `index` of the streamed reply: a few words, a paragraph ending now and then.
  static func streamDelta(at index: Int) -> String {
    let words = "piece \(index) follows the last one and "
    return index % 25 == 24 ? words + "ends the paragraph.\n\n" : words
  }

  /// One scroll event of the fixture's gesture: a two-finger drag, its release, and the
  /// momentum after it. `tick` counts sixtieths of a second through a gesture.
  struct Wheel: Equatable, Sendable {
    var dy: Int32
    /// The gesture's phase (began 1, changed 2, ended 4), 0 in the momentum.
    var phase: Int64
    /// The momentum's phase (begin 1, continue 2, end 3), 0 in the gesture.
    var momentum: Int64

    static let dragTicks = 30
    static let momentumTicks = 28
    /// A gesture and the rest after it.
    static let cycleTicks = 75

    /// The event for `tick` of a gesture, or nil in the rest after it. `up` moves toward
    /// the transcript's top.
    static func at(tick: Int, up: Bool) -> Wheel? {
      let sign: Int32 = up ? 1 : -1
      let momentumStart = dragTicks + 1
      let momentumEnd = momentumStart + momentumTicks + 1
      switch tick {
      case 0: return Wheel(dy: 0, phase: 1, momentum: 0)
      case 1..<dragTicks: return Wheel(dy: 12 * sign, phase: 2, momentum: 0)
      case dragTicks: return Wheel(dy: 0, phase: 4, momentum: 0)
      case momentumStart: return Wheel(dy: 10 * sign, phase: 0, momentum: 1)
      case (momentumStart + 1)..<momentumEnd:
        let fade = pow(0.9, Double(tick - momentumStart))
        return Wheel(dy: Int32((10 * fade).rounded()) * sign, phase: 0, momentum: 2)
      case momentumEnd: return Wheel(dy: 0, phase: 0, momentum: 3)
      default: return nil
      }
    }

    /// Whether gesture number `cycle` goes up: two up, two down, from the transcript's end.
    static func goesUp(cycle: Int) -> Bool { cycle % 4 < 2 }
  }

  /// Where the pointer is `time` seconds into the mouse phase: a fixed path inside `rect`.
  static func pointerPlace(at time: Double, in rect: CGRect) -> CGPoint {
    let area = rect.insetBy(dx: min(40, rect.width / 4), dy: min(40, rect.height / 4))
    return CGPoint(
      x: area.midX + area.width / 2 * sin(2 * .pi * 0.31 * time),
      y: area.midY + area.height / 2 * sin(2 * .pi * 0.47 * time))
  }
}

/// The debug build's own identity (`scripts/make-app debug`): a bundle of its own name and
/// identifier, registered for nothing, so Launch Services, the notifications and the saved
/// defaults never take it for the installed app (21 Nov: a debug copy under the app's
/// identifier was relaunched by notification clicks, and ran a second harness on the real
/// macrospaces). It runs only as the fixture: started any other way, it says so and exits
/// (`FXMacroscopeMain.main`), so nothing can bring it up as a second app.
enum DevBuild {
  static let bundleID = "au.fjcp.fx-macroscope.dev"

  static func isDev(bundleID: String?) -> Bool { bundleID == Self.bundleID }

  static var isRunning: Bool { isDev(bundleID: Bundle.main.bundleIdentifier) }
}

/// A channel that starts nothing and says nothing: the fixture's pane has no MICA.
private final class FixtureChannel: MicaChannel {
  func start(_ deliver: @escaping @MainActor (MicaChannelEvent) -> Void) throws {}
  func send(_ input: MicaInput) {}
  func end() {}
  var processID: pid_t? { nil }
}

/// The fixture as an application: its window, and the run.
@MainActor
final class CPUFixtureApp: NSObject, NSApplicationDelegate {
  private static var kept: CPUFixtureApp?

  private let fixture: CPUFixture
  private var window: NSWindow?
  private var pane: ProtocolPane?
  private var arrivals: Any?
  private var movesArrived = 0
  private var movesPosted = 0
  private var scrollEvents = 0
  private var scrollArrived = 0
  private var scrollDirect = 0
  private var scrollRoute: String?
  private var keyAtMoves: Bool?
  private var realPointerInside = false
  /// The last place a move was posted to, in the window's coordinates.
  private var lastPlace: NSPoint?
  private var streamDeltas = 0
  private var streamed = ""
  private var clipSteps = 0
  private var clipTravel = 0.0
  private var lastOrigin: CGFloat?
  private var events = CPUFixture.Events.app
  private var eventsNote = ""

  init(_ fixture: CPUFixture) {
    self.fixture = fixture
  }

  /// Runs the fixture in place of the app; never returns.
  static func run(_ fixture: CPUFixture) -> Never {
    let app = NSApplication.shared
    let delegate = CPUFixtureApp(fixture)
    kept = delegate
    app.delegate = delegate
    app.run()
    exit(0)
  }

  func applicationDidFinishLaunching(_ notification: Notification) {
    AppAppearance.apply(to: NSApp)
    EditorAppearance.resolve = AppAppearance.resolved
    NSWindow.allowsAutomaticWindowTabbing = false
    NSApp.setActivationPolicy(.regular)
    // Before the round 7 gate's own monitor, so it counts what came off the queue.
    arrivals = NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved, .scrollWheel]) {
      [weak self] event in
      if event.type == .mouseMoved {
        self?.movesArrived += 1
      } else {
        self?.scrollArrived += 1
      }
      return event
    }
    MouseMoveCap.shared.install(.launch)

    let pane = PaneFactory.transcriptPane()
    pane.agentChannel = { FixtureChannel() }
    pane.start(LaunchCommand(executable: "/usr/bin/true", arguments: [], environment: [:]))
    pane.receive(.output(.message(.title(activity: .working))))
    var index = 0
    while pane.transcript.entries.count < fixture.rows, index < fixture.rows * 4 {
      for message in CPUFixture.messages(at: index) { pane.receive(.output(.message(message))) }
      index += 1
    }
    // At rest: nothing animates, so the CPU measured is the events' alone.
    pane.receive(.output(.message(.title(activity: .idle))))
    self.pane = pane

    let window = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: 1000, height: 640),
      styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.isRestorable = false
    window.title = "FXMacroscope CPU fixture"
    // The deck itself, with no SwiftUI hosting view around it.
    let deck = PaneDeck()
    deck.show(pane, among: [pane])
    window.contentView = deck
    window.center()
    self.window = window
    if fixture.takesFront {
      window.makeKeyAndOrderFront(nil)
      NSApp.activate()
    } else {
      window.orderFront(nil)
    }
    Task { await self.measure() }
  }

  func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

  // MARK: The run

  private func scrollView(in view: NSView) -> NSScrollView? {
    if let scroll = view as? NSScrollView { return scroll }
    return view.subviews.lazy.compactMap { self.scrollView(in: $0) }.first
  }

  /// Which list drew the rows, by the transcript scroll view's document.
  static func listName(of document: NSView?) -> String {
    switch document {
    case is StaticTranscriptDocument: "static"
    default: "current"
    }
  }

  /// The transcript's scroll view, once its rows are laid out (taller than the window), or
  /// whatever there is after a bounded wait.
  private func settledScrollView() async -> NSScrollView? {
    var found: NSScrollView?
    for _ in 0..<200 {
      try? await Task.sleep(for: .milliseconds(100))
      guard let root = window?.contentView, let scroll = scrollView(in: root) else { continue }
      found = scroll
      if (scroll.documentView?.frame.height ?? 0) > scroll.frame.height { break }
    }
    try? await Task.sleep(for: .seconds(2))
    return found
  }

  private func measure() async {
    guard let window, let pane else { exit(2) }
    let scroll = await settledScrollView()
    if let clip = scroll?.contentView {
      clip.postsBoundsChangedNotifications = true
      lastOrigin = clip.bounds.origin.y
      NotificationCenter.default.addObserver(
        self, selector: #selector(clipMoved(_:)), name: NSView.boundsDidChangeNotification,
        object: clip)
    }
    chooseEvents()
    if events == .app {
      // The pointer is where the fixture last put it, not where the human's is: what a scroll
      // coming to rest finds under it must not depend on the real one.
      PointerRest.locate = { [weak self] in $0.isKeyWindow ? self?.lastPlace : nil }
    }

    let phase = Double(fixture.seconds)
    let step = phase + CPUFixture.gapSeconds
    let mouseAt = Date().timeIntervalSince1970 + CPUFixture.idleSeconds
    let ready = CPUFixture.Ready(
      pid: getpid(),
      phases: [
        .init(name: "mouse", at: mouseAt), .init(name: "stream", at: mouseAt + step),
        .init(name: "scroll", at: mouseAt + 2 * step),
      ], doneAt: mouseAt + 3 * step, phaseSeconds: fixture.seconds)
    write(ready, as: "ready.json")

    var phases: [CPUFixture.Phase] = []
    phases.append(await timed("idle", seconds: CPUFixture.idleSeconds) { _, _ in })
    // The window must be key for the moves to be hit tested (21 Nov: a control whose
    // window was not had no hit testing at all). Made so now, and checked.
    if fixture.takesFront {
      NSApp.activate()
      window.makeKeyAndOrderFront(nil)
      for _ in 0..<30 where !window.isKeyWindow {
        try? await Task.sleep(for: .milliseconds(100))
      }
    }
    keyAtMoves = window.isKeyWindow
    // Where the pointer goes: over the transcript, in the window's coordinates.
    let area =
      scroll.map { $0.convert($0.bounds, to: nil) }
      ?? window.contentLayoutRect.insetBy(dx: 100, dy: 100)
    phases.append(
      await timed("mouse", seconds: phase) { _, time in
        self.move(to: CPUFixture.pointerPlace(at: time, in: area), in: window)
      })
    // Parked where the scroll's events will be, for the rest of the run.
    let middle = CGPoint(x: area.midX, y: area.midY)
    move(to: middle, in: window)
    try? await Task.sleep(for: .seconds(CPUFixture.gapSeconds))
    // A reply growing at the transcript's end, which the view follows: before the scroll,
    // while the view is still at the end.
    pane.receive(.output(.message(.title(activity: .working))))
    phases.append(
      await timed("stream", seconds: phase) { tick, _ in
        guard tick % CPUFixture.streamEvery == 0 else { return }
        let delta = CPUFixture.streamDelta(at: self.streamDeltas)
        self.streamDeltas += 1
        self.streamed += delta
        pane.receive(.output(.message(.answerDelta(text: delta))))
      })
    pane.receive(.output(.message(.answer(text: streamed))))
    pane.receive(.output(.message(.title(activity: .idle))))
    try? await Task.sleep(for: .seconds(CPUFixture.gapSeconds))
    phases.append(
      await timed("scroll", seconds: phase) { tick, _ in
        let cycle = tick / CPUFixture.Wheel.cycleTicks
        guard
          let wheel = CPUFixture.Wheel.at(
            tick: tick % CPUFixture.Wheel.cycleTicks, up: CPUFixture.Wheel.goesUp(cycle: cycle))
        else { return }
        self.wheel(wheel, on: scroll, at: middle, in: window)
      })
    try? await Task.sleep(for: .seconds(CPUFixture.gapSeconds))

    notePointer(in: window)
    let session = CGSessionCopyCurrentDictionary() as? [String: Any]
    #if DEBUG
      let build = "debug"
    #else
      let build = "release"
    #endif
    let info = Bundle.main.infoDictionary
    let result = CPUFixture.Result(
      flags: CPUVariants.launch.summary, rows: fixture.rows,
      entries: pane.transcript.entries.count, events: events, eventsNote: eventsNote,
      windowWasKey: window.isKeyWindow, keyAtMoves: keyAtMoves,
      windowWasVisible: window.occlusionState.contains(.visible),
      screenWasLocked: session?["CGSSessionScreenIsLocked"] as? Bool ?? false,
      phases: phases, movesPosted: movesPosted, movesArrived: movesArrived,
      scrollEvents: scrollEvents, scrollArrived: scrollArrived,
      scrollThroughWindow: scrollDirect == 0, scrollRoute: scrollRoute,
      realPointerInside: realPointerInside,
      streamDeltas: streamDeltas, build: build,
      version: [info?["CFBundleShortVersionString"], info?["CFBundleVersion"]]
        .compactMap { $0 as? String }.joined(separator: " build "),
      list: Self.listName(of: scroll?.documentView))
    write(result, as: "result.json")

    // The runner ends the process by its pid; this is for a run nobody ends.
    try? await Task.sleep(for: .seconds(30))
    exit(0)
  }

  private func notePointer(in window: NSWindow) {
    if window.frame.contains(NSEvent.mouseLocation) { realPointerInside = true }
  }

  @objc private func clipMoved(_ note: Notification) {
    guard let clip = note.object as? NSClipView else { return }
    let origin = clip.bounds.origin.y
    if let lastOrigin, origin != lastOrigin {
      clipSteps += 1
      clipTravel += abs(origin - lastOrigin)
    }
    lastOrigin = origin
  }

  /// Real events only with the permission to post them; else the app's own, saying so.
  private func chooseEvents() {
    events = fixture.events
    guard fixture.events == .cg else { return }
    if !CGPreflightPostEventAccess() {
      events = .app
      eventsNote = "cg asked for, but this process may not post events (Accessibility): app used"
    } else if !fixture.takesFront {
      events = .app
      eventsNote = "cg asked for, but the window is not in front: app used"
    }
  }

  /// Runs `step` sixty times a second for `seconds`, and returns the CPU that went by.
  private func timed(
    _ name: String, seconds: Double, step: @MainActor (_ tick: Int, _ time: Double) -> Void
  ) async -> CPUFixture.Phase {
    let clock = ContinuousClock()
    let start = clock.now
    let process = Self.processCPU()
    let main = Self.mainThreadCPU()
    let (steps, travel) = (clipSteps, clipTravel)
    if let window { notePointer(in: window) }
    var tick = 0
    while true {
      let elapsed = clock.now - start
      let time = Double(elapsed.components.seconds) + Double(elapsed.components.attoseconds) / 1e18
      if time >= seconds { break }
      step(tick, time)
      tick += 1
      try? await clock.sleep(until: start + .milliseconds(tick * 1000 / 60))
    }
    let elapsed = clock.now - start
    return CPUFixture.Phase(
      name: name,
      seconds: Double(elapsed.components.seconds) + Double(elapsed.components.attoseconds) / 1e18,
      processCPU: Self.processCPU() - process, mainCPU: Self.mainThreadCPU() - main,
      clipSteps: clipSteps - steps, clipTravel: clipTravel - travel)
  }

  /// `point`, in the window's coordinates, as the display's (origin top left).
  private func displayPlace(of point: CGPoint, in window: NSWindow) -> CGPoint {
    let onScreen = window.convertPoint(toScreen: point)
    let height = NSScreen.screens.first?.frame.height ?? 0
    return CGPoint(x: onScreen.x, y: height - onScreen.y)
  }

  private func move(to point: CGPoint, in window: NSWindow) {
    movesPosted += 1
    lastPlace = point
    switch events {
    case .cg:
      CGEvent(
        mouseEventSource: nil, mouseType: .mouseMoved,
        mouseCursorPosition: displayPlace(of: point, in: window), mouseButton: .left)?
        .post(tap: .cghidEventTap)
    case .app:
      guard
        let event = NSEvent.mouseEvent(
          with: .mouseMoved, location: point, modifierFlags: [],
          timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
          context: nil, eventNumber: movesPosted, clickCount: 0, pressure: 0)
      else { return }
      NSApp.postEvent(event, atStart: false)
    }
  }

  private func wheel(
    _ wheel: CPUFixture.Wheel, on scroll: NSScrollView?, at point: CGPoint, in window: NSWindow
  ) {
    guard
      let event = CGEvent(
        scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: wheel.dy, wheel2: 0,
        wheel3: 0)
    else { return }
    event.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
    event.setIntegerValueField(.scrollWheelEventScrollPhase, value: wheel.phase)
    event.setIntegerValueField(.scrollWheelEventMomentumPhase, value: wheel.momentum)
    event.setDoubleValueField(.scrollWheelEventPointDeltaAxis1, value: Double(wheel.dy))
    scrollEvents += 1
    event.location = displayPlace(of: point, in: window)
    switch events {
    case .cg:
      event.post(tap: .cghidEventTap)
    case .app:
      // Through the app's queue and the window's dispatch, as a real one goes (the monitors,
      // the hit test for the view under the pointer, the deck's overrides): the event names
      // its window and its place. If AppKit does not make it so, it goes straight to the
      // scroll view, the way the scroll tests drive one, and the result says so.
      let number = Int64(window.windowNumber)
      event.setIntegerValueField(.mouseEventWindowUnderMousePointer, value: number)
      event.setIntegerValueField(
        .mouseEventWindowUnderMousePointerThatCanHandleThisEvent, value: number)
      // 21 Nov: none of the first way's events named the window (0 of 686 came off the
      // queue). The second: a move event of the window (which has its window and place
      // from AppKit), retyped as this wheel event.
      let tries: [(String, () -> NSEvent?)] = [
        ("window", { NSEvent(cgEvent: event) }),
        ("moveMade", { self.retyped(wheel, at: point, in: window) }),
      ]
      var failures: [String] = []
      var fallback: NSEvent?
      for (route, make) in tries {
        guard let made = make() else {
          failures.append("\(route): no event")
          continue
        }
        if fallback == nil { fallback = made }
        if let why = misfit(made, at: point, in: window, dy: wheel.dy) {
          failures.append("\(route): \(why)")
          continue
        }
        if scrollRoute == nil { scrollRoute = route + note(failures) }
        NSApp.postEvent(made, atStart: false)
        return
      }
      if scrollRoute == nil { scrollRoute = "direct" + note(failures) }
      scrollDirect += 1
      if let fallback { scroll?.scrollWheel(with: fallback) }
    }
  }

  private func note(_ failures: [String]) -> String {
    failures.isEmpty ? "" : " (" + failures.joined(separator: "; ") + ")"
  }

  /// Why `made` would not reach the window as a real wheel event at `point`, or nil.
  private func misfit(_ made: NSEvent, at point: CGPoint, in window: NSWindow, dy: Int32) -> String? {
    guard made.type == .scrollWheel else { return "type \(made.type.rawValue)" }
    guard made.window === window else {
      return made.window == nil ? "no window" : "another window"
    }
    let place = made.locationInWindow
    guard abs(place.x - point.x) < 2, abs(place.y - point.y) < 2 else {
      return "at \(Int(place.x)),\(Int(place.y)) not \(Int(point.x)),\(Int(point.y))"
    }
    if dy != 0, made.scrollingDeltaY == 0 { return "no delta" }
    return nil
  }

  /// A wheel event made from a move event of the window: AppKit fills in the window and
  /// the place for a move it makes itself, and the CGEvent under it keeps them when its
  /// type and wheel fields are changed.
  private func retyped(_ wheel: CPUFixture.Wheel, at point: CGPoint, in window: NSWindow) -> NSEvent? {
    guard
      let move = NSEvent.mouseEvent(
        with: .mouseMoved, location: point, modifierFlags: [],
        timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
        context: nil, eventNumber: 0, clickCount: 0, pressure: 0),
      let event = move.cgEvent?.copy()
    else { return nil }
    event.type = .scrollWheel
    event.setIntegerValueField(.scrollWheelEventDeltaAxis1, value: Int64(wheel.dy))
    event.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
    event.setIntegerValueField(.scrollWheelEventScrollPhase, value: wheel.phase)
    event.setIntegerValueField(.scrollWheelEventMomentumPhase, value: wheel.momentum)
    event.setDoubleValueField(.scrollWheelEventPointDeltaAxis1, value: Double(wheel.dy))
    event.setDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1, value: Double(wheel.dy))
    return NSEvent(cgEvent: event)
  }

  private func write<Value: Encodable>(_ value: Value, as name: String) {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    guard let data = try? encoder.encode(value) else { return }
    guard let out = fixture.out else {
      FileHandle.standardOutput.write(data + Data("\n".utf8))
      return
    }
    try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
    try? data.write(to: out.appendingPathComponent(name), options: .atomic)
  }

  /// The process's CPU time so far (user and system, every thread), in seconds.
  private static func processCPU() -> Double { ProcessCPUTime.process() }

  /// The main thread's CPU time so far, in seconds; called on it.
  private static func mainThreadCPU() -> Double { ProcessCPUTime.mainThread() }
}
