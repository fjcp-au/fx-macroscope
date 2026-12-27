import Foundation
import MacroHarness
import MacsSharedCore
import MacsTestSupport
import Testing

@testable import fx_macroscope
import MacsModel

/// The Resuming row and view (fx-agents-arch's `docs/resume-after-relaunch-design.md`, "What
/// The human sees"): its states from the wire lines of scopekit's `resume-session` fixture, and
/// the requests its buttons send. The words and the judgement of which buttons are on are
/// scopekit's; these tests check the view takes them as they are.
@MainActor
struct ResumingTests {
  private func entry(
    _ name: String, _ state: String, why: String = "mid-turn", extra: String = ""
  ) -> String {
    #"{"microspace":"ms/\#(name)","stamp":"2026-11-19-143000+1100","name":"\#(name)","address":"ms/\#(name)","why":"\#(why)","state":"\#(state)"\#(extra)}"#
  }

  private func snapshot(_ entries: [String]) -> String {
    snapshot("running", extra: "", entries)
  }

  private func snapshot(_ state: String, extra: String = "", _ entries: [String]) -> String {
    #"{"type":"resume-queue","state":"\#(state)"\#(extra),"entries":[\#(entries.joined(separator: ","))]}"#
  }

  /// A queue connected to a recorder of what it sends.
  private func connected(_ payload: String? = nil, goAll: Bool = true) -> (ResumeQueue, Sent) {
    let queue = ResumeQueue()
    let sent = Sent()
    queue.connect(goAll: goAll) { sent.payloads.append($0) }
    if let payload { queue.receive(payload: payload) }
    return (queue, sent)
  }

  final class Sent { var payloads: [String] = [] }

  // MARK: The states

  @Test func nothingBeforeAnySnapshot() {
    let (queue, _) = connected()
    #expect(ResumingContent(queue) == nil)
  }

  @Test func nothingWhenTheQueueIsEmpty() {
    let (queue, _) = connected(snapshot([]))
    #expect(ResumingContent(queue) == nil, "an empty queue: it goes")
  }

  @Test func itGoesWhenTheQueueIsDone() {
    let (queue, _) = connected(snapshot([entry("a", "queued")]))
    #expect(ResumingContent(queue) != nil)
    queue.receive(payload: snapshot([]))
    #expect(ResumingContent(queue) == nil)
  }

  @Test func runningAndQueuedRowsKeepTheHarnessOrderAndScopekitsWords() throws {
    let (queue, _) = connected(
      snapshot([entry("alpha", "starting"), entry("beta", "queued"), entry("gamma", "queued")]))
    let content = try #require(ResumingContent(queue))
    #expect(content.headline == queue.stripText)
    #expect(content.note == nil, "running: no note")
    #expect(content.rows.map(\.name) == ["alpha", "beta", "gamma"])
    #expect(content.rows.map(\.state) == [.starting, .queued, .queued])
    for (row, source) in zip(content.rows, queue.entries) {
      #expect(row.words == queue.words(for: source))
    }
    // Running: Pause and Skip all are on, Resume now is not.
    #expect(content.buttons == [.pause, .skipAll])
    // A queued row can be skipped; a starting one cannot.
    #expect(content.rows.map(\.canSkip) == [false, true, true])
  }

  /// Backlog 025747: a row names its agent, never its stamp: the address when the harness
  /// sent no name, else "Agent", as the phone does.
  @Test func aRowWithNoNameShowsTheAddressElseAgent() throws {
    let addressed = #"{"microspace":"ms/a","stamp":"2026-11-19-143000+1100","address":"ms/coder","why":"mid-turn","state":"queued"}"#
    let bare = #"{"microspace":"ms/a","stamp":"2026-11-19-150000+1100","why":"mid-turn","state":"queued"}"#
    let (queue, _) = connected(snapshot([addressed, bare]))
    let content = try #require(ResumingContent(queue))
    #expect(content.rows.map(\.name) == ["ms/coder", "Agent"])
  }

