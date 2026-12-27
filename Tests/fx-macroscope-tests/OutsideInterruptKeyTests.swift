import AppKit
import MacroHarness
import MicroProtocol
import SwiftUI
import Testing
import MacsTestSupport

@testable import fx_macroscope
import MacsModel
@testable import MacsTerminal

/// The interrupt keys in a real window (fx-agents-arch backlog
/// `20261107055449-interrupt-key-not-working`): ⌘. while MICA works, with the composer
/// focused or not, reaches the pane as an interrupt, and ⌘. at an approval denies. Esc does
/// neither since 061834 (6 Dec): each Esc test presses Esc, sees nothing sent, then ⌘., so
/// a key that never arrived can't pass for an Esc that did nothing. Key events go through
/// `NSApplication.sendEvent`, as a keypress does (see `key`). Host-only: it needs a real
/// window.
@MainActor
@Suite(
  .serialized, .outsideWindows,
  .enabled(if: outsideTestsEnabled, "needs a real key NSWindow; run via swift-test-outside"))
struct OutsideInterruptKeyTests {
  /// A MICA that records what the pane sends it.
  final class RecordingChannel: MicaChannel {
    var sent: [MicaInput] = []
    var deliver: (@MainActor (MicaChannelEvent) -> Void)?
    func start(_ deliver: @escaping @MainActor (MicaChannelEvent) -> Void) throws {
      self.deliver = deliver
    }
    func send(_ input: MicaInput) { sent.append(input) }
    func end() {}
    var processID: pid_t? { nil }
  }

  /// A pane drawn by the app's own view, MICA mid-turn.
  private func workingPane() -> (ProtocolPane, RecordingChannel) {
    _ = NSApplication.shared
    NSApp.setActivationPolicy(.accessory)
    // The pane's own keys, with no menu bar: an app window test's bar, left behind, would
    // take ⌘. at its greyed Stop the Turn.
    NSApp.mainMenu = nil
    let channel = RecordingChannel()
    let pane = ProtocolPane { NSHostingView(rootView: AgentPaneBody(pane: $0)) }
    pane.agentChannel = { channel }
    pane.start(LaunchCommand(executable: "/usr/bin/true", arguments: [], environment: [:]))
    pane.receive(.output(.message(.title(activity: .working))))
    return (pane, channel)
  }

