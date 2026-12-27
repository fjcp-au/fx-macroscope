import AppKit
import Foundation
import MacroHarness
import MacsShared
import MacsSharedCore
import MicroProtocol
import Testing

@testable import fx_macroscope
import MacsModel

struct SessionRowPresentationTests {
  private func session(
    state: Session.State = .running, title: String? = nil
  ) -> Session {
    var i = Session(id: UUID(), microspaceID: "/Users/x/proj", ordinal: 2, createdAt: Date())
    i.state = state
    i.terminalTitle = title
    return i
  }

  @Test func titleDefaultsToNewAgentNeverANumber() {
    #expect(SessionRowPresentation(session()).title == Session.newAgentName)
  }

  @Test func terminalTitleWhenSet() {
    let p = SessionRowPresentation(session(title: "❓ [fxma] proj | dev-docs"))
    #expect(
      p.title == "[fxma] proj | dev-docs",
      "the icon is the state word's job, not the title's")
  }

  @Test(arguments: [
    (Session.State.starting, "Starting", StatusTone.starting),
    (.running, "Idle", .idle),
    (.exited(code: 0), "Exited", .ended),
    (.exited(code: 2), "Exited (2)", .failure),
    (.exited(code: nil), "Ended", .failure),
    (.startFailed, "Failed to start", .failure),
  ])
  func stateLabels(state: Session.State, label: String, tone: StatusTone) {
    let p = SessionRowPresentation(session(state: state))
    #expect(p.stateLabel == label)
    #expect(p.tone == tone)
  }

  @Test(arguments: [
    (MicaActivity.working, "Working", StatusTone.working),
    (MicaActivity.question, "Waiting for you", .attention),
    (MicaActivity.approval, "Needs approval", .attention),
    (MicaActivity.away, "Asleep", .paused),
  ])
  func liveStateComesFromTheStatedActivity(
    stated: MicaActivity, label: String, tone: StatusTone
  ) {
    var i = session()
    i.statedActivity = stated
    let p = SessionRowPresentation(i)
    #expect(p.stateLabel == label)
    #expect(p.tone == tone)
  }

  @Test func exitedIgnoresTheStaleTitleIcon() {
    let p = SessionRowPresentation(session(state: .exited(code: 0), title: "⏳ [fxma] proj | c"))
    #expect(p.stateLabel == "Exited")
    #expect(p.title == "[fxma] proj | c")
  }

  @Test func startingStaysStartingWhateverTheTitle() {
    #expect(
      SessionRowPresentation(session(state: .starting, title: "❓ x")).stateLabel == "Starting")
  }

  /// The state text became a glyph (the human, 22 Oct), keyed on `Session.status`, so
  /// shells share it; every exit shares one glyph (its tone tells them apart).
  @Test(arguments: [
    (Session.Status.starting, "circle.dotted"),
    (.working, "gearshape"),
    (.waiting, "questionmark.circle.fill"),
    (.approval, "hand.raised.fill"),
    (.paused, "moon.zzz.fill"),
    (.running, "circle.fill"),
    (.limited(LimitStatus(kind: .credit)), "hourglass"),
    (.held(.pace), "clock"),
    (.stopped, "stop.circle"),
    (.exited(code: 0), "xmark.circle"),
    (.exited(code: 3), "xmark.circle"),
    (.exited(code: nil), "xmark.circle"),
    (.failed, "exclamationmark.triangle.fill"),
    (.inactive, "circle"),
    (.elsewhere, "lock.circle"),
  ])
  func everyStatusHasItsGlyph(status: Session.Status, symbol: String) {
    var i = session()
    switch status {
    case .starting: i.state = .starting
    case .working: i.statedActivity = .working
    case .waiting: i.statedActivity = .question
    case .approval: i.statedActivity = .approval
    case .paused: i.statedActivity = .away
    case .running: break
    case .limited(let limit): i.limit = limit
    case .held(let hold): i.paceHold = hold
    case .stopped: i.stop = AgentStop(state: .stopped, by: "felix")
    case .exited(let code): i.state = .exited(code: code)
    case .failed: i.state = .startFailed
    case .inactive: i.state = .inactive
    case .elsewhere:
      i.state = .inactive
      i.activeElsewhere = true
    }
    let p = SessionRowPresentation(i)
    #expect(p.status == status)
    #expect(p.stateSymbol == symbol)
    #expect(!p.stateLabel.isEmpty, "the words live on as labels")
  }

  /// The agent-states design (as-macs-3): a stop asked mid-turn says so on the working row;
  /// once the turn ends the row reads Held, over a limit or a hold, and asleep too.
  @Test func aStopReadsOnTheRow() {
    var i = session()
    i.statedActivity = .working
    i.stop = AgentStop(state: .pending, by: "felix")
    #expect(SessionRowPresentation(i).stateLabel == "Working · held after this turn")
    i.statedActivity = .idle
    i.stop = AgentStop(state: .stopped, by: "felix")
    i.paceHold = .pace
    var p = SessionRowPresentation(i)
    #expect(p.status == .stopped)
    #expect(p.stateLabel == "Held")
    #expect(i.isStopped)
    i.statedActivity = .away
    p = SessionRowPresentation(i)
    #expect(p.status == .stopped, "asleep and stopped reads Held")
  }

  /// A usage limit (macs-7): at its prompt, the row says Limited, with the shared words,
  /// and its time slot says how soon it lifts (20261126223429). A window limit lifts by
  /// itself, so it is idle blue (scki's table); a credit limit needs the human: attention.
  @Test func aLimitedAgentAtItsPromptReadsLimited() throws {
    let zone = try #require(TimeZone(identifier: "Australia/Sydney"))
    let now = Date(timeIntervalSince1970: 1_795_000_000)
    var i = session()
    i.statedActivity = .idle
    i.limit = LimitStatus(kind: .window, resetsAt: now.addingTimeInterval(1800))
    let p = SessionRowPresentation(i, now: now, timeZone: zone)
    let clock = LimitStatus.timeText(now.addingTimeInterval(1800), now: now, timeZone: zone)
    #expect(p.kind == .limited)
    #expect(p.tone == .idle)
    var credit = i
    credit.limit = LimitStatus(kind: .credit, resetsAt: nil)
    #expect(SessionRowPresentation(credit, now: now, timeZone: zone).tone == .attention)
    #expect(p.stateSymbol == LimitStatus.symbol)
    #expect(p.stateLabel == "Limited · until " + clock)
    #expect(p.limitLiftsAt == now.addingTimeInterval(1800))
    #expect(p.accessibilityLabel().contains("Limited · until"))
    // Past its reset time, "now"; days away, in days.
    let past = now.addingTimeInterval(3600)
    #expect(liftsIn(SessionRowPresentation(i, now: past), now: past) == "now")
    i.limit = LimitStatus(kind: .window, resetsAt: now.addingTimeInterval(2 * 86400 + 60))
    #expect(liftsIn(SessionRowPresentation(i, now: now), now: now) == "2d")
  }

  /// The time slot's compact words for how soon the row's limit lifts.
  private func liftsIn(_ p: SessionRowPresentation, now: Date) -> String? {
    p.limitLiftsAt.map { SessionRowPresentation.relativeTime($0, now: now, lift: true) }
  }

  /// No reset time, no lift time: the slot keeps the idle time, the words are the help.
  @Test func aLimitWithNoResetTimeKeepsTheIdleTime() {
    var i = session()
    i.limit = LimitStatus(kind: .other)
    let p = SessionRowPresentation(i)
    #expect(p.stateLabel == "Limited")
    #expect(p.limitLiftsAt == nil)
    i.limit = LimitStatus(kind: .credit)
    #expect(SessionRowPresentation(i).limitLiftsAt == nil)
    #expect(SessionRowPresentation(i).stateLabel == "Limited · out of credit")
  }

  /// Item 121617 (macs-1): the row names the account the limit is on, in brackets after the
  /// kind (scopekit's words); with no account known it says none.
  @Test func aLimitedRowNamesItsAccount() throws {
    let zone = try #require(TimeZone(identifier: "Australia/Sydney"))
    let now = Date(timeIntervalSince1970: 1_795_000_000)
    var i = session()
    i.statedActivity = .idle
    var limit = LimitStatus(kind: .window, resetsAt: now.addingTimeInterval(1800))
    limit.account = "anthropic2"
    i.limit = limit
    let p = SessionRowPresentation(i, now: now, timeZone: zone)
    let clock = LimitStatus.timeText(now.addingTimeInterval(1800), now: now, timeZone: zone)
    #expect(p.stateLabel == "Limited (anthropic2) · until " + clock)
    #expect(p.accessibilityLabel().contains("Limited (anthropic2) · until"))
    #expect(liftsIn(p, now: now) == "30m", "the account changes no slot")
    var credit = LimitStatus(kind: .credit)
    credit.account = "default"
    i.limit = credit
    #expect(SessionRowPresentation(i).stateLabel.contains("(anthropic1)"), "the default account's shown name")
    i.limit = LimitStatus(kind: .window, resetsAt: now.addingTimeInterval(1800))
    #expect(SessionRowPresentation(i, now: now, timeZone: zone).stateLabel == "Limited · until " + clock)
  }

  /// An open ask decides first (the cold-resume gate is an approval), and work in hand reads
  /// Working; the limit shows again at the prompt. Not limited, no caption.
  @Test(arguments: [
    (MicaActivity.approval, Session.Status.approval),
    (.question, .waiting),
    (.working, .working),
    (.away, .paused),
  ])
  func anAskOrWorkOutranksTheLimit(stated: MicaActivity, status: Session.Status) {
    var i = session()
    i.statedActivity = stated
    i.limit = LimitStatus(kind: .credit)
    #expect(i.status == status)
    #expect(!i.isLimited)
    #expect(SessionRowPresentation(i).limitLiftsAt == nil)
  }

  /// An unwatched run's row reads the summary's `limited` state and its `limit` object; the
  /// state alone still says Limited.
  @Test func anUnwatchedRunReadsItsSummarysLimit() {
    let credit = HarnessSessionSummary(object: ["state": "limited", "limit": ["kind": "credit"]])
    #expect(AppModel.status(credit) == .limited(LimitStatus(kind: .credit)))
    let bare = HarnessSessionSummary(object: ["state": "limited"])
    #expect(AppModel.status(bare) == .limited(LimitStatus(kind: .other)))
    // Item 121617: the summary's `limit` names its account.
    var named = LimitStatus(kind: .credit)
    named.account = "anthropic2"
    let withAccount = HarnessSessionSummary(
      object: ["state": "limited", "limit": ["kind": "credit", "account": "anthropic2"]])
    #expect(AppModel.status(withAccount) == .limited(named))
    #expect(AppModel.status(HarnessSessionSummary(object: ["state": "idle"])) == .running)
  }

  @Test func anEndedSessionIsNeverLimited() {
    var i = session(state: .exited(code: 0))
    i.limit = LimitStatus(kind: .credit)
    #expect(i.status == .exited(code: 0))
  }

  /// macs-11: the cog stands in for inactive, idle and working; the rest keep a glyph.
  @Test func theCogTakesInactiveIdleAndWorking() {
    #expect(SessionRowPresentation(session(state: .inactive)).cogLook == .inactive)
    #expect(SessionRowPresentation(session()).cogLook == .idle)
    var working = session()
    working.statedActivity = .working
    #expect(SessionRowPresentation(working).cogLook == .working)
    var waiting = session()
    waiting.statedActivity = .question
    #expect(SessionRowPresentation(waiting).cogLook == nil)
    #expect(SessionRowPresentation(session(state: .exited(code: 0))).cogLook == nil)
    #expect(
      SessionRowPresentation(session(state: .exited(code: 1))).cogLook == nil,
      "a failed agent keeps its glyph")
  }

  /// Item 140832: a working agent's sparkle ticks once its tool call has run a second
  /// (`Session.toolCall`); under the second it pulses, and an idle agent never ticks.
  @Test func aWorkingAgentsSparkleTicksInALongToolCall() {
    var working = session()
    working.statedActivity = .working
    working.toolCall.take(open: true, now: 10)
    #expect(SessionRowPresentation(working).rowIcon == AgentStatus.waitingOnAI.look())
    working.toolCall.lookAgain(now: 11)
    #expect(SessionRowPresentation(working).rowIcon == AgentStatus.waitingOnWorker.look())
    #expect(SessionRowPresentation(working).level3 == .agent(.waitingOnWorker))
    #expect(SessionRowPresentation(working).rowIcon.motion == .tick)
    var idle = session()
    idle.toolCall.take(open: true, now: 10)
    idle.toolCall.lookAgain(now: 11)
    #expect(SessionRowPresentation(idle).rowIcon.motion != .tick)
  }

  /// An agent's row icon is its state's look (the agent and worker states design, with the
  /// fallback from the session's fields): approval, waiting and limited each have a badge of
  /// their own; an inactive agent is an outline.
  @Test func anAgentsRowIconIsASparkleByTheSharedTable() {
    var approval = session()
    approval.statedActivity = .approval
    var waiting = session()
    waiting.statedActivity = .question
    var limited = session()
    limited.statedActivity = .idle
    limited.limit = LimitStatus(kind: .window, resetsAt: Date().addingTimeInterval(1800))
    var working = session()
    working.statedActivity = .working
    let looks = [approval, waiting, limited, working, session(state: .inactive)].map {
      SessionRowPresentation($0).rowIcon
    }
    #expect(looks.allSatisfy { $0.shape == .sparkle })
    #expect(looks[0] == AgentStatus.needsApproval.look())
    #expect(looks[1] == AgentStatus.hasQuestion.look())
    #expect(looks[2] == AgentStatus.pausedTillReset.look())
    #expect(Set(looks[0...2].map { $0.badge?.symbol }).count == 3, "three badges tell them apart")
    #expect(looks[3].motion == .pulse)
    #expect(looks[4].fill == .outline, "inactive: an outline")
  }

  /// The kick moves at most once per redraw interval, so the view wakes no more often.
  @MainActor @Test func theKickIsRoundedToTheRedrawInterval() {
    #expect(SessionRowPresentation.cogKick(nil) == nil)
    let step = MicaTranscript.pulseRedrawInterval
    // A fifth of a step into a step, well clear of either edge.
    let base = Date(timeIntervalSinceReferenceDate: step * 1000 + step / 5)
    let kick = SessionRowPresentation.cogKick(base)
    #expect(kick == SessionRowPresentation.cogKick(base.addingTimeInterval(step / 5)))
    #expect(kick != SessionRowPresentation.cogKick(base.addingTimeInterval(step * 1.5)))
  }

  @Test(arguments: [
    (0, "now"), (4, "now"), (5, "now"), (59, "now"), (60, "1m"), (3599, "59m"), (3600, "1h"),
    (86399, "23h"), (86400, "1d"), (-30, "now"),
  ])
  func relativeTime(secondsAgo: Int, expected: String) {
    let now = Date(timeIntervalSince1970: 1_000_000)
    let then = now.addingTimeInterval(TimeInterval(-secondsAgo))
    #expect(SessionRowPresentation.relativeTime(then, now: now) == expected)
  }

  /// The navigation columns design's table of words (step 2), in `en_US`.
  static let wordCases: [(Int, String, String, String)] = [
    (59, "now", "now", "now"),
    (60, "1 minute ago", "1 min. ago", "1m"),
    (3_540, "59 minutes ago", "59 min. ago", "59m"),
    (3_600, "1 hour ago", "1 hr. ago", "1h"),
    (82_800, "23 hours ago", "23 hr. ago", "23h"),
    (86_400, "1 day ago", "1 day ago", "1d"),
    (2_592_000, "30 days ago", "30 days ago", "30d"),
  ]

  @Test(arguments: wordCases)
  func relativeTimeInWords(secondsAgo: Int, full: String, short: String, compact: String) {
    let now = Date(timeIntervalSince1970: 1_000_000)
    let then = now.addingTimeInterval(TimeInterval(-secondsAgo))
    let words = SessionRowPresentation.TimeStyle.allCases.map {
      SessionRowPresentation.relativeTime(then, now: now, style: $0, locale: Locale(identifier: "en_US"))
    }
    #expect(words == [full, short, compact])
  }

  @Test func aLiftTimeSaysHowSoon() {
    let now = Date(timeIntervalSince1970: 1_000_000)
    let lifts = now.addingTimeInterval(30 * 60)
    let words = SessionRowPresentation.TimeStyle.allCases.map {
      SessionRowPresentation.relativeTime(
        lifts, now: now, style: $0, lift: true, locale: Locale(identifier: "en_US"))
    }
    #expect(words == ["in 30 minutes", "in 30 min.", "30m"])
    #expect(SessionRowPresentation.relativeTime(now, now: lifts, lift: true) == "now", "already lifted")
  }

  @Test func aSessionAnAgentStartedSaysSoInItsHelp() {
    var started = session(title: "[fxma] proj | review")
    let plain = SessionRowPresentation(started)
    started.startedBy = "arch/arch, review"
    let p = SessionRowPresentation(started)
    #expect(p.startedBy == "started by arch/arch, review")
    #expect(p.titleHelp == plain.titleHelp + "\nstarted by arch/arch, review")
  }

  @Test func aSessionHumanStartedLooksAsItDid() {
    let p = SessionRowPresentation(session(title: "[fxma] proj | dev"))
    #expect(p.startedBy == nil)
    #expect(p.titleHelp.contains("started by") == false)
  }

  @Test func theRowCarriesTheAgentsProgressAndItsLabelNamesIt() {
    var s = session(title: "[fxma] proj | dev")
    let plain = SessionRowPresentation(s)
    #expect(plain.progress == nil)
    #expect(plain.progressSpoken == nil)
    #expect(plain.accessibilityLabel().contains("progress") == false)
    s.progress = HarnessAgentProgress(done: 3, total: 7, label: "tests")
    let p = SessionRowPresentation(s)
    #expect(p.progress?.short == "3/7")
    #expect(p.progress?.text == "3 of 7 · tests")
    #expect(p.progressSpoken == "progress 3 of 7, tests")
    #expect(
      p.accessibilityLabel(recipient: nil, hasMail: true)
        == "\(p.title), \(p.stateLabel), progress 3 of 7, tests, has mail")
  }

  @Test func aLabelOnlyProgressHasNoCount() {
    var s = session(title: "[fxma] proj | dev")
    s.progress = HarnessAgentProgress(done: 2, label: "reading")
    let p = SessionRowPresentation(s)
    #expect(p.progress?.short == "")
    #expect(p.progress?.fraction == nil)
    #expect(p.progressSpoken == "progress reading")
  }
}

