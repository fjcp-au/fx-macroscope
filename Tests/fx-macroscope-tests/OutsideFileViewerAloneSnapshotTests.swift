import AppKit
import Foundation
import MacroHarness
import MacsTestSupport
import SwiftUI
import Testing

@testable import fx_macroscope

/// A selected file shows one full-width viewer and nothing of its agent (103321, design
/// `2026-12-07-103321-file-click-shows-viewer-only`), drawn in a real window and saved under
/// `docs/screenshots/file-viewer-alone/` for the human to judge: the viewer alone, and the agent
/// shown beside it in Tabs and in Columns, with the Show/Hide Agent button at the pane's
/// top right. It does not check that the button covers no other control: a SwiftUI button
/// gives no frame to read from the hosting view, so the pictures show it. It checks the
/// panels and that something was drawn; the pictures are the point. Outside only: it needs
/// a real window.
@MainActor
@Suite(
  .serialized, .outsideWindows,
  .enabled(if: outsideTestsEnabled, "needs a real NSWindow; run via swift-test-outside"))
struct OutsideFileViewerAloneSnapshotTests {
  static let directory = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    .appendingPathComponent("docs/screenshots/file-viewer-alone")

  /// `view` in a real window, as a PNG named `name`.
  private func draw(_ view: some View, model: AppModel, manager: WindowManager, name: String)
    async throws
  {
    let size = NSSize(width: 900, height: 560)
    let window = QuietWindow(
      contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless],
      backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.appearance = NSAppearance(named: .darkAqua)
    let host = NSHostingView(
      rootView: view
        .environment(model).environment(manager)
        .environment(\.controlActiveState, .key)
        .frame(width: size.width, height: size.height))
    window.contentView = host
    window.orderFront(nil)
    defer { window.close() }
    try await Task.sleep(for: .milliseconds(700))
    host.layoutSubtreeIfNeeded()
    let rep = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
    host.cacheDisplay(in: host.bounds, to: rep)
    let png = try #require(rep.representation(using: .png, properties: [:]))
    try FileManager.default.createDirectory(at: Self.directory, withIntermediateDirectories: true)
    try png.write(to: Self.directory.appendingPathComponent(name + ".png"))
    #expect(png.count > 1000)
  }

  @Test func aSelectedFileShowsOneFullWidthViewer() async throws {
    _ = NSApplication.shared
    NSApp.setActivationPolicy(.accessory)
    let rig = OutsideEditorSnapshotTests()
    let (manager, model, _) = try await rig.model()
    let microspace = try #require(model.store.microspaces.first { $0.name == "fx-macroscope" })
    let viewer = try #require(model.openViewer(path: "docs/notes.md", in: microspace.id))
    // An agent is attached to the file, its switch off: the Show Agent button is drawn.
    let session = try #require(
      model.store.addSession(
        to: microspace.id, kind: .microAgent, conversation: nil, selecting: false))
    model.store.recordAttachedFile(session.id, path: "docs/notes.md")
    let pane = ProtocolPane(activityInterval: 3600)
    model.wireAttachedFile(of: pane, session: session.id)
    await settleMainQueue()

    // The panels: the viewer alone, no conversation, no tabs.
    let panels = try #require(model.selectedPanels)
    #expect(panels.viewer === viewer)
    #expect(panels.pane == nil, "the agent isn't shown on a plain click")
    #expect(!panels.drawsTabs)
    try await draw(
      FileSessionPaneView(
        viewer: viewer, files: [viewer], isSelected: true, window: panels.window,
        agent: (session, pane)),
      model: model, manager: manager, name: "viewer-alone")
  }

  /// With the agent shown beside the file, in Tabs and in Columns: the Show/Hide Agent
  /// button sits at the pane's top right, so the pictures show what it covers there (the
  /// last tab's pop-out in Tabs, the file column's header in Columns).
  @Test func theAgentBesideItsFileInTabsAndInColumns() async throws {
    _ = NSApplication.shared
    NSApp.setActivationPolicy(.accessory)
    let rig = OutsideEditorSnapshotTests()
    let (manager, model, _) = try await rig.model()
    let microspace = try #require(model.store.microspaces.first { $0.name == "fx-macroscope" })
    let viewer = try #require(model.openViewer(path: "docs/notes.md", in: microspace.id))
    let session = try #require(
      model.store.addSession(
        to: microspace.id, kind: .microAgent, conversation: nil, selecting: false))
    model.store.recordAttachedFile(session.id, path: "docs/notes.md")
    let pane = ProtocolPane(activityInterval: 3600)
    pane.transcript.note("An agent beside its file.")
    model.wireAttachedFile(of: pane, session: session.id)
    await settleMainQueue()
    model.setAgentShown(true, for: FilePlace(microspaceID: microspace.id, path: "docs/notes.md"))
    let window = model.selectedPanels?.window
    let panels = AgentPanels.file(viewer, files: [viewer], window: window, pane: pane)
    #expect(panels.hasConversation)
    for arrangement in [PanelArrangement.tabs, .columns] {
      panels.setArrangement(arrangement)
      #expect(panels.arrangement == arrangement)
      try await draw(
        FileSessionPaneView(
          viewer: viewer, files: [viewer], isSelected: true, window: window,
          agent: (session, pane)),
        model: model, manager: manager,
        name: arrangement == .tabs ? "agent-beside-tabs" : "agent-beside-columns")
    }
  }
}
