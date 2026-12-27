import AppKit
import MacroHarness
import MicroProtocol
import SwiftUI
import Testing
import MacsTestSupport

@testable import fx_macroscope
import MacsModel
@testable import MacsTerminal

/// A reply streaming into the app's own transcript view in a real window (v1.30.31,
/// fx-agents-arch backlog `20261026204739-answer-delta-streaming-events-from-macs-s-c1`):
/// the reader at the live end stays there and the `answer` replaces the streamed text;
/// and the working arc, once at rest, costs nothing. Host-only: it needs a real window.
///
/// The main thread's CPU can only be measured here while nothing animates: in a test
/// process a single 13-point `TimelineView` reads as a whole core (it measured 100% at
/// 60 and at 30 fps, with nothing else in the window), so a streaming turn, whose arc
/// keeps moving, can't be measured this way. The coalescing has its own unit test.
@MainActor
@Suite(
  .serialized, .outsideWindows,
  .enabled(if: outsideTestsEnabled, "needs a real NSWindow; run via swift-test-outside"))
struct OutsideStreamingTests {
  final class SilentChannel: MicaChannel {
    func start(_ deliver: @escaping @MainActor (MicaChannelEvent) -> Void) throws {}
    func send(_ input: MicaInput) {}
    func end() {}
    var processID: pid_t? { nil }
  }

  /// The main thread's CPU time so far, in seconds: the view's work happens there.
  private func mainThreadCPU() -> Double {
    var info = thread_basic_info()
    var count = mach_msg_type_number_t(
      MemoryLayout<thread_basic_info>.size / MemoryLayout<integer_t>.size)
    let port = mach_thread_self()
    defer { mach_port_deallocate(mach_task_self_, port) }
    let result = withUnsafeMutablePointer(to: &info) {
      $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
        thread_info(port, thread_flavor_t(THREAD_BASIC_INFO), $0, &count)
      }
    }
    guard result == KERN_SUCCESS else { return 0 }
    let time = { (t: time_value_t) in Double(t.seconds) + Double(t.microseconds) / 1e6 }
    return time(info.user_time) + time(info.system_time)
  }

  private func scrollView(in view: NSView) -> NSScrollView? {
    if let scroll = view as? NSScrollView { return scroll }
    return view.subviews.lazy.compactMap { scrollView(in: $0) }.first
  }

  /// How far the visible part's bottom is above the content's.
  private func gap(_ scroll: NSScrollView) -> CGFloat {
    let document = scroll.documentView?.frame.height ?? 0
    let visible = scroll.contentView.bounds
    return document - (visible.origin.y + visible.height)
  }

  /// A pane mid-turn, drawn by the app's view in a window, with `earlier` answers.
  private func shown(earlier: Int) async throws -> (ProtocolPane, NSWindow) {
    _ = NSApplication.shared
    NSApp.setActivationPolicy(.accessory)
    let pane = ProtocolPane { NSHostingView(rootView: AgentPaneBody(pane: $0)) }
    pane.agentChannel = { SilentChannel() }
    pane.start(LaunchCommand(executable: "/usr/bin/true", arguments: [], environment: [:]))
    pane.receive(.output(.message(.title(activity: .working))))
    for index in 0..<earlier {
      pane.receive(.output(.message(.answer(text: "Earlier reply \(index), long enough to fill."))))
    }
    let window = QuietWindow(
      contentRect: NSRect(x: 100, y: 100, width: 600, height: 400),
      styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.contentView = pane.view
    window.orderFront(nil)
    try await Task.sleep(for: .milliseconds(600))
    return (pane, window)
  }

  @Test func aStreamingReplyFollowsAndItsAnswerReplacesIt() async throws {
    let (pane, window) = try await shown(earlier: 40)
    defer { window.close() }
    let scroll = try #require(scrollView(in: pane.view))
    // 300 deltas at 100 a second, a fast model's pace.
    let words = "the quick brown fox jumps over the lazy dog ".split(separator: " ")
    var streamed = ""
    for index in 0..<300 {
      let piece = words[index % words.count] + (index % 25 == 24 ? "\n\n" : " ")
      streamed += piece
      pane.receive(.output(.message(.answerDelta(text: String(piece)))))
      try await Task.sleep(for: .milliseconds(10))
    }
    try await Task.sleep(for: .milliseconds(300))
    #expect(pane.transcript.streamingText == streamed, "all of it drawn by the end")
    #expect(pane.transcript.streamingRate != nil)
    #expect(gap(scroll) < 20, "a reader at the live end stays there")

    pane.receive(.output(.message(.answer(text: streamed))))
    try await Task.sleep(for: .milliseconds(300))
    #expect(pane.transcript.streamingText == nil)
    #expect(pane.transcript.entries.last?.content == .answer(streamed))
    #expect(gap(scroll) < 20, "still at the live end once rendered")
  }

  /// The arc comes to rest five seconds after the last event, and its timeline stops
  /// with it: before v1.30.31 it ran at 60 fps until the turn's next event, a whole core
  /// (as this test measures it) while MICA worked without a word.
  @Test func aRestingArcCostsNothing() async throws {
    let (pane, window) = try await shown(earlier: 5)
    defer { window.close() }
    pane.receive(.output(.message(.thinkingDot)))
    try await Task.sleep(for: .seconds(6))
    #expect(pane.transcript.isWorking)
    let before = mainThreadCPU()
    try await Task.sleep(for: .seconds(2))
    let share = (mainThreadCPU() - before) / 2
    #expect(share < 0.1, "main thread \(Int(share * 100))% of a core at rest")
  }
}
