import Foundation
import MacroHarness
import MacsModel
import MacsSharedCore
import MamaProtocol
import Testing

@testable import fx_macroscope

/// The Macromail screen's pure parts: Needs attention, the Unread rows, the log's title
/// and line texts (fx-agents-arch's 2026-11-30 Macromail screen design, step a).
@MainActor
struct MacromailScreenPresentationTests {
  typealias Line = MacromailPresentation.AttentionLine

  let root = URL(fileURLWithPath: "/m")
  /// 2026-11-30 22:00:00 UTC.
  let now = Date(timeIntervalSince1970: 1_796_076_000)

  // MARK: Needs attention

  @Test func nothingWrongLeavesItEmpty() {
    let lines = MacromailPresentation.attention(
      phase: .watching, held: [:], boxes: [Microbox(path: "/m/arch", address: "arch")],
      uncovered: [], root: root)
    #expect(lines.isEmpty)
  }

  @Test func aStoppedMoverLeadsWithItsOwnWords() {
    func first(_ phase: MacromailMonitor.Phase) -> Line? {
      MacromailPresentation.attention(phase: phase, held: [:], boxes: [], uncovered: [], root: root)
        .first
    }
    #expect(first(.exited(1)) == Line(.stopped, MacromailPresentation.stoppedText, detail: "Exited (1)"))
    #expect(first(.ended)?.detail == "Ended")
    #expect(first(.incompatible(protocolVersion: 9))?.detail == "Protocol 9 unsupported")
    #expect(first(.failedToStart("no fx-macromail"))?.detail == "Couldn't start: no fx-macromail")
    #expect(MacromailPresentation.stoppedText == "Macromail isn't running: no mail is moving")
    for running in [MacromailMonitor.Phase.off, .starting, .watching, .holding] {
      #expect(first(running) == nil)
    }
  }

