import AppKit
import MacroHarness
import MacsModel
import MacsTestSupport
import SwiftUI
import Testing

@testable import fx_macroscope

/// An agent's panels as tabs (S9 part B step 4), in a real window: a Columns↔Tabs switch
/// keeps the transcript (the structural must: no rebuild), and the View menu's keys reach
/// the panel items. Host-only: it needs a real window and the menu's key matching.
@MainActor
@Suite(
  .serialized, .outsideWindows,
  .enabled(if: outsideTestsEnabled, "needs a real NSWindow; run via swift-test-outside"))
struct OutsidePanelTabsTests {
  private func wait(
    for what: String, seconds: Double = 5, until done: () -> Bool
  ) async throws {
    let deadline = ContinuousClock.now + .seconds(seconds)
    while !done() {
      try #require(ContinuousClock.now < deadline, "\(what): not within \(seconds) s")
      try await Task.sleep(for: .milliseconds(50))
    }
  }

  /// The transcript's scroll view: the one with the tallest document.
  private func scrollView(in view: NSView) -> NSScrollView? {
    var found: [NSScrollView] = []
    var queue = [view]
    while !queue.isEmpty {
      let next = queue.removeFirst()
      if let scroll = next as? NSScrollView { found.append(scroll) }
      queue.append(contentsOf: next.subviews)
    }
    return found.max { ($0.documentView?.frame.height ?? 0) < ($1.documentView?.frame.height ?? 0) }
  }

  @Test("a Columns↔Tabs switch keeps the same transcript")
  func switchingKeepsTheTranscript() async throws {
    _ = NSApplication.shared
    NSApp.setActivationPolicy(.accessory)
    let pane = ProtocolPane(activityInterval: 3600)
    for index in 0..<80 {
      pane.transcript.note("note \(index): " + String(repeating: "words ", count: 12))
    }
    pane.shells.update([HarnessShell(name: "1")])
    pane.agentID = UUID()
    // The agent's row (153923): its conversation, then shell 1, in the window's own book.
    let key = AgentLayoutKey(microspace: "/ms", stamp: "2026-11-01-090000+1100")
    let window = WindowPanels()
    let book = LayoutBook()
    window.layouts = book
    pane.windowPanels = window
    pane.layoutKey = { key }
    let shell = RowColumn(.shell(microspace: key.microspace, stamp: key.stamp, name: "1"))
    book.setRow(ItemRow(columns: [RowColumn(.conversation), shell]), for: key.item)
    let panels = AgentPanels.folder(pane)

    let host = QuietWindow(
      contentRect: NSRect(x: 100, y: 100, width: 900, height: 500),
      styleMask: [.titled, .closable], backing: .buffered, defer: false)
    host.isReleasedWhenClosed = false
    host.contentView = NSHostingView(rootView: FolderSessionPaneView(pane: pane))
    host.orderFront(nil)
    defer { host.close() }
    let content = try #require(host.contentView)

    var found: NSScrollView?
    try await wait(for: "the transcript drawn") {
      found = scrollView(in: content)
      guard let found, let document = found.documentView else { return false }
      return document.frame.height > found.contentView.bounds.height * 2
    }
    let columns = try #require(found)

    panels.setArrangement(.tabs)
    try await Task.sleep(for: .milliseconds(400))
    #expect(panels.arrangement == .tabs)
    let tabs = try #require(scrollView(in: content))
    #expect(tabs === columns, "Tabs: the same transcript")
    #expect(tabs.window === host)

    // The shell's column in front and back: the transcript is hidden, not rebuilt.
    panels.select(.row(1))
    try await Task.sleep(for: .milliseconds(300))
    panels.select(.conversation)
    try await Task.sleep(for: .milliseconds(300))
    #expect(scrollView(in: content) === columns, "a tab switch: the same transcript")

    panels.setArrangement(.columns)
    try await Task.sleep(for: .milliseconds(400))
    #expect(scrollView(in: content) === columns, "back in Columns: the same transcript")
  }

  /// Stands in for `ViewMenuOwner`: records which Go item a key reached.
  private final class Recorder: NSObject, NSMenuItemValidation {
    var calls: [String] = []
    @objc func goBack(_ item: NSMenuItem) { calls.append("back") }
    @objc func goForward(_ item: NSMenuItem) { calls.append("forward") }
    @objc func showNextPanel(_ item: NSMenuItem) { calls.append("next") }
    @objc func showPreviousPanel(_ item: NSMenuItem) { calls.append("previous") }
    func validateMenuItem(_ item: NSMenuItem) -> Bool { true }
  }

  private func key(
    _ characters: String, ignoring: String, _ modifiers: NSEvent.ModifierFlags, code: UInt16
  ) -> NSEvent {
    NSEvent.keyEvent(
      with: .keyDown, location: .zero, modifierFlags: modifiers, timestamp: 0, windowNumber: 0,
      context: nil, characters: characters, charactersIgnoringModifiers: ignoring,
      isARepeat: false, keyCode: code)!
  }

  @Test("⌘⇧] and ⌘⇧[ reach the tabs, ⌘] and ⌘[ Forward and Back")
  func theKeysReachTheGoAndTabItems() throws {
    _ = NSApplication.shared
    let recorder = Recorder()
    let menu = NSMenu(title: "Go")
    for item in ViewMenuOwner.tabItems() + ViewMenuOwner.goItems() {
      item.target = recorder
      menu.addItem(item)
    }
    #expect(menu.performKeyEquivalent(with: key("}", ignoring: "}", [.command, .shift], code: 30)))
    #expect(menu.performKeyEquivalent(with: key("{", ignoring: "{", [.command, .shift], code: 33)))
    // The unshifted brackets are Back and Forward's, not the tabs'.
    #expect(menu.performKeyEquivalent(with: key("]", ignoring: "]", .command, code: 30)))
    #expect(menu.performKeyEquivalent(with: key("[", ignoring: "[", .command, code: 33)))
    #expect(recorder.calls == ["next", "previous", "forward", "back"])
  }
}
