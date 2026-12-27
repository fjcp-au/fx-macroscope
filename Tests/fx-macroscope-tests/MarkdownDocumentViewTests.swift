import AppKit
import Foundation
import Testing

@testable import fx_macroscope

/// The Markdown page (`MarkdownDocumentView`, AppKit since macs-5, item 113359), off
/// screen: its text, its `#anchor` links and others, its link menu, and its pictures.
@MainActor
struct MarkdownDocumentViewTests {
  /// What a page asked for and what it is answered.
  @MainActor
  final class Pictures {
    var asked: [String] = []
    var answer: Data?
  }

  /// Waits up to two seconds for `done`.
  private func until(_ done: () -> Bool) async {
    for _ in 0..<200 where !done() {
      try? await Task.sleep(for: .milliseconds(10))
    }
  }

  /// The pictures the page draws.
  private func drawn(_ page: MarkdownDocumentView) -> Int {
    var count = 0
    let text = page.text
    text.enumerateAttribute(.attachment, in: NSRange(location: 0, length: text.length)) {
      value, _, _ in
      if let picture = value as? MarkdownPictureAttachment, picture.image != nil { count += 1 }
    }
    return count
  }

  @Test func aHeadingInThePreviewShowsItsStrikethrough() {
    let page = MarkdownDocumentView()
    page.show(markdown: "# Ship ~~it~~ now", revision: 1)
    let text = page.text
    let at = (text.string as NSString).range(of: "it").location
    #expect(text.attribute(.strikethroughStyle, at: at, effectiveRange: nil) != nil)
    #expect(text.attribute(.strikethroughStyle, at: 0, effectiveRange: nil) == nil)
  }

  @Test func itShowsTheDocumentsText() {
    let page = MarkdownDocumentView()
    page.show(markdown: "# Title\n\nSome *words* here.\n\n- one\n- two", revision: 1)
    let text = page.text.string
    #expect(text.contains("Title"))
    #expect(text.contains("Some words here."))
    #expect(text.contains("one"))
    #expect(text.contains("two"))
  }

  @Test func anAnchorScrollsToItsHeadingAndOtherLinksOpen() throws {
    let page = MarkdownDocumentView()
    var opened: [String] = []
    page.open = { link, _ in opened.append(link) }
    page.frame = NSRect(x: 0, y: 0, width: 600, height: 300)
    let filler = (1...60).map { "Paragraph \($0) of the filler." }.joined(separator: "\n\n")
    page.show(
      markdown: "# Top\n\n[Down](#a-heading)\n\n\(filler)\n\n## A heading\n\nThe end.", revision: 1)
    page.layoutSubtreeIfNeeded()
    let textView = page.pageTextView
    let container = try #require(textView.textContainer)
    textView.layoutManager?.ensureLayout(for: container)
    textView.sizeToFit()
    // Laid out from no width, the page still opens at its top.
    #expect(page.scrollOffset == 0)

    #expect(page.textView(textView, clickedOnLink: "#a-heading", at: 0))
    #expect(page.scrollOffset > 100, "scrolled down to the heading")
    #expect(opened.isEmpty)

    #expect(page.textView(textView, clickedOnLink: try #require(URL(string: "docs/other.md")), at: 0))
    #expect(opened == ["docs/other.md"])
  }

