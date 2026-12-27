import AppKit
import Foundation
import MacroHarness
import MicroProtocol
import Testing

@testable import fx_macroscope
import MacsModel
import MacsTestSupport
@testable import MacsTerminal

/// A row leading to its command, in a real terminal view (v1.134.0 work; fx-agents-arch's
/// `docs/folder-terminal-design.md`): the view scrolls to the command's first line and
/// flashes its lines, then the flash fades. The view is an emulator in a view that never
/// needs a window, but SwiftTerm's view is AppKit's: run via `swift-test`.
@MainActor
@Suite(.enabled(if: outsideTestsEnabled, "builds a SwiftTerm view; run via swift-test-outside"))
struct OutsideShellRevealTests {
  private func paneWithACommandBetweenLines() throws -> (ProtocolPane, ShellRun) {
    let channel = FolderSessionTests.RecordingChannel()
    let pane = ProtocolPane()
    pane.agentChannel = { channel }
    pane.start(LaunchCommand(executable: "/usr/bin/true", arguments: [], environment: [:]))
    pane.receive(
      .shells([HarnessShell(name: "1"), HarnessShell(name: "2", sandboxed: true, busy: false)]))
    func lines(_ range: ClosedRange<Int>) -> Data {
      Data(range.map { "line \($0)\r\n" }.joined().utf8)
    }
    pane.receive(.shell(.output(shell: "2", data: lines(1...100))))
    pane.receive(.shell(.command(shell: "2", id: "h1", command: "ls", origin: .human, call: nil)))
    pane.receive(.shell(.output(shell: "2", data: Data("a.md\r\nb.md\r\n".utf8))))
    pane.receive(.shell(.done(shell: "2", id: "h1", status: 0, durationMs: 5, cwd: ".")))
    pane.receive(.shell(.output(shell: "2", data: lines(101...200))))
    let row = try #require(pane.transcript.entries.first { pane.transcript.shellRun(forEntry: $0.id) != nil })
    return (pane, try #require(pane.transcript.shellRun(forEntry: row.id)))
  }

  @Test func aRevealScrollsAShownTerminalToTheCommandAndFlashesIt() throws {
    let (pane, run) = try paneWithACommandBetweenLines()
    let view = ShellTerminalView(shell: pane.shells.terminal("2"))
    view.attach()
    #expect(view.flashedRows == nil, "nothing flashes until a row is clicked")
    var revealed: [String] = []
    pane.shells.onReveal = { revealed.append($0) }
    pane.shells.reveal(run)
    #expect(revealed == ["2"], "the window shows its shell")
    #expect(view.topRow == 100, "the command's first line is at the top")
    #expect(view.flashedRows == 100..<102, "its lines, to where its output ended")
    view.detach()
  }

  @Test func aRevealForATerminalNotYetShownWaitsForItsView() throws {
    let (pane, run) = try paneWithACommandBetweenLines()
    pane.shells.reveal(run)
    let view = ShellTerminalView(shell: pane.shells.terminal("2"))
    view.attach()
    #expect(view.topRow == 100)
    #expect(view.flashedRows == 100..<102)
    view.detach()
  }

  @Test func theFlashFadesOutAndLeavesTheBytesAlone() throws {
    let (pane, run) = try paneWithACommandBetweenLines()
    let terminal = pane.shells.terminal("2")
    let before = terminal.headlessText()
    let view = ShellTerminalView(shell: terminal)
    view.attach()
    pane.shells.reveal(run)
    #expect(view.flashedRows != nil)
    view.advanceFlash(toSeconds: ShellFlashView.hold)
    #expect(view.flashedRows != nil, "still lit at the end of the hold")
    view.advanceFlash(toSeconds: ShellFlashView.hold + ShellFlashView.fade)
    #expect(view.flashedRows == nil, "gone after a second or two")
    #expect(terminal.headlessText() == before, "the terminal's bytes are as they were")
    view.detach()
  }

  /// A regression guard for B1 (23 Nov): a view that stays shown is scrolled and flashed
  /// by every reveal. (The old code passed this too; the swap below is the bug's case.)
  @Test func everyRevealScrollsAndFlashesNotOnlyTheFirst() throws {
    let (pane, run) = try paneWithACommandBetweenLines()
    let view = ShellTerminalView(shell: pane.shells.terminal("2"))
    view.attach()
    pane.shells.reveal(run)
    #expect(view.flashedRows == 100..<102)
    view.advanceFlash(toSeconds: ShellFlashView.hold + ShellFlashView.fade)
    #expect(view.flashedRows == nil, "the first flash is over")
    view.scroll(toRow: 150)
    pane.shells.reveal(run)
    #expect(view.topRow == 100, "the second click scrolls back to the command")
    #expect(view.flashedRows == 100..<102, "and flashes it again")
    view.detach()
  }

  /// B1 (23 Nov), the bug's case: the click scrolled the view shown, then SwiftUI swapped
  /// it for a new one a turn or more later (`.id`, `active`), which opened at the end
  /// unflashed. A view swapped in within `revealHold` gets the reveal; one after it
  /// doesn't.
  @Test func aViewSwappedInAfterTheClicksTurnGetsTheReveal() async throws {
    let (pane, run) = try paneWithACommandBetweenLines()
    let first = ShellTerminalView(shell: pane.shells.terminal("2"))
    first.attach()
    pane.shells.reveal(run)
    #expect(first.flashedRows == 100..<102)
    try await Task.sleep(for: .milliseconds(100))
    first.detach()
    let second = ShellTerminalView(shell: pane.shells.terminal("2"))
    second.attach()
    #expect(second.topRow == 100, "the swapped-in view opens at the command")
    #expect(second.flashedRows == 100..<102, "and flashes it")
    second.detach()
    // Registering `second` restarted the hold. Its end is a main-actor task, which a busy
    // run (the full suite) can hold up by a second or more: wait well past it.
    try await Task.sleep(for: ShellTerminal.revealHold + .seconds(20))
    let later = ShellTerminalView(shell: pane.shells.terminal("2"))
    later.attach()
    #expect(later.flashedRows == nil, "the hold is over: a later view opens at the end")
    #expect(later.topRow != 100)
    later.detach()
  }

  // T1 (23 Nov): the click on a command neither the first nor the latest lands on that
  // command's own lines, in Columns and in Tabs.

  private static let long = String(repeating: "w", count: 110)

  /// Three commands with output between them, the middle one's output `MIDDLE-OUT`; `noise`
  /// makes the lines between.
  private func paneWithThreeCommands(
    noise: (Int) -> String, before: Int, between: Int
  ) throws -> (ProtocolPane, ShellRun) {
    let channel = FolderSessionTests.RecordingChannel()
    let pane = ProtocolPane()
    pane.agentChannel = { channel }
    pane.start(LaunchCommand(executable: "/usr/bin/true", arguments: [], environment: [:]))
    pane.receive(
      .shells([HarnessShell(name: "1"), HarnessShell(name: "2", sandboxed: true, busy: false)]))
    pane.receive(.shell(.size(shell: "2", rows: 24, cols: 120, control: false)))
    func output(_ text: String) { pane.receive(.shell(.output(shell: "2", data: Data(text.utf8)))) }
    func run(_ id: String, _ out: String) {
      pane.receive(.shell(.command(shell: "2", id: id, command: id, origin: .human, call: nil)))
      output(out + "\r\n")
      pane.receive(.shell(.done(shell: "2", id: id, status: 0, durationMs: 1, cwd: ".")))
    }
    output((1...before).map(noise).joined())
    run("h1", "FIRST-OUT")
    output((1...between).map(noise).joined())
    run("h2", "MIDDLE-OUT")
    output((1...between).map(noise).joined())
    run("h3", "LAST-OUT")
    output((1...20).map { "after \($0)\r\n" }.joined())
    let runs = pane.transcript.entries.compactMap { pane.transcript.shellRun(forEntry: $0.id) }
    return (pane, try #require(runs.first { $0.id == "h2" }))
  }

  /// Columns: the terminal narrowed after the commands ran (Tabs to Columns, a panel
  /// dragged), so the long lines before the command wrapped onto more rows. The mark
  /// kept by its row pointed at earlier output; by its line it holds.
  @Test func aRevealAfterTheTerminalNarrowedLandsOnTheCommandsOwnLines() throws {
    let (pane, run) = try paneWithThreeCommands(
      noise: { "\($0) \(Self.long)\r\n" }, before: 30, between: 40)
    let terminal = pane.shells.terminal("2")
    let view = ShellTerminalView(shell: terminal)
    view.attach()
    for cols in [40, 120, 50] {
      pane.receive(.shell(.size(shell: "2", rows: 24, cols: cols, control: false)))
      pane.shells.reveal(run)
      #expect(view.lineText(view.topRow) == "MIDDLE-OUT", "at \(cols) columns: its first line at the top")
      #expect(view.flashedRows == view.topRow..<(view.topRow + 1), "at \(cols) columns: its lines alone")
      let rows = try #require(terminal.lines(of: "h2"))
      #expect(
        terminal.headlessLineText(rows.lowerBound) == "MIDDLE-OUT",
        "at \(cols) columns: the headless mark moved with its line")
    }
    view.detach()
  }

  /// Under a full-screen program SwiftTerm reflows the normal buffer only when it exits,
  /// too late to take the places: a change of width then drops the links, rather than
  /// leave them on the wrong lines.
  @Test func aWidthChangeUnderAFullScreenProgramDropsTheLinks() throws {
    let (pane, _) = try paneWithThreeCommands(
      noise: { "\($0) \(Self.long)\r\n" }, before: 30, between: 40)
    let terminal = pane.shells.terminal("2")
    func output(_ text: String) { pane.receive(.shell(.output(shell: "2", data: Data(text.utf8)))) }
    output("\u{1B}[?1049h")
    pane.receive(.shell(.size(shell: "2", rows: 24, cols: 50, control: false)))
    output("\u{1B}[?1049l")
    #expect(!terminal.canReveal("h2"))
    #expect(terminal.lines(of: "h2") == nil)
  }

  /// Tabs: the tab's view is made by the click, and replays only the last of the shell's
  /// bytes (`ShellTerminal.logCap`), so it holds fewer lines than the headless emulator
  /// the marks count in. By row the reveal fell past its end: at the bottom, nothing lit.
  @Test func aViewThatReplayedLessHistoryStillLandsOnTheCommand() throws {
    // Lines of 300 bytes of colour resets, drawn as a few characters: the bytes kept
    // reach back far fewer lines than the headless emulator holds.
    let reset = String(repeating: "\u{1b}[0m", count: 75)
    let (pane, run) = try paneWithThreeCommands(
      noise: { "\(reset)n\($0)\r\n" }, before: 3000, between: 2000)
    pane.shells.shown("1")
    pane.shells.reveal(run)
    #expect(pane.shells.lineShell == "2", "shown: its slot")
    let view = ShellTerminalView(shell: pane.shells.terminal("2"))
    view.attach()
    #expect(view.lineText(view.topRow) == "MIDDLE-OUT", "the command's first line at the top")
    #expect(view.flashedRows == view.topRow..<(view.topRow + 1), "and its lines lit")
    #expect(!view.screenText().contains("FIRST-OUT"), "the view didn't replay the first command")
    let runs = pane.transcript.entries.compactMap { pane.transcript.shellRun(forEntry: $0.id) }
    let first = try #require(runs.first { $0.id == "h1" })
    view.scroll(toRow: 0)
    pane.shells.reveal(first)
    #expect(view.topRow == 0, "a command older than the view's lines: no scroll, no crash")
    view.detach()
  }

  /// Tabs: the view is made before it is in a window; when it goes into one (and is laid
  /// out there), it scrolls to the command again, so what was set up off screen holds.
  @Test func aViewPutInAWindowAfterTheRevealScrollsToItThere() throws {
    let (pane, run) = try paneWithThreeCommands(
      noise: { "\($0) \(Self.long)\r\n" }, before: 30, between: 40)
    pane.shells.reveal(run)
    let view = ShellTerminalView(shell: pane.shells.terminal("2"))
    view.attach()
    view.scroll(toRow: 0)
    let window = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: 500, height: 300), styleMask: [.titled],
      backing: .buffered, defer: true)
    window.isReleasedWhenClosed = false
    view.view.frame = window.contentView?.bounds ?? .zero
    window.contentView?.addSubview(view.view)
    window.contentView?.layoutSubtreeIfNeeded()
    #expect(view.lineText(view.topRow) == "MIDDLE-OUT", "scrolled to it once in the window")
    #expect(view.flashedRows == view.topRow..<(view.topRow + 1))
    view.view.removeFromSuperview()
    view.detach()
    window.close()
  }

  @Test func theFlashHoldsThenFades() {
    #expect(ShellFlashView.intensity(at: 0) == 1)
    #expect(ShellFlashView.intensity(at: ShellFlashView.hold) == 1)
    #expect(
      ShellFlashView.intensity(at: ShellFlashView.hold + ShellFlashView.fade / 2) == 0.5)
    #expect(ShellFlashView.intensity(at: ShellFlashView.hold + ShellFlashView.fade) == 0)
    #expect(ShellFlashView.intensity(at: 10) == 0)
  }
}
