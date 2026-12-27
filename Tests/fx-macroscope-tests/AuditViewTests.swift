import Foundation
import MacroHarness
import MamaProtocol
import MacsSharedCore
import MacsTestSupport
import Testing

@testable import fx_macroscope
import MacsModel

/// The Audit view (audit log step F): the row only when the harness serves the log, the
/// session while the view is open, the filter, paging, the join of a script run and an
/// approval to their call, the banner and the refusal. The harness is a stand-in; its
/// frames are fx-microprotocol's `audit-session.jsonl`.
@MainActor
struct AuditViewTests {
  typealias FakeConnection = WindowHarnessTests.FakeConnection

  private final class Made { var value: [FakeConnection] = [] }

  /// The fixture's frames, in order, each its `wire` object as JSON text.
  static let fixture: [String] = {
    let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
      .appending(path: "Fixtures/audit-session.jsonl")
    let text = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
    return text.split(separator: "\n").compactMap { line in
      guard let object = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
        let wire = object["wire"],
        let data = try? JSONSerialization.data(withJSONObject: wire, options: [.sortedKeys])
      else { return nil }
      return String(decoding: data, as: UTF8.self)
    }
  }()

  /// The fixture's frame `n` (1-based, as the file's lines).
  static func frame(_ n: Int) -> String { fixture[n - 1] }

  /// A window whose harness lists `kinds`; `anchorURL` gives it an anchor file.
  func rig(
    kinds: [String] = ["agent", "mover", "terminal", "viewer", "editor", "audit"],
    anchorURL: URL? = nil, notifier: (any AttentionNotifier)? = nil,
    manager shared: WindowManager? = nil
  ) async throws -> (AppModel, FakeConnection, ScratchDir) {
    let scratch = try ScratchDir()
    let root = scratch.url.appendingPathComponent("ms").standardizedFileURL
    try scratch.dir("ms/a")
    let manager =
      shared
      ?? WindowManager(
        notifier: notifier, factory: FakeSessionPaneFactory(), hosts: HostStore(fileURL: nil))
    manager.validate = { .success($0) }
    if let anchorURL { manager.useAuditAnchor(at: anchorURL, record: .memory()) }
    let model = manager.makeModel()
    let made = Made()
    model.makeHarness = { root in
      WindowHarness(root: root) { _, deliver in
        let connection = FakeConnection(deliver: deliver)
        made.value.append(connection)
        return connection
      }
    }
    model.openTestMacrospace(root.path, microspaces: [root.appendingPathComponent("a").path])
    try #require(model.windowHarness).start()
    let connection = try #require(made.value.last)
    let list = kinds.map { "\"\($0)\"" }.joined(separator: ",")
    connection.feed(
      #"{"type":"hello","protocol":1,"version":"3.9.0","kinds":[\#(list)],"root":"\#(root.path)","client":1}"#
    )
    await settle()
    return (model, connection, scratch)
  }

  static let stamp = "2026-11-11-090000+1100-one"

  /// A window over a harness with the seen mark, its watch begun, a fake notifier with the
  /// app in the background, and one agent row whose pane stands for harness session `s1`.
  private func agentRig(
    notifier: FakeAttentionNotifier
  ) async throws -> (WindowManager, AppModel, FakeConnection, Session.ID, ScratchDir) {
    let scratch = try ScratchDir()
    let root = scratch.url.appendingPathComponent("ms").standardizedFileURL
    try scratch.dir("ms/a")
    let path = root.appendingPathComponent("a").path
    notifier.isAppActive = false
    let manager = WindowManager(
      notifier: notifier, factory: FakeSessionPaneFactory(), hosts: HostStore(fileURL: nil))
    manager.validate = { .success($0) }
    let model = manager.makeModel()
    let made = Made()
    model.makeHarness = { root in
      WindowHarness(root: root) { _, deliver in
        let connection = FakeConnection(deliver: deliver)
        made.value.append(connection)
        return connection
      }
    }
    model.openTestMacrospace(
      root.path, microspaces: [path],
      conversations: [path: [Conversation(id: Self.stamp, lastActive: Date(), lock: .free)]])
    let harness = try #require(model.windowHarness)
    try harness.start()
    let c = try #require(made.value.last)
    c.feed(
      #"{"type":"hello","protocol":1,"version":"3.9.0","kinds":["agent","mover","terminal","audit"],"root":"\#(root.path)","client":1}"#
    )
    await settle()
    try await begin(c)
    await event(c, Self.snapshot(head: 7, seen: 7, unseen: 0))
    let microspaceID = MicroSpace(url: URL(fileURLWithPath: path)).id
    let row = try #require(model.store.conversationRow(Self.stamp, in: microspaceID))
    #expect(model.startConversation(row.id, selecting: false))
    let pane = try #require(model.pane(for: row.id) as? FakeSessionPane)
    let channel = harness.channel(attachingTo: "s1")
    try channel.start { _ in }
    await settle()
    c.feed(
      #"{"type":"attached","req":"\#(c.lastReq(of: "attach") ?? "?")","session":"s1","kind":"agent","location":"a"}"#
    )
    await settle()
    pane.fakeHarnessHandle = channel
    return (manager, model, c, row.id, scratch)
  }

  /// The `audit-notified` reports sent.
  private func reports(_ c: FakeConnection) -> [[String: Any]] {
    inputs(c).filter { $0["type"] as? String == "audit-notified" }
  }

  private static func manager() -> WindowManager {
    WindowManager(notifier: nil, factory: FakeSessionPaneFactory(), hosts: HostStore(fileURL: nil))
  }

  /// A snapshot whose head is `seq`.
  static func snapshot(head seq: Int) -> String {
    #"{"type":"audit","chain":{"ok":true,"head":{"seq":\#(seq),"hash":"ab\#(seq)","at":"2026-11-22 21:00:00+08:00"},"first_kept":{"seq":1,"prev":"","day":""},"breaks":[]}}"#
  }

  func settle() async {
    for _ in 0..<3 {
      await withCheckedContinuation { done in DispatchQueue.main.async { done.resume() } }
    }
  }

