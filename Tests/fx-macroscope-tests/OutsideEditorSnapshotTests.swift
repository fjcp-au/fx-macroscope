import EditorCore
import AppKit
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

/// Editors drawn in real windows and saved as `docs/screenshots/editor/<name>.png` for
/// The human to judge the editor by (arch's request `20261112131307-arch-macs`): the editor,
/// a reader's view and the merge view, fed the editor fixture's kind of frames over a
/// stand-in harness (the rows' marks went with the old sidebar view, macs-17). It checks
/// only that something was drawn; the pictures are the point. Host-only: it needs real
/// windows.
@MainActor
@Suite(
  .serialized, .outsideWindows,
  .enabled(if: outsideTestsEnabled, "needs a real NSWindow; run via swift-test-outside"))
struct OutsideEditorSnapshotTests {
  typealias FakeConnection = WindowHarnessTests.FakeConnection

  static let directory = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    .appendingPathComponent("docs/screenshots/editor")

  let root = "/fx-agents"
  let space = "/fx-agents/scopes/fx-macroscope"
  private let made = Made()
  final class Made { var value: [FakeConnection] = [] }

  private func settle() async {
    await settleMainQueue()
  }

  /// A window's model over a stand-in harness (`OutsideEditorKeyTests` shares it).
  func model() async throws -> (WindowManager, AppModel, FakeConnection) {
    let manager = WindowManager(
      notifier: nil, factory: FakeSessionPaneFactory(), hosts: HostStore(fileURL: nil))
    manager.validate = { .success($0) }
    let model = manager.makeModel()
    let made = self.made
    model.makeHarness = { root in
      WindowHarness(root: root) { _, deliver in
        let connection = FakeConnection(deliver: deliver)
        made.value.append(connection)
        return connection
      }
    }
    model.openTestMacrospace(
      root, microspaces: ["/fx-agents/_common/fx-agents-arch", space],
      conversations: [
        space: [
          Conversation(
            id: "2026-11-12-131307+1100-editor", lastActive: Date().addingTimeInterval(-60),
            lock: .free)
        ]
      ])
    try #require(model.windowHarness).start()
    let c = try #require(made.value.last)
    c.feed(
      #"{"type":"hello","protocol":1,"version":"1.1.0","kinds":["agent","mover","terminal","viewer","editor"],"root":"/fx-agents","client":1}"#
    )
    await settle()
    return (manager, model, c)
  }

  private func event(_ c: FakeConnection, _ session: String, _ payload: [String: Any]) async throws
  {
    let data = try JSONSerialization.data(withJSONObject: payload)
    c.feed(
      #"{"type":"event","session":"\#(session)","payload":\#(String(decoding: data, as: UTF8.self))}"#
    )
    await settle()
  }

  /// An editor of `path` started by this window, as `role`, holding `text`.
  func editor(
    _ model: AppModel, _ c: FakeConnection, path: String, session: String, role: String,
    text: String
  ) async throws -> ViewerSession {
    let microspace = try #require(model.store.microspaces.first { $0.name == "fx-macroscope" })
    let editor = try #require(model.openEditor(path: path, in: microspace.id))
    // Opening a file is asynchronous now: the start request goes out a turn later.
    await settle()
    let req = c.requests.last { $0["type"] as? String == "start" }?["req"] as? String ?? "?"
    c.feed(
      #"{"type":"started","req":"\#(req)","session":"\#(session)","kind":"editor","location":"scopes/fx-macroscope"}"#
    )
    await settle()
    try await event(c, session, ["type": "editor-role", "role": role])
    try await event(
      c, session, ["type": "editor-state", "state": "ok", "rev": 3, "saved_rev": 3])
    try await event(
      c, session,
      [
        "type": "editor-content", "rev": 3, "path": path, "media_type": "text/plain",
        "size": text.utf8.count, "sha256": "s", "modified": "2026-11-13T01:20:00+11:00",
        "chunk": 0, "chunks": 1, "data": text,
      ])
    return editor
  }

