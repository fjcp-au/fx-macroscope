import AppKit
import MacsModel
import MacsTestSupport
import MicroProtocol
import SwiftUI
import Testing

@testable import MacsTerminal
@testable import fx_macroscope

/// The two design tests of the sending chip (175625, from 104258's design), in a real
/// window with the composer's own Return key:
/// - a harness that holds its `queued` reply back 2 s: the chip shows on the frame after
///   Enter, stays through the reply, and goes at the first summary after it;
/// - a transcript streaming every 80 ms: the field clears within 100 ms of Enter.
@MainActor
@Suite(
  .serialized, .outsideWindows,
  .enabled(if: outsideTestsEnabled, "needs a real NSWindow; run via swift-test-outside"))
struct OutsideComposerSendingChipTests {
  /// A harness that answers a queued line `replyAfter` seconds late, with `.queueReplied`.
  /// The summary is the test's to send.
  final class SlowChannel: MicaChannel {
    var deliver: (@MainActor (MicaChannelEvent) -> Void)?
    var replyAfter: Double = 2
    var queuedTexts: [String] = []
    var queuesInHarness: Bool { true }
    func start(_ deliver: @escaping @MainActor (MicaChannelEvent) -> Void) throws {
      self.deliver = deliver
    }
    func send(_ input: MicaInput) {}
    func end() {}
    var processID: pid_t? { nil }
    func queue(
      _ text: String, editorContext: EditorContext?, shell: String?, append: Bool, sendID: Int?
    ) {
      queuedTexts.append(text)
      guard let sendID else { return }
      let delay = replyAfter
      Task { @MainActor [weak self] in
        try? await Task.sleep(for: .seconds(delay))
        self?.deliver?(.queueReplied(sendID: sendID, queuedID: "q\(sendID)"))
      }
    }
  }

  private struct Rig {
    let pane: ProtocolPane
    let window: NSWindow
    let editor: NSTextView
    let channel: SlowChannel
  }

  private static let seconds: TimeInterval = 5

  /// A pane mid-turn (no gate, so Enter queues), its composer holding `text` and the
  /// keyboard, in a key window.
  private func rig(typing text: String) async throws -> Rig {
    _ = NSApplication.shared
    NSApp.setActivationPolicy(.accessory)
    ProtocolPane.slowAfter = Self.seconds
    let channel = SlowChannel()
    let pane = ProtocolPane { NSHostingView(rootView: AgentPaneBody(pane: $0)) }
    pane.agentChannel = { channel }
    pane.start(LaunchCommand(executable: "/usr/bin/true", arguments: [], environment: [:]))
    pane.receive(.message(.hello(protocolVersion: 2, version: "5.17.0", features: [])))
    pane.receive(.output(.message(.testPrompt())))
    try #require(pane.submit("work"))
    pane.receive(.output(.message(.title(activity: .working))))
    let window = QuietWindow(
      contentRect: NSRect(x: 100, y: 100, width: 600, height: 500),
      styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.contentView = pane.view
    window.makeKeyAndOrderFront(nil)
    try await Task.sleep(for: .milliseconds(500))
    let editor = try #require(window.firstResponder as? NSTextView, "the composer has the keyboard")
    pane.draft = text
    try await Task.sleep(for: .milliseconds(200))
    #expect(editor.string == text)
    return Rig(pane: pane, window: window, editor: editor, channel: channel)
  }

  private func pressReturn(in rig: Rig) throws {
    for type in [NSEvent.EventType.keyDown, .keyUp] {
      let event = try #require(
        NSEvent.keyEvent(
          with: type, location: .zero, modifierFlags: [], timestamp: 0,
          windowNumber: rig.window.windowNumber, context: nil, characters: "\r",
          charactersIgnoringModifiers: "\r", isARepeat: false,
          keyCode: ComposerReturnKey.returnKeyCode))
      NSApp.sendEvent(event)
    }
  }

  /// Polls every 5 ms until `done`, giving the time it took in seconds, or nil at `limit`.
  private func timeUntil(limit: Double, _ done: () -> Bool) async throws -> Double? {
    let start = ContinuousClock.now
    let deadline = start + .seconds(limit)
    while !done() {
      guard ContinuousClock.now < deadline else { return nil }
      try await Task.sleep(for: .milliseconds(5))
    }
    return (ContinuousClock.now - start) / .seconds(1)
  }

  @Test func theChipShowsAtEnterAndGoesAtTheFirstSummaryAfterAReplyTwoSecondsLate() async throws {
    let oldSlowAfter = ProtocolPane.slowAfter
    defer { ProtocolPane.slowAfter = oldSlowAfter }
    let rig = try await rig(typing: "after this turn")
    defer { rig.window.close() }
    try pressReturn(in: rig)
    // The next frame: a frame is 1/60 s; allow a few.
    let shown = try await timeUntil(limit: 0.1) { !rig.pane.transcript.queuedSends.isEmpty }
    #expect(shown != nil, "the chip shows within a few frames of Enter")
    #expect(rig.pane.transcript.queuedSends.map(\.text) == ["after this turn"])
    let cleared = try await timeUntil(limit: 0.1) { rig.editor.string.isEmpty }
    #expect(cleared != nil, "the field has cleared within a few frames of Enter")

    // The harness holds its reply back; a summary now, before it, keeps the chip.
    try await Task.sleep(for: .milliseconds(500))
    rig.pane.receive(.queueSummary)
    #expect(rig.pane.transcript.queuedSends.count == 1, "no reply yet, so the chip stays")

    // Past the 2 s, the reply arrives; the chip waits for the summary after it.
    let replied = try await timeUntil(limit: 3) {
      rig.pane.transcript.queuedSends.first?.queuedID != nil
    }
    #expect(replied != nil, "the reply came")
    #expect(rig.pane.transcript.queuedSends.count == 1, "the chip stays until the summary")
    rig.pane.receive(.queueSummary)
    #expect(rig.pane.transcript.queuedSends.isEmpty, "gone at the first summary after the reply")
  }

  @Test func theFieldClearsWithin100msOfEnterWhileTheTranscriptStreamsEvery80ms() async throws {
    let oldSlowAfter = ProtocolPane.slowAfter
    defer { ProtocolPane.slowAfter = oldSlowAfter }
    let rig = try await rig(typing: "while it streams")
    defer { rig.window.close() }
    let pane = rig.pane
    let streaming = Task { @MainActor in
      var index = 0
      while !Task.isCancelled {
        pane.receive(.output(.message(.answerDelta(text: "word\(index) "))))
        index += 1
        try? await Task.sleep(for: .milliseconds(80))
      }
    }
    defer { streaming.cancel() }
    try await Task.sleep(for: .milliseconds(400))
    #expect(pane.transcript.streamingText != nil, "the transcript is streaming")

    try pressReturn(in: rig)
    let cleared = try await timeUntil(limit: 1) { rig.editor.string.isEmpty }
    let took = try #require(cleared, "the field cleared at all")
    #expect(took < 0.1, "the field cleared \(Int(took * 1000)) ms after Enter, not within 100")
    #expect(pane.transcript.queuedSends.count == 1, "and the chip is up")
  }
}