struct TitleActivityTests {
  @Test(arguments: [
    ("⏳ [fxma] p | c", TitleActivity.working as TitleActivity?),
    ("❓ [fxma] p | c", .waiting),
    ("  🛑 x", .approval),
    ("⏸️ [fxma] p | c", .paused),
    ("⏸ bare scalar", .paused),
    ("🌙 [fxma] p | c", .paused),
    ("[fxma] p", nil),
    ("", nil),
  ])
  func parsesTheLeadingIcon(title: String, expected: TitleActivity?) {
    #expect(TitleActivity.parse(title) == expected)
  }

  @Test func parseOfNilIsNil() {
    #expect(TitleActivity.parse(nil) == nil)
  }

  @Test func strippedDropsOnlyALeadingIcon() {
    #expect(TitleActivity.stripped("⏳ [fxma] p | c") == "[fxma] p | c")
    #expect(TitleActivity.stripped("🛑x") == "x")
    #expect(TitleActivity.stripped("dev-docs ⏳") == "dev-docs ⏳")
    #expect(TitleActivity.stripped("") == "")
  }

  @Test func strippedDropsThePauseIconAndItsVariationSelector() {
    #expect(TitleActivity.stripped("⏸️x") == "x")
    #expect(TitleActivity.stripped("⏸ x") == "x")
  }

