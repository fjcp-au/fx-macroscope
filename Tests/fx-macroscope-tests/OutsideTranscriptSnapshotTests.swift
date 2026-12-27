import AppKit
import MacsSharedSwiftUI
import MacsSharedCore
import MicroProtocol
import SwiftUI
import Testing
import MacsTestSupport

@testable import fx_macroscope
import MacsModel
@testable import MacsTerminal

/// Transcripts drawn in a real window and saved as `tmp/transcript-views/<fixture>-<end|top>.png`
/// for review (arch's request `20261112112030-arch-macs`: network activity, and a
/// compaction's summary scrolled back to). Each fixture in `Fixtures/transcripts/` is a
/// replay of a real stretch of a conversation record, as MICA sends it on resume
/// (`history-begin`, the entries, `history-done`). It checks only that something was
/// drawn; the pictures are the point. Host-only: it needs a real window.
@MainActor
@Suite(
  .serialized, .outsideWindows,
  .enabled(if: outsideTestsEnabled, "needs a real NSWindow; run via swift-test-outside"))
struct OutsideTranscriptSnapshotTests {
  final class SilentChannel: MicaChannel {
    func start(_ deliver: @escaping @MainActor (MicaChannelEvent) -> Void) throws {}
    func send(_ input: MicaInput) {}
    func end() {}
    var processID: pid_t? { nil }
  }

  static let repo = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
  nonisolated static let fixtures = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
    .appendingPathComponent("Fixtures/transcripts")

  private func scrollView(in view: NSView) -> NSScrollView? {
    if let scroll = view as? NSScrollView { return scroll }
    return view.subviews.lazy.compactMap { scrollView(in: $0) }.first
  }

  private func snapshot(_ view: NSView, to name: String) throws {
    let rep = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
    view.cacheDisplay(in: view.bounds, to: rep)
    let png = try #require(rep.representation(using: .png, properties: [:]))
    let directory = Self.repo.appendingPathComponent("tmp/transcript-views")
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    try png.write(to: directory.appendingPathComponent(name + ".png"))
    #expect(png.count > 1000)
  }

  /// The `-field` fixtures are the `net-*` ones with MICA's `net` field added to each
  /// report (fx-microharness b35f239), as a newer record holds them.
  @Test(arguments: [
    "net-allowed", "net-denied", "net-mix", "net-allowed-field", "net-denied-field",
    "net-mix-field", "compaction", "compaction-live",
  ])
  func aReplayIsDrawnForReview(_ fixture: String) async throws {
    _ = NSApplication.shared
    NSApp.setActivationPolicy(.accessory)
    let pane = ProtocolPane {
      NSHostingView(
        rootView: AgentPaneBody(pane: $0)
          // Drawn as in the window in front, so the colours are those the human sees.
          .environment(\.controlActiveState, .key))
    }
    pane.agentChannel = { SilentChannel() }
    pane.start(LaunchCommand(executable: "/usr/bin/true", arguments: [], environment: [:]))
    let text = try String(
      contentsOf: Self.fixtures.appendingPathComponent(fixture + ".jsonl"), encoding: .utf8)
    for line in text.split(separator: "\n") {
      let message = try #require(MicaMessage(line: String(line)))
      pane.receive(.output(.message(message)))
    }
    // Ready for the next message, as a resumed session is once its replay is drawn.
    pane.receive(.output(.message(.title(activity: .idle))))
    pane.receive(
      .output(
        .message(
          .testPrompt(
            percent: 41, provider: "claude-code", conversation: "2026-11-07-212940+1100"))))

    let window = QuietWindow(
      contentRect: NSRect(x: 100, y: 100, width: 760, height: 1100),
      styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.contentView = pane.view
    window.orderFront(nil)
    defer { window.close() }
    try await Task.sleep(for: .milliseconds(900))
    let view = try #require(window.contentView)
    try snapshot(view, to: fixture + "-end")

    // Scrolled back to the top: where a resumed session's summary sits.
    let scroll = try #require(scrollView(in: view))
    scroll.contentView.scroll(to: .zero)
    scroll.reflectScrolledClipView(scroll.contentView)
    try await Task.sleep(for: .milliseconds(600))
    try snapshot(view, to: fixture + "-top")
  }

  /// The row, in a window of its own: its height, collapsed and opened, and drawn for
  /// review opened. A row with no summary (live) never opens.
  private func drawnRow(_ row: some View, name: String?) async throws -> CGFloat {
    let host = NSHostingView(
      rootView: row.padding(16).frame(width: 760, alignment: .leading)
        .background(Color(nsColor: .windowBackgroundColor))
        .environment(\.controlActiveState, .key))
    let height = host.fittingSize.height
    let window = QuietWindow(
      contentRect: NSRect(x: 100, y: 100, width: 760, height: height),
      styleMask: [.titled], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    // The transcript's own look (the human runs dark).
    window.appearance = NSAppearance(named: .darkAqua)
    window.contentView = host
    window.orderFront(nil)
    defer { window.close() }
    host.layoutSubtreeIfNeeded()
    try await Task.sleep(for: .milliseconds(500))
    if let name { try snapshot(host, to: name) }
    return height
  }

  /// A call's network line opens to its allowed reports; a refusal is a warning either
  /// way, its Copy Rule there (greyed out) even with no rule, and shows only once (13
  /// Nov): a refusal-only call has no line to open, so it draws the same either way.
  @Test func aCallsNetworkLineOpensToEveryReport() async throws {
    _ = NSApplication.shared
    NSApp.setActivationPolicy(.accessory)
    let rule = #"{ action = "allow", op = "network", host = "github.com", port = 443 }"#
    let network = CallNetwork([
      NetReport(call: "c", verdict: .allowed, host: "api.github.com", port: 443),
      NetReport(call: "c", verdict: .allowed, host: "api.github.com", port: 443, count: 7),
      NetReport(call: "c", verdict: .allowed, host: "uploads.github.com", port: 443),
      NetReport(call: "c", verdict: .denied, host: "github.com", port: 443, rule: rule),
      NetReport(
        call: "c", verdict: .denied, host: "example.com", port: 443, reason: "a deny rule matched"),
    ])
    let collapsed = try await drawnRow(
      CallNetworkView(network, rowUnsandboxed: false), name: "call-network-collapsed")
    let opened = try await drawnRow(
      CallNetworkView(network, rowUnsandboxed: false, expanded: true), name: "call-network-expanded")
    // Two lines open (the allowed runs), at about 15 points each; the refusals add none.
    #expect(opened >= collapsed + 24, "every allowed report shows under the line")
    #expect(opened < collapsed + 45, "and nothing more: no refusal repeats as a line")
    let refused = CallNetwork([
      NetReport(call: "c", verdict: .denied, host: "github.com", port: 443, rule: rule)
    ])
    let refusalOnly = try await drawnRow(
      CallNetworkView(refused, rowUnsandboxed: false), name: "call-network-refused")
    #expect(refusalOnly > 10)
    let refusalOpened = try await drawnRow(
      CallNetworkView(refused, rowUnsandboxed: false, expanded: true),
      name: "call-network-refused-open")
    #expect(refusalOpened == refusalOnly, "the refusal is its warning, nothing more")
  }
}
