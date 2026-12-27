import AppKit
import MicroProtocol
import SwiftUI
import Testing
import MacsTestSupport

@testable import fx_macroscope
import MacsModel
@testable import MacsTerminal
import MacroHarness

/// Only the human's own clicks and keys move the keyboard (fx-agents-arch backlog
/// `20261121074658-macs-focus-stolen`): with the keyboard somewhere else in the window (the
/// navigator, another field), an agent ending its turn, in the shown pane or a hidden one,
/// leaves it there; a switch of the shown pane (a navigator click) still gives the new pane's
/// composer the keyboard. Built on the real `PaneDeck`, two transcript panes in it, and a
/// plain field standing in for the navigator. Host-only: it needs a real, key window.
@MainActor
@Suite(
  .serialized, .outsideWindows,
  .enabled(if: outsideTestsEnabled, "needs a real NSWindow; run via swift-test-outside"))
struct OutsideComposerFocusTests {
  final class Channel: MicaChannel {
    var deliver: (@MainActor (MicaChannelEvent) -> Void)?
    func start(_ deliver: @escaping @MainActor (MicaChannelEvent) -> Void) throws {
      self.deliver = deliver
    }
    func send(_ input: MicaInput) {}
    func end() {}
    var processID: pid_t? { nil }
  }

  @MainActor struct Scene {
    let window: NSWindow
    let deck: PaneDeck
    let panes: [ProtocolPane]
    let other: NSTextField
    let keep: [Channel]

    var responder: NSResponder? { window.firstResponder }

    /// Whether `pane`'s composer holds the keyboard: the field editor is in its view.
    func composerHasKeyboard(_ pane: ProtocolPane) -> Bool {
      guard let editor = window.firstResponder as? NSTextView else { return false }
      return editor.isDescendant(of: pane.view)
    }

    /// Whether the stand-in field holds the keyboard (as its field editor's delegate).
    var otherHasKeyboard: Bool {
      (window.firstResponder as? NSTextView)?.delegate === other || window.firstResponder === other
    }
  }

  private func prompt(_ pane: ProtocolPane) {
    pane.receive(.output(.message(.testPrompt())))
  }

  private func pane() -> (ProtocolPane, Channel) {
    let channel = Channel()
    let pane = ProtocolPane { NSHostingView(rootView: AgentPaneBody(pane: $0)) }
    pane.agentChannel = { channel }
    pane.start(LaunchCommand(executable: "/usr/bin/true", arguments: [], environment: [:]))
    pane.receive(.output(.message(.title(activity: .idle))))
    prompt(pane)
    return (pane, channel)
  }

  /// A key window: the stand-in field on top, the deck below it showing the first of two
  /// panes, both at their prompt.
  private func scene() async throws -> Scene {
    _ = NSApplication.shared
    NSApp.setActivationPolicy(.accessory)
    let (first, one) = pane()
    let (second, two) = pane()
    let window = QuietWindow(
      contentRect: NSRect(x: 100, y: 100, width: 600, height: 560),
      styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    let content = NSView(frame: NSRect(x: 0, y: 0, width: 600, height: 560))
    let other = NSTextField(frame: NSRect(x: 10, y: 524, width: 300, height: 24))
    let deck = PaneDeck(frame: NSRect(x: 0, y: 0, width: 600, height: 510))
    deck.autoresizingMask = [.width, .height]
    content.addSubview(other)
    content.addSubview(deck)
    window.contentView = content
    deck.show(first, among: [first, second])
    window.makeKeyAndOrderFront(nil)
    try await Task.sleep(for: .milliseconds(500))
    return Scene(window: window, deck: deck, panes: [first, second], other: other, keep: [one, two])
  }

  /// The keyboard goes to the stand-in, as a click on it would.
  private func focusOther(_ scene: Scene) async throws {
    ComposerFocus.noteUserEvent(in: scene.window)
    scene.window.makeFirstResponder(scene.other)
    try await Task.sleep(for: .milliseconds(200))
    try #require(scene.otherHasKeyboard, "the stand-in field took the keyboard")
  }

  /// A turn: the message sent, then the prompt back.
  private func turn(_ pane: ProtocolPane) async throws {
    pane.submit("hello")
    try await Task.sleep(for: .milliseconds(200))
    prompt(pane)
    try await Task.sleep(for: .milliseconds(400))
  }

  @Test func theShownComposerHasTheKeyboardAtFirst() async throws {
    let scene = try await scene()
    defer { scene.window.close() }
    let has = scene.composerHasKeyboard(scene.panes[0])
    #expect(
      has,
      "the shown pane's composer has the keyboard, not \(String(describing: scene.responder)); key \(scene.window.isKeyWindow), app key window \(String(describing: NSApp.keyWindow))")
  }