  @Test func becameWaitingOnlyOnAChangeIntoWaitingOrApproval() {
    #expect(TitleActivity.becameWaiting(from: .working, to: .approval))
    #expect(TitleActivity.becameWaiting(from: .working, to: .waiting))
    #expect(TitleActivity.becameWaiting(from: .waiting, to: .approval))
    #expect(!TitleActivity.becameWaiting(from: .approval, to: .approval), "no change")
    #expect(!TitleActivity.becameWaiting(from: .waiting, to: .working))
    #expect(!TitleActivity.becameWaiting(from: nil, to: .waiting), "a fresh MICA starts idle")
    #expect(!TitleActivity.becameWaiting(from: .working, to: nil))
  }

  @Test func aPauseIsNeverNewsTheUserTypedIt() {
    #expect(!TitleActivity.becameWaiting(from: .working, to: .paused))
    #expect(!TitleActivity.becameWaiting(from: .waiting, to: .paused))
    #expect(
      TitleActivity.becameWaiting(from: .paused, to: .waiting), "resuming back into a question is")
  }
}

/// The status colours (the human, 7 Nov): orange only for what needs the human (the asks, and
/// since scopekit 7.4.0 an agent held by a usage limit); working,
/// idle and the asks each look different. The table is MacsSharedCore's, shared with the
/// phone.
struct StatusColourTests {
  @Test func onlyTheAsksAreOrange() {
    let orange = SessionStatusKind.allCases.filter { $0.tone == .attention }
    #expect(Set(orange) == [.approval, .waiting, .limited])
  }

