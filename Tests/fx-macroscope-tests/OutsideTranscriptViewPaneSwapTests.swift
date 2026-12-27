import AppKit
import MacsTestSupport
import MicroProtocol
import Observation
import SwiftUI
import Testing

@testable import fx_macroscope

/// A pane swapped in place under one `AgentPaneBody` (a file viewer's agent changing), on
/// the AppKit transcript (macs-1 of the Finder look): the container was the old pane's, so
/// a new one is built (`AgentPaneBodyView.show`). Held on the old pane, the new one follows
/// its end; Edit › Copy Whole Transcript copies the pane shown, before and after the swap.
/// Host-only: it needs a real window.
@MainActor
@Suite(
  .serialized, .outsideWindows,
  .enabled(if: outsideTestsEnabled, "needs a real NSWindow; run via swift-test-outside"))
struct OutsideTranscriptViewPaneSwapTests {
  @Observable
  @MainActor
  final class Holder {
    var pane: ProtocolPane
    init(_ pane: ProtocolPane) { self.pane = pane }
  }

  private struct SwapHost: View {
    let holder: Holder

    var body: some View {
      AgentPaneBody(pane: holder.pane)
        .environment(\.controlActiveState, .key)
    }
  }

  private func wait(
    for what: String, seconds: Double = 5, until done: () -> Bool
  ) async throws {
    let deadline = ContinuousClock.now + .seconds(seconds)
    while !done() {
      try #require(ContinuousClock.now < deadline, "\(what): not within \(seconds) s")
      try await Task.sleep(for: .milliseconds(50))
    }
  }

  private func pane(notes: Int, from first: Int) -> ProtocolPane {
    let pane = ProtocolPane(activityInterval: 3600)
    for index in first..<(first + notes) {
      pane.transcript.note("note \(index): " + String(repeating: "words ", count: 12))
    }
    return pane
  }

  /// The transcript's scroll view: the one with the tallest document.
  private func scrollView(in view: NSView) -> NSScrollView? {
    var found: [NSScrollView] = []
    var queue = [view]
    while !queue.isEmpty {
      let next = queue.removeFirst()
      if let scroll = next as? NSScrollView { found.append(scroll) }
      queue.append(contentsOf: next.subviews)
    }
    return found.max { ($0.documentView?.frame.height ?? 0) < ($1.documentView?.frame.height ?? 0) }
  }

  private func isAtEnd(_ scroll: NSScrollView) -> Bool {
    let clip = scroll.contentView
    let height = scroll.documentView?.frame.height ?? 0
    return clip.bounds.maxY >= height - 2
  }

  @Test func aSwappedPaneFollowsThoughTheOldOneWasHeld() async throws {
    _ = NSApplication.shared
    NSApp.setActivationPolicy(.accessory)
    let holder = Holder(pane(notes: 80, from: 1))
    let window = QuietWindow(
      contentRect: NSRect(x: 100, y: 100, width: 600, height: 500),
      styleMask: [.titled, .closable], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.contentView = NSHostingView(rootView: SwapHost(holder: holder))
    window.orderFront(nil)
    defer { window.close() }
    let content = try #require(window.contentView)

    var found: NSScrollView?
    try await wait(for: "the list drawn and at its end") {
      found = scrollView(in: content)
      guard let found, let document = found.documentView else { return false }
      return document.frame.height > found.contentView.bounds.height * 2 && isAtEnd(found)
    }
    let scroll = try #require(found)

    // Held on the old pane: the human scrolls up (an event first, then the bounds change: the
    // static transcript holds only for his own moves), and a new row does not move the view.
    try #require(scroll as? TranscriptScrollView).onUserEvent?()
    scroll.contentView.setBoundsOrigin(NSPoint(x: 0, y: 0))
    scroll.reflectScrolledClipView(scroll.contentView)
    try await Task.sleep(for: .milliseconds(300))
    holder.pane.transcript.note("one more on the old pane")
    try await Task.sleep(for: .milliseconds(500))
    #expect(!isAtEnd(scroll), "precondition: held on the old pane")

    // The swap: the new pane is not held, so it follows its end.
    holder.pane = pane(notes: 80, from: 500)
    try await Task.sleep(for: .milliseconds(300))
    holder.pane.transcript.note("one more on the new pane")
    let current = try #require(scrollView(in: content))
    try await wait(for: "the new pane at its end") { isAtEnd(current) }
  }

  /// Copy Whole Transcript is wired on the static path (it was not before macs-5), and after
  /// a swap in place it copies the new pane, not the one the first render captured
  /// (macs/reviewer-2).
  @Test func copyWholeTranscriptCopiesThePaneShownAcrossASwap() async throws {
    _ = NSApplication.shared
    NSApp.setActivationPolicy(.accessory)
    let holder = Holder(pane(notes: 5, from: 1))
    let window = QuietWindow(
      contentRect: NSRect(x: 100, y: 100, width: 600, height: 500),
      styleMask: [.titled, .closable], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.contentView = NSHostingView(rootView: SwapHost(holder: holder))
    window.orderFront(nil)
    defer {
      TranscriptCopyCoordinator.shared.forget(window: window)
      window.close()
    }
    let board = NSPasteboard(name: .init("fx-macroscope-tests-copy-\(UUID().uuidString)"))
    defer { board.releaseGlobally() }
    let coordinator = TranscriptCopyCoordinator.shared

    try await wait(for: "the copy provider wired to the window") { coordinator.canCopy(in: window) }
    let oldText = holder.pane.transcriptText
    try #require(!oldText.isEmpty, "precondition: the old pane has text")
    coordinator.copy(from: window, board: board)
    #expect(board.string(forType: .string) == oldText)

    holder.pane = pane(notes: 5, from: 500)
    let newText = holder.pane.transcriptText
    try #require(newText != oldText, "precondition: the panes differ")
    try await wait(for: "the copy reading the new pane") {
      coordinator.copy(from: window, board: board)
      return board.string(forType: .string) == newText
    }
  }
}