  @Test func aHiddenPanesTurnEndingLeavesTheKeyboardWhereItIs() async throws {
    let scene = try await scene()
    defer { scene.window.close() }
    try await focusOther(scene)
    try await turn(scene.panes[1])
    #expect(scene.otherHasKeyboard, "the keyboard moved to \(String(describing: scene.responder))")
    #expect(!scene.composerHasKeyboard(scene.panes[1]), "the hidden pane's composer took it")
  }

  @Test func aHiddenPanesTurnEndingLeavesTheShownComposerItsKeyboard() async throws {
    let scene = try await scene()
    defer { scene.window.close() }
    try #require(scene.composerHasKeyboard(scene.panes[0]))
    try await turn(scene.panes[1])
    #expect(scene.composerHasKeyboard(scene.panes[0]), "the keyboard moved to \(String(describing: scene.responder))")
  }

  @Test func theShownPanesTurnEndingLeavesTheKeyboardElsewhere() async throws {
    let scene = try await scene()
    defer { scene.window.close() }
    try await focusOther(scene)
    scene.panes[0].submit("hello")
    try await Task.sleep(for: .milliseconds(200))
    try await focusOther(scene)
    prompt(scene.panes[0])
    try await Task.sleep(for: .milliseconds(400))
    #expect(scene.otherHasKeyboard, "the keyboard moved to \(String(describing: scene.responder))")
  }

  @Test func aFocusRequestOnAHiddenPaneLeavesTheKeyboard() async throws {
    let scene = try await scene()
    defer { scene.window.close() }
    try await focusOther(scene)
    scene.panes[1].transcript.requestFocus()
    try await Task.sleep(for: .milliseconds(400))
    #expect(scene.otherHasKeyboard, "the keyboard moved to \(String(describing: scene.responder))")
  }

  /// arch/reviewer's fix 1: the deck hides its other panes but keeps them in the window, so
  /// with nothing holding the keyboard (the window itself the first responder) a hidden
  /// pane's turn ending or focus request must still leave it be.
  @Test func aHiddenPaneTakesNothingFromAWindowHoldingNothing() async throws {
    let scene = try await scene()
    defer { scene.window.close() }
    ComposerFocus.noteUserEvent(in: scene.window)
    scene.window.makeFirstResponder(nil)
    try await Task.sleep(for: .milliseconds(200))
    try #require(scene.window.firstResponder === scene.window, "the window holds nothing")
    try await turn(scene.panes[1])
    scene.panes[1].transcript.requestFocus()
    try await Task.sleep(for: .milliseconds(400))
    let still = scene.window.firstResponder === scene.window
    #expect(still, "the hidden pane took the keyboard: \(String(describing: scene.responder))")
  }

  /// A source-list table, as `SidebarClickFocus` knows the navigator, holding the keyboard.
  private func navigator(in scene: Scene) async throws -> NSTableView {
    let table = KeyTable(frame: NSRect(x: 320, y: 524, width: 200, height: 24))
    table.style = .sourceList
    scene.window.contentView?.addSubview(table)
    ComposerFocus.noteUserEvent(in: scene.window)
    scene.window.makeFirstResponder(table)
    try await Task.sleep(for: .milliseconds(200))
    try #require(scene.window.firstResponder === table, "the navigator holds the keyboard")
    return table
  }