  @Test func aHeldEntryShowsItsReasonAndCanBeStartedByHand() throws {
    let (queue, _) = connected(
      snapshot([entry("alpha", "starting"), entry("beta", "held", extra: #","reason":"cap""#)]))
    let content = try #require(ResumingContent(queue))
    let held = try #require(content.rows.last)
    #expect(held.state == .held)
    #expect(held.words == queue.words(for: try #require(queue.entries.last)))
    #expect(held.words.lowercased().contains("held"), "the words say it is held: \(held.words)")
    #expect(held.canStartNow)
    #expect(held.canSkip)
  }

  /// A usage limit's entry (macs-7): held for credit, started by hand as Try now (scopekit's
  /// `startTitle(for:)`, as on the phone); every other entry keeps Start this one.
  @Test func aLimitedEntryOffersTryNow() throws {
    let (queue, sent) = connected(
      snapshot([
        entry("alpha", "held", extra: #","reason":"cap""#),
        entry("beta", "held", why: "limited", extra: #","reason":"credit""#),
      ]))
    let content = try #require(ResumingContent(queue))
    #expect(content.rows.map(\.startTitle) == ["Start this one", "Try now"])
    #expect(content.rows.map(\.canStartNow) == [true, true])
    queue.start(try #require(queue.entries.last))
    #expect(sent.payloads == [#"{"microspace":"ms/beta","stamp":"2026-11-19-143000+1100","type":"resume-go"}"#])
  }

  /// Item 121617 (macs-1): a limited entry names the account its limit is on, in brackets
  /// after the kind, in scopekit's words; an entry the harness sent no account for says none.
  @Test func aLimitedEntryNamesItsAccount() throws {
    let (queue, _) = connected(
      snapshot([
        entry(
          "alpha", "held", why: "limited",
          extra: #","reason":"rejected","resets_at":1796083200,"account":"anthropic2""#),
        entry("beta", "held", why: "limited", extra: #","reason":"rejected","resets_at":1796083200"#),
      ]))
    #expect(queue.entries.map(\.account) == ["anthropic2", nil])
    let content = try #require(ResumingContent(queue))
    let named = try #require(content.rows.first)
    #expect(named.words == queue.words(for: try #require(queue.entries.first)))
    #expect(named.words.hasPrefix("Held until the usage limit (anthropic2) resets, at "), "\(named.words)")
    let unnamed = try #require(content.rows.last)
    #expect(unnamed.words.hasPrefix("Held until the usage limit resets, at "), "\(unnamed.words)")
    #expect(!unnamed.words.contains("("))
  }

  @Test func aSkippedEntryStaysListedWithNoButtons() throws {
    let (queue, _) = connected(
      snapshot([entry("alpha", "starting"), entry("beta", "skipped")]))
    let content = try #require(ResumingContent(queue))
    let skipped = try #require(content.rows.last)
    #expect(skipped.state == .skipped)
    #expect(!skipped.canSkip)
    #expect(!skipped.canStartNow)
  }

  @Test func aFailedEntryShowsItsDetail() throws {
    let (queue, _) = connected(
      snapshot([entry("alpha", "failed", extra: #","detail":"no such conversation""#)]))
    let content = try #require(ResumingContent(queue))
    let failed = try #require(content.rows.first)
    #expect(failed.state == .failed)
    #expect(failed.words.contains("no such conversation"), "MICA's words: \(failed.words)")
  }

  @Test func aPausedQueueOffersResumeNowAndNotPause() throws {
    let (queue, _) = connected(
      snapshot("paused", [entry("alpha", "starting"), entry("beta", "queued")]))
    let content = try #require(ResumingContent(queue))
    #expect(content.note == queue.note)
    #expect(content.note != nil, "a pause is said")
    #expect(content.buttons == [.resumeNow, .startAll, .skipAll], "Start all after Resume now")
  }

  /// Start all (040058, 104536): on when it would change something (a held age row), off when
  /// only the heat holds; off against a harness that doesn't offer `resume-go-all`.
  @Test func startAllShowsOnlyWhenItWouldChangeSomething() throws {
    let aged = snapshot([entry("a", "held", extra: #","reason":"age""#)])
    let (queue, sent) = connected(aged)
    #expect(try #require(ResumingContent(queue)).buttons.contains(.startAll))
    #expect(ResumingContent.Action.startAll.title == "Start all")
    queue.startAll()
    #expect(sent.payloads == [#"{"all":true,"type":"resume-go"}"#])

    let (hot, _) = connected(snapshot([entry("a", "held", extra: #","reason":"load""#)]))
    #expect(try !#require(ResumingContent(hot)).buttons.contains(.startAll))

    let (older, olderSent) = connected(aged, goAll: false)
    #expect(try !#require(ResumingContent(older)).buttons.contains(.startAll))
    older.startAll()
    #expect(olderSent.payloads.isEmpty, "an older harness would do a bare go")
  }

  @Test func aHeldQueueSaysWhy() throws {
    let (queue, _) = connected(
      snapshot(
        "held", extra: #","reason":"rejected","resets_at":1796083200"#,
        [entry("alpha", "held", extra: #","reason":"rejected""#)]))
    let content = try #require(ResumingContent(queue))
    #expect(content.note == queue.note)
    #expect(content.note != nil)
  }

  @Test func nothingIsOnWhenTheHarnessIsNotConnected() throws {
    let queue = ResumeQueue()
    queue.receive(payload: snapshot([entry("alpha", "queued")]))
    let content = try #require(ResumingContent(queue))
    #expect(content.buttons.isEmpty)
    #expect(content.rows.allSatisfy { !$0.canSkip && !$0.canStartNow })
  }

  // MARK: The requests

  @Test func theButtonsSendTheirRequests() throws {
    let (queue, sent) = connected(
      snapshot([entry("alpha", "queued"), entry("beta", "held", extra: #","reason":"cap""#)]))
    let alpha = try #require(queue.entries.first)
    let beta = try #require(queue.entries.last)

    queue.pause()
    queue.skip(alpha)
    queue.start(beta)
    queue.skipAll()
    #expect(
      sent.payloads == [
        #"{"type":"resume-pause"}"#,
        #"{"microspace":"ms/alpha","stamp":"2026-11-19-143000+1100","type":"resume-skip"}"#,
        #"{"microspace":"ms/beta","stamp":"2026-11-19-143000+1100","type":"resume-go"}"#,
        #"{"all":true,"type":"resume-skip"}"#,
      ])
  }

  @Test func resumeNowSendsAPlainGoWhenPaused() {
    let (queue, sent) = connected(snapshot("paused", [entry("alpha", "queued")]))
    queue.resumeNow()
    #expect(sent.payloads == [#"{"type":"resume-go"}"#])
  }

  @Test func aButtonThatIsOffSendsNothing() {
    let (queue, sent) = connected(snapshot([entry("alpha", "queued")]))
    queue.resumeNow()  // running: not on
    #expect(sent.payloads.isEmpty)
  }

  // MARK: The badge

  @Test func theBadgeCountsTheQueuedStartingAndHeldOnly() {
    let (queue, _) = connected(
      snapshot([
        entry("a", "starting"), entry("b", "queued"), entry("c", "held", extra: #","reason":"cap""#),
        entry("d", "skipped"), entry("e", "failed"),
      ]))
    #expect(ResumingContent.badge(of: queue) == 3)
    queue.receive(payload: snapshot([entry("d", "skipped"), entry("e", "failed")]))
    #expect(ResumingContent.badge(of: queue) == nil, "only skipped and failed: no badge")
    #expect(ResumingContent(queue) != nil, "still listed: the row stays")
  }

  // MARK: The row

  /// A window over a macrospace, its harness made but not started: the queue is fed by hand.
  private func model(conversations: [String] = []) throws -> (AppModel, ResumeQueue, ScratchDir) {
    let scratch = try ScratchDir()
    let root = scratch.url.appendingPathComponent("ms").standardizedFileURL
    try scratch.dir("ms/a")
    let a = root.appendingPathComponent("a").path
    let manager = WindowManager(
      notifier: nil, factory: FakeSessionPaneFactory(), hosts: HostStore(fileURL: nil))
    manager.validate = { .success($0) }
    let model = manager.makeModel()
    model.makeHarness = { root in
      WindowHarness(root: root) { _, deliver in WindowHarnessTests.FakeConnection(deliver: deliver) }
    }
    model.openTestMacrospace(
      root.path, microspaces: [a],
      conversations: [a: conversations.map { Conversation(id: $0, lastActive: Date(), lock: .free) }])
    return (model, try #require(model.resumeQueue), scratch)
  }

  /// Column 0 lists the row when the window can go there (`FavouritesColumnView`).
  private func listsRow(_ model: AppModel) -> Bool { model.canGo(.resuming) }

  /// Item 234044 (the human, 30 Nov): the row never comes and goes; with nothing to resume it
  /// stays, dimmed.
  @Test func theRowIsAlwaysThereAndDimmedWithAnEmptyQueue() throws {
    let (model, queue, scratch) = try model()
    _ = scratch
    #expect(listsRow(model), "no snapshot yet: the row is there")
    #expect(model.resumingRowNote == "nothing to resume", "dimmed")
    queue.receive(payload: snapshot([entry("a", "starting"), entry("b", "queued")]))
    #expect(listsRow(model))
    #expect(model.resumingBadge == 2)
    #expect(model.resumingRowNote == nil, "not dimmed while it resumes")
    queue.receive(payload: snapshot([]))
    #expect(listsRow(model), "an empty queue: the row stays")
    #expect(model.resumingBadge == nil)
    #expect(model.resumingRowNote == "nothing to resume")
  }

  @Test func theDimmedRowSaysSoToVoiceOver() {
    #expect(ResumingSidebarRow.accessibilityLabel(badge: nil, note: "nothing to resume")
      == "Resumer, nothing to resume")
    #expect(ResumingSidebarRow.accessibilityLabel(badge: 2) == "Resumer, 2 to come")
  }

  // MARK: Item 085833: the resumer's rule and the entries' shells

  /// The row's help is the resumer's rule, empty queue or not, after its title (and its
  /// note while there is nothing to resume).
  @Test func theRowsHelpIsTheRuleEmptyQueueOrNot() throws {
    let (model, queue, scratch) = try model()
    _ = scratch
    let rule = ResumingContent.rule
    #expect(model.resumingRowHelp == "Resumer: nothing to resume\n\n" + rule)
    #expect(model.rowLook(of: .resuming).help == model.resumingRowHelp, "the row shows it")
    queue.receive(payload: snapshot([entry("a", "queued")]))
    #expect(model.resumingRowHelp == "Resumer\n\n" + rule, "while it resumes too")
    #expect(model.rowLook(of: .resuming).help == model.resumingRowHelp)
  }

  /// The rule says what is queued (shells included), what never resumes, what is held, and
  /// that a quit is not a stop.
  @Test func theRuleCoversEachCase() {
    let rule = ResumingContent.rule
    for words in [
      "mid-turn", "lines you queued", "shells marked to come back", "standing agents",
      "usage limit", "never resumes", "an idle agent", "you stopped", "ended itself",
      "24 hours", "crash loop", "resume = \"ask\"", "A quit is not a stop",
    ] {
      #expect(rule.contains(words), "the rule says \(words)")
    }
    #expect(rule == ResumingContent.ruleLines.joined(separator: "\n"))
  }

  /// Scopekit names a queued or starting entry's shells; the view takes its words as they
  /// are, and adds no second list.
  @Test func aQueuedEntrysShellsAreNamedOnce() throws {
    let (queue, _) = connected(
      snapshot([entry("alpha", "queued", why: "shells", extra: #","shells":["build","tests"]"#)]))
    let row = try #require(ResumingContent(queue)?.rows.first)
    #expect(row.words == queue.words(for: try #require(queue.entries.first)))
    #expect(row.words.hasSuffix(", with its shells: build, tests"), "\(row.words)")
    #expect(row.words.components(separatedBy: "build").count == 2, "named once: \(row.words)")
  }

  /// A held, skipped or failed entry names its shells after its words too.
  @Test func aHeldSkippedOrFailedEntryNamesItsShells() throws {
    let shells = #","shells":["watch"]"#
    let (queue, _) = connected(
      snapshot([
        entry("alpha", "held", why: "shells", extra: #","reason":"age""# + shells),
        entry("beta", "skipped", why: "shells", extra: shells),
        entry("gamma", "failed", why: "shells", extra: #","detail":"gone""# + shells),
      ]))
    let content = try #require(ResumingContent(queue))
    for (row, source) in zip(content.rows, queue.entries) {
      let words = queue.words(for: source)
      #expect(row.words.hasPrefix(words), "scopekit's words first: \(row.words)")
      #expect(row.words.contains("watch"), "then its shells: \(row.words)")
    }
    // The held words end a sentence; the others don't.
    #expect(content.rows[0].words.hasSuffix(". Its shells: watch."), "\(content.rows[0].words)")
    #expect(content.rows[1].words.hasSuffix(", with its shells: watch"), "\(content.rows[1].words)")
    #expect(content.rows[2].words.hasSuffix(", with its shells: watch"), "\(content.rows[2].words)")
  }

  /// An entry with no shells keeps scopekit's words as they are.
  @Test func anEntryWithNoShellsKeepsItsWords() throws {
    let (queue, _) = connected(
      snapshot([entry("alpha", "held", extra: #","reason":"cap""#), entry("beta", "skipped")]))
    let content = try #require(ResumingContent(queue))
    for (row, source) in zip(content.rows, queue.entries) {
      #expect(row.words == queue.words(for: source))
    }
  }

  @Test func theEmptyRowCanBeSelected() throws {
    let (model, queue, scratch) = try model()
    _ = scratch
    queue.receive(payload: snapshot([]))
    model.goTo(.resuming)
    #expect(model.macroWindow.isResumingSelected, "its view says there is nothing to resume")
    #expect(model.currentPlace == .resuming)
  }

  @Test func selectingTheRowShowsTheQueueAndItStaysWhenEmptied() throws {
    let (model, queue, scratch) = try model()
    _ = scratch
    queue.receive(payload: snapshot([entry("a", "queued")]))
    model.selectSidebarRow(AnyHashable(AppModel.resumingRowID))
    #expect(model.macroWindow.isResumingSelected)
    #expect(model.sidebarSelection == AnyHashable(AppModel.resumingRowID))
    #expect(model.currentPlace == .resuming)
    #expect(model.shownSession == nil)
    queue.receive(payload: snapshot([]))
    #expect(model.macroWindow.isResumingSelected, "emptied: the row and its view stay")
  }

  // MARK: Item 051116: the Resumer shows only its queue

  /// fx-microprotocol 8.16.0's `resumed` list, two agents, as its resume-session fixture has
  /// them; an older harness still sends it, and the Resumer ignores it.
  private static let resumed =
    #","resumed":[{"microspace":"_common/fx-agents-arch","stamp":"2026-11-07-212931+1100","name":"comms","address":"arch/comms","why":"standing"},{"microspace":"_common/fx-microprotocol","stamp":"2026-11-19-101500+1100","name":"mitp work","address":"mitp/work","why":"mid-turn"}]"#

  /// After a relaunch that resumed agents, the done queue says "Nothing to resume", in the
  /// row, its state and its help, whatever `resumed` holds (design 051116: what it resumed is
  /// the audit trail's).
  @Test func aDoneQueueSaysNothingToResumeWhateverItResumed() throws {
    let (model, queue, scratch) = try model()
    _ = scratch
    queue.receive(payload: snapshot("running", extra: Self.resumed, [entry("a", "starting")]))
    queue.receive(payload: snapshot("running", extra: Self.resumed, []))
    #expect(model.resumingRowNote == "nothing to resume", "not \"2 resumed\"")
    #expect(model.resumingNavState.name == "Nothing to resume")
    #expect(model.resumingNavState.level2 == .off)
    #expect(model.resumingRowHelp.hasPrefix("Resumer: nothing to resume\n\n"))
  }

  /// A done queue with nothing brought back says the same.
  @Test func aDoneQueueThatResumedNothingSaysNothingToResume() throws {
    let (model, queue, scratch) = try model()
    _ = scratch
    queue.receive(payload: snapshot([]))
    #expect(model.resumingRowNote == "nothing to resume")
    #expect(model.resumingNavState.name == "Nothing to resume")
    #expect(model.resumingNavState.level2 == .off)
  }

  /// While an entry starts, the row and its state are the queue's, and active.
  @Test func whileAnEntryStartsTheRowIsActive() throws {
    let (model, queue, scratch) = try model()
    _ = scratch
    queue.receive(payload: snapshot("running", extra: Self.resumed, [entry("a", "starting")]))
    #expect(model.resumingRowNote == nil)
    #expect(model.resumingNavState == NavState.resuming(queue.snapshot), "scopekit's, as the phone's")
    #expect(model.resumingNavState.name == "Resuming")
    #expect(model.resumingNavState.level2 == .working)
  }

  // MARK: Start on a held agent (macs-7, once Try Now; the agent menus design)

  /// The agent menu's Start starts the agent's own limited entry, matched by its
  /// microspace and stamp, and says so in its note; an agent with none starts as usual.
  @Test func startStartsTheAgentsLimitedEntry() throws {
    let alpha = "2026-11-19-143000+1100-alpha"
    let (model, queue, scratch) = try model(conversations: [alpha, "2026-11-19-150000+1100-beta"])
    let sent = Sent()
    queue.connect(goAll: true) { sent.payloads.append($0) }
    let rows = model.store.sessions.filter(\.isConversationRow)
    let isAlpha = { (row: Session) in row.conversationID.map { Conversation.same($0, alpha) } == true }
    let alphaRow = try #require(rows.first(where: isAlpha))
    let betaRow = try #require(rows.first { !isAlpha($0) })
    #expect(model.limitedEntry(for: .session(alphaRow.id)) == nil, "no queue entry yet")
    #expect(model.note(for: .start, on: .session(alphaRow.id)) != AppModel.startHeldNote)
    func limited(_ microspace: String, why: String = "limited") -> String {
      #"{"microspace":"\#(microspace)","stamp":"2026-11-19-143000+1100","why":"\#(why)","state":"held","reason":"credit"}"#
    }
    // A held entry for another reason, or another microspace's, is not this agent's limit.
    queue.receive(payload: snapshot([limited("a", why: "mid-turn"), limited("b")]))
    #expect(model.limitedEntry(for: .session(alphaRow.id)) == nil)
    queue.receive(payload: snapshot([limited("a")]))
    #expect(model.canDo(.start, on: .session(alphaRow.id)))
    #expect(model.note(for: .start, on: .session(alphaRow.id)) == AppModel.startHeldNote)
    #expect(model.tip(for: .start, on: .session(alphaRow.id)) == AppModel.startHeldNote)
    #expect(model.limitedEntry(for: .session(betaRow.id)) == nil, "another stamp")
    #expect(!model.startHeld(.session(betaRow.id)))
    #expect(sent.payloads.isEmpty)
    model.perform(.start, on: .session(alphaRow.id))
    #expect(sent.payloads == [#"{"microspace":"a","stamp":"2026-11-19-143000+1100","type":"resume-go"}"#])
    _ = scratch
  }

  @Test func anotherRowTakesTheSelection() throws {
    let (model, queue, scratch) = try model()
    _ = scratch
    queue.receive(payload: snapshot([entry("a", "queued")]))
    model.selectResuming()
    model.selectMacromail()
    #expect(!model.macroWindow.isResumingSelected)
    model.selectResuming()
    model.select(nil)
    #expect(!model.macroWindow.isResumingSelected)
  }
}
