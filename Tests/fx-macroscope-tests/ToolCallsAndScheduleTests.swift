import Foundation
import MacroHarness
import MacsModel
import MacsSharedCore
import MacsTestSupport
import MicroProtocol
import SwiftUI
import Testing

@testable import fx_macroscope

/// The Details panel's words and frame (items 131708 and 020349): a call's state, its
/// commands, the title and the arrow on the frame's edge.
struct ToolCallsLookTests {
  private func call(
    running: Bool = false, ok: Bool? = true, summary: String = "", output: String = "",
    arguments: [String: MicaJSONValue]? = nil, outputBytes: Int? = nil
  ) -> CallDetail {
    CallDetail(
      entryID: 1, name: "RUN SHELL", args: "cargo test", arguments: arguments,
      running: running, ok: ok, summary: summary, output: output, outputBytes: outputBytes)
  }

  @Test func theStateSaysHowTheCallStands() {
    #expect(ToolCallsLook.state(of: call(running: true, ok: nil, summary: "x")) == "running")
    #expect(ToolCallsLook.state(of: call(summary: "12 lines")) == "ok: 12 lines")
    #expect(ToolCallsLook.state(of: call(ok: false)) == "failed")
    #expect(ToolCallsLook.state(of: call(ok: nil, summary: "  ")) == "ended")
  }

  @Test func anUnsandboxedRunShellsCommandIsItsCommandArgumentAlone() {
    // The display args carry `unsandboxed: true` as a second line; the command is one line.
    let args = "system_profiler SPDisplaysDataType\nunsandboxed: true"
    let arguments: [String: MicaJSONValue] = [
      "command": .string("system_profiler SPDisplaysDataType"), "unsandboxed": .bool(true),
    ]
    #expect(ToolCallsLook.commands(in: args, arguments: arguments) == ["system_profiler SPDisplaysDataType"])
    #expect(ToolCallsLook.commands(in: args) == ["system_profiler SPDisplaysDataType", "unsandboxed: true"])
    let several: [String: MicaJSONValue] = ["command": .string("ls\n\ncargo test")]
    #expect(ToolCallsLook.commands(in: "x", arguments: several) == ["ls", "cargo test"])
    #expect(ToolCallsLook.commands(in: "a\nb", arguments: ["path": .string("p")]) == ["a", "b"], "no command argument")
  }

  @Test func thePanelShowsTheUnsandboxedCommandOnce() {
    let shell = CallDetail(
      entryID: 1, name: "RUN SHELL", args: "system_profiler SPDisplaysDataType\nunsandboxed: true",
      arguments: ["command": .string("system_profiler SPDisplaysDataType"), "unsandboxed": .bool(true)],
      running: false, ok: true)
    let parts = ToolCallsParts.call(shell, sandboxed: false)
    #expect(parts.first == .field(label: ToolCallsParts.commandLabel, lines: ["system_profiler SPDisplaysDataType"]))
    #expect(!parts.contains { if case .cards = $0 { true } else { false } })
  }

  @Test func theArrowJutsOutAtTheCellBetweenTheCorners() {
    #expect(
      ToolCallsPanelShape.arrowPoints(at: 69)
        == [CGPoint(x: 0, y: 77), CGPoint(x: -23, y: 69), CGPoint(x: 0, y: 61)])
    // 113518's section 2: the frame's top at svg y 12, the cell's middle at 81.
    #expect(ToolCallsPanelShape.showsArrow(at: 81 - 12, height: 860))
    #expect(ToolCallsPanelShape.showsArrow(at: 20, height: 860), "the base just clears the corner")
    #expect(!ToolCallsPanelShape.showsArrow(at: 19, height: 860))
    #expect(!ToolCallsPanelShape.showsArrow(at: 841, height: 860))
    #expect(!ToolCallsPanelShape.showsArrow(at: nil, height: 860), "the cell is out of view")
  }

  @Test func theOutlineRunsThroughTheTipOnlyWhenTheArrowShows() {
    let rect = CGRect(x: 0, y: 0, width: 496, height: 860)
    let tip = CGPoint(x: -23, y: 69)
    #expect(ToolCallsPanelShape(arrowY: 69).path(in: rect).boundingRect.minX == -23)
    #expect(ToolCallsPanelShape(arrowY: 69).path(in: rect).contains(CGPoint(x: -10, y: 69)))
    #expect(ToolCallsPanelShape(arrowY: nil).path(in: rect).boundingRect.minX == 0)
    #expect(!ToolCallsPanelShape(arrowY: 5).path(in: rect).contains(CGPoint(x: tip.x + 1, y: 5)))
  }

  @Test func theTitleNamesTheAgent() {
    #expect(ToolCallsLook.title(agent: "engineer") == "engineer · Details")
    #expect(ToolCallsLook.title(agent: "") == "Details")
  }
}

/// A call run to its end in `pane`; its tool row's entry id.
@MainActor
private func runCall(_ args: String, in pane: ProtocolPane) throws -> Int {
  let call = "toolu_\(args)"
  pane.transcript.apply(
    .message(
      .toolBanner(
        name: "RUN SHELL", args: args, attention: .plain, tool: "run-shell",
        arguments: ["command": .string(args)], call: call)))
  let entry = try #require(pane.transcript.entries.last?.id)
  pane.transcript.apply(
    .message(.toolResult(tool: "run-shell", ok: true, summary: "1 line", call: call, output: args)))
  return entry
}

