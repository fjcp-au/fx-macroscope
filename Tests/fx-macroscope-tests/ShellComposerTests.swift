import Foundation
import MacsModel
import MacsTerminal
import MicroProtocol
import Testing

@testable import fx_macroscope

/// The shell composer (macs-8): the line it sends, its look, its ↑/↓ walk, its claim on a
/// queued entry, and the pane's send (`ProtocolPane.runInShell`).
@MainActor
@Suite("Shell composer")
struct ShellComposerTests {
  @Test func aPlainLineRunsAsADollarLine() {
    #expect(ProtocolPane.shellLine("ls -la") == "$ ls -la")
    #expect(ProtocolPane.shellLine("  pwd \n") == "$ pwd")
  }

  @Test func aLeadingDollarSharesIt() {
    #expect(ProtocolPane.shellLine("$ git status") == "$$ git status")
    #expect(ProtocolPane.shellLine("$make") == "$$ make")
  }

  @Test func nothingToRunSendsNothing() {
    #expect(ProtocolPane.shellLine("") == nil)
    #expect(ProtocolPane.shellLine("   ") == nil)
    #expect(ProtocolPane.shellLine("$") == nil)
    #expect(ProtocolPane.shellLine("$  ") == nil)
  }

  @Test func theLookFollowsTheShellAndTheAgent() {
    let idle = ShellComposerLook(shell: "2", busy: false, agentEnded: false)
    #expect(idle.enabled)
    #expect(idle.placeholder == "Run in shell 2 ($ to share with the agent)")
    let busy = ShellComposerLook(shell: "2", busy: true, agentEnded: false)
    #expect(!busy.enabled)
    #expect(busy.placeholder == ShellComposerWords.busy)
    let ended = ShellComposerLook(shell: "2", busy: true, agentEnded: true)
    #expect(!ended.enabled)
    #expect(ended.placeholder == ShellComposerWords.ended)
  }

  @Test func theWalkStepsBackAndComesHomeToTheDraft() {
    var walk = ShellComposerWalk()
    let lines = ["one", "two", "three"]
    #expect(walk.step(up: false, lines: lines, current: "dr") == nil)
    #expect(walk.step(up: true, lines: lines, current: "dr") == "three")
    #expect(walk.step(up: true, lines: lines, current: "three") == "two")
    #expect(walk.step(up: true, lines: lines, current: "two") == "one")
    #expect(walk.step(up: true, lines: lines, current: "one") == "one")
    #expect(walk.step(up: false, lines: lines, current: "one") == "two")
    #expect(walk.step(up: false, lines: lines, current: "two") == "three")
    #expect(walk.step(up: false, lines: lines, current: "three") == "dr")
    #expect(walk.index == nil)
  }

  @Test func anEmptyHistoryLeavesTheKeysToTheField() {
    var walk = ShellComposerWalk()
    #expect(walk.step(up: true, lines: [], current: "x") == nil)
  }

  @Test func theQueuedNoteClaimsTheNewEntryFromThisClient() {
    var queued = ShellComposerQueued(line: "$ ls", known: ["q1"])
    let old = MicaQueuedLine(id: "q1", text: "$ ls")
    let phone = MicaQueuedLine(id: "q2", text: "$ ls", isFromAnotherClient: true)
    let mine = MicaQueuedLine(id: "q3", text: "$ ls")
    let first = queued.stillQueued(harness: [old], localQueue: [], busy: false)
    #expect(first)
    #expect(queued.claimed == nil)
    let second = queued.stillQueued(harness: [old, phone, mine], localQueue: [], busy: false)
    #expect(second)
    #expect(queued.claimed == "q3")
    let third = queued.stillQueued(harness: [old, phone], localQueue: [], busy: false)
    #expect(!third)
  }

  @Test func theQueuedNoteClearsWhenTheCommandStarts() {
    var queued = ShellComposerQueued(line: "$ ls", known: [])
    let mine = MicaQueuedLine(id: "q1", text: "$ ls")
    let still = queued.stillQueued(harness: [mine], localQueue: [], busy: true)
    #expect(!still)
  }

  @Test func theTranscriptsOwnQueueHoldsTheNoteWhileItHoldsTheLine() {
    var queued = ShellComposerQueued(line: "$ ls", known: [])
    let held = queued.stillQueued(harness: nil, localQueue: ["$ ls"], busy: false)
    #expect(held)
    let gone = queued.stillQueued(harness: nil, localQueue: [], busy: false)
    #expect(!gone)
  }

  /// An entry drained before the harness's summary listed it: the prompt clears the note.
  @Test func anUnclaimedNoteClearsAtThePrompt() {
    var queued = ShellComposerQueued(line: "$ ls", known: [])
    let midTurn = queued.stillQueued(harness: [], localQueue: [], busy: false, atPrompt: false)
    #expect(midTurn)
    let atPrompt = queued.stillQueued(harness: [], localQueue: [], busy: false, atPrompt: true)
    #expect(!atPrompt)
  }

