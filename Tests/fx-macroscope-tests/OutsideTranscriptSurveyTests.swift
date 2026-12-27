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

/// The transcript survey (arch's mail `20261119024144-arch-macs`, item 4): one transcript
/// with every kind of entry, drawn light and dark, saved as
/// `tmp/transcript-survey/<light|dark>[-approval].png` for review. (The static transcript's
/// tool rows start collapsed; the open variant went with the SwiftUI rows, macs-5.) It checks
/// only that something was drawn. Host-only: it needs a real window.
@MainActor
@Suite(
  .serialized, .outsideWindows,
  .enabled(if: outsideTestsEnabled, "needs a real NSWindow; run via swift-test-outside"))
struct OutsideTranscriptSurveyTests {
  private static let fixture = OutsideTranscriptSnapshotTests.fixtures
    .appendingPathComponent("survey.jsonl")

  @Test(arguments: [
    (NSAppearance.Name.aqua, false), (.darkAqua, false), (.aqua, true), (.darkAqua, true),
  ])
  func everyKindOfEntryIsDrawn(_ appearance: NSAppearance.Name, _ approval: Bool) async throws {
    _ = NSApplication.shared
    NSApp.setActivationPolicy(.accessory)
    let pane = ProtocolPane {
      NSHostingView(
        rootView: AgentPaneBody(pane: $0)
          .environment(\.controlActiveState, .key))
    }
    pane.agentChannel = { OutsideTranscriptSnapshotTests.SilentChannel() }
    pane.start(LaunchCommand(executable: "/usr/bin/true", arguments: [], environment: [:]))
    let text = try String(contentsOf: Self.fixture, encoding: .utf8)
    for line in text.split(separator: "\n") {
      let message = try #require(MicaMessage(line: String(line)))
      pane.receive(.output(.message(message)))
    }
    // The app's own local notes and a failure, as a restart leaves them.
    pane.note("Restarting the session…")
    pane.transcript.apply(.diagnostic("/usr/local/bin/mica: could not start (exit 1)"))
    if approval {
      let ask = #"{"type": "approve", "command": "git push", "detail": "push main to origin"}"#
      pane.receive(.output(.message(try #require(MicaMessage(line: ask)))))
    } else {
      pane.receive(.output(.message(.title(activity: .idle))))
      pane.receive(
        .output(
          .message(
            .testPrompt(
              percent: 41, provider: "claude-code", conversation: "2026-11-19-134500+1100"))))
    }

    let window = QuietWindow(
      contentRect: NSRect(x: 100, y: 100, width: 760, height: 1500),
      styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.appearance = NSAppearance(named: appearance)
    window.contentView = pane.view
    window.orderFront(nil)
    defer { window.close() }
    try await Task.sleep(for: .milliseconds(1200))
    let view = try #require(window.contentView)
    let rep = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
    view.cacheDisplay(in: view.bounds, to: rep)
    let png = try #require(rep.representation(using: .png, properties: [:]))
    let directory = OutsideTranscriptSnapshotTests.repo.appendingPathComponent("tmp/transcript-survey")
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    let name =
      (appearance == .aqua ? "light" : "dark") + (approval ? "-approval" : "")
    try png.write(to: directory.appendingPathComponent(name + ".png"))
    #expect(png.count > 1000)
  }
}