  /// An empty table refuses the keyboard; the navigator's, with rows, takes it.
  private final class KeyTable: NSTableView {
    override var acceptsFirstResponder: Bool { true }
  }

  /// The explorer's hold: a pane shown from the navigator leaves the keyboard in it.
  @Test func aPaneShownFromTheNavigatorLeavesItTheKeyboard() async throws {
    let scene = try await scene()
    defer { scene.window.close() }
    let table = try await navigator(in: scene)
    scene.deck.show(scene.panes[1], among: scene.panes)
    try await Task.sleep(for: .milliseconds(500))
    let kept = scene.window.firstResponder === table
    #expect(kept, "the keyboard moved to \(String(describing: scene.responder))")
  }

  /// arch/reviewer's fix 2: a new agent the human asked for (⌘T) takes the keyboard on its first
  /// showing, past the navigator's hold; once only.
  @Test func aNewAgentTakesTheKeyboardFromTheNavigator() async throws {
    let scene = try await scene()
    defer { scene.window.close() }
    _ = try await navigator(in: scene)
    scene.panes[1].focusOnFirstShow = true
    scene.deck.show(scene.panes[1], among: scene.panes)
    try await Task.sleep(for: .milliseconds(500))
    let has = scene.composerHasKeyboard(scene.panes[1])
    #expect(has, "the keyboard is in \(String(describing: scene.responder))")
    #expect(!scene.panes[1].takeFocusOnFirstShow(), "the first showing used it up")
  }

  /// A question the composer had the keyboard for: the card takes it as it replaces the
  /// composer, and the composer has it back when the prompt returns.
  @Test func aQuestionAndThePromptAfterItKeepTheKeyboardInThePane() async throws {
    let scene = try await scene()
    defer { scene.window.close() }
    let pane = scene.panes[0]
    try #require(scene.composerHasKeyboard(pane))
    // The human has typed in the window: only the pane's own keyboard lets the card take it.
    ComposerFocus.noteUserEvent(in: scene.window)
    pane.submit("hello")
    try await Task.sleep(for: .milliseconds(200))
    pane.receive(.output(.message(.reply(request: "which one?"))))
    try await Task.sleep(for: .milliseconds(500))
    #expect(scene.composerHasKeyboard(pane), "the card's field has it: \(String(describing: scene.responder))")
    pane.submit("that one")
    try await Task.sleep(for: .milliseconds(200))
    prompt(pane)
    try await Task.sleep(for: .milliseconds(500))
    #expect(scene.composerHasKeyboard(pane), "the composer has it back: \(String(describing: scene.responder))")
  }

  /// A window whose deck shows one pane drawn as the deck draws it (`FolderPaneView`), at its
  /// prompt, in Columns (so showing it asks for the keyboard, not the tab in front), with a
  /// stand-in field above the deck; made key and front.
  @MainActor struct FolderWindow {
    let window: NSWindow
    let pane: ProtocolPane
    let field: NSTextField
    let keep: Channel

    var composerHasKeyboard: Bool {
      (window.firstResponder as? NSTextView)?.isDescendant(of: pane.view) ?? false
    }
    var fieldHasKeyboard: Bool {
      (window.firstResponder as? NSTextView)?.delegate === field || window.firstResponder === field
    }
  }

