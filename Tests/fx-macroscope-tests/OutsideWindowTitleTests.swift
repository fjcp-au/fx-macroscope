import AppKit
import MacsSharedCore
import MamaProtocol
import MicroProtocol
import SwiftUI
import Testing
import MacsTestSupport

@testable import fx_macroscope
import MacsModel

/// The window's title, in a real window: it names the list's root. It was a case of
/// `OutsideSidebarSnapshotTests`, which went with the old sidebar view (macs-17, 002333).
@MainActor
@Suite(
  .outsideWindows,
  .enabled(if: outsideTestsEnabled, "needs a real NSWindow; run via swift-test-outside"))
struct OutsideWindowTitleTests {
  /// The title bar names the list's root, from the macrospace (tour finding 53), through the
  /// same scene bridging a real window uses: showing a session makes it `macrospace —
  /// microspace — item` (111915), the item being the agent's name. It has no subtitle: where
  /// the session is went with the band (design 5).
  @Test func theTitleBarNamesTheListRoot() async throws {
    let manager = WindowManager(
      notifier: nil, factory: FakeSessionPaneFactory(), hosts: HostStore(fileURL: nil))
    manager.validate = { .success($0) }
    manager.installRealSpawn()
    manager.makeQuiet()
    let entry = try #require(manager.newWindow())
    let model = entry.model
    let window = try #require(entry.window)
    model.openTestMacrospace(
      "/fx-agents", microspaces: ["/fx-agents/_common/fx-agents-arch"], collapsed: ["_common"])
    // The title follows a moment later, and later still in a busy run.
    func titled(_ title: String) async throws {
      for _ in 0..<50 where window.title != title {
        try await Task.sleep(for: .milliseconds(100))
      }
    }
    try await titled("fx-agents")
    #expect(window.title == "fx-agents")

    let arch = try #require(model.store.microspaces.first)
    let agent = try #require(model.newSession(in: arch.id))
    #expect(model.store.selectedSession?.id == agent, "the agent shows")
    try await titled(model.windowTitle)
    #expect(window.title == model.windowTitle)
    #expect(window.title.hasPrefix("fx-agents"))
    let parts = window.title.components(separatedBy: AppModel.titleSeparator)
    #expect(parts.count == 3, "macrospace, microspace and the agent's name: \(window.title)")
    #expect(parts.first == "fx-agents", "the macrospace leads")
    #expect(parts.dropFirst().first == "fx-agents-arch", "then its microspace")
    #expect(window.subtitle.isEmpty, "no subtitle since design 5")
    #expect(model.isExpanded("_common"), "revealed")
    window.close()
  }
}
