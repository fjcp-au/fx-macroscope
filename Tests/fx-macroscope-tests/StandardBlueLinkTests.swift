import AppKit
import Foundation
import MacroHarness
import MacsModel
import MacsShared
import MacsSharedCore
import MacsTestSupport
import MamaProtocol
import Testing

@testable import fx_macroscope

/// Every link is the standard blue, `StandardBlue` (item 043612,
/// `2026-12-02-standard-blue-design.md`): a transcript's links in prose, a list and a table,
/// its `.accent` tone, the Markdown viewer's links, the Macromail pane's log and held line,
/// the unread list's subject, and the audit trail's footer. The screenshot half of the check
/// is `OutsideStandardBlueLinksSnapshotTests`.
@MainActor
@Suite("Standard blue links")
struct StandardBlueLinkTests {
  private static var blue: NSColor { StandardBlue.nsColor }

  /// The colour of each link run in one markdown block, laid out 640 wide.
  private static func linkColors(_ markdown: String) throws -> [NSColor?] {
    let block = try #require(MarkdownBlocks.parse(markdown).first)
    var ops: [StaticMarkdownLayout.Op] = []
    _ = StaticMarkdownLayout.layout(block, at: .zero, width: 640, into: &ops)
    var colors: [NSColor?] = []
    for case .text(let string, _, _) in ops {
      string.enumerateAttribute(StaticLink.key, in: NSRange(0..<string.length)) { value, range, _ in
        guard value != nil else { return }
        colors.append(
          string.attribute(.foregroundColor, at: range.location, effectiveRange: nil) as? NSColor)
      }
    }
    return colors
  }

  /// The colour of each `.link` run in `text`.
  private static func linkColors(_ text: NSAttributedString) -> [NSColor?] {
    var colors: [NSColor?] = []
    text.enumerateAttribute(.link, in: NSRange(0..<text.length)) { value, range, _ in
      guard value != nil else { return }
      colors.append(text.attribute(.foregroundColor, at: range.location, effectiveRange: nil) as? NSColor)
    }
    return colors
  }

  private static func linkLook(_ view: NSTextView) -> NSColor? {
    view.linkTextAttributes?[.foregroundColor] as? NSColor
  }

  // MARK: The transcript

  @Test(arguments: [
    "Read [the page](https://example.com) now.",
    "- one\n- see [the page](https://example.com)",
    "| Name | Where |\n| --- | --- |\n| page | [the page](https://example.com) |",
  ])
  func aTranscriptLinkInProseAListOrATableIsTheStandardBlue(_ markdown: String) throws {
    let colors = try Self.linkColors(markdown)
    #expect(!colors.isEmpty, "the block has a link")
    #expect(colors.allSatisfy { $0 == Self.blue })
  }

  @Test func theTranscriptsAccentToneIsTheStandardBlue() {
    #expect(StaticTranscriptStyle.color(.accent) == Self.blue)
  }

  // MARK: The Markdown viewer

  @Test func theMarkdownViewersLinksAreTheStandardBlue() {
    // The colour is the text's own, so a link to a missing file can be red (085313).
    let document = MarkdownDocumentView()
    document.show(markdown: "A [link](https://example.com).", revision: 1)
    #expect(Self.linkColors(document.text) == [Self.blue])
  }

  // MARK: Macromail

  @Test func theMacromailLogsLinksAreTheStandardBlue() {
    let delivery = Delivery(
      id: "m1.md", from: "a", to: "b", fromPath: "/f/m1.md", toPath: "/t/m1.md", at: "x",
      subject: "Hello", inReplyTo: nil, urgent: nil)
    let entry = MacromailMonitor.Entry(
      id: 1, time: Date(timeIntervalSince1970: 1_800_000_000), kind: .delivered(delivery))
    let colors = Self.linkColors(MacromailLogText.log([entry], conversations: []))
    #expect(!colors.isEmpty, "the subject is a link")
    #expect(colors.allSatisfy { $0 == Self.blue })
    #expect(Self.linkLook(MacromailLogText().text) == Self.blue)
  }

  @Test func aHeldMessagesSubjectIsTheStandardBlue() throws {
    let line = MacromailPresentation.AttentionLine(
      .held, "arch", subject: "Hi", detail: "unknown address", path: "/m/arch/h.md")
    let view = try #require(MacromailPane.view(line) as? AttentionLineView)
    let text = try #require(view.textStorage)
    let at = (text.string as NSString).range(of: "Hi").location
    #expect(text.attribute(.foregroundColor, at: at, effectiveRange: nil) as? NSColor == Self.blue)
    #expect(Self.linkLook(view) == Self.blue)
    view.setFrameSize(NSSize(width: 400, height: 0))
    #expect(view.intrinsicContentSize.height > 0, "the line takes up room once it has a width")
  }

  @Test func anUnreadSubjectIsTheStandardBlue() {
    let row = MacromailPresentation.UnreadRow(
      message: "20261130003000-b-a.md", path: "/m/a/.microspace/mail/inbox/m.md", box: "/m/a",
      sent: nil, waited: "30 min", stale: false, to: "a/engineer", toStamp: nil, toRunning: nil,
      from: "b/lead", subject: "Hello", urgent: false)
    let cell = UnreadTableView.content(row, column: "Subject")
    let color = cell.text.attribute(.foregroundColor, at: cell.text.length - 1, effectiveRange: nil)
    #expect(color as? NSColor == Self.blue)
  }

  // MARK: The audit trail

  @Test func theAuditTrailsLoadOlderLinkIsTheStandardBlue() throws {
    let manager = WindowManager(
      notifier: nil, factory: FakeSessionPaneFactory(), hosts: HostStore(fileURL: nil))
    let list = AuditTrailList(model: manager.makeModel())
    let entry = AuditEntry(
      seq: 1, at: "2026-11-29 20:00:01+11:00", kind: "tool-call",
      fields: ["tool": .string("read-file")])
    list.show(
      [AuditTrailList.Item(row: AuditTrailRow(entry: entry), isNew: false)], footer: .loadMore,
      selected: nil)
    let footer = try #require(list.tableView(list.table, viewFor: nil, row: 1))
    let button = try #require(footer.subviews.compactMap { $0 as? NSButton }.first)
    let title = button.attributedTitle
    #expect(title.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor == Self.blue)
  }
}