  @Test func aClaimedNoteOutlivesThePromptWhileItsEntryIsListed() {
    var queued = ShellComposerQueued(line: "$ ls", known: [])
    let mine = MicaQueuedLine(id: "q1", text: "$ ls")
    let claimed = queued.stillQueued(harness: [mine], localQueue: [], busy: false)
    #expect(claimed)
    let atPrompt = queued.stillQueued(harness: [mine], localQueue: [], busy: false, atPrompt: true)
    #expect(atPrompt)
  }

  // MARK: The pane's send

  /// A MICA that records its inputs, and its harness queue when it has one.
  final class Channel: MicaChannel {
    var sent: [MicaInput] = []
    var queued: [(text: String, shell: String?, append: Bool)] = []
    let queuesInHarness: Bool
    init(inHarness: Bool) { queuesInHarness = inHarness }
    func start(_ deliver: @escaping @MainActor (MicaChannelEvent) -> Void) throws {}
    func send(_ input: MicaInput) { sent.append(input) }
    func end() {}
    var processID: pid_t? { nil }
    func queue(
      _ text: String, editorContext: EditorContext?, shell: String?, append: Bool, sendID: Int?
    ) {
      queued.append((text: text, shell: shell, append: append))
    }
  }

  private static let command = LaunchCommand(
    executable: "/usr/bin/true", arguments: [], environment: [:])

  /// A started pane on `channel`, at its prompt; `working` sends a message first, so MICA
  /// is mid-turn.
  private func pane(_ channel: Channel, working: Bool = false) -> ProtocolPane {
    let pane = ProtocolPane()
    pane.agentChannel = { channel }
    pane.start(Self.command)
    pane.receive(.message(.hello(protocolVersion: 2, version: "5.17.0", features: [])))
    pane.receive(.message(.testPrompt()))
    if working {
      #expect(pane.submit("work"))
      channel.sent = []
    }
    return pane
  }

  @Test func atThePromptItIsSentInItsShell() {
    let channel = Channel(inHarness: false)
    let pane = pane(channel)
    #expect(pane.runInShell("ls", shell: "2") == .sent)
    #expect(channel.sent == [.line("$ ls", editorContext: nil, shell: "2")])
    #expect(pane.shells.lastShown == "2", "it marks the shell shown")
    #expect(pane.shellHistory["2"] == ["ls"])
  }

  @Test func midTurnTheHarnessQueuesItAloneWithItsShell() {
    let channel = Channel(inHarness: true)
    let pane = pane(channel, working: true)
    #expect(pane.runInShell("$ make", shell: "3") == .queued(line: "$$ make"))
    #expect(channel.sent.isEmpty)
    #expect(channel.queued.count == 1)
    #expect(channel.queued.first?.text == "$$ make")
    #expect(channel.queued.first?.shell == "3")
    #expect(channel.queued.first?.append == false)
    #expect(pane.shellHistory["3"] == ["$ make"])
  }

  /// The transcript's own queue: the line runs in the shell it was sent from, though
  /// another shell was shown since.
  @Test func midTurnTheTranscriptQueuesItAndItRunsInItsOwnShell() {
    let channel = Channel(inHarness: false)
    let pane = pane(channel, working: true)
    #expect(pane.runInShell("ls", shell: "2") == .queued(line: "$ ls"))
    #expect(pane.transcript.queuedMessages == ["$ ls"])
    pane.shells.shown("3")
    pane.receive(.message(.testPrompt()))
    #expect(pane.transcript.queuedMessages.isEmpty)
    #expect(channel.sent == [.line("$ ls", editorContext: nil, shell: "2")])
    #expect(pane.queuedShellLines.isEmpty)
  }

  /// A queued shell line taken off its chip drops its pair (the reviewer's low finding):
  /// the same text queued later from the agent's composer isn't run in a shell.
  @Test func aLineTakenOffItsChipForgetsItsShell() {
    let channel = Channel(inHarness: false)
    let pane = pane(channel, working: true)
    #expect(pane.runInShell("ls", shell: "2") == .queued(line: "$ ls"))
    #expect(pane.runInShell("ls", shell: "3") == .queued(line: "$ ls"))
    let removed = pane.transcript.removeQueued(at: 1)
    pane.forgetQueuedShellLine(removed ?? "")
    #expect(pane.queuedShellLines.map(\.shell) == ["3"], "the first pair whose line matches goes")
    let recalled = pane.transcript.recallQueuedHead()
    pane.forgetQueuedShellLine(recalled ?? "")
    #expect(pane.queuedShellLines.isEmpty)
  }

  @Test func nothingToRunIsRefusedAndFilesNothing() {
    let channel = Channel(inHarness: false)
    let pane = pane(channel)
    #expect(pane.runInShell("  ", shell: "2") == .refused)
    #expect(pane.runInShell("$", shell: "2") == .refused)
    #expect(channel.sent.isEmpty)
    #expect(pane.shellHistory.isEmpty)
    #expect(pane.shells.lastShown == nil)
  }

  @Test func anEndedAgentRefusesIt() {
    let channel = Channel(inHarness: false)
    let pane = pane(channel)
    pane.receive(.exited(0))
    #expect(pane.runInShell("ls", shell: "2") == .refused)
    #expect(channel.sent.isEmpty)
    #expect(pane.shellHistory.isEmpty)
  }
}
