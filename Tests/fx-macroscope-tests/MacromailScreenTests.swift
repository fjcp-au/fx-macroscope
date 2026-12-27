import AppKit
import Foundation
import MacroHarness
import MamaProtocol
import MacsShared
import MacsSharedCore
import Testing

@testable import fx_macroscope
import MacsModel

/// The Macromail column as fx-agents-arch's `docs/2026-11-30-macroscope-macromail-screen-design.md`
/// lays it out, without a window: the header's tooltip, Needs attention, Unread, All
/// microspaces folded away, Recent mail's title, and the quiet section they are drawn in.
@MainActor
struct MacromailScreenTests {
  let launcher = FakeMacromailLauncher()
  let model: AppModel
  /// 2026-11-30 01:00:00 UTC: the messages' ids below are stamped from it.
  static let now = Date(timeIntervalSince1970: 1_796_000_400)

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

  private func pane() -> MacromailPane {
    let pane = MacromailPane(model: model)
    pane.now = { Self.now }
    return pane
  }

  private func settle() async {
    for _ in 0..<3 {
      await withCheckedContinuation { done in DispatchQueue.main.async { done.resume() } }
    }
  }

  private static func box(_ messages: [InboxMessage]) -> Microbox {
    Microbox(path: "/tmp/fx-agents/a", address: "a", inbox: messages.count, inboxMessages: messages)
  }

  // MARK: The header

  @Test func theHeaderSaysTheStateAndKeepsThePathInItsTooltip() {
    openSaved()
    let pane = pane()
    #expect(!pane.stateText.contains("/tmp/fx-agents"), "the window's title names the macrospace")
    #expect(pane.stateHelp == "/tmp/fx-agents\nfx-macromail run -r /tmp/fx-agents")
  }

  // MARK: Needs attention

  @Test func needsAttentionShowsOnlyWhenSomethingIsWrong() async {
    openSaved()
    let pane = pane()
    #expect(pane.attentionShown == [])
    model.macromail.receive(
      .message(
        .held(
          Hold(
            id: "20261130000000-a-b.md", path: "/tmp/fx-agents/a/.microspace/mail/outbox/x.md",
            reason: .unknownAddress, subject: "Lost"))))
    await settle()
    #expect(pane.attentionShown?.map(\.kind) == [.held])
    #expect(pane.attentionShown?.first?.subject == "Lost")
  }

  // MARK: Unread

  @Test func unreadListsTheMessagesWithTheSidebarsCount() async throws {
    openSaved()
    #expect(model.macromail.isRunning)
    let pane = pane()
    #expect(pane.unread.rows.isEmpty)
    #expect(pane.unread.noteText == "No unread mail")
    #expect(pane.unreadSection.title == "Unread")
    model.macromail.receive(
      .message(
        .microboxes([
          Self.box([
            InboxMessage(id: "20261130005000-b-a.md", subject: "Second"),
            InboxMessage(id: "20261130003000-b-a.md", subject: "First"),
          ])
        ])))
    await settle()
    #expect(pane.unread.rows.map(\.subject) == ["First", "Second"], "oldest first")
    #expect(pane.unread.rows.map(\.waited) == ["30 min", "10 min"])
    #expect(pane.unread.noteText == nil)
    #expect(pane.unreadSection.title == "Unread  2")
    #expect(pane.unreadSection.isOpen, "Unread has no chevron")
  }

  @Test func unreadSaysWhatIsNotListed() async {
    openSaved()
    let pane = pane()
    model.macromail.receive(
      .message(.microboxes([Microbox(path: "/tmp/fx-agents/a", address: "a", inbox: 3)])))
    await settle()
    #expect(pane.unread.rows.isEmpty)
    #expect(pane.unread.noteText == "3 more not listed")
  }