  @Test func workingIdleAndTheAsksAreDistinct() {
    let tones = [SessionStatusKind.working, .idle, .waiting].map(\.tone)
    #expect(Set(tones).count == 3)
    #expect(SessionStatusKind.working.tone == .working)
    #expect(SessionStatusKind.idle.tone == .idle)
  }

  @Test func theMacsRowsUseTheSharedTable() {
    var idle = Session(id: UUID(), microspaceID: "/Users/x/proj", ordinal: 1, createdAt: Date())
    idle.state = .running
    idle.statedActivity = .idle
    #expect(SessionRowPresentation(idle).kind == .idle)
    #expect(SessionRowPresentation(idle).tone == .idle)
    var gone = idle
    gone.state = .inactive
    gone.activeElsewhere = true
    #expect(SessionRowPresentation(gone).tone == .dormant)
  }

  /// The list foot's badge dot draws the row icons' palette, so Asleep, Ended and Inactive
  /// are the idle blue there too (scopekit 12.3.0, item 105115).
  @Test func theFootBadgeDrawsTheRowIconsPalette() {
    func rgba(_ color: NSColor) -> [CGFloat] {
      let c = color.usingColorSpace(.sRGB)!
      return [c.redComponent, c.greenComponent, c.blueComponent, c.alphaComponent]
    }
    let palette = RowIconPalette.current()
    for tone in StatusTone.allCases {
      #expect(rgba(tone.nsColor) == rgba(NSColor(cgColor: palette.color(tone))!), "\(tone)")
    }
    for tone in [StatusTone.paused, .ended, .dormant] {
      #expect(rgba(tone.nsColor) == rgba(StatusTone.idle.nsColor), "\(tone)")
    }
  }
}