  private func draw(
    _ view: some View, size: NSSize, name: String, before: () async -> Void = {}
  ) async throws {
    let window = QuietWindow(
      contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless],
      backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    // The human runs dark.
    window.appearance = NSAppearance(named: .darkAqua)
    let host = NSHostingView(
      rootView: view.environment(\.controlActiveState, .key)
        .frame(width: size.width, height: size.height))
    window.contentView = host
    window.orderFront(nil)
    defer { window.close() }
    try await Task.sleep(for: .milliseconds(700))
    await before()
    host.layoutSubtreeIfNeeded()
    // A cached display draws an editor's scroll view without its text, and out of place
    // (over the header); its PDF is right. So each one is taken as a PDF, left out of the
    // cached display, then drawn from its PDF into its place in the picture.
    let texts = Self.editorScrollViews(in: host).compactMap { scroll in
      NSPDFImageRep(data: scroll.dataWithPDF(inside: scroll.bounds)).map {
        (scroll, $0, scroll.convert(scroll.bounds, to: host))
      }
    }
    for (scroll, _, _) in texts { scroll.isHidden = true }
    let rep = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
    host.cacheDisplay(in: host.bounds, to: rep)
    for (scroll, _, _) in texts { scroll.isHidden = false }
    let context = try #require(NSGraphicsContext(bitmapImageRep: rep))
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = context
    for (_, pdf, place) in texts {
      var rect = place
      if host.isFlipped { rect.origin.y = host.bounds.height - rect.maxY }
      pdf.draw(in: rect)
    }
    NSGraphicsContext.restoreGraphicsState()
    let png = try #require(rep.representation(using: .png, properties: [:]))
    try FileManager.default.createDirectory(at: Self.directory, withIntermediateDirectories: true)
    try png.write(to: Self.directory.appendingPathComponent(name + ".png"))
    #expect(png.count > 1000)
  }

  private static func editorScrollViews(in view: NSView) -> [EditorScrollView] {
    view.subviews.flatMap { sub -> [EditorScrollView] in
      if let scroll = sub as? EditorScrollView { return [scroll] }
      return editorScrollViews(in: sub)
    }
  }

  static let notes = """
    # Editor sessions

    A text editor on one file, for the human: a sandboxed process holds the text,
    saves it a second after the last edit, and watches the file.

    ## What it is

    - one editor per file, shared across windows
    - the first watcher writes; the others read, with Take Over
    - a change on disk while edits wait asks for a merge

    ## Opening

    1. a viewer's Edit button
    2. File › Open for Editing… (⇧⌘O)
    3. a text file's link in a transcript (⌥-click: the other kind)
    4. Finder's Edit in FXMacroscope

    """