  /// A snapshot from a harness with the seen mark: `seen`, and `unseen` notable entries above.
  static func snapshot(head seq: Int, seen: Int, unseen: Int) -> String {
    #"{"type":"audit","chain":{"ok":true,"head":{"seq":\#(seq),"hash":"ab\#(seq)","at":"2026-11-22 21:00:00+08:00"},"first_kept":{"seq":1,"prev":"","day":""},"breaks":[],"seen":\#(seen),"unseen":\#(unseen)}}"#
  }

  /// Fixture frame `n` with the seen mark in its chain.
  static func frame(_ n: Int, seen: Int, unseen: Int) -> String {
    frame(n).replacingOccurrences(
      of: #""breaks":[]"#, with: #""breaks":[],"seen":\#(seen),"unseen":\#(unseen)"#)
  }

  /// Opens the view and answers its start.
  func open(_ model: AppModel, _ c: FakeConnection) async throws {
    model.selectAudit()
    await settle()
    try await begin(c)
  }

  /// Answers the light watch's start (the harness lists `audit`, so it starts at hello).
  func begin(_ c: FakeConnection) async throws {
    let start = try #require(
      c.requests.last { $0["type"] as? String == "start" && $0["kind"] as? String == "audit" })
    #expect(start["location"] as? String == ".")
    let req = try #require(start["req"] as? String)
    c.feed(#"{"type":"started","req":"\#(req)","session":"a1","kind":"audit","location":"."}"#)
    await settle()
  }

  func event(_ c: FakeConnection, _ payload: String) async {
    c.feed(#"{"type":"event","session":"a1","payload":\#(payload)}"#)
    await settle()
  }

  /// The payloads sent up on the audit session.
  func inputs(_ c: FakeConnection) -> [[String: Any]] {
    c.requests.filter { $0["type"] as? String == "input" }.compactMap { request in
      if let object = request["payload"] as? [String: Any] { return object }
      guard let text = request["payload"] as? String else { return nil }
      return try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any]
    }
  }

  // MARK: The row

  @Test func theRowIsAbsentWithoutTheAuditKind() async throws {
    let (model, _, scratch) = try await rig(kinds: ["agent", "mover", "terminal"])
    _ = scratch
    #expect(!model.offersAudit)
    #expect(!model.sidebarItems.contains { $0.id == AnyHashable(AppModel.auditRowID) })
  }

  @Test func theRowShowsWhenTheHarnessServesTheLog() async throws {
    let (model, _, scratch) = try await rig()
    _ = scratch
    #expect(model.offersAudit)
    #expect(model.sidebarItems.contains { $0.id == AnyHashable(AppModel.auditRowID) })
  }

  // MARK: The session, paging and the filter

  @Test func openingFollowsAndAsksForTheNewestPageThenPagesOlder() async throws {
    let (model, c, scratch) = try await rig()
    _ = scratch
    try await open(model, c)
    #expect(model.currentPlace == .audit)
    let sent = inputs(c)
    #expect(sent.map { $0["type"] as? String } == ["audit-follow", "audit-query"])
    await event(c, Self.frame(1))
    #expect(model.audit.hasSnapshot)
    await event(c, Self.frame(3))
    #expect(model.audit.entries.map(\.seq) == [7, 6])
    #expect(model.audit.canLoadMore)
    model.loadMoreAudit()
    let older = try #require(inputs(c).last)
    #expect(older["type"] as? String == "audit-query")
    #expect(older["before"] as? Int == 6)
    await event(c, Self.frame(5))
    #expect(model.audit.entries.map(\.seq) == [7, 6, 4, 3])
    #expect(!model.audit.canLoadMore, "the last page has no next")
  }

  @Test func aNewFilterReplacesTheFollowAndTheEntries() async throws {
    let (model, c, scratch) = try await rig()
    _ = scratch
    try await open(model, c)
    await event(c, Self.frame(1))
    await event(c, Self.frame(3))
    model.showAudit(AuditFilter(kinds: ["script-run", "approval"]))
    #expect(model.audit.entries.isEmpty)
    let sent = Array(inputs(c).suffix(2))
    #expect(sent.map { $0["type"] as? String } == ["audit-follow", "audit-query"])
    let filter = try #require(sent.first?["filter"] as? [String: Any])
    #expect(filter["kinds"] as? [String] == ["script-run", "approval"])
    await event(c, Self.frame(7))
    #expect(model.audit.entries.isEmpty, "an append before the new filter's first page may be the old follow's")
    await event(c, Self.frame(5))
    await event(c, Self.frame(7))
    #expect(model.audit.entries.map(\.seq) == [8, 4, 3], "an append to the live filter")
  }

  @Test func leavingTheTrailStartsABareWatchAgain() async throws {
    let (model, c, scratch) = try await rig()
    _ = scratch
    try await open(model, c)
    let handle = try #require(model.auditHandle)
    model.select(nil)
    #expect(handle.isClosed, "the follow and the entries go with it")
    let watch = try #require(model.auditHandle, "the light watch runs on")
    #expect(watch !== handle)
  }

  // MARK: The light watch, the badge and seen

  @Test func theWatchRunsWithTheTrailClosedAndAsksForNothing() async throws {
    let (model, c, scratch) = try await rig()
    _ = scratch
    #expect(model.auditHandle != nil, "started when the harness listed the kind")
    try await begin(c)
    #expect(model.currentPlace != .audit)
    #expect(inputs(c).isEmpty, "no follow, no page: the harness sends only the chain")
  }

  @Test func theBadgeIsTheUnseenCount() async throws {
    let (model, c, scratch) = try await rig()
    _ = scratch
    try await begin(c)
    #expect(model.auditBadge == nil, "no chain yet")
    await event(c, Self.snapshot(head: 9, seen: 5, unseen: 2))
    #expect(model.auditBadge == 2)
    await event(c, Self.snapshot(head: 9, seen: 9, unseen: 0))
    #expect(model.auditBadge == nil, "no badge at nought")
  }

  @Test func openingTheTrailMarksTheNewestSeenAndKeepsTheVisitsNewRows() async throws {
    let (model, c, scratch) = try await rig()
    _ = scratch
    model.frontView = { .window }
    try await begin(c)
    await event(c, Self.snapshot(head: 7, seen: 6, unseen: 1))
    model.selectAudit()
    await settle()
    #expect(model.auditVisitMark == 6)
    #expect(!inputs(c).contains { $0["type"] as? String == "audit-seen" }, "not before the page")
    await event(c, Self.frame(3, seen: 6, unseen: 1))
    let seen = inputs(c).filter { $0["type"] as? String == "audit-seen" }
    #expect(seen.count == 1)
    #expect(seen.first?["seq"] as? Int == 7)
    // Every watcher gets the moved mark; this visit's rows stay new (their dot).
    await event(
      c,
      #"{"type":"audit-seen","chain":{"ok":true,"head":{"seq":7,"hash":"ab7","at":""},"first_kept":{"seq":1,"prev":"","day":""},"breaks":[],"seen":7,"unseen":0}}"#
    )
    #expect(model.auditBadge == nil)
    #expect(model.auditVisitMark == 6)
    let rows = model.auditRows
    #expect(rows.first.map(model.isAuditRowNew) == true, "seq 7, above the visit's mark")
    #expect(rows.last.map(model.isAuditRowNew) == false)
    #expect(inputs(c).filter { $0["type"] as? String == "audit-seen" }.count == 1, "once")
  }

  @Test func aNarrowerFilterMarksNothingAndAllMarksTheNewest() async throws {
    let (model, c, scratch) = try await rig()
    _ = scratch
    model.frontView = { .window }
    try await begin(c)
    await event(c, Self.snapshot(head: 7, seen: 6, unseen: 1))
    model.selectAudit()
    await settle()
    model.showAuditPreset(.mail)
    // one page per query out: the first answers the stale Actions query and is dropped
    await event(c, Self.frame(3, seen: 6, unseen: 1))
    await event(c, Self.frame(3, seen: 6, unseen: 1))
    let seen = { inputs(c).filter { $0["type"] as? String == "audit-seen" } }
    #expect(seen().isEmpty, "the mark is shared: Mail would clear entries never on screen")
    #expect(model.auditBadge == 1)
    #expect(model.auditVisitMark == 6)
    #expect(model.auditRows.first.map(model.isAuditRowNew) == true, "the visit's new rows are kept")
    model.showAudit(AuditFilter(agents: ["macs/engineer"]))
    await event(c, Self.frame(3, seen: 6, unseen: 1))
    #expect(seen().isEmpty, "nor a filter set by hand")
    model.showAuditPreset(.all)
    await event(c, Self.frame(3, seen: 6, unseen: 1))
    #expect(seen().count == 1, "back to All, the newest is marked once its page has come")
    #expect(seen().first?["seq"] as? Int == 7)
    #expect(model.auditVisitMark == 6)
  }

  @Test func onlyAllOrTheNotableSetCoversTheBadge() {
    #expect(AppModel.auditCoversUnseen(AuditFilter()))
    #expect(AppModel.auditCoversUnseen(AuditFilter(notable: true)))
    #expect(AppModel.auditCoversUnseen(AuditPreset.releasesAndInstalls.filter))
    #expect(!AppModel.auditCoversUnseen(AuditPreset.mail.filter))
    #expect(!AppModel.auditCoversUnseen(AuditFilter(text: "push", notable: true)))
    #expect(
      AppModel.auditCoversUnseen(AuditPreset.actions.filter),
      "Actions hides only routine entries, and nothing routine is notable")
    #expect(!AppModel.auditCoversUnseen(AuditPreset.security.filter))
  }