/// Which call the pane shows (item 131708, macs-2, `ToolCallsPick`): the latest, until one is
/// picked from the transcript; that one until Follow.
@MainActor
struct ToolCallsPickTests {
  private func run(_ args: String, in pane: ProtocolPane) throws -> Int {
    try runCall(args, in: pane)
  }

  @Test func itFollowsTheLatestUntilACallIsPicked() throws {
    let pane = ProtocolPane(activityInterval: 3600)
    let pick = pane.toolCallsPick
    #expect(pick.shown(in: pane.transcript).call == nil, "no calls yet")
    let first = try run("one", in: pane)
    let second = try run("two", in: pane)
    var shown = pick.shown(in: pane.transcript)
    #expect(shown.call?.entryID == second)
    #expect(!shown.picked, "following: no Follow button")

    pick.entry = first
    _ = try run("three", in: pane)
    shown = pick.shown(in: pane.transcript)
    #expect(shown.call?.entryID == first, "a picked call stays as calls come")
    #expect(shown.call?.output == "one")
    #expect(shown.picked)

    pick.entry = nil  // Follow
    #expect(pick.shown(in: pane.transcript).call?.args == "three", "back to the latest")
  }

  @Test func aPickNoLongerInTheTranscriptFollows() throws {
    let pane = ProtocolPane(activityInterval: 3600)
    let only = try run("one", in: pane)
    pane.toolCallsPick.entry = only + 1000
    let shown = pane.toolCallsPick.shown(in: pane.transcript)
    #expect(shown.call?.entryID == only)
    #expect(!shown.picked)
  }
}

/// Showing an agent's Tool Calls (item 131708, `AppModel.showToolCalls(of:)`): since design
/// 133730 a tab of the agent's own pane, never a slot.
@MainActor
struct ShowToolCallsTests {
  /// A window with one folder agent, its pane a `ProtocolPane` that never starts.
  private func rig() throws -> (AppModel, UUID) {
    let model = AppModel(
      factory: ProtocolPaneFactory(),
      launch: { _, microspace, _ in
        LaunchCommand(
          executable: "/nonexistent/fx-microharness", arguments: [], environment: [:],
          currentDirectory: microspace.url ?? URL(fileURLWithPath: "/tmp"))
      },
      validate: { .success($0) })
    let ws = URL(fileURLWithPath: "/tmp/tool-calls-\(UUID())")
    model.openMicroSpace(at: ws)
    let id = try #require(model.store.sessions(in: ws.path).first?.id)
    let stamp = "2026-11-01-090000+1100"
    model.store.recordConversation(id, conversation: stamp, stamp: stamp)
    model.select(id)  // its own row (153923), which the tests fill
    return (model, id)
  }

  /// The agent's Tool Calls column: in its row and in front.
  private func tabShows(_ model: AppModel) -> Bool {
    guard let row = model.selectedRow, let index = row.index(of: .toolCalls) else { return false }
    return row.frontIndex == index
  }

  @Test func itSelectsItsAgentAndShowsItsTab() throws {
    let (model, id) = try rig()
    model.select(nil)
    #expect(model.store.selectedSession == nil)
    model.showToolCalls(of: id)
    #expect(model.store.selectedSession?.id == id)
    #expect(tabShows(model), "its Tool Calls tab, in front")
  }

  /// Tool Calls is one column of the agent's row (153923): added once, just right of the
  /// conversation (124023), the other columns keeping their order.
  @Test func itIsOneColumnOfTheRowRightOfTheConversation() throws {
    let (model, id) = try rig()
    let microspace = try #require(model.store.session(id)).microspaceID
    let shell = RowColumn.Content.shell(microspace: microspace, stamp: "2026-11-01-090000+1100", name: "1")
    model.showInRow(shell)
    model.showToolCalls(of: id)
    model.showToolCalls(of: id)
    #expect(model.selectedRow?.columns.map(\.content) == [.conversation, .toolCalls, shell])
  }

  /// A Tool Calls column the user moved stays where it is when shown again, and comes to
  /// the front (124023, F2).
  @Test func aMovedColumnStaysPutAndComesToTheFront() throws {
    let (model, id) = try rig()
    let microspace = try #require(model.store.session(id)).microspaceID
    let shell = RowColumn.Content.shell(microspace: microspace, stamp: "2026-11-01-090000+1100", name: "1")
    model.showInRow(shell)
    model.showToolCalls(of: id)
    let from = try #require(model.selectedRow?.index(of: .toolCalls))
    model.moveRowColumn(from: from, to: 2)
    model.showToolCalls(of: id)
    #expect(model.selectedRow?.columns.map(\.content) == [.conversation, shell, .toolCalls])
    #expect(model.selectedRow?.frontIndex == 2)
  }