  @Test func aClickOnTheSubjectOpensItAndADoubleClickOnToSelectsTheAgent() throws {
    let unread = UnreadTableView(inset: 8)
    let rows = MacromailPresentation.unread(
      boxes: [
        Microbox(
          path: "/m/a", address: "a", inbox: 1, recipient: "2026-11-20-072555+1100",
          inboxMessages: [InboxMessage(id: "20261130003000-b-a.md", subject: "Hi")])
      ],
      conversations: [
        HarnessConversation(
          location: "/m/a", id: "2026-11-20-072555+1100-comms", stamp: "2026-11-20-072555+1100",
          short: "comms", session: "s1")
      ], now: Self.now)
    unread.show(rows, note: nil)
    var opened: [String] = []
    var selected: [String?] = []
    unread.onOpen = { opened.append($0) }
    unread.onSelect = { selected.append($0.toStamp) }
    let to = try #require(UnreadTableView.columns.firstIndex { $0.title == "To" })
    let subject = try #require(UnreadTableView.columns.firstIndex { $0.title == "Subject" })
    unread.click(row: 0, column: to)
    unread.doubleClick(row: 0, column: subject)
    #expect(opened.isEmpty && selected.isEmpty, "only Subject opens, only To selects")
    unread.click(row: 0, column: subject)
    unread.doubleClick(row: 0, column: to)
    #expect(opened == ["/m/a/.microspace/mail/inbox/20261130003000-b-a.md"])
    #expect(selected == ["2026-11-20-072555+1100"])
  }

