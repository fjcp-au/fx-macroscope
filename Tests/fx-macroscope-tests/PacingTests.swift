import Foundation
import MacroHarness
import MacsSharedCore
import MicroProtocol
import SwiftUI
import Testing

@testable import fx_macroscope
import MacsModel

/// The app's side of pacing (macs-1, and macs-5's Pacer row and pane, fx-agents-arch
/// `docs/2026-11-29-pacer-entity-design.md`): the pane is scopekit's `PacerPane` of what the
/// app holds, the menu's choice to the harness, and the held row's
/// words in the neutral tone. The words are scopekit's.
@MainActor
struct PacingTests {
  private func pacing(_ json: String) -> Pacing {
    let object = try? JSONSerialization.jsonObject(with: Data(json.utf8))
    return Pacing(object: object as? [String: Any] ?? [:])
  }

  private let onCourse = """
    {"policy":"finish","speed":"on-course","slots":4,"in_use":3,"reason":"window",\
    "limiting_window":"five_hour","windows":[{"name":"five_hour","target":0.9,"projected":0.87,\
    "resets_at":1796083200,"slots":4}],"observed_at":1796072400}
    """

  private let limits = MicaUsageLimits(
    source: MicaUsageLimits.claudeSubscription, observedAt: Date(timeIntervalSince1970: 1_796_072_400),
    windows: [.init(name: "five_hour", utilization: 0.62, resetsAt: Date(timeIntervalSince1970: 1_796_083_200))])

  private let now = Date(timeIntervalSince1970: 1_796_072_400)

  // MARK: The Pacer row and pane

  @Test func noEventIsAGreyedDashWithTheMenuOff() {
    let pane = UsageState().pacerPane(held: [], now: now)
    #expect(pane == PacerPane(nil, now: now), "the words are scopekit's")
    #expect(pane.rowText == "Pacer \u{00B7} " + PacerPane.none)
    #expect(pane.isGreyed)
    #expect(!pane.menuEnabled, "the menu waits for a pacing event")
  }

  @Test func aLiveEventIsScopekitsPaneOfWhatTheAppHolds() {
    let usage = UsageState()
    let event = pacing(onCourse)
    usage.board.keep(limits)
    usage.keep(pacing: event) { _ in }
    let pane = usage.pacerPane(held: ["reviewer"], now: now)
    #expect(pane == PacerPane(event, limits: limits, held: ["reviewer"], now: now))
    #expect(pane.state == .live)
    #expect(pane.menu == PaceMenu(event))
    #expect(pane.menuEnabled)
  }