  /// Closing its column hides it; Show Tool Calls brings it back, in front.
  @Test func theTabHidesAndShowsAgain() throws {
    let (model, id) = try rig()
    model.showToolCalls(of: id)
    let index = try #require(model.selectedRow?.index(of: .toolCalls))
    model.closeRowColumn(at: index)
    #expect(model.selectedRow?.index(of: .toolCalls) == nil)
    #expect(model.selectedRow?.frontIndex == 0, "the conversation in front")
    model.showToolCalls(of: id)
    #expect(tabShows(model))
  }

  /// The header's Tool Calls button (`AgentPanels.toggleToolCalls`, as ColumnHeader,
  /// FolderPaneView and FileSessionPaneView call it): the first press takes Tool Calls'
  /// column out of the row, with the conversation in front; the second brings it back,
  /// in front.
  @Test func theHeadersButtonHidesAndShowsIt() throws {
    let (model, id) = try rig()
    model.showToolCalls(of: id)
    let panels = try #require(model.selectedPanels)
    panels.toggleToolCalls()
    #expect(model.selectedRow?.index(of: .toolCalls) == nil, "hidden")
    #expect(model.selectedRow?.frontIndex == 0, "the conversation in front")
    panels.toggleToolCalls()
    #expect(tabShows(model), "shown again, in front")
  }

  /// A tool line's click (macs-2) goes through its pane's `showCallDetails`: the call is
  /// picked, and the pane opens.
  @Test func aToolLinesCallIsPickedAndShown() throws {
    let (model, id) = try rig()
    let pane = try #require(model.agentPane(of: id))
    let first = try runCall("one", in: pane)
    _ = try runCall("two", in: pane)
    let show = try #require(pane.showCallDetails, "the app wires the pane")
    show(first)
    #expect(pane.toolCallsPick.entry == first)
    let shown = pane.toolCallsPick.shown(in: pane.transcript)
    #expect(shown.call?.output == "one", "the picked call, not the latest")
    #expect(shown.picked)
    #expect(tabShows(model), "the tab opens")
  }

  /// Show Tool Calls (the menu, the header's button) leaves a picked call as it is: only
  /// Follow goes back.
  @Test func theRowKeepsAPickedCall() throws {
    let (model, id) = try rig()
    model.showToolCalls(of: id, entry: 3)
    model.showToolCalls(of: id)
    #expect(model.agentPane(of: id)?.toolCallsPick.entry == 3)
  }
}

/// The reminder rows (the sidebar design's reminder rows, macs-4): each of an agent's
/// scheduled prompts is a row under its agent's, after its shells, behind the same chevron;
/// Due near its time, else Waiting; an agent with one lists in Active.
@MainActor
struct ReminderRowTests {
  let stamp = "2026-11-01-090000+1100"
  let now = Date(timeIntervalSince1970: 1_800_000_000)

  /// A microspace with its agent, which has had a conversation under `stamp`.
  private func rig() throws -> (AppModel, UUID, MicroSpace.ID) {
    let model = AppModel(
      factory: ProtocolPaneFactory(),
      launch: { _, microspace, _ in
        LaunchCommand(
          executable: "/nonexistent/fx-microharness", arguments: [], environment: [:],
          currentDirectory: microspace.url ?? URL(fileURLWithPath: "/tmp"))
      },
      validate: { .success($0) })
    let ws = URL(fileURLWithPath: "/tmp/reminders-\(UUID())")
    model.openMicroSpace(at: ws)
    let id = try #require(model.store.sessions(in: ws.path).first?.id)
    model.store.recordConversation(id, conversation: stamp, stamp: stamp)
    let microspace = try #require(model.store.session(id)).microspaceID
    return (model, id, microspace)
  }

  private func time(_ date: Date) -> String {
    let formatter = ISO8601DateFormatter()
    formatter.formatOptions = [.withInternetDateTime]
    return formatter.string(from: date)
  }

  private func prompt(_ id: String, in seconds: TimeInterval, lastRan: Date? = nil) -> ScheduledPrompt {
    ScheduledPrompt(
      id: id, stamp: stamp, name: "engineer", prompt: "check \(id)", label: "label \(id)",
      nextDue: time(now.addingTimeInterval(seconds)), lastRan: lastRan.map(time))
  }

  private func ids(_ rows: [AppModel.SidebarItem]) -> [String] {
    rows.compactMap { if case .reminder(let place) = $0.kind { place.id } else { nil } }
  }

  @Test func theKeyNamesItsAgentAndPrompt() {
    let key = AppModel.reminderKey(stamp: stamp, id: "p:1")
    #expect(AppModel.reminderIDs(ofKey: key)?.stamp == stamp)
    #expect(AppModel.reminderIDs(ofKey: key)?.id == "p:1", "the id may hold a colon")
    #expect(AppModel.reminderIDs(ofKey: "reminder:") == nil)
    #expect(AppModel.reminderIDs(ofKey: "reminder:\(stamp)") == nil)
    #expect(AppModel.reminderIDs(ofKey: "c") == nil)
  }

