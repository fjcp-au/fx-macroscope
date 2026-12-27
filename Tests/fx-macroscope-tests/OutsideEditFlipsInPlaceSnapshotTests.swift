import AppKit
import Foundation
import MacroHarness
import MacsModel
import MacsTestSupport
import SwiftUI
import Testing

@testable import fx_macroscope

/// Edit on a file shown alone flips the panel to the editor in place (122511): the window
/// after Edit shows one full-width editor and no column. Drawn in a real window and saved as
/// `docs/screenshots/file-viewer-alone/edit-in-place.png` for the human to judge. Outside only.
@MainActor
@Suite(
  .serialized, .outsideWindows,
  .enabled(if: outsideTestsEnabled, "needs a real NSWindow; run via swift-test-outside"))
struct OutsideEditFlipsInPlaceSnapshotTests {
  @Test func editOnALoneFileShowsOneFullWidthEditor() async throws {
    _ = NSApplication.shared
    NSApp.setActivationPolicy(.accessory)
    let rig = OutsideEditorSnapshotTests()
    let (manager, model, c) = try await rig.model()
    let microspace = try #require(model.store.microspaces.first { $0.name == "fx-macroscope" })
    let path = "docs/notes.md"
    /// Answers the last `start` request with a started session of `kind`.
    func start(_ kind: String, session: String) async {
      await settleMainQueue()
      let req = c.requests.last { $0["type"] as? String == "start" }?["req"] as? String ?? "?"
      c.feed(
        #"{"type":"started","req":"\#(req)","session":"\#(session)","kind":"\#(kind)","location":"scopes/fx-macroscope"}"#
      )
      await settleMainQueue()
    }
    func event(_ payload: String, session: String) async {
      c.feed(#"{"type":"event","session":"\#(session)","payload":\#(payload)}"#)
      await settleMainQueue()
    }
    let viewer = try #require(model.openViewer(path: path, in: microspace.id))
    await start("viewer", session: "v1")
    let columns = model.selectedRow?.columns.count
    model.editViewer(viewer.id)
    await start("editor", session: "e1")
    await event(#"{"type":"editor-role","role":"writer"}"#, session: "e1")
    await event(#"{"type":"editor-state","state":"ok","rev":1,"saved_rev":1}"#, session: "e1")
    let text = "# Notes\\nOne editor, full width.\\n"
    await event(
      #"{"type":"editor-content","rev":1,"path":"\#(path)","media_type":"text/markdown","size":32,"sha256":"s","modified":"2026-11-13T01:20:00+11:00","chunk":0,"chunks":1,"data":"\#(text)"}"#,
      session: "e1")

    #expect(model.selectedRow?.columns.count == columns, "no column added to the row")
    #expect(model.stripColumns.isEmpty)
    let item = Placed.editor(microspace: microspace.id, path: path)
    let editor = try #require(model.viewer(placed: item))
    #expect(model.isPanelEditor(editor))
    let panels = try #require(model.selectedPanels)
    let size = NSSize(width: 900, height: 560)
    let window = QuietWindow(
      contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless],
      backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.appearance = NSAppearance(named: .darkAqua)
    let host = NSHostingView(
      rootView: FileSessionPaneView(
        viewer: viewer, files: model.sidePanelFiles(of: viewer), isSelected: true,
        window: panels.window, agent: nil
      )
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
    let directory = OutsideFileViewerAloneSnapshotTests.directory
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    try png.write(to: directory.appendingPathComponent("edit-in-place.png"))
    #expect(png.count > 1000)
  }
}
