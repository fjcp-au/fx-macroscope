import Foundation
import MacsModel
import MacsTerminal
import MicroProtocol
import Testing

@testable import fx_macroscope

/// The sending chip of a line queued while the agent is busy (175625): from Enter until the
/// first summary after the harness's reply, through the pane's own events.
@MainActor
struct QueuedSendChipTests {
  private final class Channel: MicaChannel {
    var queued: [(text: String, sendID: Int?)] = []
    var queuesInHarness: Bool { true }
    func start(_ deliver: @escaping @MainActor (MicaChannelEvent) -> Void) throws {}
    func send(_ input: MicaInput) {}
    func end() {}
    var processID: pid_t? { nil }
    func queue(
      _ text: String, editorContext: EditorContext?, shell: String?, append: Bool, sendID: Int?
    ) {
      queued.append((text: text, sendID: sendID))
    }
  }

  private static let command = LaunchCommand(
    executable: "/usr/bin/true", arguments: [], environment: [:])

  private func busyPane(_ channel: Channel) -> ProtocolPane {
    let pane = ProtocolPane()
    pane.agentChannel = { channel }
    pane.start(Self.command)
    pane.receive(.message(.hello(protocolVersion: 2, version: "5.17.0", features: [])))
    pane.receive(.message(.testPrompt()))
    #expect(pane.submit("work"))
    return pane
  }

  private func logged(_ pane: ProtocolPane) -> LogBox {
    let box = LogBox()
    pane.queuedSendLog.write = { box.lines.append($0) }
    return box
  }

  private final class LogBox { var lines: [String] = [] }

  @Test func theChipShowsAtEnterAndGoesAtTheSummaryAfterTheReply() throws {
    let channel = Channel()
    let pane = busyPane(channel)
    let log = logged(pane)
    #expect(pane.queue("hello"))
    #expect(pane.transcript.queuedSends.map(\.text) == ["hello"])
    let id = try #require(channel.queued.first?.sendID)
    pane.receive(.queueSummary)
    #expect(pane.transcript.queuedSends.count == 1, "a summary before the reply keeps it")
    pane.receive(.queueReplied(sendID: id, queuedID: "q7"))
    #expect(pane.transcript.queuedSends.count == 1, "the chip waits for the summary")
    pane.receive(.queueSummary)
    #expect(pane.transcript.queuedSends.isEmpty)
    #expect(log.lines.count == 1)
    #expect(log.lines.first?.contains("outcome=queued") == true)
    #expect(log.lines.first?.hasPrefix("composer queue: session=") == true)
  }

  @Test func aRefusalGivesTheTextBackOnceWithOneStatusRow() throws {
    let channel = Channel()
    let pane = busyPane(channel)
    let log = logged(pane)
    #expect(pane.queue("no thanks"))
    let id = try #require(channel.queued.first?.sendID)
    pane.receive(.queueRefused("no thanks", message: "busy", sendID: id))
    #expect(pane.transcript.queuedSends.isEmpty)
    #expect(pane.draft == "no thanks")
    #expect(log.lines.first?.contains("outcome=refused") == true)
  }

  @Test func aSessionThatEndsLeavesTheWaitingChipNotSent() throws {
    let channel = Channel()
    let pane = busyPane(channel)
    let log = logged(pane)
    #expect(pane.queue("lost"))
    pane.receive(.output(.exited(nil)))
    #expect(pane.transcript.queuedSends.first?.state == .notSent)
    #expect(log.lines.first?.contains("outcome=not-sent") == true)
    let id = try #require(pane.transcript.queuedSends.first?.id)
    pane.putBackQueuedSend(id)
    #expect(pane.transcript.queuedSends.isEmpty)
    #expect(pane.draft == "lost")
  }

  @Test func theTextLeavesTheComposerBeforeTheReply() {
    let channel = Channel()
    let pane = busyPane(channel)
    #expect(pane.queue("quick"), "queue answers at once, with no reply from the harness")
    #expect(channel.queued.count == 1)
    #expect(pane.transcript.queuedSends.first?.state == .sending)
  }

  @Test func wordsOnTheChip() {
    #expect(SendingChipWords.note(for: .sending) == nil)
    #expect(SendingChipWords.note(for: .slow) == "sending (slow)")
    #expect(SendingChipWords.note(for: .notSent) == "not sent")
  }
}