  @Test func theRowsFollowTheShellsSoonestFirstBehindTheChevron() throws {
    let (model, id, microspace) = try rig()
    #expect(!model.hasShellRows(id), "no shells or reminders, no chevron")
    model.applyScheduledPrompts(
      [prompt("later", in: 7200), prompt("sooner", in: 3600)], to: microspace)
    #expect(model.hasShellRows(id), "a reminder gives the chevron")
    #expect(model.shellRows(of: id, depth: 1).isEmpty, "collapsed by default")
    let pane = try #require(model.pane(for: id) as? ProtocolPane)
    pane.receive(.shells([]))
    pane.shells.update([HarnessShell(name: "1")])
    model.setShellsExpanded(id, true)
    let rows = model.shellRows(of: id, depth: 1)
    #expect(rows.count == 3, "the shell, then the reminders")
    if case .shell(let place)? = rows.first?.kind {
      #expect(place.name == "1")
    } else {
      Issue.record("the shell's row comes first")
    }
    #expect(ids(rows) == ["sooner", "later"])
    #expect(
      rows.dropFirst().first?.id == AnyHashable(AppModel.reminderKey(stamp: stamp, id: "sooner")))
    model.applyScheduledPrompts([], to: microspace)
    #expect(model.shellRows(of: id, depth: 1).count == 1, "an empty list clears them; the shell stays")
  }

  @Test func aRowIsDueNearItsTimeAndAfterItRanElseWaiting() throws {
    let (model, id, microspace) = try rig()
    model.applyScheduledPrompts(
      [prompt("near", in: 10), prompt("far", in: 3600), prompt("ran", in: 3600, lastRan: now)],
      to: microspace)
    func state(_ prompt: String) -> String? {
      let place = AppModel.ReminderPlace(owner: id, stamp: stamp, id: prompt)
      return model.navState(of: .reminder(place), now: now)?.name
    }
    #expect(state("near") == "Due")
    #expect(state("far") == "Waiting")
    #expect(state("ran") == "Due", "just after it ran")
    #expect(state("gone") == nil, "one no longer listed has none")
    #expect(
      model.nextReminderChange(now: now) == now.addingTimeInterval(NavState.reminderDueSpan),
      "the redraw comes when the run that just ended stops being Due")
    // Near only: its own edge.
    model.applyScheduledPrompts([prompt("near", in: 10), prompt("far", in: 3600)], to: microspace)
    #expect(
      model.nextReminderChange(now: now)
        == now.addingTimeInterval(10 + NavState.reminderDueSpan),
      "the redraw comes when the nearest one stops being Due")
  }

  /// Item 130128: the row counts down (scopekit 25.4.0), and the list redraws at the minute
  /// its words next change; the tooltip keeps the clock time.
  @Test func theRowCountsDownAndRedrawsAtTheNextMinute() throws {
    let (model, id, microspace) = try rig()
    let far = prompt("far", in: 3630)
    model.applyScheduledPrompts([far], to: microspace)
    let place = AppModel.ReminderPlace(owner: id, stamp: stamp, id: "far")
    #expect(model.navState(of: .reminder(place), now: now)?.words == "in 1h 1m", "rounded up")
    #expect(
      model.nextReminderChange(now: now) == now.addingTimeInterval(30),
      "the words become `in 1h` 30 seconds on")
    #expect(AppModel.reminderHelp(far) == far.shownPrompt + "\nNext: " + ReminderTime.shown(far.nextDue))
  }

  @Test func anAgentWithAReminderListsInActive() throws {
    let (model, id, microspace) = try rig()
    let session = try #require(model.store.session(id))
    #expect(!model.sidebarFacts(session).hasReminders)
    model.applyScheduledPrompts([prompt("p1", in: 3600)], to: microspace)
    #expect(model.sidebarFacts(session).hasReminders)
    model.applyScheduledPrompts([], to: microspace)
    #expect(!model.sidebarFacts(session).hasReminders)
  }

  /// 122247, changed by 000131: with idle agents hidden, a reminder no longer keeps an asleep
  /// agent under Active, and its tooltip does not name one.
  @Test func anAsleepAgentWithAReminderIsNotKeptUnderActive() throws {
    let (model, id, microspace) = try rig()
    model.store.markStarting(id)
    model.store.recordActivity(id, stated: .away)
    model.applyScheduledPrompts([prompt("p1", in: 3600)], to: microspace)
    model.setAgentFilter(.active)
    let item = AppModel.SidebarItem(kind: .session(id), depth: 0, id: AnyHashable(id))
    // The only agent of its microspace, so it is the selected one too: that reason stays.
    #expect(
      model.listRowLook(of: item).help.hasSuffix("\nAsleep, kept in the list: selected"))
    #expect(model.listRowLook(of: item).help.contains("has a reminder") == false)
    model.applyScheduledPrompts([], to: microspace)
    #expect(
      model.listRowLook(of: item).help.contains("has a reminder") == false, "none left")
  }

  /// The row itself, under Active: an agent no session runs is missing, comes with a
  /// reminder, and goes when the list empties. A macrospace's window, since the sidebar
  /// lists nothing without one.
  @Test func underActiveTheAgentsRowComesAndGoesWithItsReminders() throws {
    let model = AppModel(factory: FakeSessionPaneFactory(), validate: { .success($0) })
    let root = "/tmp/reminders-active-\(UUID())"
    let path = root + "/ms"
    model.openTestMacrospace(
      root, microspaces: [path],
      conversations: [path: [Conversation(id: stamp, lastActive: nil, lock: .free)]],
      filter: .active)
    let microspace = MicroSpace(url: URL(fileURLWithPath: path)).id
    let id = try #require(
      model.store.sessions(in: microspace).first { $0.kind == .microAgent }?.id)
    model.select(nil)
    func listed() -> Bool {
      model.sidebarItems.contains { if case .session(let row) = $0.kind { row == id } else { false } }
    }
    #expect(!listed(), "an idle agent is not listed in Active")
    model.applyScheduledPrompts([prompt("p1", in: 3600)], to: microspace)
    #expect(listed(), "a reminder lists it")
    model.applyScheduledPrompts([], to: microspace)
    #expect(!listed(), "an empty list unlists it")
  }

  @Test func selectingTheRowShowsItsPromptUntilItGoes() throws {
    let (model, _, microspace) = try rig()
    model.applyScheduledPrompts([prompt("p1", in: 3600)], to: microspace)
    model.clickTreeRow(AppModel.reminderKey(stamp: stamp, id: "p1"))
    #expect(model.selectedReminder?.prompt == "check p1")
    #expect(model.store.selectedSessionID == nil, "nothing else stays selected")
    model.applyScheduledPrompts([], to: microspace)
    #expect(model.selectedReminderKey != nil && model.selectedReminder == nil, "gone")
  }

  @Test func withNoHarnessTheReminderOffersNoCancel() throws {
    let (model, _, microspace) = try rig()
    model.applyScheduledPrompts([prompt("p1", in: 3600)], to: microspace)
    let key = AppModel.reminderKey(stamp: stamp, id: "p1")
    #expect(!model.canCancelReminder(key: key), "no harness offers `reminders`")
    model.cancelReminder(key: key)
    #expect(model.scheduledPrompts.prompts(for: microspace).map(\.id) == ["p1"], "nothing cancelled")
  }

  // MARK: A reminder that runs a call (105037, arch's 100857 design, macs-1)

  private func call(
    _ id: String, _ call: ReminderCall, prompt: String = "", timeout: Int? = nil,
    lastExit: Int? = nil, running: Bool = false
  ) -> ScheduledPrompt {
    ScheduledPrompt(
      id: id, stamp: stamp, name: "engineer", prompt: prompt, label: "sweep",
      schedule: PromptSchedule(every: "1m"), nextDue: time(now.addingTimeInterval(60)),
      lastRan: time(now.addingTimeInterval(-60)), call: call, timeout: timeout,
      lastExit: lastExit, running: running)
  }

  private func labels(_ rows: [ReminderDetailLook.Row]) -> [String] { rows.map(\.label) }

  private func value(_ label: String, _ rows: [ReminderDetailLook.Row]) -> String? {
    rows.first { $0.label == label }?.value
  }

  @Test func aPromptReminderShowsNoCallLines() {
    let rows = ReminderDetailLook.rows(prompt("p1", in: 3600), now: now)
    #expect(labels(rows) == ["Prompt", "Schedule", "Next due", "Last ran", "Agent"])
    #expect(value("Prompt", rows) == "check p1")
  }

  @Test func aCallReminderShowsItsCallTimeoutAndLastExit() {
    let shell = ReminderCall(tool: "run-shell", command: "scripts/sweep --quiet")
    let rows = ReminderDetailLook.rows(call("c1", shell, timeout: 300, lastExit: 2), now: now)
    #expect(
      labels(rows) == [
        "Runs", "Schedule", "Timeout", "Next due", "Last ran", "Last exit", "Agent",
      ], "no prompt, no Prompt line")
    #expect(value("Runs", rows) == "scripts/sweep --quiet")
    #expect(rows.first?.selectable == true, "the command can be copied")
    #expect(value("Timeout", rows) == "5 min")
    #expect(value("Last exit", rows) == "exit 2")
  }

  @Test func aCallsLastExitSaysOkTimedOutRunningOrNotYet() {
    let script = ReminderCall(tool: "check-sweep")
    func exit(_ prompt: ScheduledPrompt) -> String? {
      value("Last exit", ReminderDetailLook.rows(prompt, now: now))
    }
    #expect(exit(call("c", script, lastExit: 0)) == "ok")
    #expect(exit(call("c", script, lastExit: -1)) == "timed out or lost")
    #expect(exit(call("c", script)) == "Not yet", "before a first run")
    #expect(exit(call("c", script, lastExit: 0, running: true)) == "Running now")
    #expect(
      value("Timeout", ReminderDetailLook.rows(call("c", script), now: now)) == "60 s",
      "the default when unset")
    #expect(value("Runs", ReminderDetailLook.rows(call("c", script), now: now)) == "check-sweep")
  }

  @Test func aCallsPromptAndUnsandboxedAreShown() {
    let shell = ReminderCall(tool: "run-shell", command: "make check", unsandboxed: true)
    let rows = ReminderDetailLook.rows(call("c1", shell, prompt: "fix what broke"), now: now)
    #expect(labels(rows).prefix(2) == ["Runs", "Prompt"], "its prompt heads the wake turn")
    #expect(value("Runs", rows) == "make check (unsandboxed)")
    #expect(value("Prompt", rows) == "fix what broke")
  }

  @Test func aCallsTooltipNamesTheCallAndItsLastExit() {
    let shell = ReminderCall(tool: "run-shell", command: "make check")
    let ran = call("c1", shell, lastExit: 1)
    let next = "\nNext: " + ReminderTime.shown(ran.nextDue)
    #expect(AppModel.reminderHelp(ran) == "make check" + next + "\nLast exit: exit 1")
    #expect(AppModel.reminderHelp(call("c1", shell)) == "make check" + next, "not run yet")
    #expect(
      AppModel.reminderHelp(call("c1", shell, running: true))
        == "make check" + next + "\nLast exit: Running now")
  }

  @Test func aCallReminderWithNoLabelIsNamedByItsCall() throws {
    let (model, id, microspace) = try rig()
    var unlabelled = call("c1", ReminderCall(tool: "run-shell", command: "make check"))
    unlabelled.label = ""
    model.applyScheduledPrompts([unlabelled], to: microspace)
    model.setShellsExpanded(id, true)
    #expect(ids(model.shellRows(of: id, depth: 1)) == ["c1"])
    model.clickTreeRow(AppModel.reminderKey(stamp: stamp, id: "c1"))
    #expect(model.selectedReminder?.shownLabel == "make check")
  }
}