  @Test func theAgentADoubleClickNamesIsFoundByStampAndMicrospace() throws {
    openSaved()
    let microspace = try #require(model.store.microspaces.first)
    let path = try #require(microspace.url?.path)
    let session = try #require(
      model.store.addSession(to: microspace.id, conversation: "2026-11-21-084633+1100-reviewer"))
    #expect(model.mailAgentSession(stamp: "2026-11-21-084633+1100", microspace: path) == session.id)
    #expect(model.mailAgentSession(stamp: "2026-11-21-084633+1100", microspace: "/elsewhere") == nil)
    #expect(model.mailAgentSession(stamp: "2026-11-22-000000+1100", microspace: path) == nil)
  }

  // MARK: All microspaces

  @Test func allMicrospacesStartsClosedAndStaysAsLeftWhileTheWindowIsOpen() async {
    openSaved()
    let first = pane()
    model.macromail.receive(
      .message(.microboxes([Microbox(path: "/tmp/fx-agents/a", address: "a")])))
    await settle()
    #expect(!first.microspaces.isOpen)
    #expect(first.table.isHidden)
    #expect(first.microspaces.title == "All microspaces (1)")
    first.microspaces.toggle()
    #expect(first.microspaces.isOpen && !first.table.isHidden)
    #expect(model.isAllMicroboxesOpen)
    first.tearDown()
    #expect(pane().microspaces.isOpen, "a column shown again keeps it open")
  }

  // MARK: Recent mail

  @Test func recentMailIsTitledByTheDayItStarts() async {
    openSaved()
    let pane = pane()
    // Opening starts the mover, whose start may already be logged.
    #expect(pane.logSection.title == MacromailPresentation.logTitle(model.macromail.monitor.log))
    model.macromail.receive(.message(.error(message: "boom")))
    await settle()
    #expect(!model.macromail.monitor.log.isEmpty)
    #expect(pane.logSection.title == MacromailPresentation.logTitle(model.macromail.monitor.log))
    #expect(pane.logSection.title.hasPrefix("Recent mail, since "))
  }

  @Test func eachMinutesTickReadsTheAgesAgain() async {
    openSaved()
    let pane = pane()
    model.macromail.receive(
      .message(.microboxes([Self.box([InboxMessage(id: "20261130003000-b-a.md", subject: "One")])])))
    await settle()
    #expect(pane.unread.rows.map(\.waited) == ["30 min"])
    #expect(pane.unread.rows.map(\.stale) == [false])
    pane.now = { Self.now.addingTimeInterval(45 * 60) }
    pane.tick()
    #expect(pane.unread.rows.map(\.waited) == ["1 h"])
    #expect(pane.unread.rows.map(\.stale) == [true])
  }

  // MARK: Unread's cells

  private static func row(
    stale: Bool = false, toStamp: String? = nil, toRunning: Bool? = nil,
    subject: String? = "Hello", urgent: Bool = false
  ) -> MacromailPresentation.UnreadRow {
    MacromailPresentation.UnreadRow(
      message: "20261130003000-b-a.md", path: "/m/a/.microspace/mail/inbox/m.md", box: "/m/a",
      sent: nil, waited: "30 min", stale: stale, to: "a/engineer", toStamp: toStamp,
      toRunning: toRunning, from: "b/lead", subject: subject, urgent: urgent)
  }

  /// The colour of a cell's last character.
  private static func color(_ cell: MicroboxTableView.Cell) -> NSColor? {
    cell.text.attribute(.foregroundColor, at: cell.text.length - 1, effectiveRange: nil) as? NSColor
  }

  @Test func waitedIsOrangeWhenStaleAndGreyOtherwise() {
    let stale = UnreadTableView.content(Self.row(stale: true), column: "Waited")
    #expect(Self.color(stale) == .systemOrange)
    #expect(stale.help == "Waiting over an hour: 20261130003000-b-a.md")
    let fresh = UnreadTableView.content(Self.row(), column: "Waited")
    #expect(Self.color(fresh) == .secondaryLabelColor)
    #expect(fresh.help == "20261130003000-b-a.md")
  }

  @Test func toIsGreyedWhenItsAgentIsNotRunningAndOffersADoubleClickWithAStamp() {
    let stopped = UnreadTableView.content(Self.row(toStamp: "s1", toRunning: false), column: "To")
    #expect(Self.color(stopped) == .secondaryLabelColor)
    #expect(stopped.help == "a/engineer (not running; mail waits for it)")
    let running = UnreadTableView.content(Self.row(toStamp: "s1", toRunning: true), column: "To")
    #expect(Self.color(running) == .labelColor)
    #expect(running.help == "a/engineer: double-click to select it")
    let unknown = UnreadTableView.content(Self.row(), column: "To")
    #expect(Self.color(unknown) == .labelColor, "no agent known: not greyed")
    #expect(unknown.help == "a/engineer")
  }

  @Test func theSubjectIsALinkInTheStandardBlueGreyWhenThereIsNoneAndAnUrgentOneLeadsWithTheMark() {
    let plain = UnreadTableView.content(Self.row(), column: "Subject")
    #expect(plain.text.string == "Hello")
    #expect(Self.color(plain) == StandardBlue.nsColor)
    #expect(plain.help == "Open /m/a/.microspace/mail/inbox/m.md")
    let none = UnreadTableView.content(Self.row(subject: nil), column: "Subject")
    #expect(none.text.string == MacromailPresentation.noSubject)
    #expect(Self.color(none) == .secondaryLabelColor)
    let urgent = UnreadTableView.content(Self.row(urgent: true), column: "Subject")
    let words = urgent.text.string as NSString
    let mark = words.range(of: MacromailPresentation.urgentWord)
    #expect(mark.location != NSNotFound)
    #expect(
      urgent.text.attribute(.foregroundColor, at: mark.location, effectiveRange: nil) as? NSColor
        == .systemRed)
    #expect(mark.location < words.range(of: "Hello").location, "the mark leads")
    #expect(Self.color(urgent) == StandardBlue.nsColor)
  }

  // MARK: The quiet section

  @Test func aSectionTitleIsQuietAndItsChevronFoldsTheContent() {
    let content = NSView()
    let section = SuitePaneSection(title: "Things", content: content, disclosure: true, isOpen: false)
    #expect(section.titleFont == QuietSectionLook.titleNSFont)
    #expect(section.titleColor == QuietSectionLook.titleNSColor)
    #expect(content.isHidden)
    var told: [Bool] = []
    section.onToggle = { told.append($0) }
    section.toggle()
    #expect(section.isOpen && !content.isHidden)
    #expect(told == [true])
    section.title = "Other"
    #expect(section.title == "Other")
  }
}