  private func folderWindow(at origin: NSPoint) -> FolderWindow {
    let channel = Channel()
    let pane = ProtocolPane { FolderPaneView(pane: $0) }
    pane.agentChannel = { channel }
    pane.start(LaunchCommand(executable: "/usr/bin/true", arguments: [], environment: [:]))
    pane.receive(.output(.message(.title(activity: .idle))))
    prompt(pane)
    AgentPanels.folder(pane).setArrangement(.columns)
    let window = QuietWindow(
      contentRect: NSRect(origin: origin, size: NSSize(width: 600, height: 560)),
      styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    let content = NSView(frame: NSRect(x: 0, y: 0, width: 600, height: 560))
    let field = NSTextField(frame: NSRect(x: 10, y: 524, width: 300, height: 24))
    let deck = PaneDeck(frame: NSRect(x: 0, y: 0, width: 600, height: 510))
    deck.autoresizingMask = [.width, .height]
    content.addSubview(field)
    content.addSubview(deck)
    window.contentView = content
    deck.show(pane, among: [pane])
    window.makeKeyAndOrderFront(nil)
    return FolderWindow(window: window, pane: pane, field: field, keep: channel)
  }

  /// ComposerFocus's other-window check (fx-agents-arch backlog 163906): a focus request for
  /// a pane in a window behind the key one leaves that window's keyboard where the human left
  /// it, and the key window's too; once its window is key, the same request is answered.
  @Test func aFocusRequestMovesNothingInAWindowBehind() async throws {
    _ = NSApplication.shared
    NSApp.setActivationPolicy(.accessory)
    let a = folderWindow(at: NSPoint(x: 100, y: 100))
    defer { a.window.close() }
    let b = folderWindow(at: NSPoint(x: 160, y: 140))
    defer { b.window.close() }
    // Each deck's showing asks for the keyboard a main-queue turn later: let it settle first.
    try await Task.sleep(for: .milliseconds(400))
    ComposerFocus.noteUserEvent(in: a.window)
    a.window.makeFirstResponder(a.field)
    b.window.makeKeyAndOrderFront(nil)
    try await Task.sleep(for: .milliseconds(200))
    try #require(a.fieldHasKeyboard, "A's field has A's keyboard, not \(String(describing: a.window.firstResponder))")
    try #require(b.composerHasKeyboard, "B's composer has B's keyboard, not \(String(describing: b.window.firstResponder))")

    a.pane.transcript.requestFocus()
    try await Task.sleep(for: .milliseconds(400))
    #expect(a.fieldHasKeyboard, "A's keyboard moved to \(String(describing: a.window.firstResponder))")

    // The control: with A key, the same request takes A's keyboard, so it was live.
    a.window.makeKeyAndOrderFront(nil)
    try await Task.sleep(for: .milliseconds(200))
    a.pane.transcript.requestFocus()
    try await Task.sleep(for: .milliseconds(400))
    #expect(a.composerHasKeyboard, "A's composer took A's keyboard, not \(String(describing: a.window.firstResponder))")
  }

  /// S9 part B step 5: an agent in Tabs with one of the window's slots in front shows
  /// nothing under its bar, so its composer gives up the keyboard (typing never goes to a
  /// hidden composer), and its conversation is no longer shown.
  /// A key window whose deck shows one pane drawn as the deck draws it (`FolderPaneView`, so
  /// with its tab bar in Tabs), at its prompt, with a shell, its composer holding the
  /// keyboard, and a viewer in the window's slot 1; in `arrangement`, chosen with no key
  /// (kept on the pane, the settings untouched).
  private func panelsScene(_ arrangement: PanelArrangement) async throws
    -> (pane: ProtocolPane, window: NSWindow, composer: () -> Bool, keep: Channel)
  {
    _ = NSApplication.shared
    NSApp.setActivationPolicy(.accessory)
    let channel = Channel()
    let pane = ProtocolPane { FolderPaneView(pane: $0) }
    pane.agentChannel = { channel }
    pane.start(LaunchCommand(executable: "/usr/bin/true", arguments: [], environment: [:]))
    pane.receive(.output(.message(.title(activity: .idle))))
    prompt(pane)
    pane.shells.update([HarnessShell(name: "1")])
    // The agent's row (153923): its conversation, then shell 1, in the window's own book.
    let key = AgentLayoutKey(microspace: "/ms", stamp: "2026-11-01-090000+1100")
    let panels = WindowPanels()
    let book = LayoutBook()
    panels.layouts = book
    pane.layoutKey = { key }
    let shell = RowColumn(.shell(microspace: key.microspace, stamp: key.stamp, name: "1"))
    book.setRow(ItemRow(columns: [RowColumn(.conversation), shell]), for: key.item)
    book.set(arrangement, for: key)
    let window = QuietWindow(
      contentRect: NSRect(x: 100, y: 100, width: 600, height: 560),
      styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    let deck = PaneDeck(frame: NSRect(x: 0, y: 0, width: 600, height: 560))
    window.contentView = deck
    deck.show(pane, among: [pane], windowPanels: panels)
    window.makeKeyAndOrderFront(nil)
    try await Task.sleep(for: .milliseconds(500))
    let composer = { (window.firstResponder as? NSTextView)?.isDescendant(of: pane.view) ?? false }
    return (pane, window, composer, channel)
  }

  /// The composer takes the keyboard, as a click on it would.
  private func focusComposer(_ pane: ProtocolPane, in window: NSWindow, _ composer: () -> Bool)
    async throws
  {
    ComposerFocus.noteUserEvent(in: window)
    pane.transcript.requestFocus()
    try await Task.sleep(for: .milliseconds(300))
    try #require(composer(), "the composer has the keyboard first, not \(String(describing: window.firstResponder))")
  }

  /// Step 4's review: in Columns with the shell's tab chosen, the composer holding the
  /// keyboard, ⌃⌘P to Tabs puts the shell in front without a change of front; the hidden
  /// composer must give up the keyboard all the same.
  @Test func aSwitchToTabsTakesTheKeyboardFromTheHiddenComposer() async throws {
    let (pane, window, composer, keep) = try await panelsScene(.columns)
    _ = keep
    defer { window.close() }
    let panels = AgentPanels.folder(pane)
    panels.select(.row(1))
    try await Task.sleep(for: .milliseconds(200))
    try await focusComposer(pane, in: window, composer)

    panels.setArrangement(.tabs)
    try await Task.sleep(for: .milliseconds(500))
    #expect(panels.front == .row(1))
    #expect(!composer(), "the keyboard left the hidden composer: \(String(describing: window.firstResponder))")
  }

  @Test func aRowColumnsTabInFrontTakesTheKeyboardFromTheComposer() async throws {
    let (pane, window, composer, keep) = try await panelsScene(.tabs)
    _ = keep
    defer { window.close() }
    try await focusComposer(pane, in: window, composer)

    let panels = AgentPanels.folder(pane)
    #expect(panels.tabs.last == .row(1), "the shell's column, from the agent's row")
    panels.select(.row(1))
    try await Task.sleep(for: .milliseconds(400))
    #expect(panels.front == .row(1))
    #expect(!composer(), "the keyboard left the hidden composer: \(String(describing: window.firstResponder))")
    let visible = PanelFront.visible(arrangement: panels.arrangement, front: panels.front)
    #expect(!visible.conversation, "the conversation's paneShown is false")
  }

  /// A click on the static transcript (its scroll view takes every click) asks for the
  /// pane's keyboard, which the composer answers: so it ends the explorer's active mode.
  @Test func aClickOnTheStaticTranscriptAsksForTheKeyboard() throws {
    let (pane, channel) = pane()
    _ = channel
    let controller = StaticTranscriptController(pane: pane)
    let before = pane.transcript.focusRequest
    let click = try #require(
      NSEvent.mouseEvent(
        with: .leftMouseDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0,
        context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
    controller.scrollView.mouseDown(with: click)
    #expect(pane.transcript.focusRequest == before + 1)
  }

  /// A navigator click on another item: the deck shows it, and its composer takes the
  /// keyboard (the stand-in is not the sidebar's list, so the deck does not hold back).
  @Test func showingAnotherPaneGivesItsComposerTheKeyboard() async throws {
    let scene = try await scene()
    defer { scene.window.close() }
    try await focusOther(scene)
    scene.deck.show(scene.panes[1], among: scene.panes)
    try await Task.sleep(for: .milliseconds(500))
    #expect(
      scene.composerHasKeyboard(scene.panes[1]),
      "the keyboard is on \(String(describing: scene.responder)); key \(scene.window.isKeyWindow), app key window \(String(describing: NSApp.keyWindow))")
  }
}