/// A file's inactive agent's reminders (review of macs-4): the board files them under the
/// agent's listed stamp, though a package agent is named by its path; the reminder row comes
/// under the file's agent row, and lists it in Active.
@MainActor
struct FileAgentReminderTests {
  typealias FakeConnection = WindowHarnessTests.FakeConnection

  let root = URL(fileURLWithPath: "/tmp/macs-file-reminders-root")
  let path = "/tmp/macs-file-reminders-root/ms"
  let stamp = "2026-11-29-120000+1100"
  private let made = Made()
  final class Made { var value: [FakeConnection] = [] }

  private var microspaceID: MicroSpace.ID { MicroSpace(url: URL(fileURLWithPath: path)).id }

  private static let hello =
    #"{"type":"hello","protocol":1,"version":"1.1.0","kinds":["agent","mover","terminal","viewer","editor"],"root":"/tmp/macs-file-reminders-root","client":1,"features":[]}"#

  private func model() async throws -> AppModel {
    let model = AppModel(
      factory: FakeSessionPaneFactory(), validate: { .success($0) },
      notifier: FakeAttentionNotifier())
    let made = self.made
    model.makeHarness = { root in
      WindowHarness(root: root) { _, deliver in
        let connection = FakeConnection(deliver: deliver)
        made.value.append(connection)
        return connection
      }
    }
    model.openTestMacrospace(root.path, microspaces: [path])
    model.readMailAddress = { _ in "code" }
    try #require(model.windowHarness).start()
    try #require(made.value.last).feed(Self.hello)
    await settleMainQueue()
    return model
  }