  @Test func heldMessagesComeOldestFirstNamedByTheirSender() {
    let boxes = [
      Microbox(path: "/m", address: "root"), Microbox(path: "/m/macs", address: "macs"),
    ]
    let late = Hold(
      id: "20261130120000-macs-mcas.md", path: "/m/macs/.microspace/mail/outbox/late.md",
      reason: .unknownAddress, detail: "no microbox has the address 'mcas'",
      subject: "Done, untested")
    let early = Hold(
      id: "20261130110000-x.md", path: "/m/gone/.microspace/mail/outbox/early.md",
      reason: .badEnvelope)
    let lines = MacromailPresentation.attention(
      phase: .holding, held: [late.id: late, early.id: early], boxes: boxes, uncovered: [],
      root: root)
    // A sender the mover no longer reports shows by its folder; no subject shows the id.
    #expect(
      lines == [
        Line(.held, "gone", subject: early.id, detail: early.explanation, path: early.path),
        // The deepest microbox owns the outbox, not the root that holds it.
        Line(
          .held, "macs", subject: "Done, untested", detail: late.explanation, path: late.path),
      ])
  }

  @Test func brokenMicroboxesShowTheirStateAndDuplicatesTheirFolder() {
    let boxes = [
      Microbox(path: "/m/arch", address: "arch"),
      Microbox(path: "/m/isos", address: "isos", state: .badConfig, detail: "address invalid"),
      Microbox(path: "/m/a", address: "twin", state: .duplicateAddress),
      Microbox(path: "/m/b", address: "twin", state: .duplicateAddress),
      Microbox(path: "/m/c", state: .missing),
    ]
    let lines = MacromailPresentation.attention(
      phase: .watching, held: [:], boxes: boxes, uncovered: [], root: root)
    #expect(
      lines == [
        Line(.mailbox, "isos", detail: "bad-config: address invalid"),
        Line(.mailbox, "a", detail: "duplicate-address"),
        Line(.mailbox, "b", detail: "duplicate-address"),
        Line(.mailbox, "c", detail: "missing"),
      ])
  }

  @Test func uncoveredMicrospacesKeepTodaysHeadingAndLinesLast() {
    let outside = MicroSpace(url: URL(fileURLWithPath: "/elsewhere/x"))
    let lines = MacromailPresentation.attention(
      phase: .exited(1), held: [:], boxes: [Microbox(path: "/m/c", state: .missing)],
      uncovered: [outside], root: root)
    #expect(lines.map(\.kind) == [.stopped, .mailbox, .uncoveredHeading, .uncovered])
    #expect(lines[2].lead == "Not covered: outside m, so Macromail doesn't move their mail")
    #expect(lines[3].lead == "\(outside.title) — \(outside.displayPath)")
  }

  // MARK: Unread

  private func conversation(
    _ location: String, _ stamp: String, _ short: String, live: Bool = false
  ) -> HarnessConversation {
    HarnessConversation(
      location: location, id: "\(stamp)-\(short)", stamp: stamp, short: short,
      session: live ? "s1" : nil)
  }

  @Test func theAgeComesFromTheIdsUTCStamp() {
    let sent = MacromailPresentation.sentDate("20261130220000-arch-macs.md")
    #expect(sent == now)
    #expect(MacromailPresentation.sentDate("hello.md") == nil)
    #expect(MacromailPresentation.sentDate("20261399000000-x.md") == nil)
    #expect(MacromailPresentation.sentDate("2026113022") == nil)
    #expect(MacromailPresentation.waitedText(0) == "now")
    #expect(MacromailPresentation.waitedText(-30) == "now")
    #expect(MacromailPresentation.waitedText(59) == "now")
    #expect(MacromailPresentation.waitedText(12 * 60 + 5) == "12 min")
    #expect(MacromailPresentation.waitedText(2 * 3600 + 59 * 60) == "2 h")
    #expect(MacromailPresentation.waitedText(3 * 86400 + 1) == "3 d")
    #expect(MacromailPresentation.staleAfter == 3600)
  }

  @Test func rowsComeOldestFirstAndStaleFromAnHour() {
    let box = Microbox(
      path: "/m/arch", address: "arch", inbox: 3,
      inboxMessages: [
        InboxMessage(id: "20261130215900-b.md", subject: "fresh"),
        InboxMessage(id: "no-stamp.md", subject: "opaque"),
        InboxMessage(id: "20261130200000-a.md", subject: "old"),
      ])
    let other = Microbox(
      path: "/m/macs", address: "macs", inbox: 1,
      inboxMessages: [InboxMessage(id: "20261130210000-c.md", subject: "an hour")])
    let rows = MacromailPresentation.unread(boxes: [box, other], conversations: [], now: now)
    #expect(rows.map(\.subject) == ["old", "an hour", "fresh", "opaque"])
    #expect(rows.map(\.waited) == ["2 h", "1 h", "1 min", ""])
    #expect(rows.map(\.stale) == [true, true, false, false])
    #expect(rows[0].path == "/m/arch/.microspace/mail/inbox/20261130200000-a.md")
    #expect(Set(rows.map(\.id)).count == rows.count)
  }

  @Test func toFollowsTheHeaderThenTheRoutingThenTheReceiverWord() {
    let comms = conversation("/m/arch", "2026-11-20-072555+1100", "comms", live: true)
    let reviewer = conversation("/m/arch", "2026-11-21-084633+1100", "reviewer")
    let box = Microbox(
      path: "/m/arch", address: "arch", inbox: 4, recipient: comms.stamp,
      inboxMessages: [
        InboxMessage(id: "1", toConversation: reviewer.stamp, toAgent: "arch/old-name"),
        InboxMessage(id: "2", toAgent: "arch/designer"),
        InboxMessage(id: "3", subject: "for whoever"),
        InboxMessage(id: "4", toConversation: "2026-01-01-000000+1100", subject: "gone"),
      ])
    let rows = MacromailPresentation.unread(
      boxes: [box], conversations: [comms, reviewer], now: now)
    // The conversation found wins over a stale header: a rename shows.
    #expect(rows.map(\.to) == ["arch/reviewer", "arch/designer", "arch/comms", "arch/comms"])
    #expect(rows.map(\.toStamp) == [reviewer.stamp, comms.stamp, comms.stamp, comms.stamp])
    // An agent with no session is greyed: "not running".
    #expect(rows.map(\.toRunning) == [false, true, true, true])

    let noReceiver = Microbox(
      path: "/m/macs", address: "macs", inbox: 1,
      inboxMessages: [InboxMessage(id: "5", subject: "nobody")])
    let row = MacromailPresentation.unread(boxes: [noReceiver], conversations: [], now: now)[0]
    #expect(row.to == "macs/(recipient)")
    #expect(row.toStamp == nil)
    #expect(row.toRunning == nil)
  }

  @Test func fromNamesTheConversationElseTheHeader() {
    let engineer = conversation("/m/macs", "2026-11-30-205032+0800", "engineer")
    let box = Microbox(
      path: "/m/arch", address: "arch", inbox: 4,
      inboxMessages: [
        InboxMessage(id: "1", fromConversation: engineer.stamp, fromAgent: "macs/eng-old"),
        InboxMessage(id: "2", fromConversation: engineer.stamp, subject: "no header"),
        InboxMessage(id: "3", fromAgent: "miha/coder"),
        InboxMessage(id: "4", fromConversation: "2026-01-01-000000+1100", subject: "unknown"),
        InboxMessage(id: "5", subject: "anonymous"),
      ])
    let macs = Microbox(path: "/m/macs", address: "macs")
    let rows = MacromailPresentation.unread(
      boxes: [box, macs], conversations: [engineer], now: now)
    #expect(
      rows.map(\.from) == [
        "macs/engineer", "macs/engineer", "miha/coder", "2026-01-01-000000+1100", nil,
      ])
  }

  @Test func anUnreadableEnvelopeFallsBackToTheBoxAndTheId() {
    let box = Microbox(
      path: "/m/arch", address: "arch", inbox: 1,
      inboxMessages: [InboxMessage(id: "20261130215000-broken.md")])
    let row = MacromailPresentation.unread(boxes: [box], conversations: [], now: now)[0]
    #expect(row.to == "arch")
    #expect(row.from == "arch")
    #expect(row.subject == "20261130215000-broken.md")
    #expect(row.waited == "10 min")
  }

  @Test func urgentAndMissingSubjectsAreMarked() {
    let box = Microbox(
      path: "/m/arch", address: "arch", inbox: 2,
      inboxMessages: [
        InboxMessage(id: "1", subject: "Stop", urgent: true),
        InboxMessage(id: "2", fromAgent: "macs/engineer"),
      ])
    let rows = MacromailPresentation.unread(boxes: [box], conversations: [], now: now)
    #expect(rows.map(\.urgent) == [true, false])
    #expect(rows[1].subject == nil)
    #expect(MacromailPresentation.subjectText(rows[1].subject) == "(no subject)")
    #expect(MacromailPresentation.subjectText("") == "(no subject)")
    #expect(MacromailPresentation.subjectText("Stop") == "Stop")
  }

  @Test func messagesCountedButNotListedAreSaid() {
    let old = Microbox(path: "/m/old", address: "old", inbox: 3)
    let new = Microbox(
      path: "/m/new", address: "new", inbox: 1, inboxMessages: [InboxMessage(id: "1")])
    #expect(MacromailPresentation.unlisted([old, new]) == 3)
    #expect(MacromailPresentation.unlisted([new]) == 0)
  }

  // MARK: Recent mail

  private func entry(_ id: Int, _ kind: MacromailMonitor.Entry.Kind, at time: Date? = nil)
    -> MacromailMonitor.Entry
  {
    MacromailMonitor.Entry(id: id, time: time ?? now, kind: kind)
  }

  private func delivery(_ id: String, subject: String? = nil) -> Delivery {
    Delivery(
      id: id, from: "macs", to: "arch", fromPath: "/f/\(id)", toPath: "/t/\(id)", at: "x",
      subject: subject, fromAgent: "macs/engineer", toAgent: "arch/comms")
  }

  @Test func theLogsTitleSaysHowFarBackItReaches() {
    let sydney = TimeZone(identifier: "Australia/Sydney")!
    let entries = [
      entry(1, .note("started"), at: now), entry(2, .note("later"), at: now + 600),
    ]
    // 22:00 UTC is 09:00 the next morning in Sydney (AEDT).
    #expect(MacromailPresentation.logTitle(entries, timeZone: sydney) == "Recent mail, since 09:00")
    #expect(MacromailPresentation.logTitle([]) == "Recent mail")
  }

  @Test func aDeliveryLineLeadsWithWhoWroteToWhom() {
    #expect(MacromailPresentation.deliveryEnds(delivery("m", subject: "Hi")) == "macs/engineer → arch/comms")
    #expect(
      MacromailPresentation.deliveryText(delivery("m", subject: "Hi"))
        == "macs/engineer → arch/comms: Hi")
  }

  @Test func aReplyFindsTheSubjectOfWhatItAnswers() {
    let hold = Hold(id: "h", path: "/o/h", reason: .collision, subject: "Held one")
    let subjects = MacromailPresentation.messageSubjects([
      entry(1, .delivered(delivery("a", subject: "Test and release"))),
      entry(2, .delivered(delivery("b"))),
      entry(3, .held(hold)),
      entry(4, .error("boom")),
    ])
    #expect(subjects == ["a": "Test and release", "h": "Held one"])
  }
}