  private func keyWindow(_ content: NSView) async throws -> NSWindow {
    let window = QuietWindow(
      contentRect: NSRect(x: 100, y: 100, width: 600, height: 400),
      styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.contentView = content
    window.makeKeyAndOrderFront(nil)
    try await Task.sleep(for: .milliseconds(600))
    return window
  }

  /// A pane in a key window, MICA mid-turn.
  private func working() async throws -> (ProtocolPane, RecordingChannel, NSWindow) {
    let (pane, channel) = workingPane()
    return (pane, channel, try await keyWindow(pane.view))
  }

  /// The window's deck (`PaneDeck`), as the app has it: every session's pane in it,
  /// only the selected one shown. `hidden` working panes come first.
  private func deck(hidden: Int) async throws -> (
    shown: RecordingChannel, hidden: [RecordingChannel], panes: [ProtocolPane], NSWindow
  ) {
    let others = (0..<hidden).map { _ in workingPane() }
    let (pane, channel) = workingPane()
    let deck = PaneDeck()
    let panes = others.map(\.0) + [pane]
    deck.show(pane, among: panes)
    let window = try await keyWindow(deck)
    return (channel, others.map(\.1), panes, window)
  }

  /// A key down and up, as a keypress, through `NSApp.sendEvent`.
  ///
  /// A test process is never active, so `window` is never `NSApp.keyWindow`, and
  /// `sendEvent` gives it no key-equivalent pass (AppKit gives that to the key window):
  /// a ⌘ key went from the menu bar to the first responder's `keyDown`, and never reached
  /// a SwiftUI button's shortcut. Before 061834, ⌘. still got there as the composer's
  /// `cancelOperation`, offered to the window's buttons; since, Interrupt's and Deny's
  /// ⌘. is a shortcut alone (021401). So a ⌘ key down gets here the pass the key window
  /// would get: the menu bar first, as the app's does, then `window`; when neither takes
  /// it, `sendEvent` as before.
  private func key(
    _ characters: String, unmodified: String? = nil, code: UInt16,
    modifiers: NSEvent.ModifierFlags = [], in window: NSWindow
  ) async throws {
    try await makeKey(window)
    for type in [NSEvent.EventType.keyDown, .keyUp] {
      let event = NSEvent.keyEvent(
        with: type, location: .zero, modifierFlags: modifiers, timestamp: 0,
        windowNumber: window.windowNumber, context: nil, characters: characters,
        charactersIgnoringModifiers: unmodified ?? characters, isARepeat: false, keyCode: code)!
      if type == .keyDown, modifiers.contains(.command), NSApp.keyWindow !== window,
        NSApp.mainMenu?.performKeyEquivalent(with: event) == true
          || window.performKeyEquivalent(with: event)
      {
        continue
      }
      NSApp.sendEvent(event)
    }
    try await Task.sleep(for: .milliseconds(300))
  }

  private func commandPeriod(in window: NSWindow) async throws {
    try await key(".", code: 47, modifiers: .command, in: window)
  }

  /// Brings the window under test front (`.outsideWindows` keeps other suites' windows
  /// away while it's up).
  private func makeKey(_ window: NSWindow) async throws {
    window.makeKeyAndOrderFront(nil)
    try await Task.sleep(for: .milliseconds(100))
  }

  private func escape(in window: NSWindow) async throws {
    try await key("\u{1B}", code: 53, in: window)
  }

  private func focusedOnText(_ window: NSWindow) -> Bool {
    window.firstResponder is NSTextView
  }

  /// 061834: Esc in the composer interrupts nothing; ⌘. does.
  @Test func escWithTheComposerFocusedStopsNothing() async throws {
    let (pane, channel, window) = try await working()
    defer { window.close() }
    #expect(pane.transcript.isWorking)
    #expect(focusedOnText(window), "the composer has the keyboard")
    try await escape(in: window)
    #expect(channel.sent.isEmpty, "Esc is not Interrupt's")
    try await commandPeriod(in: window)
    #expect(channel.sent == [.interrupt])
  }

  @Test func escWithNothingFocusedStopsNothing() async throws {
    let (_, channel, window) = try await working()
    defer { window.close() }
    window.makeFirstResponder(nil)
    try await escape(in: window)
    #expect(channel.sent.isEmpty, "Esc is not Interrupt's")
    window.makeFirstResponder(nil)
    try await commandPeriod(in: window)
    #expect(channel.sent == [.interrupt])
  }

  @Test func commandPeriodInterrupts() async throws {
    let (_, channel, window) = try await working()
    defer { window.close() }
    try await commandPeriod(in: window)
    #expect(channel.sent == [.interrupt])
  }

  /// 061834: Esc at an approval denies nothing; ⌘. denies.
  @Test func escAtAnApprovalDeniesNothing() async throws {
    let (pane, channel, window) = try await working()
    defer { window.close() }
    pane.receive(.output(.message(.approve(command: "git push", detail: ""))))
    try await Task.sleep(for: .milliseconds(300))
    try await escape(in: window)
    #expect(channel.sent.isEmpty, "Esc is not Deny's")
    try await commandPeriod(in: window)
    #expect(channel.sent == [.decision("n")])
  }

  // MARK: The deck: other sessions' panes, hidden

  /// 061834: Esc stops no session, shown or hidden; ⌘. stops the shown one alone.
  @Test func escStopsNoSessionAndCommandPeriodOnlyTheShownOne() async throws {
    let (shown, hidden, _, window) = try await deck(hidden: 2)
    defer { window.close() }
    try await escape(in: window)
    #expect(shown.sent.isEmpty, "Esc is not Interrupt's")
    #expect(hidden.map(\.sent.isEmpty) == [true, true])
    try await commandPeriod(in: window)
    #expect(shown.sent == [.interrupt], "the session on screen stops")
    #expect(hidden.map(\.sent.isEmpty) == [true, true], "the hidden ones go on")
  }

  @Test func noKeyDeniesAHiddenSessionsApproval() async throws {
    let (shown, hidden, panes, window) = try await deck(hidden: 1)
    defer { window.close() }
    panes[0].receive(.output(.message(.approve(command: "git push", detail: ""))))
    try await Task.sleep(for: .milliseconds(300))
    try await escape(in: window)
    #expect(hidden[0].sent.isEmpty, "Esc leaves the hidden approval open")
    #expect(shown.sent.isEmpty, "Esc is not Interrupt's")
    try await commandPeriod(in: window)
    #expect(hidden[0].sent.isEmpty, "⌘. leaves the hidden approval open")
    #expect(shown.sent == [.interrupt])
  }

  @Test func commandPeriodStopsTheShownSession() async throws {
    let (shown, hidden, _, window) = try await deck(hidden: 1)
    defer { window.close() }
    try await commandPeriod(in: window)
    #expect(shown.sent == [.interrupt])
    #expect(hidden[0].sent.isEmpty)
  }

  // MARK: A `$` line

  /// A pane whose `$` line runs (a stand-in run), drawn by the app's own view.
  private func runningLine() async throws -> (FakeShellEscapes.Run, RecordingChannel, NSWindow) {
    _ = NSApplication.shared
    NSApp.setActivationPolicy(.accessory)
    NSApp.mainMenu = nil  // the pane's own keys, as in `workingPane`
    let channel = RecordingChannel()
    let runs = FakeShellEscapes()
    let pane = ProtocolPane { NSHostingView(rootView: AgentPaneBody(pane: $0)) }
    pane.agentChannel = { channel }
    pane.startEscape = runs.start
    pane.start(LaunchCommand(executable: "/usr/bin/true", arguments: [], environment: [:]))
    pane.launchCommand = LaunchCommand.microAgent(
      in: URL(fileURLWithPath: "/tmp/macs-keys"), inheriting: ["PATH": "/usr/bin:/bin"])
    pane.receive(.output(.message(.title(activity: .idle))))
    pane.receive(
      .output(.message(.testPrompt())))
    pane.receive(.output(.message(.shell(command: "sleep 30", shared: false, cwd: "."))))
    let run = try #require(runs.started.first)
    #expect(pane.transcript.isWorking, "Stop shows while the line runs")
    return (run, channel, try await keyWindow(pane.view))
  }

  /// 061834: Esc leaves a running line running; ⌘. stops it.
  @Test func escLeavesARunningLineRunning() async throws {
    let (run, channel, window) = try await runningLine()
    defer { window.close() }
    try await escape(in: window)
    #expect(!run.interrupted, "Esc is not Interrupt's")
    try await commandPeriod(in: window)
    #expect(run.interrupted)
    #expect(channel.sent.isEmpty, "the line is MACS's to stop; MICA waits for its answer")
  }

  @Test func commandPeriodStopsARunningLine() async throws {
    let (run, _, window) = try await runningLine()
    defer { window.close() }
    try await commandPeriod(in: window)
    #expect(run.interrupted)
  }

  // MARK: The app's own window: spawned, its menu bar, the harness

  typealias FakeConnection = WindowHarnessTests.FakeConnection

  /// Stands in for Agent › Stop Now's action, so a key the menu bar takes is counted
  /// rather than putting the real stop question up as a modal (which would hang the run).
  final class StopRecorder: NSObject {
    var stops = 0
    @objc func stop(_ sender: Any?) { stops += 1 }
  }

  @MainActor struct AppWindow {
    let interrupts: () -> [String]
    let stops: () -> Int
    let window: NSWindow
    let model: AppModel
    let keep: [AnyObject]
    let watchdog: DispatchWorkItem

    func close() {
      watchdog.cancel()
      window.close()
      // Its menu bar goes with it: its owners are let go, and its greyed items would take
      // keys meant for a later test.
      NSApp.mainMenu = nil
    }
  }

  /// The app as it runs: a window from `spawnWindow` (split view, toolbar, the deck),
  /// the real menu bar, and an agent session through the window's harness (over a fake
  /// connection), MICA mid-turn and its row selected. The window stands in as the key
  /// window the menus see (`currentKeyWindow`), which a test process never has (021401).
  private func appWindow() async throws -> AppWindow {
    let watchdog = Self.armWatchdog()
    _ = NSApplication.shared
    NSApp.setActivationPolicy(.accessory)
    let manager = WindowManager(
      notifier: nil, factory: PaneFactory(), hosts: HostStore(fileURL: nil))
    manager.validate = { .success($0) }
    manager.installRealSpawn()
    manager.makeQuiet()
    let file = FileMenuOwner(manager: manager)
    let agent = AgentMenuOwner(manager: manager)
    MainMenu.install(MainMenu.build(file: file.menu, agent: agent.menu), in: NSApp)
    let recorder = StopRecorder()
    let stop = try #require(agent.menu.item(withTitle: "Stop Now"))
    stop.target = recorder
    stop.action = #selector(StopRecorder.stop(_:))
    let entry = try #require(manager.newWindow())
    let window = try #require(entry.window)
    let model = entry.model
    final class Box { var connection: FakeConnection? }
    let box = Box()
    model.makeHarness = { root in
      WindowHarness(root: root) { _, deliver in
        let connection = FakeConnection(deliver: deliver)
        box.connection = connection
        return connection
      }
    }
    model.openTestMacrospace("/tmp/macs-keys", microspaces: ["/tmp/macs-keys/a"])
    let id = MicroSpace(url: URL(fileURLWithPath: "/tmp/macs-keys/a")).id
    _ = try #require(model.newSession(in: id))
    try await Task.sleep(for: .milliseconds(300))
    let connection = try #require(box.connection)
    connection.started("s1", at: "a")
    try await Task.sleep(for: .milliseconds(100))
    for payload in [
      #"{"type":"hello","protocol":2,"version":"1.71.1","features":["replay-requests","live-entries"]}"#,
      #"{"type":"title","activity":"working"}"#,
    ] {
      connection.feed(#"{"type":"event","session":"s1","payload":\#(payload)}"#)
    }
    manager.currentKeyWindow = { [weak window] in window }
    window.makeKeyAndOrderFront(nil)
    try await Task.sleep(for: .milliseconds(800))
    return AppWindow(
      interrupts: {
        connection.requests.filter { $0["type"] as? String == "input" }
          .compactMap { ($0["payload"] as? [String: Any])?["type"] as? String }
      },
      stops: { recorder.stops }, window: window, model: model,
      // The menu owners too: a menu item holds its target weakly, and Stop the Turn's
      // is `agent` (021401: let go, the item greyed and took ⌘. for nothing).
      keep: [manager, file, agent, connection, recorder], watchdog: watchdog)
  }

  /// 061834: Esc stops nothing in the app's window; ⌘. stops the turn, through the harness.
  @Test func inTheAppsWindowEscStopsNothingAndCommandPeriodTheTurn() async throws {
    let app = try await appWindow()
    defer { app.close() }
    let pane = try #require(app.model.store.sessions.first.flatMap { app.model.pane(for: $0.id) })
    #expect((pane as? ProtocolPane)?.transcript.isWorking == true, "MICA is mid-turn")
    try await escape(in: app.window)
    #expect(
      app.interrupts().isEmpty,
      "Esc is not Interrupt's; first responder: \(String(describing: app.window.firstResponder))")
    try await commandPeriod(in: app.window)
    #expect(app.interrupts() == ["interrupt"])
    #expect(app.stops() == 0)
  }

  /// The bug: Agent › Stop Now (⇧⌘.; then Stop Agent) was spelt "." with ⇧ in its mask, which AppKit
  /// matched to a plain ⌘.; the menu bar sees a key before the window, so ⌘. asked to
  /// stop the session and never reached the transcript's Stop. Since 034812 (macs-2) the
  /// menu bar's own Agent › Stop the Turn takes ⌘. and stops the turn.
  @Test func inTheAppsWindowCommandPeriodStopsTheTurnNotTheSession() async throws {
    let app = try await appWindow()
    defer { app.close() }
    try await commandPeriod(in: app.window)
    #expect(app.interrupts() == ["interrupt"])
    #expect(app.stops() == 0, "⌘. is the turn's Stop, not Agent › Stop Now")
  }

  /// ⇧⌘. types ">" (what a real keypress carries): Show Hidden Files since 034812
  /// (macs-2), neither Stop Now nor the turn's Stop.
  @Test func inTheAppsWindowShiftCommandPeriodStopsNothing() async throws {
    let app = try await appWindow()
    defer { app.close() }
    try await press(">", unmodified: ">", [.command, .shift], in: app.window)
    #expect(app.stops() == 0)
    #expect(app.interrupts().isEmpty)
  }

  /// ⌥⌘. types "≥", its unmodified character ".": Stop Now (034812, macs-2).
  @Test func inTheAppsWindowOptionCommandPeriodIsStopNow() async throws {
    let app = try await appWindow()
    defer { app.close() }
    try await press("≥", unmodified: ".", [.command, .option], in: app.window)
    #expect(app.stops() == 1)
    #expect(app.interrupts().isEmpty)
  }

  /// The period key with `flags`, down and up, as a real keypress carries it (`key`).
  private func press(
    _ characters: String, unmodified: String, _ flags: NSEvent.ModifierFlags, in window: NSWindow
  ) async throws {
    try await key(characters, unmodified: unmodified, code: 47, modifiers: flags, in: window)
  }

  /// 061834: Esc from the sidebar stops nothing; ⌘. from there stops the turn.
  @Test func inTheAppsWindowFromTheSidebarEscStopsNothingAndCommandPeriodTheTurn() async throws {
    let app = try await appWindow()
    defer { app.close() }
    // The human clicked the session's row: the sidebar has the keyboard.
    if let outline = Self.first(NSOutlineView.self, in: app.window.contentView)
      ?? Self.first(NSTableView.self, in: app.window.contentView)
    {
      app.window.makeFirstResponder(outline)
    }
    try await escape(in: app.window)
    #expect(
      app.interrupts().isEmpty,
      "Esc is not Interrupt's; first responder: \(String(describing: app.window.firstResponder))")
    try await commandPeriod(in: app.window)
    #expect(app.interrupts() == ["interrupt"])
    #expect(app.stops() == 0)
  }

  /// A hung window test (a modal that spins outside the run loop) would never end, and
  /// nothing in the sandbox can stop the orphaned test process: it ends itself after a
  /// two minutes instead, unless the test finishes and cancels this first.
  private static func armWatchdog() -> DispatchWorkItem {
    let watchdog = DispatchWorkItem {
      FileHandle.standardError.write(Data("OutsideInterruptKeyTests: a test hung; exiting\n".utf8))
      exit(3)
    }
    DispatchQueue.global().asyncAfter(deadline: .now() + 120, execute: watchdog)
    return watchdog
  }

  private static func first<T: NSView>(
    _ type: T.Type, in view: NSView?, where accepts: (T) -> Bool = { _ in true }
  ) -> T? {
    guard let view else { return nil }
    if let match = view as? T, accepts(match) { return match }
    for subview in view.subviews {
      if let match = first(type, in: subview, where: accepts) { return match }
    }
    return nil
  }
}
