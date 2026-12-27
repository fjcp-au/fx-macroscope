import AppKit
import Foundation
import MacroHarness
import MamaProtocol
import MacsSharedCore
import Testing

@testable import fx_macroscope
import MacsModel

/// The Macromail pane in AppKit (item 113360), without a window: the table and the log
/// follow the mover through Observation until the pane is torn down; the cells, the log's
/// links and reply lines, and the log's guard and its scroll to the newest entry.
@MainActor
struct MacromailPaneTests {
  let launcher = FakeMacromailLauncher()
  let model: AppModel

  init() {
    model = AppModel(
      factory: FakeSessionPaneFactory(), validate: { .success($0) },
      notifier: FakeAttentionNotifier(), macromail: launcher.controller())
  }

  private func openSaved() {
    model.openTestMacrospace("/tmp/fx-agents", microspaces: ["/tmp/fx-agents/a"])
    model.syncMacromailMicrospaces()
    model.macromail.receive(.message(.microboxes([])))
  }

  private func settle() async {
    for _ in 0..<3 {
      await withCheckedContinuation { done in DispatchQueue.main.async { done.resume() } }
    }
  }

  private static func delivery(
    _ id: String, subject: String? = nil, inReplyTo: String? = nil, urgent: Bool? = nil
  ) -> Delivery {
    Delivery(
      id: id, from: "a", to: "b", fromPath: "/f/\(id)", toPath: "/t/\(id)", at: "x",
      subject: subject, inReplyTo: inReplyTo, urgent: urgent)
  }

  private static func entry(_ id: Int, _ kind: MacromailMonitor.Entry.Kind) -> MacromailMonitor.Entry {
    MacromailMonitor.Entry(id: id, time: Date(timeIntervalSince1970: 1_800_000_000), kind: kind)
  }

  /// The ranges of `text` that carry a link, with the link's path.
  private static func links(_ text: NSAttributedString) -> [(String, String)] {
    var found: [(String, String)] = []
    text.enumerateAttribute(.link, in: NSRange(0..<text.length)) { value, range, _ in
      guard let url = value as? URL else { return }
      found.append(((text.string as NSString).substring(with: range), url.path))
    }
    return found
  }

  /// The tooltip on each link of `text`.
  private static func linkHelp(_ text: NSAttributedString) -> [String?] {
    var found: [String?] = []
    text.enumerateAttribute(.link, in: NSRange(0..<text.length)) { value, range, _ in
      guard value is URL else { return }
      found.append(text.attribute(.toolTip, at: range.location, effectiveRange: nil) as? String)
    }
    return found
  }

  // MARK: The pane

  @Test func thePaneFollowsTheMoverUntilTornDown() async throws {
    openSaved()
    let pane = MacromailPane(model: model)
    #expect(pane.table.rows.isEmpty)
    model.macromail.receive(
      .message(.microboxes([Microbox(path: "/tmp/fx-agents/a", address: "a", inbox: 2)])))
    await settle()
    #expect(pane.table.rows.map(\.box.path) == ["/tmp/fx-agents/a"])
    let cell = MicroboxTableView.content(
      try #require(pane.table.rows.first), column: "Microspace",
      root: URL(fileURLWithPath: "/tmp/fx-agents"))
    #expect(cell.text.string == "a")
    #expect(cell.help == "/tmp/fx-agents/a")

    model.macromail.receive(.message(.delivered(Self.delivery("m1.md", subject: "Hello"))))
    await settle()
    #expect(Self.links(pane.log.shown).map(\.0) == ["Hello"])
    #expect(Self.links(pane.log.shown).map(\.1) == ["/t/m1.md"])

    pane.tearDown()
    model.macromail.receive(.message(.delivered(Self.delivery("m2.md"))))
    model.macromail.receive(
      .message(.microboxes([Microbox(path: "/tmp/fx-agents/b", address: "b")])))
    await settle()
    #expect(!pane.log.shown.string.contains("m2.md"), "torn down, it no longer follows")
    #expect(pane.table.rows.map(\.box.path) == ["/tmp/fx-agents/a"])
  }

  // MARK: The table's cells