  /// `plan.md` open, its package agent inactive, as the harness lists it.
  private func fileAgent(_ model: AppModel) throws -> ViewerSession {
    var listed = Conversation(
      id: "plan.md.agent", lastActive: nil, lock: .free, about: .init(path: "plan.md"))
    listed.package = "plan.md.agent"
    listed.listedStamp = stamp
    model.fileConversations[microspaceID] = [listed]
    let harness = try #require(model.windowHarness)
    let microspace = try #require(model.store.microspace(microspaceID))
    let handle = HarnessFileSession(
      harness: harness, kind: "viewer", location: path, path: "plan.md", payload: "{}",
      attachingTo: nil)
    return model.addViewer(handle, path: "plan.md", in: microspace, alertsOnFailure: false)
  }

  private func prompt(_ id: String) -> ScheduledPrompt {
    ScheduledPrompt(
      id: id, stamp: stamp, name: "plan", prompt: "check \(id)", label: "label \(id)",
      nextDue: "2030-01-01T00:00:00Z", lastRan: nil)
  }

  @Test func aPackageFileAgentsReminderIsFoundByItsListedStamp() async throws {
    let model = try await model()
    let viewer = try fileAgent(model)
    model.applyScheduledPrompts([prompt("p1")], to: microspaceID)
    #expect(model.reminderStamp(of: viewer.id) == stamp)
    #expect(model.reminders(of: viewer.id).map(\.id) == ["p1"])
  }

  @Test func itsRowComesUnderTheFilesAgentRow() async throws {
    let model = try await model()
    let viewer = try fileAgent(model)
    model.applyScheduledPrompts([prompt("p1")], to: microspaceID)
    let fileKey = model.rowFileKey(of: viewer) ?? "plan.md"
    let place = try #require(model.fileAgentPlace(fileKey: fileKey, viewer: viewer))
    model.setFileAgentExpanded(fileKey, true)
    model.setShellsExpanded(viewer.id, true)
    let rows = model.fileAgentRows(place, depth: 2)
    #expect(rows.map(\.id) == [
      AnyHashable(place.id), AnyHashable(AppModel.reminderKey(stamp: stamp, id: "p1")),
    ])
    #expect(rows.last?.depth == 3)
  }

  @Test func itListsTheFileAgentInActive() async throws {
    let model = try await model()
    let viewer = try fileAgent(model)
    let fileKey = model.rowFileKey(of: viewer) ?? "plan.md"
    let place = try #require(model.fileAgentPlace(fileKey: fileKey, viewer: viewer))
    model.select(nil)
    model.setAgentFilter(.active)
    func keyed() -> Bool { model.listedAgentKeys.contains { $0.hasSuffix("/plan.md") } }
    #expect(!model.listsFileAgent(place) && !keyed(), "inactive, with none: not listed")
    model.applyScheduledPrompts([prompt("p1")], to: microspaceID)
    #expect(model.listsFileAgent(place) && keyed(), "a reminder lists it")
    model.applyScheduledPrompts([], to: microspaceID)
    #expect(!model.listsFileAgent(place) && !keyed(), "an empty list unlists it")
  }
}

