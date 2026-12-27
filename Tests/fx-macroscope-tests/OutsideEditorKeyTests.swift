import AppKit
import EditorCore
import Foundation
import MacroHarness
import MacsSharedCore
import MicroProtocol
import SwiftUI
import Testing
import MacsTestSupport
@testable import MacsEditor

@testable import fx_macroscope
import MacsModel

/// The panes' keys reach them through SwiftUI (review of macs-5, item 113359): an AppKit
/// pane under `NSHostingView` answers ⌘J, ⌘F and ⇧⌘G from the window's
/// `performKeyEquivalent`, which walks the views before the main menu; a pane that isn't
/// the one showing answers none. Host-only: it needs a real window.
@MainActor
@Suite(
  .serialized, .outsideWindows,
  .enabled(if: outsideTestsEnabled, "needs a real NSWindow; run via swift-test-outside"))
struct OutsideEditorKeyTests {
  private let editors = OutsideEditorSnapshotTests()

  /// `view` in a window of its own, laid out.
  private func window(_ view: some View) async -> NSWindow {
    _ = NSApplication.shared
    NSApp.setActivationPolicy(.accessory)
    let window = QuietWindow(
      contentRect: NSRect(x: 0, y: 0, width: 760, height: 520), styleMask: [.borderless],
      backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.contentView = NSHostingView(rootView: view.frame(width: 760, height: 520))
    window.orderFront(nil)
    window.contentView?.layoutSubtreeIfNeeded()
    await settleMainQueue()
    return window
  }

  /// Presses `key` with exactly `modifiers` in `window`; says whether a view took it.
  private func press(
    _ key: String, _ modifiers: NSEvent.ModifierFlags, keyCode: UInt16, in window: NSWindow
  ) throws -> Bool {
    let event = try #require(
      NSEvent.keyEvent(
        with: .keyDown, location: .zero, modifierFlags: modifiers, timestamp: 0,
        windowNumber: window.windowNumber, context: nil, characters: key,
        charactersIgnoringModifiers: modifiers.contains(.shift) ? key.uppercased() : key,
        isARepeat: false, keyCode: keyCode))
    return window.performKeyEquivalent(with: event)
  }

  /// An editor pane, selected, its text shown.
  private func editorPane(isSelected: Bool) async throws -> (NSWindow, EditorTextController) {
    let (manager, model, c) = try await editors.model()
    let writer = try await editors.editor(
      model, c, path: "docs/editor-notes.md", session: "e1", role: "writer",
      text: OutsideEditorSnapshotTests.notes)
    let document = try #require(writer.editor)
    let controller = EditorTextController()
    controller.find.sharedFind = nil
    let window = await window(
      EditorPaneView(
        viewer: writer, editor: document, isSelected: isSelected, controller: controller
      ).environment(model).environment(manager))
    // The text view may come a turn after the pane.
    try? await Task.sleep(for: .milliseconds(300))
    return (window, controller)
  }

  @Test func theSelectedEditorTakesItsKeys() async throws {
    let (window, controller) = try await editorPane(isSelected: true)
    defer { window.close() }

    #expect(try press("j", .command, keyCode: 38, in: window))
    #expect(controller.jump.isShown)

    #expect(try press("f", .command, keyCode: 3, in: window))
    #expect(controller.find.isShown)

    let find = controller.find
    find.query = "editor"
    await find.settled()
    #expect(find.matches.count > 1)
    let wraps = find.wraps
    // ⇧⌘G from the first match goes back past the start, to the last.
    #expect(try press("g", [.command, .shift], keyCode: 5, in: window))
    for _ in 0..<50 where find.current != find.matches.count - 1 {
      try? await Task.sleep(for: .milliseconds(20))
    }
    #expect(find.current == find.matches.count - 1)
    #expect(find.wraps == wraps + 1)
  }

  @Test func anEditorNotShowingTakesNone() async throws {
    let (window, controller) = try await editorPane(isSelected: false)
    defer { window.close() }

    #expect(try !press("j", .command, keyCode: 38, in: window))
    #expect(try !press("f", .command, keyCode: 3, in: window))
    #expect(try !press("g", [.command, .shift], keyCode: 5, in: window))
    #expect(!controller.jump.isShown)
    #expect(!controller.find.isShown)
  }

  /// ⌘F in a PDF goes to its search field, through the same hosting as the viewer pane.
  @Test func aPdfsSearchFieldTakesCommandF() async throws {
    let pdf = PDFViewerView(controls: ViewerControls())
    let file = ViewerFile(
      seq: 1, path: "docs/report.pdf", mediaType: "application/pdf",
      data: ViewerFixtures.pdf(pages: 2))
    let window = await window(HostedPDF(view: pdf))
    defer { window.close() }

    pdf.update(file: file, isSelected: false)
    #expect(try !press("f", .command, keyCode: 3, in: window))

    pdf.update(file: file, isSelected: true)
    #expect(try press("f", .command, keyCode: 3, in: window))
    // A search field's editor is the field editor, whose delegate is the field.
    let responder = window.firstResponder
    #expect(
      responder === pdf.searchField
        || (responder as? NSText)?.delegate === pdf.searchField)
  }
}

/// A PDF viewer under SwiftUI, as `ViewerPaneView` puts its format's view.
private struct HostedPDF: NSViewRepresentable {
  let view: PDFViewerView
  func makeNSView(context: Context) -> PDFViewerView { view }
  func updateNSView(_ view: PDFViewerView, context: Context) {}
}
