import AppKit
import MacsTestSupport
import MicroProtocol
import SwiftUI
import Testing

@testable import fx_macroscope

/// The Tool Calls tab on screen (item 131708, a tab since design 133730; the design's "a UI
/// test that opens the pane for a finished call and checks its arguments and output"): an
/// agent's finished call shows in full, its command and output in read-only, selectable
/// fields (the mockup's panel since 020349, F1). Outside: it needs a real window.
@MainActor
@Suite(
  .serialized, .outsideWindows,
  .enabled(if: outsideTestsEnabled, "needs a real NSWindow; run via swift-test-outside"))
struct OutsideToolCallsPaneTests {
  /// An agent's pane that has run one call, in the sandbox, to its end.
  private func paneWithAFinishedCall() -> ProtocolPane {
    let pane = ProtocolPane(activityInterval: 3600)
    pane.receive(
      .output(
        .message(
          .toolBanner(
            name: "RUN SHELL", args: "cargo test", attention: .plain,
            arguments: ["command": .string("cargo test"), "filter": .string("^test")],
            call: "toolu_01T", sandboxed: true))))
    pane.receive(
      .output(
        .message(
          .toolResult(
            tool: "run-shell", ok: true, summary: "2 lines", call: "toolu_01T",
            output: "test a ... ok\ntest b ... ok"))))
    return pane
  }

  /// The panel's fields' text views, in the view tree's order.
  private func fields(in view: NSView) -> [NSTextView] {
    if let text = view as? NSTextView, text.accessibilityIdentifier() == ToolCallsFieldView.identifier {
      return [text]
    }
    return view.subviews.flatMap(fields(in:))
  }

  /// The field whose text holds `words`.
  private func field(holding words: String, in view: NSView) -> NSTextView? {
    fields(in: view).first { $0.string.contains(words) }
  }

  @Test("the pane shows a finished call's command and output")
  func aFinishedCallShowsInFull() async throws {
    let pane = paneWithAFinishedCall()
    let view = ToolCallsSlotView(pane: pane, agent: "engineer", hide: {})
      .frame(width: 420, height: 300)
    let window = QuietWindow(
      contentRect: NSRect(x: 0, y: 0, width: 420, height: 300),
      styleMask: [.titled], backing: .buffered, defer: false)
    defer { window.close() }
    let hosting = NSHostingView(rootView: view)
    window.contentView = hosting
    window.orderFront(nil)
    try await Task.sleep(for: .milliseconds(400))
    hosting.layoutSubtreeIfNeeded()

    let all = fields(in: hosting)
    #expect(all.first?.string == "cargo test", "the command, once: \(all.map(\.string))")
    let output = try #require(field(holding: "test a ... ok", in: hosting), "the output's field")
    #expect(output.string.hasSuffix("test a ... ok\ntest b ... ok"), "the output")
    #expect(!output.isEditable)
    #expect(output.isSelectable)
    #expect(output.font == ToolCallsMetrics.font, "the transcript's one typeface")
  }

  /// A call in `pane` with `lines` lines of output; its tool row's entry id.
  private func runLong(_ name: String, lines: Int, in pane: ProtocolPane) throws -> Int {
    let call = "toolu_\(name)"
    pane.receive(
      .output(
        .message(
          .toolBanner(
            name: "RUN SHELL", args: name, attention: .plain,
            arguments: ["command": .string(name)], call: call))))
    let entry = try #require(pane.transcript.entries.last?.id)
    let output = (1...lines).map { "\(name) line \($0)" }.joined(separator: "\n")
    pane.receive(
      .output(
        .message(
          .toolResult(
            tool: "run-shell", ok: true, summary: "\(lines) lines", call: call, output: output))))
    return entry
  }

  private func isAtTop(_ text: NSTextView) -> Bool {
    (text.enclosingScrollView?.contentView.bounds.minY ?? -1) <= 1
  }

  private func isAtEnd(_ text: NSTextView) -> Bool {
    guard let scroll = text.enclosingScrollView else { return false }
    return scroll.contentView.bounds.maxY >= text.frame.height - 1
  }

  /// macs-2: a picked call shows from its top; Follow goes back to the latest call at its end,
  /// so its output keeps in view as it grows.
  @Test("a picked call shows from its top, and Follow goes back to the end")
  func followGoesBackToTheEnd() async throws {
    let pane = ProtocolPane(activityInterval: 3600)
    let first = try runLong("one", lines: 200, in: pane)
    _ = try runLong("two", lines: 200, in: pane)
    let view = ToolCallsSlotView(pane: pane, agent: "engineer", hide: {})
      .frame(width: 420, height: 300)
    let window = QuietWindow(
      contentRect: NSRect(x: 0, y: 0, width: 420, height: 300),
      styleMask: [.titled], backing: .buffered, defer: false)
    defer { window.close() }
    let hosting = NSHostingView(rootView: view)
    window.contentView = hosting
    window.orderFront(nil)
    let shownFirst = try await waitForField(holding: "two line 200", in: hosting) { _ in true }
    _ = try #require(shownFirst, "the latest call's output")

    pane.toolCallsPick.entry = first
    let pickedField = try await waitForField(holding: "one line 200", in: hosting, until: isAtTop)
    let picked = try #require(pickedField, "the picked call")
    #expect(isAtTop(picked), "a picked call shows from its top")

    pane.toolCallsPick.entry = nil  // Follow
    let latestField = try await waitForField(holding: "two line 200", in: hosting, until: isAtEnd)
    let latest = try #require(latestField, "the latest call")
    #expect(isAtEnd(latest), "Follow shows the latest call at its end")
  }

  /// The field holding `words`, once it is there and `condition` holds, or the last one seen after 20 s.
  /// A pick or Follow rebuilds the text view, so it is missing for a moment, and a slow runner (this test
  /// took 145 s in run 52218485485) needs more than a fixed wait.
  private func waitForField(
    holding words: String, in hosting: NSView, until condition: (NSTextView) -> Bool
  ) async throws -> NSTextView? {
    var found: NSTextView?
    for _ in 0..<80 {
      hosting.layoutSubtreeIfNeeded()
      found = field(holding: words, in: hosting)
      if let found, condition(found) { break }
      try await Task.sleep(for: .milliseconds(250))
    }
    return found
  }
}
