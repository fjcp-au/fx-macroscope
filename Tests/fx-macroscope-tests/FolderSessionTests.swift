import AppKit
import Foundation
import MacroHarness
import MicroProtocol
import Testing

@testable import fx_macroscope
import MacsModel
@testable import MacsTerminal

/// A folder session's terminal (v1.105.0; fx-agents-arch's `docs/folder-terminal-design.md`,
/// the wire in fx-microprotocol's `docs/shells.md`): the tabs from the summary's
/// `shells`, the frames into the terminal and the transcript, keys only while a command
/// runs, a `$` line naming its shell, and a row leading to its command.
@MainActor
struct FolderSessionTests {
  /// A MICA through a harness that records what the pane sends.
  final class RecordingChannel: MicaChannel {
    var sent: [MicaInput] = []
    var shellSent: [ShellInput] = []
    var deliver: (@MainActor (MicaChannelEvent) -> Void)?
    func start(_ deliver: @escaping @MainActor (MicaChannelEvent) -> Void) throws {
      self.deliver = deliver
    }
    func send(_ input: MicaInput) { sent.append(input) }
    func sendShell(_ input: ShellInput) { shellSent.append(input) }
    func end() {}
    var processID: pid_t? { nil }
  }

  private func startedPane() -> (ProtocolPane, RecordingChannel) {
    let channel = RecordingChannel()
    let pane = ProtocolPane()
    pane.agentChannel = { channel }
    pane.start(LaunchCommand(executable: "/usr/bin/true", arguments: [], environment: [:]))
    return (pane, channel)
  }

  private func prompt(_ pane: ProtocolPane) {
    pane.receive(
      .output(.message(.testPrompt(provider: "p", conversation: "c"))))
  }

  private static let two = [
    HarnessShell(name: "1", sandboxed: true, busy: false),
    HarnessShell(name: "2", sandboxed: true, busy: true),
  ]

  // The channel