  @Test func theAccountsLineIsKept() {
    let usage = UsageState()
    usage.keep(claudeAccountsLine: #"{"type":"claude-accounts","accounts":[{"name":"work","active":true}]}"#)
    #expect(usage.claudeAccounts?.accounts.map(\.name) == ["work"])
    usage.keep(claudeAccountsLine: #"{"type":"pacing"}"#)
    #expect(usage.claudeAccounts?.accounts.map(\.name) == ["work"], "another line changes nothing")
  }

  @Test func aMenuChoiceGoesToTheHarnessThatSentTheEvent() {
    let usage = UsageState()
    var sent: [PacingChange] = []
    usage.keep(pacing: pacing(onCourse)) { sent.append($0) }
    usage.changePacing?(.override(.maximum, for: .oneHour))
    #expect(sent == [.override(.maximum, for: .oneHour)])
  }

  @Test func thePacerRowTakesTheSelectionAndItsOwnSlots() {
    let model = AppModel(factory: FakeSessionPaneFactory())
    #expect(!model.showsPacer, "no harness, no row")
    model.selectPacer()
    #expect(model.macroWindow.isPacerSelected)
    #expect(model.sidebarSelection == AnyHashable(AppModel.pacerRowID))
    #expect(model.currentPlace == .pacer)
    #expect(model.slotOwner == .pacer)
    #expect(model.itemKey(of: .pacer) == .pacer)
    #expect(model.shownAgentPane == nil)
    model.selectMacromail()
    #expect(!model.macroWindow.isPacerSelected)
    model.selectPacer()
    model.select(nil)
    #expect(!model.macroWindow.isPacerSelected)
  }

  @Test func theBarSaysItsShareAndNoTarget() {
    #expect(UsageBar.accessibilityValue(share: 0.62) == "62 percent")
  }

  // MARK: The pane's look (macs-42: fx-agents-arch's `docs/2026-11-30-macroscope-pacer-pane-design.md`)

  private typealias Content = PacerPaneContent<EmptyView>

  @Test func aQuietSectionTakesItsTitleLookFromQuietSectionLook() {
    let section = QuietSection(title: "Slots") { EmptyView() }
    #expect(section.titleFont == QuietSectionLook.titleFont)
    #expect(section.titleColor == QuietSectionLook.titleColor)
    #expect(QuietSectionLook.titleFont == Font.subheadline.weight(.semibold))
    #expect(QuietSectionLook.titleColor == .secondary)
    #expect(QuietSectionLook.titleNSColor == .secondaryLabelColor)
  }

  // MARK: The Accounts section's radio marks pick the account (macs-6, finding 63)

  @Test func anInactiveAccountsMarkPicksItWhenTheHarnessCanSwitch() {
    #expect(Content.canPick(isActive: false, canSwitch: true))
    #expect(!Content.canPick(isActive: false, canSwitch: false), "greyed when the harness can't switch")
    #expect(!Content.canPick(isActive: true, canSwitch: true), "the active one is already picked")
    #expect(Content.markHelp("work", isActive: false, canSwitch: true).contains("Make work the Claude Code account"))
    #expect(Content.markHelp("work", isActive: false, canSwitch: false) == ProviderMenuOwner.needsNewerHarness)
    #expect(
      Content.markHelp("anthropic1", isActive: true, canSwitch: true) == "anthropic1 is the active Claude Code account",
      "the help names the shown name it is given")
  }

  @Test func eachAccountsWindowsAreLabelAndWordsUnderItsLine() throws {
    let pane = OutsidePacerPaneSnapshotTests.pane(speed: "on-course")
    let lines = Content.accountGrid(pane.accountRows)
    let work = try #require(pane.accountRows.first { $0.name == "work" })
    let start = try #require(lines.firstIndex(of: .account(name: "work", shown: "work", isActive: true, age: work.age)))
    let windows = work.windows.map { PacerAccountLine.window(label: $0.label, words: $0.words, isLimited: $0.isLimited) }
    #expect(Array(lines[(start + 1)...].prefix(windows.count)) == windows, "its windows follow its line")
    #expect(work.windows.map { $0.label } == ["5-hour", "Weekly"])
    let other = try #require(pane.accountRows.first { $0.name == "default" })
    let note = try #require(other.note, "the weekly-only account has a note")
    let otherStart = try #require(
      lines.firstIndex(of: .account(name: "default", shown: other.shown, isActive: false, age: other.age)))
    #expect(lines[otherStart + other.windows.count + 1] == .note(note), "the note comes after its windows")
    let expected = pane.accountRows.reduce(0) { $0 + 1 + $1.windows.count + ($1.note == nil ? 0 : 1) }
    #expect(lines.count == expected, "nothing else")
  }

