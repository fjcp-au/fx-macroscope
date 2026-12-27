import AppKit
import Foundation
import MacsShared
import Testing

@testable import fx_macroscope

/// As Text opens at its end (item 124321): the container builds the panel at zero size, and
/// its first layout gives it its size; following, it must be at its end then, not its top.
/// Inside the sandbox: no window, the panel laid out by hand as the container lays it out.
@MainActor
@Suite("As Text opening")
struct PlainTranscriptOpeningTests {
  /// A pane holding many answers, far taller than the panel.
  func longPane(lineTail: String = "") -> ProtocolPane {
    let pane = ProtocolPane(activityInterval: 3600)
    for index in 0..<40 {
      let lines = (0..<4).map { "answer \(index), line \($0)" + lineTail }.joined(separator: "\n\n")
      pane.receive(.output(.message(.answer(text: lines))))
    }
    return pane
  }

  /// The panel built at zero size, then given the size the outside test measured.
  func openedPanel(_ pane: ProtocolPane) async throws -> PlainTranscriptPanelView {
    let panel = PlainTranscriptPanelView(pane: pane)
    panel.frame = NSRect(x: 0, y: 0, width: 600, height: 426.5)
    panel.needsLayout = true
    panel.layoutSubtreeIfNeeded()
    // The held state is told on the next main-queue turn.
    try await Task.sleep(for: .milliseconds(100))
    return panel
  }

  /// The text's size and place, for a failure's message.
  func state(_ text: PlainTranscriptController) -> String {
    let clip = text.scrollView.contentView.bounds
    let height = text.scrollView.documentView?.frame.height ?? 0
    return "the text \(height) high, the clip \(clip), reading up \(text.isReadingUp)"
  }

  /// Failed before the fix: it opened at its top.
  @Test func builtAtZeroSizeItOpensAtItsEndFollowing() async throws {
    let panel = try await openedPanel(longPane())
    let text = panel.controller
    let height = text.scrollView.documentView?.frame.height ?? 0
    try #require(height > text.scrollView.contentView.bounds.height * 2, "precondition: \(state(text))")
    let atEnd = text.isAtBottom
    let readingUp = text.isReadingUp
    #expect(atEnd, "opened away from its end: \(state(text))")
    #expect(!readingUp, "opened held: \(state(text))")
  }

  /// Following, a resize keeps it at its end (a shorter pane, as when the approval card grows).
  @Test func followingItStaysAtItsEndAcrossAResize() async throws {
    let panel = try await openedPanel(longPane())
    let text = panel.controller
    text.follow()
    panel.frame = NSRect(x: 0, y: 0, width: 600, height: 250)
    panel.needsLayout = true
    panel.layoutSubtreeIfNeeded()
    try await Task.sleep(for: .milliseconds(100))
    let atEnd = text.isAtBottom
    let readingUp = text.isReadingUp
    #expect(atEnd, "left its end: \(state(text))")
    #expect(!readingUp, "held: \(state(text))")
  }

  /// Wrapping, a pane narrowed by a window drag reflows taller, and the end still shows.
  @Test func followingWrappedItStaysAtItsEndWhenNarrowed() async throws {
    // About 80 characters a line, which wrap at 300 wide.
    let pane = longPane(lineTail: ": " + String(repeating: "word ", count: 13))
    pane.transcriptWraps = true
    let panel = try await openedPanel(pane)
    let text = panel.controller
    text.follow()
    let before = text.scrollView.documentView?.frame.height ?? 0
    panel.frame = NSRect(x: 0, y: 0, width: 300, height: 426.5)
    panel.needsLayout = true
    panel.layoutSubtreeIfNeeded()
    try await Task.sleep(for: .milliseconds(100))
    let after = text.scrollView.documentView?.frame.height ?? 0
    try #require(after > before, "precondition: reflowed taller, \(before) to \(after)")
    let atEnd = text.isAtBottom
    let readingUp = text.isReadingUp
    #expect(atEnd, "left its end: \(state(text))")
    #expect(!readingUp, "held: \(state(text))")
  }

  /// Held (scrolled up), a resize leaves it where the human left it, still held.
  @Test func heldItStaysWhereItIsAcrossAResize() async throws {
    let panel = try await openedPanel(longPane())
    let text = panel.controller
    let clip = text.scrollView.contentView
    clip.scroll(to: NSPoint(x: 0, y: 100))
    text.scrollView.reflectScrolledClipView(clip)
    try await Task.sleep(for: .milliseconds(100))
    try #require(text.isReadingUp, "precondition: held, \(state(text))")
    panel.frame = NSRect(x: 0, y: 0, width: 600, height: 250)
    panel.needsLayout = true
    panel.layoutSubtreeIfNeeded()
    try await Task.sleep(for: .milliseconds(100))
    let top = clip.bounds.minY
    let readingUp = text.isReadingUp
    #expect(abs(top - 100) < 1, "moved: \(state(text))")
    #expect(readingUp, "no longer held: \(state(text))")
  }
}
