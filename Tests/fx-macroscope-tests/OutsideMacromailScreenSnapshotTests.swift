import AppKit
import Foundation
import MacroHarness
import MacsModel
import MacsSharedCore
import MacsTestSupport
import MamaProtocol
import Testing

@testable import fx_macroscope

/// The Macromail screen's look (fx-agents-arch's `docs/2026-11-30-macroscope-macromail-screen-design.md`,
/// its outside-test step): the pane over a fake mover, with a held message in Needs
/// attention, unread mail (one stale, one urgent) and a few lines of Recent mail, drawn as
/// the app draws it, saved as `docs/screenshots/macromail-screen/` for the look check by eye.
/// Outside, like the other window tests.
@MainActor
@Suite(
  .serialized, .outsideWindows,
  .enabled(if: outsideTestsEnabled, "needs a real NSWindow; run via swift-test-outside"))
struct OutsideMacromailScreenSnapshotTests {
  static let directory = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    .appendingPathComponent("docs/screenshots/macromail-screen")

  /// 2026-11-30 01:00:00 UTC: the messages' ids below are stamped from it.
  static let now = Date(timeIntervalSince1970: 1_796_000_400)
  static let root = "/tmp/fx-agents"
  let launcher = FakeMacromailLauncher()
  let model: AppModel

  init() {
    model = AppModel(
      factory: FakeSessionPaneFactory(), validate: { .success($0) },
      notifier: FakeAttentionNotifier(), macromail: launcher.controller())
  }

  private func settle() async {
    for _ in 0..<3 {
      await withCheckedContinuation { done in DispatchQueue.main.async { done.resume() } }
    }
  }

  private static func delivery(_ id: String, from: String, to: String, subject: String) -> Delivery {
    Delivery(
      id: id, from: from, to: to, fromPath: "\(root)/\(from)/.microspace/mail/outbox/\(id)",
      toPath: "\(root)/\(to)/.microspace/mail/inbox/\(id)", at: "x", subject: subject)
  }

  /// The pane over a busy mover: a hold, three unread, a few deliveries.
  private func busyPane() async -> MacromailPane {
    let arch = Self.root + "/fx-agents-arch"
    let macs = Self.root + "/fx-macroscope"
    model.openTestMacrospace(Self.root, microspaces: [arch, macs])
    model.syncMacromailMicrospaces()
    model.macromail.receive(.message(.microboxes([])))
    let pane = MacromailPane(model: model)
    pane.now = { Self.now }
    model.macromail.receive(
      .message(
        .held(
          Hold(
            id: "20261130004500-macs-isos.md", path: macs + "/.microspace/mail/outbox/x.md",
            reason: .unknownAddress, subject: "The install page's new port"))))
    for (id, from, to, subject) in [
      ("20261130002000-arch-macs.md", "fx-agents-arch", "fx-macroscope", "Next: macs-41 and macs-20"),
      ("20261130003000-macs-arch.md", "fx-macroscope", "fx-agents-arch", "macs-28 landed"),
      ("20261130004000-arch-macs.md", "fx-agents-arch", "fx-macroscope", "Regression run at noon"),
    ] {
      model.macromail.receive(.message(.delivered(Self.delivery(id, from: from, to: to, subject: subject))))
    }
    model.macromail.receive(
      .message(
        .microboxes([
          Microbox(
            path: macs, address: "macs", inbox: 2,
            inboxMessages: [
              InboxMessage(
                id: "20261129233000-arch-macs.md", subject: "Land macs-24 after the review",
                fromAgent: "arch/comms", toAgent: "macs/engineer-2"),
              InboxMessage(
                id: "20261130005000-arch-macs.md", subject: "Stop: hold the release", urgent: true,
                fromAgent: "arch/comms", toAgent: "macs/engineer"),
            ]),
          Microbox(
            path: arch, address: "arch", inbox: 1,
            inboxMessages: [
              InboxMessage(
                id: "20261130004500-macs-arch.md", subject: "macs-41 out for review",
                fromAgent: "macs/engineer-2", toAgent: "arch/comms")
            ]),
        ])))
    await settle()
    return pane
  }

  @Test func theScreenIsDrawnForReview() async throws {
    _ = NSApplication.shared
    NSApp.setActivationPolicy(.accessory)
    let pane = await busyPane()
    defer { pane.tearDown() }
    #expect(pane.attentionShown?.map(\.kind) == [.held])
    #expect(pane.unread.rows.count == 3)
    let size = NSSize(width: 760, height: 640)
    let window = QuietWindow(
      contentRect: NSRect(origin: .zero, size: size), styleMask: [.titled], backing: .buffered,
      defer: false)
    window.isReleasedWhenClosed = false
    window.appearance = NSAppearance(named: AppAppearance.name)
    pane.frame = NSRect(origin: .zero, size: size)
    pane.autoresizingMask = [.width, .height]
    window.contentView = pane
    window.orderFront(nil)
    defer { window.close() }
    try await Task.sleep(for: .milliseconds(300))
    pane.layoutSubtreeIfNeeded()
    let rep = try #require(pane.bitmapImageRepForCachingDisplay(in: pane.bounds))
    pane.cacheDisplay(in: pane.bounds, to: rep)
    let png = try #require(rep.representation(using: .png, properties: [:]))
    try FileManager.default.createDirectory(at: Self.directory, withIntermediateDirectories: true)
    try png.write(to: Self.directory.appendingPathComponent("macromail-screen.png"))
    #expect(png.count > 1000)
  }
}