  /// The distinct-names design: the line draws the wire's `shown`, and keeps the stored name
  /// for the switch.
  @Test func anAccountsLineDrawsTheWiresShownName() {
    let accounts = MicroProtocol.ClaudeAccounts(accounts: [.init(name: "default", shown: "anthropic1")])
    let pane = PacerPane(
      OutsidePacerPaneSnapshotTests.pacing(speed: "on-course"), accounts: accounts,
      now: OutsidePacerPaneSnapshotTests.now)
    #expect(
      Content.accountGrid(pane.accountRows).first
        == .account(name: "default", shown: "anthropic1", isActive: false, age: nil))
  }

  @Test func theMarksSwitchThroughTheAppsControls() async {
    let model = AppModel(factory: FakeSessionPaneFactory())
    #expect(PacerPaneView.accountSwitch(model) == nil, "no controls: the marks only show")
    var switched: [String] = []
    var canSwitch = false
    var busy = false
    model.providerControls = {
      ProviderControls(
        canSwitchAccount: { canSwitch }, isSwitching: { busy },
        switchAccount: { switched.append($0) },
        choices: { _ in ProviderChoices() }, canSetDefault: { false }, isSettingDefault: { false },
        setDefault: { _, _, _ in })
    }
    #expect(PacerPaneView.accountSwitch(model) == nil, "an older harness: the marks only show")
    canSwitch = true
    busy = true
    PacerPaneView.accountSwitch(model)?("work")
    busy = false
    PacerPaneView.accountSwitch(model)?("default")
    for _ in 0..<20 where switched.isEmpty { await Task.yield() }
    #expect(switched == ["default"], "a click while a switch runs does nothing")
  }

  @Test func windowsComeFirst() {
    #expect(Content.order([.slots, .windows, .reserve, .accounts]) == [.windows, .slots, .reserve, .accounts])
    #expect(Content.order([.accounts, .slots]) == [.slots, .accounts], "only the sections scopekit shows")
  }

  @Test func theHeldRowComesLastAndOnlyWhenAnAgentIsHeld() {
    let event = pacing(onCourse)
    let free = PacerPane(event, limits: limits, held: [], now: now)
    #expect(Content.slotGrid(free) == Content.grid(free.slotRows))
    #expect(!Content.slotGrid(free).contains { $0.isHeld })
    let held = PacerPane(event, limits: limits, held: ["reviewer", "tester"], now: now)
    let rows = Content.slotGrid(held)
    #expect(rows.dropLast() == Content.grid(held.slotRows)[...])
    #expect(rows.last == PacerGridRow(label: "Held for pace", value: "reviewer, tester", isHeld: true))
  }

  // MARK: The policies (macs-43, the design's macs-B)

  @Test func thePickerShowsThePolicyTheMenuMarks() {
    let policy = PaceMenu(Pacing(policy: PaceChoice.economy.policy))
    #expect(PacerPolicyBar.current(policy) == .economy)
    let overridden = PaceMenu(
      Pacing(policy: PaceChoice.finish.policy, override: PaceOverride(policy: PaceChoice.maximum.policy)))
    #expect(PacerPolicyBar.current(overridden) == .finish, "an override leaves the policy's segment selected")
    #expect(overridden.back != nil)
    #expect(PacerPolicyBar.current(PaceMenu(nil)) == nil, "no event, no segment")
  }

  @Test func aChangeIsSentOnlyWhenThePickedPolicyDiffers() {
    let menu = PaceMenu(Pacing(policy: PaceChoice.finish.policy))
    #expect(PacerPolicyBar.change(to: .maximum, from: menu) == .policy(.maximum))
    #expect(PacerPolicyBar.change(to: .finish, from: menu) == nil, "already the policy")
    #expect(PacerPolicyBar.change(to: nil, from: menu) == nil)
    #expect(PacerPolicyBar.change(to: .off, from: PaceMenu(nil)) == .policy(.off))
  }

  @Test func aRefusedChangeSnapsBackOnTheNextEvent() {
    let usage = UsageState()
    let event = pacing(onCourse)
    usage.keep(pacing: event) { _ in }
    let before = usage.pacerPane(held: [], now: now).menu
    #expect(usage.pacingEvents == 1)
    // Refused: the harness re-sends the same pacing, so the menu doesn't change; the count does.
    usage.keep(pacing: event) { _ in }
    let after = usage.pacerPane(held: [], now: now).menu
    #expect(after == before, "a refusal leaves the menu as it was")
    #expect(usage.pacingEvents == 2, "but each event is counted, so the picker resets")
    #expect(PacerPolicyBar.change(to: PacerPolicyBar.current(after), from: after) == nil, "the reset sends nothing")
  }

  @Test func eachSegmentIsTaggedWithItsPolicy() {
    let tags = PaceMenu(nil).policies.map { PacerPolicyBar.choice($0) }
    let choices: [PaceChoice?] = PaceChoice.allCases.map { $0 }
    #expect(tags == choices)
  }

  // MARK: The Windows table (macs-44, the design's macs-C)

  @Test func theWhyColumnShowsOnlyWhenSomeWindowHasAReason() {
    let dashes = PacerPane(pacing(onCourse), limits: limits, now: now)
    #expect(!Content.showsWhy(dashes.windowRows), "every reason a dash")
    #expect(!Content.windowColumns(showsWhy: false).contains("Why"))
    let reserve = onCourse.replacingOccurrences(of: "\"slots\":4}]", with: "\"slots\":4,\"reason\":\"reserve\"}]")
    let reasoned = PacerPane(pacing(reserve), limits: limits, now: now)
    #expect(Content.showsWhy(reasoned.windowRows))
    #expect(Content.windowColumns(showsWhy: true) == Content.windowColumns)
  }

  @Test func aNarrowColumnPutsEachWindowsFiguresOnALine() throws {
    let row = try #require(PacerPane(pacing(onCourse), limits: limits, now: now).windowRows.first)
    #expect(
      Content.figuresLine(row)
        == "Target \(row.target) \u{00B7} Projected \(row.projected) \u{00B7} Resets \(row.resets) \u{00B7} Slots \(row.slots)")
  }

  @Test func theGaugeStandsAloneOnlyWithoutAWindowsTable() {
    #expect(Content.usageStandsAlone(PacerPane(nil, now: now)), "no figures yet")
    #expect(!Content.usageStandsAlone(PacerPane(pacing(onCourse), limits: limits, now: now)))
  }

  // MARK: The account switch (item 213420)

  /// The pacer's latest switch is the first note under the headline, in scopekit's words.
  @Test func theReasonLineShowsTheAccountSwitch() {
    let switched = onCourse.replacingOccurrences(
      of: "\"observed_at\"",
      with: "\"account_switch\":{\"from\":\"anthropic\",\"to\":\"anthropic2\",\"why\":\"spent\"},\"observed_at\"")
    let usage = UsageState()
    usage.keep(pacing: pacing(switched)) { _ in }
    let pane = usage.pacerPane(held: [], now: now)
    #expect(pane.switchNote == "On anthropic2: anthropic spent")
    #expect(Content.notes(pane).first == pane.switchNote)
    let plain = PacerPane(pacing(onCourse), limits: limits, now: now)
    #expect(plain.switchNote == nil)
    #expect(
      Content.notes(plain) == [plain.giveWayNote, plain.overrideNote].compactMap { $0 },
      "no switch yet: no note of it")
  }

  @Test func eachUsedCellIsTheGaugeLineOfItsWindow() throws {
    let pane = PacerPane(pacing(onCourse), limits: limits, now: now)
    let row = try #require(pane.windowRows.first)
    let line = Content.gaugeLine(row, in: UsageGauge(limits, now: now).lines)
    #expect(line?.percent == 62)
    #expect(Content.usedText(row, line: line) == row.used)
    #expect(Content.gaugeLine(row, in: []) == nil)
    #expect(Content.usedText(row, line: nil) == PacerPane.none, "no line: a dash, with an empty bar")
  }

  @Test func theBarsAreTheSubscriptionsFigures() {
    let usage = UsageState()
    #expect(PacerPaneView.subscriptionLimits(usage) == nil)
    usage.board.keep(limits)
    let source = PacerPaneView.subscriptionLimits(usage)?.source
    #expect(source == MicaUsageLimits.claudeSubscription)
  }

  @Test func anotherSourcesGaugeStillShowsUnderTheTable() {
    let usage = UsageState()
    usage.board.keep(limits)
    #expect(PacerPaneView.otherLimits(usage).isEmpty, "the subscription's figures are the bars")
    let other = MicaUsageLimits(
      source: "other-provider", observedAt: now,
      windows: [.init(name: "five_hour", utilization: 0.3, resetsAt: now.addingTimeInterval(3600))])
    usage.board.keep(other)
    let sources = PacerPaneView.otherLimits(usage).map(\.source)
    #expect(sources == ["other-provider"])
  }

  // MARK: The held row

  private func session() -> Session {
    var i = Session(id: UUID(), microspaceID: "/Users/x/proj", kind: .microAgent, ordinal: 1, createdAt: Date())
    i.state = .running
    return i
  }

  @Test func aHeldAgentWaitsForASlotInTheNeutralTone() {
    var i = session()
    i.paceHold = .pace
    let p = SessionRowPresentation(i)
    #expect(p.status == .held(.pace))
    #expect(p.stateLabel == "Waiting for a slot")
    // Held has had its own kind since the agent states (as-macs-3); its tone stays Idle's.
    #expect(p.kind == .held)
    #expect(p.tone == SessionRowPresentation(session()).tone)
    #expect(p.tone != SessionStatusKind.limited.tone)
  }

  /// An open ask or a turn in hand decides first; the hold shows only at the prompt.
  @Test(arguments: [
    (MicaActivity.approval, Session.Status.approval),
    (.question, .waiting),
    (.working, .working),
    (.away, .paused),
  ])
  func anAskOrATurnOutranksTheHold(stated: MicaActivity, status: Session.Status) {
    var i = session()
    i.statedActivity = stated
    i.paceHold = .pace
    #expect(i.status == status)
  }

  /// The held-limited-row design: a hold reads ahead of a usage limit, with no attention mark.
  @Test func aHeldLimitedRowWaitsForASlot() {
    var i = session()
    i.paceHold = .pace
    i.limit = LimitStatus(kind: .credit)
    #expect(i.status == .held(.pace))
    #expect(!i.isLimited)
    #expect(SessionRowPresentation(i).stateLabel == "Waiting for a slot")
    i.paceHold = nil
    #expect(i.status == .limited(LimitStatus(kind: .credit)))
  }

  @Test func anUnwatchedRunIsHeldFromItsSummary() {
    let held = HarnessSessionSummary(object: ["state": "idle", "held": "pace"])
    #expect(AppModel.status(held) == .held(.pace))
    #expect(AppModel.status(HarnessSessionSummary(object: ["state": "idle", "held": ""])) == .running)
    let limited = HarnessSessionSummary(object: ["state": "limited", "held": "pace"])
    #expect(AppModel.status(limited) == .held(.pace))
  }

  @Test func theStoreKeepsTheHoldUntilReleased() throws {
    let store = MicroSpaceStore()
    let space = store.openMicroSpace(at: URL(fileURLWithPath: "/tmp/macs-pace/ms"))
    let id = try #require(store.addSession(to: space.id)).id
    store.recordPaceHold(id, .pace)
    #expect(store.session(id)?.paceHold == .pace)
    store.recordPaceHold(id, nil)
    #expect(store.session(id)?.paceHold == nil)
  }
}