  @Test func aWatchThatEndedStartsAgainAtTheNextRegistryChange() async throws {
    let (model, c, scratch) = try await rig()
    _ = scratch
    try await begin(c)
    await event(c, Self.snapshot(head: 9, seen: 5, unseen: 2))
    #expect(model.auditBadge == 2)
    let starts = { c.requests.filter { $0["type"] as? String == "start" && $0["kind"] as? String == "audit" }.count }
    #expect(starts() == 1)
    c.feed(#"{"type":"session-ended","session":"a1","reason":"exited","code":0}"#)
    await settle()
    #expect(model.auditBadge == nil, "a count from a watch that has gone may be stale")
    c.feed(#"{"type":"session-started","session":"t9","kind":"terminal","location":"elsewhere","summary":{}}"#)
    await settle()
    #expect(model.auditHandle != nil)
    #expect(starts() == 2, "a new watch")
    let sentBefore = inputs(c).count
    try await begin(c)
    #expect(inputs(c).count == sentBefore, "a bare watch: no follow")
    await event(c, Self.snapshot(head: 10, seen: 5, unseen: 3))
    #expect(model.auditBadge == 3, "the badge follows the new chain")
  }

  @Test func aWatchThatFailedWaitsBeforeStartingAgain() async throws {
    let (model, c, scratch) = try await rig()
    _ = scratch
    var now = Date(timeIntervalSince1970: 1_000_000)
    model.auditNow = { now }
    let starts = { c.requests.filter { $0["type"] as? String == "start" && $0["kind"] as? String == "audit" }.count }
    let start = try #require(
      c.requests.last { $0["type"] as? String == "start" && $0["kind"] as? String == "audit" })
    let req = try #require(start["req"] as? String)
    c.feed(#"{"type":"error","req":"\#(req)","message":"the log is unreadable"}"#)
    await settle()
    #expect(model.auditHandle == nil)
    #expect(model.auditProblem != nil)
    now += AppModel.auditRetryDelay - 1
    c.feed(#"{"type":"session-started","session":"t1","kind":"terminal","location":"elsewhere","summary":{}}"#)
    await settle()
    #expect(starts() == 1, "too soon after a failure")
    now += 2
    c.feed(#"{"type":"session-started","session":"t2","kind":"terminal","location":"elsewhere","summary":{}}"#)
    await settle()
    #expect(starts() == 2, "started again once the back-off has passed")
    #expect(model.auditHandle != nil)
  }

  @Test func aPresetSendsItsFilterAndAFilterByHandClearsIt() async throws {
    let (model, c, scratch) = try await rig()
    _ = scratch
    try await open(model, c)
    await event(c, Self.frame(3, seen: 6, unseen: 1))
    model.showAuditPreset(.releasesAndInstalls)
    let follow = try #require(inputs(c).last { $0["type"] as? String == "audit-follow" })
    let filter = try #require(follow["filter"] as? [String: Any])
    #expect(filter["notable"] as? Bool == true, "the badge's own set, as the harness has the mark")
    #expect(model.auditPreset == .releasesAndInstalls)
    #expect(model.shownAuditPreset == .releasesAndInstalls)
    model.showAudit(AuditFilter(agents: ["macs/engineer"]))
    #expect(model.auditPreset == nil)
    #expect(model.shownAuditPreset == nil)
  }

  @Test func anAsksBannerIsReportedToItsSession() async throws {
    let notifier = FakeAttentionNotifier()
    let (_, model, c, id, scratch) = try await agentRig(notifier: notifier)
    _ = scratch
    let pane = try #require(model.pane(for: id) as? FakeSessionPane)
    pane.emit(.activityChanged(.working))
    pane.openApprovalAsk = "17"
    pane.emit(.notificationReceived(title: "", body: "approve? git push"))
    pane.emit(.activityChanged(.approval))
    await settle()
    #expect(notifier.notifiedApprovals.count == 1)
    let sent = reports(c)
    #expect(sent.count == 1)
    #expect(sent.first?["what"] as? String == "ask")
    #expect(sent.first?["session"] as? String == "s1")
    #expect(sent.first?["ask"] as? String == "17")
    #expect(sent.first?["body"] as? String == "approve? git push")
  }

  @Test func aHeldMessagesBannerIsReportedToTheMover() async throws {
    let notifier = FakeAttentionNotifier()
    let (_, model, c, _, scratch) = try await agentRig(notifier: notifier)
    _ = scratch
    model.selectMacromail()
    await settle()
    let start = try #require(
      c.requests.last { $0["type"] as? String == "start" && $0["kind"] as? String == "mover" })
    c.feed(
      #"{"type":"started","req":"\#(start["req"] as? String ?? "?")","session":"m1","kind":"mover","location":"."}"#
    )
    await settle()
    model.select(nil)
    let hold = Hold(
      id: "m.md", path: "/tmp/x/.microspace/mail/outbox/m.md", reason: .unknownAddress,
      detail: "no microbox has the address 'nobody'")
    model.macromail.receive(.message(.held(hold)))
    await settle()
    #expect(notifier.notifiedHeld.map(\.id) == ["m.md"])
    let sent = reports(c)
    #expect(sent.count == 1)
    #expect(sent.first?["what"] as? String == "held")
    #expect(sent.first?["session"] as? String == "m1")
    #expect(sent.first?["ask"] as? String == ApprovalNotification.heldAsk)
  }

  @Test func aNotAnsweredNoteReachesTheWindowHoldingTheSession() async throws {
    let notifier = FakeAttentionNotifier()
    let (manager, model, c, id, scratch) = try await agentRig(notifier: notifier)
    _ = scratch
    let other = manager.makeModel()
    defer { withExtendedLifetime(other) {} }
    // Two headless windows: the note goes to the one holding the session, not the first.
    manager.register(model: other, window: nil)
    manager.register(model: model, window: nil)
    // The notifier's hook, as the system notifier calls it after posting the note.
    notifier.onNotAnswered?(id, "17", "Not approved", "Gone.")
    await settle()
    let sent = reports(c)
    #expect(sent.count == 1)
    #expect(sent.first?["what"] as? String == "not-answered")
    #expect(sent.first?["session"] as? String == "s1")
    #expect(sent.first?["ask"] as? String == "17")
    manager.notAnsweredPosted(UUID(), ask: "18", title: "Not approved", body: "Gone.")
    await settle()
    #expect(reports(c).count == 1, "a session no window holds reports nothing")
    _ = model
  }

  @Test func aNotAnsweredNoteForASessionNoHarnessHoldsGoesNowhere() async throws {
    let notifier = FakeAttentionNotifier()
    let (_, model, c, id, scratch) = try await agentRig(notifier: notifier)
    _ = scratch
    model.reportNotAnswered(UUID(), ask: "17", title: "Not approved", body: "Gone.")
    await settle()
    #expect(reports(c).isEmpty, "no such session")
    let pane = try #require(model.pane(for: id) as? FakeSessionPane)
    pane.fakeHarnessHandle = nil
    model.reportNotAnswered(id, ask: "17", title: "Not approved", body: "Gone.")
    await settle()
    #expect(reports(c).isEmpty, "a session with no harness session behind it")
  }

  @Test func aTrailBehindAnotherWindowMarksNothing() async throws {
    let (model, c, scratch) = try await rig()
    _ = scratch
    model.frontView = { nil }
    try await open(model, c)
    await event(c, Self.frame(3, seen: 6, unseen: 1))
    #expect(!inputs(c).contains { $0["type"] as? String == "audit-seen" })
  }

  /// The human away from the Mac (140228, after 135114): the trail in front marks nothing as its
  /// entries come, and his coming back marks what it shows.
  @Test func aTrailInFrontWhileHumanIsAwayMarksNothingUntilHeIsBack() async throws {
    let (model, c, scratch) = try await rig()
    _ = scratch
    var away = true
    model.frontView = { .window }
    model.isAway = { away }
    try await begin(c)
    await event(c, Self.snapshot(head: 7, seen: 6, unseen: 1))
    model.selectAudit()
    await settle()
    await event(c, Self.frame(3, seen: 6, unseen: 1))
    let seen = { inputs(c).filter { $0["type"] as? String == "audit-seen" } }
    #expect(seen().isEmpty, "away: the page came, but nobody saw it")
    #expect(model.auditBadge == 1)
    away = false
    model.syncFocus()
    await settle()
    #expect(seen().count == 1, "back: the trail in front is marked")
    #expect(seen().first?["seq"] as? Int == 7)
  }

  @Test func aBannerPostedIsReportedOnce() async throws {
    let notifier = FakeAttentionNotifier()
    let (model, c, scratch) = try await rig(notifier: notifier)
    _ = scratch
    try await begin(c)
    await event(c, Self.snapshot(head: 7, seen: 7, unseen: 0))
    c.feed(#"{"type":"mail-waiting","microspace":"a","count":1,"reason":"no-agent"}"#)
    await settle()
    #expect(notifier.notifiedMail.count == 1)
    let reports = inputs(c).filter { $0["type"] as? String == "audit-notified" }
    #expect(reports.count == 1)
    #expect(reports.first?["what"] as? String == "mail")
    #expect(reports.first?["location"] as? String == "a")
    #expect(reports.first?["body"] as? String == notifier.notifiedMail.last?.body)
    #expect(model.auditBadge == nil, "a report moves no mark")
  }

  @Test func shownAtCarriesTheOffset() throws {
    let sydney = try #require(TimeZone(identifier: "Australia/Sydney"))
    let date = Date(timeIntervalSince1970: 1_795_900_000)
    #expect(AppModel.auditShownAt(date, timeZone: sydney).hasSuffix("+11:00"))
  }

  @Test func theFilterListsHoldTheKnownValuesAndWhatTheEntriesName() {
    let entries = [
      AuditEntry(
        seq: 2, at: "", kind: "tool-call", agent: "arch/designer-3", microspace: "/x/arch",
        fields: ["category": .string("shell"), "outcome": .string("ok")])
    ]
    let options = AuditFilterOptions(entries: entries, filter: AuditFilter(agents: ["macs/engineer"]))
    #expect(options.agents == ["arch/designer-3", "macs/engineer"])
    #expect(options.microspaces == ["/x/arch"])
    #expect(options.kinds.contains("script-run") && options.kinds.contains("tool-call"))
    #expect(options.categories == ["shell"])
    #expect(options.outcomes.contains("declined"))
  }

  // MARK: The join and the flag

  private static func call(
    _ seq: Int, tool: String, callID: String, conversation: String = "c1",
    args: AuditValue? = nil, at: String = "2026-11-22 21:00:10+08:00", durationMs: Int = 5000
  ) -> AuditEntry {
    var fields: [String: AuditValue] = [
      "tool": .string(tool), "call_id": .string(callID), "duration_ms": .int(durationMs),
    ]
    if let args { fields["args"] = args }
    return AuditEntry(seq: seq, at: at, kind: "tool-call", conversation: conversation, fields: fields)
  }

  private static func scriptRun(
    _ seq: Int, script: String, callID: String, conversation: String = "c1"
  ) -> AuditEntry {
    AuditEntry(
      seq: seq, at: "", kind: "script-run", conversation: conversation,
      fields: ["script": .string(script), "call_id": .string(callID)])
  }

  private static func approval(
    _ seq: Int, tool: String, conversation: String = "c1", at: String = "2026-11-22 21:00:07+08:00"
  ) -> AuditEntry {
    AuditEntry(
      seq: seq, at: at, kind: "approval", conversation: conversation,
      fields: ["subject": .string(tool), "answer": .string("approved"), "via": .string("phone")])
  }

  @Test func aScriptRunFoldsUnderItsCall() {
    let rows = AuditTrailRows.rows([
      Self.scriptRun(3, script: "publish-release", callID: "t1"),
      Self.call(2, tool: "publish-release", callID: "t1"),
    ])
    #expect(rows.map(\.id) == [2])
    #expect(rows.first?.scriptRuns.map(\.seq) == [3])
    #expect(rows.first?.mismatch == nil)
  }

  @Test func aScriptRunNamingAnotherScriptIsFlagged() {
    let rows = AuditTrailRows.rows([
      Self.scriptRun(3, script: "install-release", callID: "t1"),
      Self.call(
        2, tool: "run-reported-script", callID: "t1",
        args: .object(["name": .string("publish-release")])),
    ])
    #expect(rows.map(\.id) == [2])
    #expect(rows.first?.mismatch != nil)
  }

  @Test func aScriptRunFromAnotherConversationIsFoldedAndFlagged() {
    let rows = AuditTrailRows.rows([
      Self.scriptRun(3, script: "publish-release", callID: "t1", conversation: "c2"),
      Self.call(2, tool: "publish-release", callID: "t1", conversation: "c1"),
    ])
    #expect(rows.map(\.id) == [2], "scopekit joins a script run by its call id alone")
    #expect(rows.first?.scriptRuns.map(\.seq) == [3])
    #expect(rows.first?.mismatch != nil, "another conversation is flagged")
  }

  @Test func anApprovalGoesWithTheNextCallOfItsConversationWhenItIsTheSameTool() {
    let rows = AuditTrailRows.rows([
      Self.call(5, tool: "read-file", callID: "t3"),
      Self.call(4, tool: "run-shell-unsandboxed", callID: "t2", conversation: "c2"),
      Self.call(3, tool: "run-shell-unsandboxed", callID: "t1"),
      Self.approval(2, tool: "run-shell-unsandboxed"),
    ])
    #expect(rows.map(\.id) == [5, 4, 3])
    #expect(rows.last?.approvals.map(\.seq) == [2])
    let other = AuditTrailRows.rows([
      Self.call(4, tool: "run-shell-unsandboxed", callID: "t2"),
      Self.call(3, tool: "read-file", callID: "t1"),
      Self.approval(2, tool: "run-shell-unsandboxed"),
    ])
    #expect(other.map(\.id) == [4, 3, 2], "the next call is another tool: a row of its own")
  }

  @Test func anOrphanApprovalIsNotFoldedUnderALaterCall() {
    let rows = AuditTrailRows.rows([
      Self.call(3, tool: "run-shell-unsandboxed", callID: "t9", at: "2026-11-22 21:30:00+08:00"),
      Self.approval(2, tool: "run-shell-unsandboxed", at: "2026-11-22 21:00:07+08:00"),
    ])
    #expect(rows.map(\.id) == [3, 2], "the approval's call was cut off: it stands alone")
    #expect(rows.allSatisfy { $0.approvals.isEmpty })
  }

  @Test func anApprovalWithNoCallHeldIsARowOfItsOwn() {
    let rows = AuditTrailRows.rows([Self.approval(2, tool: "run-shell-unsandboxed")])
    #expect(rows.map(\.id) == [2])
  }

  @Test func aRedactedValueShowsItsLength() {
    let redacted = AuditValue.object(["redacted": .bool(true), "len": .int(42)])
    #expect(AuditDetail.text(redacted) == "redacted, 42 bytes")
    let entry = Self.call(1, tool: "run-shell", callID: "t1", args: redacted)
    #expect(AuditDetail.fields(of: entry).contains { $0.name == "args" && $0.value == "redacted, 42 bytes" })
  }

  // MARK: The banner and the refusal

  @Test func aBrokenChainRaisesTheBannerNamingItsSeqs() async throws {
    let (model, c, scratch) = try await rig()
    _ = scratch
    try await open(model, c)
    #expect(!model.isAuditAltered)
    await event(
      c,
      #"{"type":"audit","chain":{"ok":false,"head":{"seq":9,"hash":"ab","at":""},"first_kept":{"seq":1,"prev":"","day":""},"breaks":[{"seq":5,"kind":"mismatch"},{"seq":9,"kind":"torn"}]}}"#
    )
    #expect(model.isAuditAltered)
    #expect(model.auditAlteredSeqs == [5], "a torn last line is not an alteration")
  }

  @Test func theAnchorsAlarmRaisesTheBanner() async throws {
    let (model, c, scratch) = try await rig()
    _ = scratch
    var anchor = AuditAnchor()
    anchor.observe(
      AuditChain(ok: true, head: .init(seq: 9, hash: "0000", at: "2026-11-22 21:20:00+08:00")),
      day: "2026-11-22")
    // A lower head alone is held back until a live answer or the timeout (084359), so the
    // timeout here is short.
    model.audit = AuditSession(
      anchor: anchor, now: { Date(timeIntervalSince1970: 1_795_900_000) },
      confirmTimeout: .milliseconds(50))
    try await open(model, c)
    // The log's head is seq 7, and the anchor saw seq 9: it restarted.
    await event(c, Self.frame(1))
    for _ in 0..<100 where !model.isAuditAltered {
      try await Task.sleep(for: .milliseconds(20))
    }
    #expect(model.isAuditAltered)
    #expect(!model.auditAlteredSeqs.isEmpty)
    model.acceptAuditLog()
    #expect(!model.isAuditAltered)
  }

  @Test func aRefusalIsShownAsItIsAndNotRetried() async throws {
    let (model, c, scratch) = try await rig()
    _ = scratch
    try await open(model, c)
    await event(c, Self.frame(1))
    let sentBefore = inputs(c).count
    await event(c, Self.frame(11))
    #expect(model.audit.refusal?.detail == "until is not a date-time with an offset: 2026-13-45")
    #expect(!model.audit.isLoading, "the refused query's wait is over")
    #expect(inputs(c).count == sentBefore, "nothing is retried")
  }

  @Test func aRefusedCheckSaysTheLogIsUnverified() async throws {
    let (model, c, scratch) = try await rig()
    _ = scratch
    var anchor = AuditAnchor()
    anchor.observe(
      AuditChain(
        head: .init(
          seq: 3, hash: "4b0abe00db05a1d3d45d3555fa6364764542f5a4b9128bf2a3519c05c2928169",
          at: "2026-11-22 21:00:00+08:00")),
      day: "2026-11-22")
    model.audit = AuditSession(anchor: anchor, now: { Date(timeIntervalSince1970: 1_795_900_000) })
    try await open(model, c)
    await event(c, Self.frame(1))
    #expect(inputs(c).contains { $0["type"] as? String == "audit-verify" })
    await event(c, Self.frame(13))
    #expect(model.audit.isUnverified)
    #expect(model.audit.refusal?.detail == "the audit log is off on this host")
    #expect(!model.isAuditAltered, "no alarm: the banner is down")
    #expect(model.auditNotices.contains(AppModel.auditUnverifiedNotice), "said all the same")
    model.showAudit(AuditFilter(kinds: ["tool-call"]))
    #expect(model.audit.refusal == nil)
    #expect(model.auditNotices.contains(AppModel.auditUnverifiedNotice), "outlives the refusal")
  }

  @Test func aDamagedAnchorFileIsLeftAsItIs() async throws {
    let anchorScratch = try ScratchDir()
    let url = anchorScratch.url.appending(path: "audit-anchor.json")
    try Data("not json".utf8).write(to: url)
    let (model, c, scratch) = try await rig(anchorURL: url)
    _ = scratch
    try await open(model, c)
    await event(c, Self.frame(1))
    #expect(model.auditAnchorProblem != nil)
    #expect(try String(contentsOf: url, encoding: .utf8) == "not json")
  }

  @Test func theAnchorIsSavedToItsFile() async throws {
    let anchorScratch = try ScratchDir()
    let url = anchorScratch.url.appending(path: "audit-anchor.json")
    let (model, c, scratch) = try await rig(anchorURL: url)
    _ = scratch
    try await open(model, c)
    await event(c, Self.frame(1))
    let saved = try AuditAnchorStore(url: url).load()
    #expect(saved.highestSeq == 7)
    #expect(model.auditAnchorProblem == nil)
  }

  // MARK: One anchor for the app

  @Test func twoWindowsShareOneAnchorAndNeitherSavesOverTheOther() throws {
    let anchorScratch = try ScratchDir()
    let url = anchorScratch.url.appending(path: "audit-anchor.json")
    let manager = Self.manager()
    manager.useAuditAnchor(at: url, record: .memory())
    let a = manager.makeModel()
    let b = manager.makeModel()
    // Window A sees the log at seq 9, then at seq 7: it restarted.
    _ = a.audit.receive(payload: Self.snapshot(head: 9))
    _ = a.audit.receive(payload: Self.frame(1))
    #expect(!a.audit.alarms.isEmpty)
    // Window B, made before either, sees seq 7 and saves what it holds.
    _ = b.audit.receive(payload: Self.frame(1))
    let saved = try AuditAnchorStore(url: url).load()
    #expect(!saved.alarms.isEmpty, "B's save keeps A's alarm")
    #expect(saved.highestSeq == 9, "and A's highest seq")
    #expect(b.isAuditAltered, "B's banner shows the app's alarm")
    // Accepting in A clears it everywhere, and B's older copy doesn't bring it back.
    a.acceptAuditLog()
    #expect(!b.isAuditAltered)
    _ = b.audit.receive(payload: Self.frame(1))
    #expect(try AuditAnchorStore(url: url).load().alarms.isEmpty)
  }

  @Test func aDeletedAnchorIsSaidUntilAccepted() throws {
    let anchorScratch = try ScratchDir()
    let url = anchorScratch.url.appending(path: "audit-anchor.json")
    let record = AuditAnchorKeeper.Record.memory()
    let first = Self.manager()
    first.useAuditAnchor(at: url, record: record)
    let window = first.makeModel()
    _ = window.audit.receive(payload: Self.frame(1))
    #expect(FileManager.default.fileExists(atPath: url.path))
    try FileManager.default.removeItem(at: url)
    // The next launch.
    let next = Self.manager()
    next.useAuditAnchor(at: url, record: record)
    let model = next.makeModel()
    #expect(model.isAuditAnchorMissing)
    #expect(model.auditNeedsAttention)
    _ = model.audit.receive(payload: Self.frame(1))
    #expect(!FileManager.default.fileExists(atPath: url.path), "nothing is saved until accepted")
    model.startAuditAnchorAgain()
    #expect(!model.isAuditAnchorMissing)
    #expect(FileManager.default.fileExists(atPath: url.path))
  }

  @Test func aFirstLaunchWithNoFileIsNotADeletion() throws {
    let anchorScratch = try ScratchDir()
    let manager = Self.manager()
    manager.useAuditAnchor(
      at: anchorScratch.url.appending(path: "audit-anchor.json"), record: .memory())
    #expect(!manager.makeModel().isAuditAnchorMissing)
  }

  @Test func mergingKeepsEachDaysNewerHeadAndRaisesAChangedHash() {
    var held = AuditAnchor()
    held.observe(AuditChain(head: .init(seq: 5, hash: "aa", at: "")), day: "2026-11-21")
    var other = AuditAnchor()
    other.observe(AuditChain(head: .init(seq: 5, hash: "bb", at: "")), day: "2026-11-21")
    other.observe(AuditChain(head: .init(seq: 8, hash: "cc", at: "")), day: "2026-11-22")
    let merged = AuditAnchorKeeper.merged(held, other)
    #expect(merged.highestSeq == 8)
    #expect(merged.heads["2026-11-22"]?.seq == 8)
    #expect(merged.alarms == [.hashChanged(seq: 5)])
  }

  // MARK: Actions, and alerts (macs-8)

  /// A snapshot from a 6.9.0 harness: the seen mark and `alerts`.
  static func alertsSnapshot(head seq: Int) -> String {
    #"{"type":"audit","chain":{"ok":true,"head":{"seq":\#(seq),"hash":"ab\#(seq)","at":"2026-11-27 11:00:00+08:00"},"first_kept":{"seq":1,"prev":"","day":""},"breaks":[],"seen":\#(seq),"unseen":0,"alerts":true}}"#
  }

  /// An entry's wire object: `kind` and `event`, then `extra` fields as JSON text.
  static func entry(_ seq: Int, kind: String, event: String?, extra: String = "") -> String {
    let event = event.map { #","event":"\#($0)""# } ?? ""
    let more = extra.isEmpty ? "" : "," + extra
    return #"{"v":1,"seq":\#(seq),"at":"2026-11-27 11:05:00+08:00","kind":"\#(kind)"\#(event)\#(more),"prev":"p\#(seq)","hash":"h\#(seq)"}"#
  }

  /// An `audit-appended` with `entries`, the head at the last, on a 6.9.0 harness.
  static func appended(_ entries: [String], head seq: Int) -> String {
    #"{"type":"audit-appended","entries":[\#(entries.joined(separator: ","))],"chain":{"ok":true,"head":{"seq":\#(seq),"hash":"h\#(seq)","at":"2026-11-27 11:05:00+08:00"},"first_kept":{"seq":1,"prev":"","day":""},"breaks":[],"seen":7,"unseen":1,"alerts":true}}"#
  }

  static let refused = entry(
    8, kind: "access", event: "refused", extra: #""count":3,"remote":"192.168.1.77""#)

  @Test func theTrailOpensOnActions() async throws {
    let (model, c, scratch) = try await rig()
    _ = scratch
    #expect(model.auditPreset == .actions)
    try await open(model, c)
    #expect(model.shownAuditPreset == .actions)
  }

  @Test func aClosedTrailFollowsTheNotableSet() async throws {
    // The model is kept to the end: the harness's callbacks hold it weakly.
    let (model, c, scratch) = try await rig()
    _ = scratch
    try await begin(c)
    await event(c, Self.alertsSnapshot(head: 7))
    let follows = { inputs(c).filter { $0["type"] as? String == "audit-follow" } }
    #expect(follows().count == 1)
    let filter = try #require(follows().first?["filter"] as? [String: Any])
    #expect(filter["notable"] as? Bool == true, "every alert is notable")
    #expect(!inputs(c).contains { $0["type"] as? String == "audit-query" }, "no page while closed")
    await event(c, Self.alertsSnapshot(head: 7))
    #expect(follows().count == 1, "once per connection")
    #expect(model.audit.chain != nil, "the frames landed")
  }

  @Test func theNotableFollowWaitsWhileTheTrailIsOpenAndComesBackWhenItCloses() async throws {
    let (model, c, scratch) = try await rig()
    _ = scratch
    let notableFollows = {
      self.inputs(c).filter {
        $0["type"] as? String == "audit-follow"
          && ($0["filter"] as? [String: Any])?["notable"] as? Bool == true
      }.count
    }
    try await open(model, c)
    await event(c, Self.alertsSnapshot(head: 7))
    #expect(notableFollows() == 0, "the trail's own follow, while it is open")
    model.select(nil)
    await settle()
    try await begin(c)
    await event(c, Self.alertsSnapshot(head: 7))
    #expect(notableFollows() == 1, "closed: the new watch follows the notable set again")
  }

  @Test func anAlertPostsOneBannerAndOneReport() async throws {
    let notifier = FakeAttentionNotifier()
    let (model, c, scratch) = try await rig(notifier: notifier)
    _ = scratch
    try await begin(c)
    await event(c, Self.alertsSnapshot(head: 7))
    let read = Self.entry(
      9, kind: "tool-call", event: nil,
      extra: #""tool":"read-file","call_id":"t1","sandboxed":true,"outcome":"ok""#)
    let frame = Self.appended([Self.refused, read], head: 9)
    await event(c, frame)
    #expect(notifier.notifiedAlerts.map(\.seq) == [8])
    #expect(notifier.notifiedAlerts.first?.title == "Remote access refused")
    #expect(notifier.notifiedAlerts.first?.body == "Refused 3 remote requests from 192.168.1.77")
    let sent = reports(c)
    #expect(sent.count == 1)
    #expect(sent.first?["what"] as? String == "alert")
    #expect(sent.first?["seq"] as? Int == 8)
    await event(c, frame)
    #expect(notifier.notifiedAlerts.count == 1, "an alert heard again gets no second banner")
    #expect(reports(c).count == 1)
    _ = model
  }

  /// Three windows watching one log hear its alert: one banner, one report (backlog
  /// 20261128030708: each window used to banner every alert in the shared log).
  @Test func anAlertHeardByThreeWindowsGetsOneBanner() async throws {
    let notifier = FakeAttentionNotifier()
    let manager = WindowManager(
      notifier: notifier, factory: FakeSessionPaneFactory(), hosts: HostStore(fileURL: nil))
    var windows: [(AppModel, FakeConnection, ScratchDir)] = []
    for _ in 0..<3 {
      let window = try await rig(manager: manager)
      try await begin(window.1)
      await event(window.1, Self.alertsSnapshot(head: 7))
      windows.append(window)
    }
    for (_, c, _) in windows { await event(c, Self.appended([Self.refused], head: 8)) }
    #expect(notifier.notifiedAlerts.map(\.seq) == [8], "one banner for the three windows")
    #expect(windows.map { reports($0.1).count } == [1, 0, 0], "reported by the window that showed it")
    // The next alert: one banner again, whichever window hears it first.
    let next = Self.entry(9, kind: "access", event: "refused", extra: #""count":1,"remote":"10.0.0.2""#)
    for (_, c, _) in windows.reversed() { await event(c, Self.appended([next], head: 9)) }
    #expect(notifier.notifiedAlerts.map(\.seq) == [8, 9])
    #expect(windows.map { reports($0.1).count } == [1, 0, 1])
  }

  @Test func theSameSeqInAnotherLogIsAnotherAlert() {
    let banners = AlertBanners()
    #expect(banners.claim(log: AlertBanners.localLog, seq: 8))
    #expect(!banners.claim(log: AlertBanners.localLog, seq: 8), "claimed once")
    #expect(banners.claim(log: "other", seq: 8), "another log's seqs are its own")
    #expect(!banners.claim(log: "other", seq: 8))
  }

  @Test func theBannersKeepOnlyTheNewestSeqs() {
    let banners = AlertBanners()
    for seq in 1...(AlertBanners.keep + 1) { #expect(banners.claim(log: "local", seq: seq)) }
    #expect(banners.claim(log: "local", seq: 1), "the oldest was let go")
    #expect(!banners.claim(log: "local", seq: AlertBanners.keep + 1), "the newest kept")
  }

  @Test func aLogWhoseSeqsRestartIsClaimedAfresh() {
    let banners = AlertBanners()
    #expect(banners.claim(log: "local", seq: 5))
    #expect(banners.claim(log: "ssh:far", seq: 5))
    banners.noteHead(log: "local", seq: 7)
    #expect(!banners.claim(log: "local", seq: 5), "a head above the claims keeps them")
    banners.noteHead(log: "local", seq: 2)
    #expect(banners.claim(log: "local", seq: 5), "the log restarted: its old claims are gone")
    #expect(!banners.claim(log: "ssh:far", seq: 5), "another log keeps its claims")
  }

  @Test func anAlertAlreadyInTheLogGetsNoBanner() async throws {
    let notifier = FakeAttentionNotifier()
    let (model, c, scratch) = try await rig(notifier: notifier)
    _ = scratch
    try await begin(c)
    await event(c, Self.alertsSnapshot(head: 9))
    await event(c, Self.appended([Self.refused], head: 9))
    #expect(model.audit.chain != nil, "the frames landed")
    #expect(notifier.notifiedAlerts.isEmpty, "seq 8 is under the head the watch connected at")
  }

  /// An entry as the harness sends it, decoded through an `audit-appended` frame.
  static func decoded(_ entry: String) -> AuditEntry? {
    guard case .appended(let entries, _) = HarnessAuditEvent(payload: appended([entry], head: 9))
    else { return nil }
    return entries.first
  }

  @Test func theAlertsWordsSayWhatHappened() {
    let fence = Self.decoded(
      Self.entry(
        5, kind: "sandbox", event: "denied",
        extra: #""op":"file-write","fence":true,"agent":"macs/engineer""#))
    let broke = Self.decoded(Self.entry(6, kind: "audit", event: "break"))
    let fenceWords = fence.map(AppModel.alertWording)
    #expect(fenceWords?.title == "Denied at the audit fence")
    #expect(fenceWords?.body.hasSuffix(" · macs/engineer") == true)
    #expect(broke.map(AppModel.alertWording)?.title == "Audit log altered")
    #expect(broke.map(AppModel.alertWording)?.body == "The audit log's chain broke at entry 6")
  }

  @Test func anAlertsClickShowsTheTrailAtItsRow() async throws {
    let (model, _, scratch) = try await rig()
    _ = scratch
    model.showAuditAlert(8)
    #expect(model.macroWindow.isAuditSelected)
    #expect(model.macroWindow.selectedAuditSeq == 8)
  }

  /// The one Filter menu (backlog 20261124114728) counts every choice made in it.
  @Test func theFilterMenuCountsItsChoices() {
    #expect(AuditFilterBar.filterTitle(AuditFilter()) == "Filter")
    var filter = AuditFilter()
    filter.agents = ["arch/comms", "macs/engineer"]
    filter.kinds = ["tool-call"]
    filter.sandboxed = false
    filter.text = "push"
    #expect(AuditFilterBar.filterTitle(filter) == "Filter (4)", "the search is not in the menu")
  }
}