  @Test func theHarnessChannelTakesTheShellsFramesOutOfMICAsLines() {
    let output = #"{"type":"shell-output","shell":"1","data":"JCA="}"#
    #expect(
      SessionFrame(payload: output) == .shell(.output(shell: "1", data: Data("$ ".utf8))))
    let prompt = #"{"type":"prompt","percent":3}"#
    #expect(SessionFrame(payload: prompt) == .mica(prompt), "MICA's")
    let banner = #"{"type":"tool-banner","name":"RUN SHELL","args":"shell-wait"}"#
    #expect(SessionFrame(payload: banner) == .mica(banner), "MICA's, whatever its text says")
    #expect(
      SessionFrame(payload: #"{"type":"shell-newer","shell":"1"}"#)
        == .shellSkipped(type: "shell-newer"),
      "a newer frame is skipped, not drawn as MICA's")
  }

  // The shells (sidebar rows since macs-9)

  @Test func theListIsTheSummarysShells() {
    let (pane, _) = startedPane()
    #expect(!pane.shells.isFolderSession, "no shells listed: no terminal")
    pane.receive(.shells([]))
    #expect(pane.shells.isFolderSession, "listed, even before shell 1 starts")
    #expect(pane.shells.list.isEmpty)
    pane.receive(.shells(Self.two))
    #expect(pane.shells.list.map(\.name) == ["1", "2"])
    #expect(pane.shells.terminal("2").busy)
    #expect(!pane.shells.terminal("1").busy)
    var gone: [String?] = []
    pane.shells.onGone = { gone.append($0) }
    pane.shells.shown("2")
    pane.receive(.shells([HarnessShell(name: "1")]))
    #expect(pane.shells.lineShell == "1", "the shell last shown closed: back to the first")
    #expect(gone == ["2"], "its slot empties")
    pane.receive(.shells(nil))
    #expect(!pane.shells.isFolderSession)
  }

  @Test func shellsOpenAndCloseThroughTheHarness() {
    let (pane, channel) = startedPane()
    pane.receive(.shells(Self.two))
    pane.shells.close("2")
    pane.shells.close("1")
    #expect(channel.shellSent == [.close(shell: "2")], "never shell 1")
    pane.receive(.shells(["1", "2", "3", "4"].map { HarnessShell(name: $0) } + [HarnessShell(name: "!", sandboxed: false)]))
    #expect(pane.shells.terminal("!").isUnsandboxed)
  }

  // Keys

  @Test func keysReachTheShellOnlyWhileACommandRuns() {
    let (pane, channel) = startedPane()
    pane.receive(.shells([HarnessShell(name: "1", busy: false)]))
    let terminal = pane.shells.terminal("1")
    terminal.keys(ArraySlice(Array("ls\r".utf8)))
    #expect(channel.shellSent.isEmpty, "idle: nobody types at the prompt")
    #expect(!terminal.takesKeys)
    pane.receive(.shells([HarnessShell(name: "1", busy: true)]))
    terminal.keys(ArraySlice(Array("q".utf8)))
    terminal.keys([3])
    #expect(
      channel.shellSent == [
        .input(shell: "1", data: Data("q".utf8)), .input(shell: "1", data: Data([3])),
      ], "a pager's q, and a ^C, which the terminal makes the interrupt")
  }

  // The composer's lines

  @Test func aDollarLineNamesTheShellLastShown() {
    let (pane, channel) = startedPane()
    pane.receive(.shells(Self.two))
    pane.shells.shown("2")
    prompt(pane)
    pane.submit("$$ ls")
    prompt(pane)
    pane.submit("tidy this")
    pane.shells.shown("1")
    prompt(pane)
    pane.submit("$ ls")
    #expect(channel.sent == [.line("$$ ls", shell: "2"), .line("tidy this"), .line("$ ls")])
  }

  @Test func outsideAFolderSessionALineNamesNoShell() {
    let (pane, channel) = startedPane()
    prompt(pane)
    pane.submit("$ ls")
    #expect(channel.sent == [.line("$ ls")])
  }

  // The terminal and the transcript

  @Test func aRowLeadsToItsCommand() throws {
    let (pane, _) = startedPane()
    pane.receive(.shells(Self.two))
    var revealed: [String] = []
    pane.shells.onReveal = { revealed.append($0) }
    let lines = (1...30).map { "line \($0)\r\n" }.joined()
    pane.receive(.shell(.output(shell: "2", data: Data(lines.utf8))))
    pane.receive(.shell(.command(shell: "2", id: "h3", command: "ls", origin: .human, call: nil)))
    pane.receive(.shell(.output(shell: "2", data: Data("a.md\r\n".utf8))))
    pane.receive(.shell(.done(shell: "2", id: "h3", status: 0, durationMs: 12, cwd: ".")))
    let row = try #require(pane.transcript.entries.last)
    let run = try #require(pane.transcript.shellRun(forEntry: row.id))
    #expect(run.status == 0)
    #expect(pane.shells.terminal("2").marks["h3"] == 30, "where the emulator stood: after 30 lines")
    #expect(pane.shells.terminal("2").headlessText().contains("a.md"))
    pane.shells.shown("1")
    pane.shells.reveal(run)
    #expect(revealed == ["2"], "the window shows its shell")
    #expect(pane.shells.lineShell == "2", "$ lines run there now")
  }

  @Test func aRowLeadsOnlyWhereItsCommandCanBeShown() throws {
    let (pane, _) = startedPane()
    pane.receive(.shells(Self.two))
    pane.receive(.shell(.command(shell: "2", id: "h3", command: "ls", origin: .human, call: nil)))
    pane.receive(.shell(.output(shell: "2", data: Data("a.md\r\n".utf8))))
    pane.receive(.shell(.done(shell: "2", id: "h3", status: 0, durationMs: 12, cwd: ".")))
    let row = try #require(pane.transcript.entries.last)
    let run = try #require(pane.transcript.shellRun(forEntry: row.id))
    #expect(pane.shells.canReveal(run))
    #expect(
      pane.shells.terminal("2").lines(of: "h3") == 0..<1, "from its mark to where its output ended")

    // The shell closes: its terminal goes, and so does the way to its command.
    pane.receive(.shells([HarnessShell(name: "1")]))
    #expect(!pane.shells.canReveal(run), "no crash, and no link")
    var revealed: [String] = []
    pane.shells.onReveal = { revealed.append($0) }
    pane.shells.reveal(run)
    #expect(revealed.isEmpty, "the closed shell isn't shown")
  }

  @Test func aCommandThatScrolledOutOfTheKeptLinesHasNoWayToIt() throws {
    let (pane, _) = startedPane()
    pane.receive(.shells(Self.two))
    pane.receive(.shell(.command(shell: "2", id: "h1", command: "first", origin: .human, call: nil)))
    pane.receive(.shell(.done(shell: "2", id: "h1", status: 0, durationMs: 1, cwd: ".")))
    let first = try #require(pane.transcript.entries.last)
    let firstRun = try #require(pane.transcript.shellRun(forEntry: first.id))
    #expect(pane.shells.canReveal(firstRun))
    let many = (1...(Scrollback.lines + 200)).map { "x\($0)\r\n" }.joined()
    pane.receive(.shell(.output(shell: "2", data: Data(many.utf8))))
    pane.receive(.shell(.command(shell: "2", id: "h2", command: "second", origin: .human, call: nil)))
    pane.receive(.shell(.done(shell: "2", id: "h2", status: 0, durationMs: 1, cwd: ".")))
    let second = try #require(pane.transcript.entries.last)
    let secondRun = try #require(pane.transcript.shellRun(forEntry: second.id))
    #expect(!pane.shells.canReveal(firstRun), "its first line was dropped from the scrollback")
    #expect(pane.shells.canReveal(secondRun), "a later one still leads")
    pane.shells.shown("1")
    pane.shells.reveal(firstRun)
    #expect(pane.shells.lineShell == "1", "a no-op, not a crash")
  }

  @Test func aRunningCommandsLinesEndAtTheCursor() {
    let (pane, _) = startedPane()
    pane.receive(.shells(Self.two))
    pane.receive(.shell(.output(shell: "2", data: Data("a\r\nb\r\n".utf8))))
    pane.receive(.shell(.command(shell: "2", id: "h1", command: "slow", origin: .human, call: nil)))
    pane.receive(.shell(.output(shell: "2", data: Data("one\r\ntwo\r\npart".utf8))))
    #expect(pane.shells.terminal("2").lines(of: "h1") == 2..<5, "the unfinished line counts")
    #expect(pane.shells.terminal("2").lines(of: "nope") == nil)
  }

  @Test func theAgentsCommandGoesOnItsCallsRow() throws {
    let (pane, _) = startedPane()
    pane.receive(.shells(Self.two))
    pane.receive(
      .output(
        .message(.toolBanner(name: "RUN SHELL", args: "cargo build", attention: .plain, call: "toolu_01S"))))
    pane.receive(
      .shell(.command(shell: "1", id: "h2", command: "cargo build", origin: .agent, call: "toolu_01S")))
    let row = try #require(pane.transcript.entries.last)
    #expect(pane.transcript.shellRun(forEntry: row.id)?.shell == "1")
  }

  /// The claude core's calls (`mcp__mica__run-shell`, its twin, `shell-wait`,
  /// `shell-interrupt`) join their command by call id as any other core's do, the
  /// command arriving before the row or after it; the name plays no part.
  @Test(arguments: ["mcp__mica__run-shell", "mcp__mica__run-shell-unsandboxed", "mcp__mica__shell-wait"])
  func aClaudeCoreCallsRowIsTheCommandsToo(tool: String) throws {
    for commandFirst in [false, true] {
      let (pane, _) = startedPane()
      pane.receive(.shells(Self.two))
      let banner = MicaChannelEvent.output(
        .message(.toolBanner(name: tool, args: "cargo build", attention: .plain, call: "toolu_01S")))
      let command = MicaChannelEvent.shell(
        .command(shell: "1", id: "h2", command: "cargo build", origin: .agent, call: "toolu_01S"))
      if commandFirst {
        pane.receive(command)
        pane.receive(banner)
      } else {
        pane.receive(banner)
        pane.receive(command)
      }
      let row = try #require(pane.transcript.entries.last)
      #expect(pane.transcript.shellRun(forEntry: row.id)?.shell == "1", "\(tool), command first: \(commandFirst)")
    }
  }

  @Test func aToolNameLosesTheClaudeCoresPrefix() {
    #expect(ToolArgsFormat.bareName("mcp__mica__run-shell") == "run-shell")
    #expect(ToolArgsFormat.bareName("mcp__mica__shell-wait") == "shell-wait")
    #expect(ToolArgsFormat.bareName("RUN SHELL") == "RUN SHELL")
    #expect(ToolArgsFormat.bareName("mcp__other__thing") == "mcp__other__thing", "only MICA's own server")
  }

  @Test func theTerminalsSizeIsTheHarnesss() {
    let (pane, _) = startedPane()
    pane.receive(.shells(Self.two))
    pane.receive(.shell(.size(shell: "1", rows: 30, cols: 100, control: false)))
    let terminal = pane.shells.terminal("1")
    #expect(terminal.grid?.rows == 30)
    #expect(terminal.grid?.cols == 100)
    #expect(!terminal.controlsSize, "another watcher sizes it: Take Control offered")
  }

  @Test func anEndedSessionsShellsGoIdle() {
    let (pane, _) = startedPane()
    pane.receive(.shells(Self.two))
    pane.receive(.output(.exited(0)))
    #expect(pane.shells.list.map(\.name) == ["1", "2"], "the rows stay")
    #expect(pane.shells.list.allSatisfy { !$0.busy })
    #expect(!pane.shells.terminal("2").busy)
  }

  @Test func aBusyShellShowsBusyAndPullsNothingForward() {
    let (pane, _) = startedPane()
    var revealed: [String] = []
    pane.shells.onReveal = { revealed.append($0) }
    pane.receive(.shells([HarnessShell(name: "1", sandboxed: true, busy: false)]))
    pane.receive(.shells([HarnessShell(name: "1", sandboxed: true, busy: true)]))
    pane.receive(.shell(.command(shell: "1", id: "h1", command: "ls", origin: .human, call: nil)))
    #expect(revealed.isEmpty, "a command never places its shell")
    #expect(pane.shells.list.first?.busy == true, "its row shows busy")
  }

  // The menu

  @Test func theViewMenuHasNoTerminalToggleNorCloseColumn() {
    let manager = WindowManager(
      notifier: nil, factory: FakeSessionPaneFactory(), hosts: HostStore(fileURL: nil))
    let owner = ViewMenuOwner(manager: manager)
    #expect(!owner.menu.everyItem.contains { $0.keyEquivalent == "`" }, "⌃⌘` is gone")
    // The column's own menu closes it (finding 35).
    #expect(!owner.menu.everyItem.contains { $0.title == "Close Content Column" })
  }
}