  @Test func anAgentRowIsIndentedGreyedWhenNotRunningAndTheReceiverIsLabelled() throws {
    let box = Microbox(
      path: "/m/arch", address: "arch", inbox: 2, recipient: "2026-11-20-072555+1100",
      inboxMessages: [
        InboxMessage(id: "a"), InboxMessage(id: "c", toConversation: "2026-11-21-084633+1100"),
      ])
    let conversations = [
      HarnessConversation(
        location: "/m/arch", id: "2026-11-21-084633+1100-reviewer",
        stamp: "2026-11-21-084633+1100", short: "reviewer"),
      HarnessConversation(
        location: "/m/arch", id: "2026-11-20-072555+1100-comms", stamp: "2026-11-20-072555+1100",
        short: "comms", session: "s1"),
    ]
    let rows = MacromailPresentation.tableRows([box], conversations: conversations)
    let root = URL(fileURLWithPath: "/m")
    let receiver = MicroboxTableView.content(rows[1], column: "Microspace", root: root)
    let reviewer = MicroboxTableView.content(rows[2], column: "Microspace", root: root)

    let style = try #require(
      receiver.text.attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle)
    #expect(style.firstLineHeadIndent == 16)
    #expect(receiver.text.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor == .labelColor)
    #expect(
      reviewer.text.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor
        == .secondaryLabelColor, "not running: greyed")
    #expect(reviewer.help == "arch/reviewer (not running; mail waits for it)")

    // The receiver's envelope says "Receiver", as the SwiftUI table's did.
    #expect(receiver.label == "arch/comms, Receiver")
    #expect(reviewer.label == nil)
    var image: NSImage?
    receiver.text.enumerateAttribute(.attachment, in: NSRange(0..<receiver.text.length)) {
      value, _, _ in image = (value as? NSTextAttachment)?.image ?? image
    }
    #expect(try #require(image).accessibilityDescription == MicroboxTableView.receiverLabel)

    let inbox = MicroboxTableView.content(rows[1], column: "Unread", root: root)
    #expect(inbox.text.string == "1")
    #expect(MicroboxTableView.content(rows[0], column: "Unread", root: root).text.string == "2")
    #expect(MicroboxTableView.content(rows[1], column: "Address", root: root).text.string.isEmpty)
    #expect(MicroboxTableView.content(rows[0], column: "Address", root: root).text.string == "arch")
  }

  @Test func theColumnsLeadWithTheAddressAndSayOutboxAndUnread() {
    #expect(
      MicroboxTableView.columns.map(\.title)
        == ["Address", "Microspace", "State", "Outbox", "Held", "Unread"])
  }

  @Test func theTableAsksForItsRowsHeightAndThreeRowsAtLeast() {
    let table = MicroboxTableView()
    let boxes = (0..<8).map { Microbox(path: "/m/\($0)", address: "c\($0)") }
    table.show(
      MacromailPresentation.tableRows(boxes, conversations: []), root: URL(fileURLWithPath: "/m"))
    #expect(table.wantedHeight == UnreadTableView.height(of: table.table, rows: 8))
  }

  // MARK: The log

  @Test func theLogLinksEachSubjectAndPutsTheReplyUnderIt() {
    let entries = [
      Self.entry(1, .delivered(Self.delivery("m1.md", subject: "Hello"))),
      Self.entry(2, .delivered(Self.delivery("m2.md", subject: "Re", inReplyTo: "m1.md"))),
      Self.entry(3, .delivered(Self.delivery("m3.md", inReplyTo: "gone.md"))),
      Self.entry(4, .error("boom")),
    ]
    let log = MacromailLogText.log(entries, conversations: [])
    let paragraphs = log.string.components(separatedBy: "\n")
    #expect(paragraphs.count == entries.count, "one paragraph per entry")
    #expect(paragraphs[1].contains("\u{2028}↳ re Hello"), "the answered message by its subject")
    #expect(paragraphs[2].contains("\u{2028}↳ re gone.md"), "by its id when the log lacks it")
    #expect(!paragraphs[0].contains("\u{2028}"))
    #expect(!paragraphs[0].contains("Delivered"), "a delivery has no word")
    #expect(!paragraphs[0].contains("m1.md"), "the id is in the tooltip, not the line")
    #expect(paragraphs[0].hasSuffix(": Hello"))
    #expect(paragraphs[3].contains("Error") && paragraphs[3].contains("boom"))
    // Each subject opens the recipient's copy, its id in the tooltip; a reply to one the
    // log holds opens it too, and one it doesn't hold is plain text.
    let links = Self.links(log)
    #expect(links.map(\.0) == ["Hello", "Re", "Hello", MacromailPresentation.noSubject])
    #expect(links.map(\.1) == ["/t/m1.md", "/t/m2.md", "/t/m1.md", "/t/m3.md"])
    #expect(Self.linkHelp(log) == ["m1.md", "m2.md", "m1.md", "m3.md"])
  }

  @Test func anUrgentDeliveryKeepsItsMarkAndAHoldItsWord() {
    let hold = Hold(id: "h.md", path: "/o/h.md", reason: .unknownAddress)
    let entries = [
      Self.entry(1, .delivered(Self.delivery("m1.md", subject: "Stop", urgent: true))),
      Self.entry(2, .held(hold)),
    ]
    let paragraphs = MacromailLogText.log(entries, conversations: []).string
      .components(separatedBy: "\n")
    #expect(paragraphs[0].contains(MacromailPresentation.urgentWord))
    #expect(paragraphs[1].contains("\tHeld  "))
  }

  @Test func aHoldNamesItsSenderAndLinksItsSubjectWithItsIdInTheTooltip() {
    let boxes = [Microbox(path: "/m/arch", address: "arch")]
    let entries = [
      Self.entry(
        1,
        .held(
          Hold(
            id: "h.md", path: "/m/arch/.microspace/mail/outbox/h.md", reason: .unknownAddress,
            subject: "Hi"))),
      Self.entry(2, .held(Hold(id: "n.md", path: "/m/arch/.microspace/mail/outbox/n.md", reason: .collision))),
    ]
    let log = MacromailLogText.log(
      entries, conversations: [], boxes: boxes, root: URL(fileURLWithPath: "/m"))
    let paragraphs = log.string.components(separatedBy: "\n")
    #expect(paragraphs[0].contains("Held  arch: Hi  \(HoldReason.unknownAddress.label)"))
    #expect(!paragraphs[0].contains("h.md"), "the id is in the tooltip, not the line")
    #expect(paragraphs[1].contains("Held  arch: \(MacromailPresentation.noSubject)  "))
    #expect(Self.links(log).map(\.0) == ["Hi", MacromailPresentation.noSubject])
    #expect(
      Self.links(log).map(\.1) == [
        "/m/arch/.microspace/mail/outbox/h.md", "/m/arch/.microspace/mail/outbox/n.md",
      ])
    #expect(Self.linkHelp(log) == ["h.md", "n.md"])
    // "Held" is orange, the sender grey.
    let held = (log.string as NSString).range(of: "Held")
    #expect(log.attribute(.foregroundColor, at: held.location, effectiveRange: nil) as? NSColor == .systemOrange)
    let sender = (log.string as NSString).range(of: "arch: ")
    #expect(
      log.attribute(.foregroundColor, at: sender.location, effectiveRange: nil) as? NSColor
        == .secondaryLabelColor)
  }

  @Test func anEmptyLogSaysWhatWillShowThere() {
    #expect(
      MacromailLogText.log([], conversations: []).string
        == "Nothing yet: deliveries, held messages and errors show here.")
  }

  @Test func theLogIsBuiltOnlyWhenItsEntriesOrWordsChange() {
    let log = MacromailLogText()
    let entries = [Self.entry(1, .delivered(Self.delivery("m1.md")))]
    log.show(entries, conversations: [])
    #expect(log.builds == 1)
    log.show(entries, conversations: [])
    #expect(log.builds == 1, "the same entries and conversations build nothing")
    let other = HarnessConversation(
      location: "/elsewhere", id: "2026-11-21-084633+1100-x", stamp: "2026-11-21-084633+1100",
      short: "x")
    log.show(entries, conversations: [other])
    #expect(log.builds == 1, "a conversation that changes no words keeps the text")
    log.show(entries + [Self.entry(2, .note("hello"))], conversations: [other])
    #expect(log.builds == 2)
  }

  @Test func theScrollToTheNewestEntryWaitsForAWindow() {
    let log = MacromailLogText()
    #expect(!log.isScrollPending)
    log.show([Self.entry(1, .note("one"))], conversations: [])
    #expect(log.isScrollPending, "no window yet: the scroll waits for one")
  }
}
