import AppKit
import MacsTestSupport
import MicroProtocol
import SwiftUI
import Testing

@testable import MacsTerminal
@testable import fx_macroscope

/// A line queued while a turn runs shows at once (160928: the human queued from the composer,
/// and the line didn't show until something else happened in the transcript). The
/// harness's queue reaches the pane as `.queued` (from its summary); with no other event
/// after it, the bar grows to its chip, the chip is laid out inside the bar's frame, and a
/// transcript that was following stays at its end.
///
/// Inside the sandbox the bar's island is never drawn (no window), so its height can't be
/// measured there: this is outside. Saves `tmp/queued-chip/<case>.png` for review.
@MainActor
@Suite(
  .serialized, .outsideWindows,
  .enabled(if: outsideTestsEnabled, "needs a real NSWindow; run via swift-test-outside"))
struct OutsideQueuedChipTests {
  static let repo = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

  private struct Host: View {
    let pane: ProtocolPane
    var body: some View {
      AgentPaneBody(pane: pane).environment(\.controlActiveState, .key)
    }
  }

  struct WaitTimeout: Error {}

  private func wait(
    for what: @autoclosure () -> String, seconds: Double = 5, until done: () -> Bool
  ) async throws {
    let deadline = ContinuousClock.now + .seconds(seconds)
    while !done() {
      guard ContinuousClock.now < deadline else {
        Issue.record("\(what()): not within \(seconds) s")
        throw WaitTimeout()
      }
      try await Task.sleep(for: .milliseconds(50))
    }
  }

  private func paneBody(in view: NSView) -> AgentPaneBodyView? {
    if let body = view as? AgentPaneBodyView { return body }
    return view.subviews.lazy.compactMap { paneBody(in: $0) }.first
  }

  private func snapshot(_ view: NSView, to name: String) throws {
    let rep = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
    view.cacheDisplay(in: view.bounds, to: rep)
    let png = try #require(rep.representation(using: .png, properties: [:]))
    let directory = Self.repo.appendingPathComponent("tmp/queued-chip")
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    try png.write(to: directory.appendingPathComponent(name + ".png"))
  }

  @Test func aQueuedLineShowsWithNoOtherEvent() async throws {
    _ = NSApplication.shared
    NSApp.setActivationPolicy(.accessory)
    let pane = ProtocolPane(activityInterval: 3600)
    for index in 1...60 {
      pane.transcript.note("note \(index): " + String(repeating: "words ", count: 12))
    }
    let window = QuietWindow(
      contentRect: NSRect(x: 100, y: 100, width: 600, height: 500),
      styleMask: [.titled, .closable], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    defer { window.close() }
    window.contentView = NSHostingView(rootView: Host(pane: pane))
    window.orderFront(nil)
    let content = try #require(window.contentView)
    var found: AgentPaneBodyView?
    try await wait(for: "the pane's body") {
      found = paneBody(in: content)
      return found != nil
    }
    let body = try #require(found)
    let scroll = body.transcriptView.rows.scrollView
    let document = { scroll.documentView ?? scroll.contentView }
    let atEnd = { scroll.contentView.bounds.maxY >= document().frame.maxY - 1 }
    try await wait(for: "the list drawn and at its end") {
      document().frame.height > scroll.contentView.bounds.height * 2 && atEnd()
    }
    // A turn running: no gate, so the composer queues.
    try #require(pane.transcript.gate == nil)
    let bar = body.barView
    let before = bar.frame.height
    try snapshot(body, to: "before")

    pane.receive(.queued([MicaQueuedLine(id: "q1", text: "after this turn", isWithdrawable: true)]))
    // Nothing else happens: no line from MICA, no summary, no resize.
    try? await wait(for: "the bar grown to its chip", seconds: 2) {
      bar.frame.height > before + 10
    }
    try snapshot(body, to: "queued")
    #expect(
      bar.frame.height > before + 10,
      "the bar: \(bar.frame.height) high, \(before) before; measured \(body.bodyState.barHeight)")
    // The bar's content measures its own height (`AgentPaneBodyState.barHeight`, taken
    // after `.fixedSize(vertical:)`, so not the height offered); its island has no sizing
    // options, so its `fittingSize` is zero and says nothing. Layout gave the frame that.
    #expect(
      abs(bar.frame.height - body.bodyState.barHeight) < 1,
      "the bar's frame \(bar.frame.height) is its content's own height, \(body.bodyState.barHeight)")
    #expect(atEnd(), "the transcript, following, stays at its end")
  }
}