/// A `scheduled-prompts` event from the harness (item 111424): its location, relative to the
/// harness's root, names the microspace whose reminders it fills (`onScheduledPrompts`,
/// `microspaceID(atHarnessLocation:in:)`); one this window doesn't list is skipped.
@MainActor
struct ScheduledPromptsRoutingTests {
  typealias FakeConnection = WindowHarnessTests.FakeConnection

  private final class Made { var value: [FakeConnection] = [] }

  /// A window whose harness has said hello, its macrospace `ms` holding the microspace `ms/a`.
  private func rig(features: [String] = []) async throws
    -> (AppModel, FakeConnection, MicroSpace.ID, ScratchDir)
  {
    let scratch = try ScratchDir()
    let root = scratch.url.appendingPathComponent("ms").standardizedFileURL
    try scratch.dir("ms/a")
    let manager = WindowManager(
      notifier: nil, factory: FakeSessionPaneFactory(), hosts: HostStore(fileURL: nil))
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
      root.path, microspaces: [root.appendingPathComponent("a").path], collapsed: [],
      collapsedWrites: CollapsedWrites())
    try #require(model.windowHarness).start()
    let connection = try #require(made.value.last)
    let list = features.map { "\"\($0)\"" }.joined(separator: ",")
    connection.feed(
      #"{"type":"hello","protocol":1,"version":"0.9.0","kinds":["agent","mover","terminal","viewer","editor"],"root":"\#(root.path)","client":1,"features":[\#(list)]}"#
    )
    await settle()
    let id = try #require(model.store.microspaces.first?.id)
    return (model, connection, id, scratch)
  }

  private func settle() async {
    for _ in 0..<3 {
      await withCheckedContinuation { done in DispatchQueue.main.async { done.resume() } }
    }
  }

  private func prompts(at location: String) -> String {
    #"{"type":"scheduled-prompts","microspace":"\#(location)","prompts":["#
      + #"{"id":"p1","name":"engineer","label":"nightly","next_due":"2026-12-03T09:00:00+11:00"}]}"#
  }

  @Test func aRelativeLocationFillsItsMicrospacesRow() async throws {
    let (model, connection, id, scratch) = try await rig()
    _ = scratch
    connection.feed(prompts(at: "a"))
    await settle()
    #expect(model.scheduledPrompts.prompts(for: id).map(\.id) == ["p1"])
  }

  @Test func anUnknownLocationShowsNoRow() async throws {
    let (model, connection, id, scratch) = try await rig()
    _ = scratch
    let before = model.sidebarItems.map(\.id)
    connection.feed(prompts(at: "nowhere/else"))
    await settle()
    #expect(!model.scheduledPrompts.hasPrompts(for: id))
    #expect(model.sidebarItems.map(\.id) == before, "no row, and no crash")
  }

  @Test func cancelSendsReminderCancelWhenOffered() async throws {
    let (model, connection, _, scratch) = try await rig(features: ["reminders"])
    _ = scratch
    connection.feed(
      #"{"type":"scheduled-prompts","microspace":"a","prompts":["#
        + #"{"id":"p1","stamp":"s1","name":"engineer","label":"nightly","next_due":"2026-12-03T09:00:00+11:00"}]}"#)
    await settle()
    let key = AppModel.reminderKey(stamp: "s1", id: "p1")
    #expect(model.canCancelReminder(key: key))
    #expect(!model.canCancelReminder(key: AppModel.reminderKey(stamp: "s1", id: "gone")))
    model.cancelReminder(key: key)
    let sent = connection.written.filter { $0.contains(#""type":"reminder-cancel""#) }
    #expect(sent.count == 1)
    #expect(sent.first?.contains(#""microspace":"a""#) == true)
    #expect(sent.first?.contains(#""stamp":"s1""#) == true)
    #expect(sent.first?.contains(#""id":"p1""#) == true)
  }

  @Test func withoutTheOfferThereIsNoCancel() async throws {
    let (model, connection, _, scratch) = try await rig()
    _ = scratch
    connection.feed(
      #"{"type":"scheduled-prompts","microspace":"a","prompts":["#
        + #"{"id":"p1","stamp":"s1","name":"engineer","label":"nightly","next_due":"2026-12-03T09:00:00+11:00"}]}"#)
    await settle()
    let key = AppModel.reminderKey(stamp: "s1", id: "p1")
    #expect(!model.canCancelReminder(key: key))
    model.cancelReminder(key: key)
    #expect(!connection.written.contains { $0.contains("reminder-cancel") })
  }

  /// 105037: a call reminder's fields come through from the wire to the detail.
  @Test func aCallReminderFromTheWireShowsItsCall() async throws {
    let (model, connection, _, scratch) = try await rig()
    _ = scratch
    connection.feed(
      #"{"type":"scheduled-prompts","microspace":"a","prompts":["#
        + #"{"id":"p1","stamp":"s1","name":"engineer","label":"sweep","next_due":"2026-12-03T09:00:00+11:00","#
        + #""call":{"tool":"run-shell","args":{"command":"scripts/sweep"}},"timeout":120,"last_exit":3}]}"#)
    await settle()
    let prompt = try #require(model.reminder(ofKey: AppModel.reminderKey(stamp: "s1", id: "p1")))
    let rows = ReminderDetailLook.rows(prompt)
    #expect(rows.first { $0.label == "Runs" }?.value == "scripts/sweep")
    #expect(rows.first { $0.label == "Timeout" }?.value == "2 min")
    #expect(rows.first { $0.label == "Last exit" }?.value == "exit 3")
  }

  /// 140744: Turn Off Reminder sends `reminder-enable` when the harness offers `reminder-switch`.
  @Test func switchSendsReminderEnableWhenOffered() async throws {
    let (model, connection, _, scratch) = try await rig(features: ["reminder-switch"])
    _ = scratch
    connection.feed(
      #"{"type":"scheduled-prompts","microspace":"a","prompts":["#
        + #"{"id":"p1","stamp":"s1","name":"engineer","label":"nightly","next_due":"2099-12-03T09:00:00+11:00"}]}"#)
    await settle()
    let key = AppModel.reminderKey(stamp: "s1", id: "p1")
    #expect(model.canSwitchReminder(key: key))
    model.switchReminder(key: key, on: false)
    let sent = connection.written.filter { $0.contains(#""type":"reminder-enable""#) }
    #expect(sent.count == 1)
    #expect(sent.first?.contains(#""stamp":"s1""#) == true)
    #expect(sent.first?.contains(#""id":"p1""#) == true)
    #expect(sent.first?.contains(#""enabled":false"#) == true)
  }

  @Test func withoutTheSwitchOfferThereIsNoSwitch() async throws {
    let (model, connection, _, scratch) = try await rig(features: ["reminders"])
    _ = scratch
    connection.feed(
      #"{"type":"scheduled-prompts","microspace":"a","prompts":["#
        + #"{"id":"p1","stamp":"s1","name":"engineer","label":"nightly","next_due":"2099-12-03T09:00:00+11:00"}]}"#)
    await settle()
    let key = AppModel.reminderKey(stamp: "s1", id: "p1")
    #expect(!model.canSwitchReminder(key: key))
    model.switchReminder(key: key, on: false)
    #expect(!connection.written.contains { $0.contains("reminder-enable") })
  }

  /// 140744: an off reminder's sidebar row is quiet (dimmed); an on one's isn't.
  @Test func anOffReminderRowDrawsDimmed() async throws {
    let (model, connection, _, scratch) = try await rig(features: ["reminder-switch"])
    _ = scratch
    connection.feed(
      #"{"type":"scheduled-prompts","microspace":"a","prompts":["#
        + #"{"id":"p1","stamp":"s1","name":"engineer","label":"on","next_due":"2099-12-03T09:00:00+11:00"},"#
        + #"{"id":"p2","stamp":"s1","name":"engineer","label":"off","next_due":"2099-12-03T09:00:00+11:00","enabled":false}]}"#)
    await settle()
    func look(_ id: String) -> ListRowLook {
      let place = AppModel.ReminderPlace(owner: UUID(), stamp: "s1", id: id)
      return model.rowLook(of: .reminder(place))
    }
    #expect(look("p2").isQuiet)
    #expect(!look("p1").isQuiet)
  }

  /// 140744: an off reminder reads Off, and the detail's state row and switch title follow it.
  @Test func anOffReminderShowsItsStateAndTurnOn() async throws {
    let (model, connection, _, scratch) = try await rig(features: ["reminder-switch"])
    _ = scratch
    connection.feed(
      #"{"type":"scheduled-prompts","microspace":"a","prompts":["#
        + #"{"id":"p1","stamp":"s1","name":"engineer","label":"nightly","next_due":"2099-12-03T09:00:00+11:00","enabled":false}]}"#)
    await settle()
    let key = AppModel.reminderKey(stamp: "s1", id: "p1")
    let prompt = try #require(model.reminder(ofKey: key))
    #expect(model.reminderState(key: key) == .off)
    let rows = ReminderDetailLook.rows(prompt, state: .off)
    #expect(rows.first?.label == "State")
    #expect(rows.first?.value == "Off")
    #expect(ReminderDetailLook.switchTitle(on: prompt.enabled) == "Turn On Reminder")
    #expect(ReminderDetailLook.switchTitle(on: true) == "Turn Off Reminder")
    #expect(ReminderDetailLook.rows(prompt, state: .inactive).first?.value == "Off while the agent is inactive")
  }
}