  @Test func theEditorAndAReadersView() async throws {
    _ = NSApplication.shared
    NSApp.setActivationPolicy(.accessory)
    let (manager, model, c) = try await model()
    let writer = try await editor(
      model, c, path: "docs/editor-notes.md", session: "e1", role: "writer", text: Self.notes)
    let document = try #require(writer.editor)
    // Typed, not yet saved: the header says Edited.
    #expect(document.edit([EditorChange(from: 17, to: 17, text: " (draft)")]))
    try await draw(
      EditorPaneView(viewer: writer, editor: document, isSelected: true).environment(model)
        .environment(manager), size: NSSize(width: 760, height: 520), name: "editor")

    let reader = try await editor(
      model, c, path: "Sources/fx-macroscope/App/AppModel.swift", session: "e2", role: "reader",
      text: """
        import Foundation

        /// One window's model: its macrospace, its sessions and its selection.
        @MainActor
        @Observable
        final class AppModel {
          var viewers: [ViewerSession] = []
          var offersEditors = false
          var closingEditorID: ViewerSession.ID?
        }

        """)
    try await draw(
      EditorPaneView(viewer: reader, editor: try #require(reader.editor), isSelected: true)
        .environment(model).environment(manager), size: NSSize(width: 760, height: 360),
      name: "reader")
  }

  /// The find bar (v1.95.0): a regular expression with a group, its matches highlighted
  /// and ticked beside the scroller, the second current, the replacement row open.
  @Test func findAndReplace() async throws {
    _ = NSApplication.shared
    NSApp.setActivationPolicy(.accessory)
    let (manager, model, c) = try await model()
    let writer = try await editor(
      model, c, path: "docs/editor-notes.md", session: "e1", role: "writer", text: Self.notes)
    let document = try #require(writer.editor)
    let controller = EditorTextController()
    try await draw(
      EditorPaneView(viewer: writer, editor: document, isSelected: true, controller: controller)
        .environment(model).environment(manager), size: NSSize(width: 760, height: 520),
      name: "find"
    ) {
      let find = controller.find
      find.sharedFind = nil
      find.show(replace: true)
      find.options.regex = true
      find.query = #"(one|the) (\w+)"#
      find.replacement = "$2 $1"
      await find.settled()
      await find.next()
      try? await Task.sleep(for: .milliseconds(300))
    }
    #expect(controller.find.matches.count > 2)
    #expect(controller.find.status.hasPrefix("2 of"))
  }

  /// Places (v1.96.0): ⌘J's bar open, a link's line revealed and flashing, the header's
  /// position.
  @Test func goToLine() async throws {
    _ = NSApplication.shared
    NSApp.setActivationPolicy(.accessory)
    let (manager, model, c) = try await model()
    let writer = try await editor(
      model, c, path: "docs/editor-notes.md", session: "e1", role: "writer", text: Self.notes)
    let document = try #require(writer.editor)
    let controller = EditorTextController()
    writer.reveal(EditorPlace(line: 9, column: 3))
    try await draw(
      EditorPaneView(viewer: writer, editor: document, isSelected: true, controller: controller)
        .environment(model).environment(manager), size: NSSize(width: 760, height: 520),
      name: "go-to-line"
    ) {
      controller.jump.show()
      controller.jump.entry = "14:4"
      try? await Task.sleep(for: .milliseconds(150))
    }
    #expect(writer.placeRequest == nil, "the pane took the link's line")
    #expect(controller.caret.position?.line == 9)
    #expect(controller.caret.position?.column == 3)
  }

  /// The visualisation (v1.97.0): tabs' arrows, a mixed file's odd endings tagged and
  /// noted in the header, invisible characters marked, a long line running on past
  /// the edge (no wrap; the text scrolls sideways).
  @Test func theVisualisation() async throws {
    _ = NSApplication.shared
    NSApp.setActivationPolicy(.accessory)
    let (manager, model, c) = try await model()
    let text = [
      "[editor]\n",
      "\tkeys = \"text\"\n",
      "\t\tfind = true\r\n",
      "places = 4\r\n",
      "\n",
      "# A zero\u{200B}width space, and an override: \u{202E}abc\u{202C} here\n",
      "    note = \"a long line, indented, that does not wrap: it runs on past the edge of the view, and the text scrolls sideways to reach the rest of it\"\n",
      "end = 1\n",
    ].joined()
    let writer = try await editor(
      model, c, path: "docs/visuals.toml", session: "e1", role: "writer", text: text)
    let document = try #require(writer.editor)
    let controller = EditorTextController()
    try await draw(
      EditorPaneView(viewer: writer, editor: document, isSelected: true, controller: controller)
        .environment(model).environment(manager), size: NSSize(width: 620, height: 300),
      name: "visualisation")
    #expect(controller.caret.lineEndings == "Mixed LF/CRLF")
  }

  /// Two views of one editor (v1.98.0, `EditorPeers`): typing in one lands in the other's
  /// text in place, and back, with one undo history.
  @Test func twoViewsOfAnEditorAreInStep() async throws {
    _ = NSApplication.shared
    NSApp.setActivationPolicy(.accessory)
    let (manager, model, c) = try await model()
    let writer = try await editor(
      model, c, path: "docs/editor-notes.md", session: "e1", role: "writer", text: Self.notes)
    let document = try #require(writer.editor)
    func window(at x: CGFloat) -> QuietWindow {
      let window = QuietWindow(
        contentRect: NSRect(x: x, y: 0, width: 640, height: 420), styleMask: [.titled],
        backing: .buffered, defer: false)
      window.isReleasedWhenClosed = false
      window.contentView = NSHostingView(
        rootView: EditorPaneView(viewer: writer, editor: document, isSelected: true)
          .environment(model).environment(manager))
      window.orderFront(nil)
      return window
    }
    let main = window(at: 0)
    defer { main.close() }
    let second = window(at: 660)
    defer { second.close() }
    try await Task.sleep(for: .milliseconds(700))
    func textView(_ window: NSWindow) throws -> EditorTextView {
      let root = try #require(window.contentView)
      let scroll = try #require(Self.editorScrollViews(in: root).first)
      return try #require(scroll.documentView as? EditorTextView)
    }
    let mainText = try textView(main)
    let otherText = try textView(second)
    #expect(mainText !== otherText)
    #expect(otherText.plainText == Self.notes)
    #expect(writer.editorPeers.coordinators.count == 2)
    otherText.textSelection = NSRange(location: 0, length: 0)
    otherText.insertText("NEW ", replacementRange: NSRange(location: NSNotFound, length: 0))
    #expect(document.text == "NEW " + Self.notes)
    #expect(mainText.plainText == "NEW " + Self.notes, "the main pane follows the other window")
    mainText.textSelection = NSRange(location: 0, length: 0)
    mainText.insertText(">", replacementRange: NSRange(location: NSNotFound, length: 0))
    #expect(otherText.plainText == ">NEW " + Self.notes, "and the other window the main pane")
    #expect(mainText.undoManager === otherText.undoManager, "one history")
    // The app drops a pane's view when it goes; the test's window outlives its close.
    second.contentView = nil
    second.close()
    try await Task.sleep(for: .milliseconds(500))
    #expect(writer.editorPeers.coordinators.count == 1, "the window's view went with it")
    #expect(mainText.plainText == document.text)
  }

  @Test func theMergeView() async throws {
    _ = NSApplication.shared
    NSApp.setActivationPolicy(.accessory)
    let (manager, model, c) = try await model()
    let mine = "# My notes\nHello, world\nAgent line.\nMore of mine.\n"
    let editor = try await editor(
      model, c, path: "docs/notes.md", session: "e1", role: "writer", text: mine)
    try await event(
      c, "e1",
      [
        "type": "editor-state", "state": "merging",
        "detail": ["message": "Changed on disk while your edits waited"], "rev": 3,
        "saved_rev": 2,
      ])
    try await event(
      c, "e1",
      [
        "type": "editor-merge", "yours_rev": 3, "sha256": "85f8",
        "modified": "2026-11-13T01:41:00+11:00",
        "differences": [
          ["yours": ["from": 0, "to": 11], "disk": ["from": 0, "to": 8]],
          ["yours": ["from": 24, "to": 36], "disk": ["from": 21, "to": 41]],
          ["yours": ["from": 36, "to": 50], "disk": ["from": 41, "to": 41]],
        ],
        "chunk": 0, "chunks": 1, "data": "# Notes\nHello, world\nAgent line, edited.\n",
      ])
    let document = try #require(editor.editor)
    #expect(document.merge?.differences.count == 3)
    try await draw(
      EditorPaneView(viewer: editor, editor: document, isSelected: true).environment(model)
        .environment(manager), size: NSSize(width: 900, height: 360), name: "merge")
  }
}
