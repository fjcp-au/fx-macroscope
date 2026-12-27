import AppKit
import MicroProtocol
import SwiftUI
import Testing
import MacsTestSupport

@testable import fx_macroscope
import MacsModel
@testable import MacsTerminal

/// The composer's ↑/↓ in a real window (fx-agents-arch backlog
/// `20261107004005-up-arrow-multiline`): in a multi-line draft the arrows move the
/// caret, and walk the history only from the first line (↑) or the last (↓); a long line
/// that wraps counts by its visual lines; ↓ back from the history gives the draft back
/// exactly. Keys go through `NSApplication.sendEvent`, where the composer's monitor
/// sees them. Host-only: it needs a laid-out window. The composer is the same view on
/// the direct and the harness paths (`AgentPaneBody` over either channel).
@MainActor
@Suite(
  .serialized, .outsideWindows,
  .enabled(if: outsideTestsEnabled, "needs a real NSWindow; run via swift-test-outside"))
struct OutsideComposerArrowTests {
  final class Channel: MicaChannel {
    var deliver: (@MainActor (MicaChannelEvent) -> Void)?
    func start(_ deliver: @escaping @MainActor (MicaChannelEvent) -> Void) throws {
      self.deliver = deliver
    }
    func send(_ input: MicaInput) {}
    func end() {}
    var processID: pid_t? { nil }
  }

  @MainActor struct Composer {
    let pane: ProtocolPane
    let window: NSWindow
    let editor: NSTextView
    let keep: Channel

    var text: String { editor.string }
    var caret: Int { editor.selectedRange().location }
  }

  private func prompt(_ pane: ProtocolPane) {
    pane.receive(
      .output(.message(.testPrompt())))
  }

  /// A session at its prompt with `history` sent, `draft` in the composer, its field
  /// focused, in a key window `width` wide.
  private func composer(
    history: [String], draft: String, width: CGFloat = 600
  ) async throws -> Composer {
    _ = NSApplication.shared
    NSApp.setActivationPolicy(.accessory)
    let channel = Channel()
    let pane = ProtocolPane { NSHostingView(rootView: AgentPaneBody(pane: $0)) }
    pane.agentChannel = { channel }
    pane.start(LaunchCommand(executable: "/usr/bin/true", arguments: [], environment: [:]))
    pane.receive(.output(.message(.title(activity: .idle))))
    for entry in history {
      prompt(pane)
      pane.submit(entry)
    }
    prompt(pane)
    pane.draft = draft
    let window = QuietWindow(
      contentRect: NSRect(x: 100, y: 100, width: width, height: 500),
      styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.contentView = pane.view
    try await makeKey(window)
    try await Task.sleep(for: .milliseconds(500))
    let editor = try #require(window.firstResponder as? NSTextView, "the composer has the keyboard")
    #expect(editor.string == draft)
    return Composer(pane: pane, window: window, editor: editor, keep: channel)
  }

  /// Brings the window under test front (`.outsideWindows` keeps other suites' windows
  /// away while it's up).
  private func makeKey(_ window: NSWindow) async throws {
    window.makeKeyAndOrderFront(nil)
    try await Task.sleep(for: .milliseconds(100))
  }

  private func arrow(up: Bool, in composer: Composer) async throws {
    let character = String(UnicodeScalar(up ? 0xF700 : 0xF701)!)
    for type in [NSEvent.EventType.keyDown, .keyUp] {
      let event = NSEvent.keyEvent(
        with: type, location: .zero, modifierFlags: [.numericPad, .function], timestamp: 0,
        windowNumber: composer.window.windowNumber, context: nil, characters: character,
        charactersIgnoringModifiers: character, isARepeat: false, keyCode: up ? 126 : 125)!
      NSApp.sendEvent(event)
    }
    try await Task.sleep(for: .milliseconds(200))
  }

  private func place(_ caret: Int, in composer: Composer) {
    composer.editor.setSelectedRange(NSRange(location: caret, length: 0))
  }

  private func line(of caret: Int, in text: String) -> Int {
    text.utf16.prefix(caret).filter { $0 == 10 }.count
  }

  @Test func upOnAMiddleLineMovesTheCaretNotTheHistory() async throws {
    let draft = "one\ntwo\nthree"
    let composer = try await composer(history: ["sent"], draft: draft)
    defer { composer.window.close() }
    place((draft as NSString).length, in: composer)
    try await arrow(up: true, in: composer)
    #expect(composer.text == draft)
    #expect(composer.pane.historyIndex == nil)
    #expect(line(of: composer.caret, in: draft) == 1, "up a line, to \"two\"")
  }

  @Test func downOnAMiddleLineMovesTheCaret() async throws {
    let draft = "one\ntwo\nthree"
    let composer = try await composer(history: ["sent"], draft: draft)
    defer { composer.window.close() }
    place(1, in: composer)
    try await arrow(up: false, in: composer)
    #expect(composer.text == draft)
    #expect(line(of: composer.caret, in: draft) == 1)
  }

  @Test func upOnTheFirstLineRecalls() async throws {
    let composer = try await composer(history: ["older", "newest"], draft: "one\ntwo")
    defer { composer.window.close() }
    place(1, in: composer)
    try await arrow(up: true, in: composer)
    #expect(composer.text == "newest")
    #expect(composer.pane.historyIndex == 1)
  }

  @Test func downBackRestoresAMultiLineDraftExactly() async throws {
    let draft = "line one\n\nline three\n  indented, trailing space "
    let composer = try await composer(history: ["older"], draft: draft)
    defer { composer.window.close() }
    place(2, in: composer)
    try await arrow(up: true, in: composer)
    #expect(composer.text == "older")
    try await arrow(up: false, in: composer)
    #expect(composer.text == draft)
    #expect(composer.pane.draft == draft)
    #expect(composer.pane.historyIndex == nil)
    #expect(composer.caret == (draft as NSString).length, "the caret at the end")
  }

  @Test func aRecalledMultiLineEntryIsClimbedThenWalkedOnFromItsLastLine() async throws {
    let entry = "multi\nline\nentry"
    let composer = try await composer(history: ["first", entry], draft: "")
    defer { composer.window.close() }
    try await arrow(up: true, in: composer)
    #expect(composer.text == entry)
    #expect(
      composer.caret == (entry as NSString).length, "a recalled entry puts the caret at its end")
    try await arrow(up: true, in: composer)
    #expect(composer.text == entry, "↑ on its last line climbs it")
    #expect(line(of: composer.caret, in: entry) == 1)
    try await arrow(up: false, in: composer)
    #expect(composer.text == entry, "↓ from a middle line moves the caret")
    #expect(line(of: composer.caret, in: entry) == 2)
    try await arrow(up: false, in: composer)
    #expect(composer.text == "", "↓ on the last line walks forward, home to the empty draft")
    #expect(composer.pane.historyIndex == nil)
  }

  @Test func aLongLineThatWrapsCountsByItsVisualLines() async throws {
    let draft = Array(repeating: "wrapping words", count: 30).joined(separator: " ")
    let composer = try await composer(history: ["sent"], draft: draft, width: 300)
    defer { composer.window.close() }
    place((draft as NSString).length, in: composer)
    try await arrow(up: true, in: composer)
    #expect(composer.text == draft, "the caret went up a visual line")
    #expect(composer.pane.historyIndex == nil)
    #expect(composer.caret < (draft as NSString).length)
    place(3, in: composer)
    try await arrow(up: true, in: composer)
    #expect(composer.text == "sent", "from the first visual line, ↑ recalls")
  }
}
