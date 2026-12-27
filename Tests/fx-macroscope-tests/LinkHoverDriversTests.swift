import AppKit
import Foundation
import MacsModel
import MacsTerminal
import Testing

@testable import fx_macroscope

/// The hover pop-up's drivers outside the transcript (085434, macs-2): what the markdown
/// page and the Mailer's text hand the shared pop-up for a link. The pop-up's timing and
/// look are `LinkHoverPopupTests`; the terminal's text is `TerminalLinkTests`. The pointer
/// itself (a tracking area's events over a shown window) is a hand check; the two scroll
/// tests use a window that is made and never shown.
@MainActor
struct LinkHoverDriversTests {
  // MARK: Markdown page

  /// The `.link` values of a page's text, in order.
  private func links(of page: MarkdownDocumentView) -> [Any] {
    var found: [Any] = []
    let text = page.text
    text.enumerateAttribute(.link, in: NSRange(location: 0, length: text.length)) { value, _, _ in
      if let value { found.append(value) }
    }
    return found
  }

  @Test func theMarkdownPageAsksForAWebLinksPopUp() throws {
    let page = MarkdownDocumentView()
    var asked: [String] = []
    page.hoverContent = { link in
      asked.append(link)
      return LinkHoverContent(target: link, hints: "hint")
    }
    page.show(markdown: "[the site](https://example.com/a)", revision: 1)
    let link = try #require(links(of: page).first)
    let view = try #require(page.pageTextView as? LinkPressTextView)
    #expect(view.hoverContent?(link) == LinkHoverContent(target: "https://example.com/a", hints: "hint"))
    #expect(asked == ["https://example.com/a"])
  }

  @Test func anAnchorLinkOnThePageGetsNoPopUp() throws {
    let page = MarkdownDocumentView()
    var asked = 0
    page.hoverContent = { _ in
      asked += 1
      return LinkHoverContent(target: "x")
    }
    page.show(markdown: "# Title\n\n[up](#title)", revision: 1)
    let link = try #require(links(of: page).first)
    let view = try #require(page.pageTextView as? LinkPressTextView)
    #expect(view.hoverContent?(link) == nil)
    #expect(asked == 0, "the page never asks about an anchor")
  }

  @Test func aPageWithNoDriverShowsNoPopUp() throws {
    let page = MarkdownDocumentView()
    page.show(markdown: "[the site](https://example.com/a)", revision: 1)
    let link = try #require(links(of: page).first)
    let view = try #require(page.pageTextView as? LinkPressTextView)
    #expect(view.hoverContent?(link) == nil)
  }

  // MARK: Mailer

  @Test func aMailerFileLinkShowsItsPathAndTheOtherAppHints() throws {
    let file = URL(fileURLWithPath: #filePath)
    let content = try #require(LinkPolicy.withTestTypes { MacromailPresentation.hover(file) })
    #expect(content.target == file.path)
    #expect(content.hints == "click opens it in the front · ⌘-click opens it behind")
    #expect(content.status == nil)
  }

  @Test func aMailerLinkToAGoneFileOrToTheWebShowsNone() {
    #expect(MacromailPresentation.hover(URL(fileURLWithPath: "/no/such/mail-file.md")) == nil)
    #expect(MacromailPresentation.hover(URL(string: "https://example.com/")!) == nil)
    #expect(MacromailPresentation.hover("not a url") == nil)
  }

  @Test func aMailerLinkToAFolderSaysItShowsInFinder() throws {
    let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
    let content = try #require(MacromailPresentation.hover(folder))
    #expect(content.hints == "click shows it in Finder")
  }

  @Test func theMailersTextViewsAskForThePopUp() {
    let line = AttentionLineView(NSAttributedString(string: "x"))
    #expect(line.hoverContent != nil)
    #expect(line.hoverContent?(URL(fileURLWithPath: "/no/such/file.md")) == nil)
  }

  @Test func theAttentionStripHostsThePillInATallAncestor() {
    let tall = NSView(frame: NSRect(x: 0, y: 0, width: 300, height: 400))
    let strip = NSView(frame: NSRect(x: 0, y: 0, width: 300, height: 30))
    tall.addSubview(strip)
    let line = AttentionLineView(NSAttributedString(string: "x"))
    strip.addSubview(line)
    #expect(line.hoverHost === tall)
    let alone = AttentionLineView(NSAttributedString(string: "x"))
    #expect(alone.hoverHost === alone)
  }

  // MARK: Text moving under a still pointer

  /// A text view in a scroll view in a window, its pop-up shown at once.
  private func shownRig() -> (scroll: NSScrollView, view: LinkPressTextView, window: NSWindow) {
    let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 300, height: 200))
    let view = LinkPressTextView(frame: scroll.bounds)
    scroll.documentView = view
    let window = NSWindow(
      contentRect: scroll.frame, styleMask: [.titled], backing: .buffered, defer: true)
    window.contentView = scroll
    view.hover.schedule = { _, action in
      action()
      return {}
    }
    view.hover.buttonIsDown = { false }
    view.pointer(
      over: LinkHoverContent(target: "https://example.com", hints: "h"),
      atWindowPoint: NSPoint(x: 100, y: 100))
    return (scroll, view, window)
  }

  /// Waits up to two seconds for the pop-up to go (the notifications run on the main queue).
  private func goes(_ view: LinkPressTextView) async -> Bool {
    for _ in 0..<200 where view.hover.shown != nil {
      try? await Task.sleep(for: .milliseconds(10))
    }
    return view.hover.shown == nil
  }

  @Test func scrollingATextViewHidesItsPopUp() async {
    let rig = shownRig()
    #expect(rig.view.hover.shown != nil)
    rig.scroll.contentView.setBoundsOrigin(NSPoint(x: 0, y: 10))
    #expect(await goes(rig.view))
    _ = rig.window
  }

  @Test func editingATextViewsTextHidesItsPopUp() async {
    let rig = shownRig()
    #expect(rig.view.hover.shown != nil)
    rig.view.textStorage?.append(NSAttributedString(string: "more"))
    #expect(await goes(rig.view))
    _ = rig.window
  }
}