  @Test func aLinksMenuDrawsItsPlanInGroupsAndGreysWhatCantRun() throws {
    let page = MarkdownDocumentView()
    page.show(markdown: "See [the notes](docs/notes.md) here.", revision: 1)
    var performed: [RowCommand] = []
    page.linkMenu = LinkMenu(
      plan: { url in
        [
          [
            RowMenuEntry(command: .openInContentPanel, title: "Open \(url.lastPathComponent)", run: .url(url)),
            RowMenuEntry(
              command: .openWith, title: "Open With", run: .url(url),
              disabledReason: "Not here"),
          ],
          [RowMenuEntry(command: .copyLink, title: "Copy Link", run: .copy(""))],
        ]
      }, perform: { performed.append($0.command) }, adopt: { _, _ in }, copyText: { _ in })
    let event = try #require(
      NSEvent.mouseEvent(
        with: .rightMouseDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0,
        context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
    let link = (page.text.string as NSString).range(of: "the notes").location
    let menu = try #require(page.textView(page.pageTextView, menu: NSMenu(), for: event, at: link))
    #expect(menu.items.map(\.title) == ["Open notes.md", "Open With", "", "Copy Link"])
    #expect(menu.items[2].isSeparatorItem)
    #expect(menu.items[0].isEnabled)
    #expect(!menu.items[1].isEnabled, "greyed, with its reason")
    #expect(menu.items[1].toolTip == "Not here")
    menu.performActionForItem(at: 0)
    #expect(performed == [.openInContentPanel])

    // Off a link, the text's own menu.
    let own = NSMenu()
    own.addItem(withTitle: "Copy", action: nil, keyEquivalent: "")
    #expect(page.textView(page.pageTextView, menu: own, for: event, at: 0) === own)
  }

  /// A link's menu has the same symbols as a row's (062014, one action, one icon).
  @Test func aLinksMenuItemsHaveTheirSymbols() throws {
    let page = MarkdownDocumentView()
    page.show(markdown: "See [the notes](docs/notes.md) here.", revision: 1)
    page.linkMenu = LinkMenu(
      plan: { url in
        [
          [RowMenuEntry(command: .showInFinder, title: "Show in Finder", run: .url(url))],
          [RowMenuEntry(command: .copyLink, title: "Copy Link", run: .copy(""))],
        ]
      }, perform: { _ in }, adopt: { _, _ in }, copyText: { _ in })
    let event = try #require(
      NSEvent.mouseEvent(
        with: .rightMouseDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0,
        context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
    let link = (page.text.string as NSString).range(of: "the notes").location
    let menu = try #require(page.textView(page.pageTextView, menu: NSMenu(), for: event, at: link))
    let items = menu.items.filter { !$0.isSeparatorItem }
    #expect(items.map(\.title) == ["Show in Finder", "Copy Link"])
    #expect(items.allSatisfy { $0.image != nil })
  }

  /// Open With ▸ (macs-6) draws as a submenu: its groups, a divider between them, each
  /// entry run by the plan's `perform`.
  @Test func aSubmenuEntryDrawsItsGroups() throws {
    let page = MarkdownDocumentView()
    page.show(markdown: "See [the notes](docs/notes.md) here.", revision: 1)
    var performed: [String] = []
    page.linkMenu = LinkMenu(
      plan: { url in
        let app = URL(fileURLWithPath: "/Applications/TextEdit.app")
        let apps = [RowMenuEntry(command: .openWith, title: "TextEdit", run: .openWithApp([url], app: app))]
        let other = [RowMenuEntry(command: .openWith, title: "Other…", run: .openWithApp([url], app: nil))]
        return [[RowMenuEntry(command: .openWith, title: "Open With", run: .submenu([apps, other]))]]
      }, perform: { performed.append($0.title) }, adopt: { _, _ in }, copyText: { _ in })
    let event = try #require(
      NSEvent.mouseEvent(
        with: .rightMouseDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0,
        context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
    let link = (page.text.string as NSString).range(of: "the notes").location
    let menu = try #require(page.textView(page.pageTextView, menu: NSMenu(), for: event, at: link))
    let sub = try #require(menu.items.first?.submenu)
    #expect(sub.items.map(\.title) == ["TextEdit", "", "Other…"])
    sub.performActionForItem(at: 2)
    #expect(performed == ["Other…"])
  }

  @Test func aPictureFillsInAndAFailedReloadKeepsIt() async {
    let pictures = Pictures()
    pictures.answer = ViewerFixtures.image(width: 8, height: 4)
    let page = MarkdownDocumentView(image: { path in
      pictures.asked.append(path)
      return pictures.answer
    })
    let markdown = "![A dot](pics/dot.png)"
    page.show(markdown: markdown, revision: 1)
    await until { drawn(page) == 1 }
    #expect(drawn(page) == 1)
    #expect(pictures.asked == ["pics/dot.png"])

    pictures.answer = nil
    page.show(markdown: markdown, revision: 2)
    await until { pictures.asked.count == 2 }
    try? await Task.sleep(for: .milliseconds(50))
    #expect(pictures.asked.count == 2)
    #expect(drawn(page) == 1, "the picture it had stays up")
  }

  @Test func aPictureThatCantBeHadShowsItsAltText() async {
    let pictures = Pictures()
    let page = MarkdownDocumentView(image: { path in
      pictures.asked.append(path)
      return nil
    })
    page.show(markdown: "![A dot](pics/dot.png)", revision: 1)
    await until { pictures.asked.count == 1 }
    try? await Task.sleep(for: .milliseconds(50))
    #expect(drawn(page) == 0)
    #expect(page.text.string.contains("A dot"))
  }
}
