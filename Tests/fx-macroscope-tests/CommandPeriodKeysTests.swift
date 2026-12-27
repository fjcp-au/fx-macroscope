import AppKit
import MicroProtocol
import Testing

@testable import fx_macroscope
import MacsModel
import MacsTestSupport
@testable import MacsTerminal

/// ⌘., ⇧⌘. and ⌥⌘. at the menu bar (fx-agents-arch's
/// `docs/2026-12-06-macs-shortcuts-and-link-clicks-design.md`, 034812, macs-2): ⌘. is the
/// transcript's (Agent › Stop the Turn), ⇧⌘. is Show Hidden Files, the Finder's key, and
/// ⌥⌘. is Stop Now. The menu bar sees a key before the window, so a key event is pressed at
/// the whole bar, as the app builds it. `OutsideInterruptKeyTests` presses them in a real
/// window.
@MainActor
struct CommandPeriodKeysTests {
  /// The owners hold their manager weakly: the test keeps it.
  let manager = WindowManager(
    notifier: nil, factory: FakeSessionPaneFactory(), hosts: HostStore(fileURL: nil))

  /// Stands in for the items' actions, so a key is counted and nothing real runs.
  final class Recorder: NSObject {
    var fired: [String] = []
    @objc func hidden(_ sender: Any?) { fired.append("Show Hidden Files") }
    @objc func stopNow(_ sender: Any?) { fired.append("Stop Now") }
    @objc func stopTheTurn(_ sender: Any?) { fired.append("Stop the Turn") }
  }

  struct Bar {
    let bar: NSMenu
    let recorder: Recorder
    let agent: AgentMenuOwner
    let keep: [AnyObject]
  }

  /// The menu bar, the recorded items' actions the recorder's; Stop the Turn keeps its own
  /// unless `recordingStopTheTurn`.
  private func bar(recordingStopTheTurn: Bool = true) throws -> Bar {
    let file = FileMenuOwner(manager: manager)
    let view = ViewMenuOwner(manager: manager)
    let agent = AgentMenuOwner(manager: manager)
    let bar = MainMenu.build(file: file.menu, view: view.menu, agent: agent.menu)
    let recorder = Recorder()
    var recorded: [(String, Selector)] = [
      ("Show Hidden Files", #selector(Recorder.hidden(_:))),
      ("Stop Now", #selector(Recorder.stopNow(_:))),
    ]
    if recordingStopTheTurn {
      recorded.append((AgentMenuOwner.stopTheTurnTitle, #selector(Recorder.stopTheTurn(_:))))
    }
    for (title, action) in recorded {
      let item = try #require(Self.item(title, in: bar), "\(title)")
      item.target = recorder
      item.action = action
    }
    return Bar(bar: bar, recorder: recorder, agent: agent, keep: [file, view])
  }

  private static func item(_ title: String, in menu: NSMenu) -> NSMenuItem? {
    for item in menu.items {
      if item.title == title { return item }
      if let submenu = item.submenu, let found = Self.item(title, in: submenu) { return found }
    }
    return nil
  }

  /// The period key with `flags`, carrying what a real keypress types: `characters`, and
  /// `unmodified` for its characters ignoring every modifier but ⇧. The menu sends the
  /// matched item's action, and asks its validation, through `NSApp`: with none, a key
  /// matches and nothing runs.
  private func press(
    _ characters: String, unmodified: String, _ flags: NSEvent.ModifierFlags, at bar: NSMenu
  ) throws -> Bool {
    _ = NSApplication.shared
    let event = try #require(
      NSEvent.keyEvent(
        with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0,
        context: nil, characters: characters, charactersIgnoringModifiers: unmodified,
        isARepeat: false, keyCode: 47))
    return bar.performKeyEquivalent(with: event)
  }

  /// The bug: Show Hidden Files was spelt "." with ⇧ in its mask, which AppKit matches to a
  /// plain ⌘.; now ⌘. reaches Stop the Turn alone.
  @Test func commandPeriodIsTheTranscriptsNotShowHiddenFiles() throws {
    let bar = try bar()
    #expect(try press(".", unmodified: ".", .command, at: bar.bar))
    #expect(bar.recorder.fired == ["Stop the Turn"])
  }

  /// ⇧⌘. types ">": Show Hidden Files, as in the Finder.
  @Test func shiftCommandPeriodShowsHiddenFiles() throws {
    let bar = try bar()
    #expect(try press(">", unmodified: ">", [.command, .shift], at: bar.bar))
    #expect(bar.recorder.fired == ["Show Hidden Files"])
  }

  /// ⌥⌘. types "≥", its unmodified character still ".": Stop Now.
  @Test func optionCommandPeriodIsStopNow() throws {
    let bar = try bar()
    #expect(try press("≥", unmodified: ".", [.command, .option], at: bar.bar))
    #expect(bar.recorder.fired == ["Stop Now"])
  }

  /// With no agent to stop, Stop the Turn is greyed and ⌘. does nothing: AppKit gives a key
  /// to the first item that has it, greyed or not, so the bar still takes it, and no other
  /// item (Show Hidden Files, Stop Now) fires.
  @Test func aGreyedStopTheTurnTakesCommandPeriodAndDoesNothing() throws {
    let bar = try bar(recordingStopTheTurn: false)
    bar.agent.keyWindowPane = { nil }
    #expect(try press(".", unmodified: ".", .command, at: bar.bar))
    #expect(bar.recorder.fired.isEmpty)
  }

  // MARK: What ⌘. does to the agent

  typealias Channel = ApprovalChoicesTests.Channel

  /// An agent at rest: its turn ended (`idle`) and it waits at its prompt. With no gate
  /// open, a transcript counts as starting up, so working.
  static let idle: [MicaMessage] = [
    .title(activity: .idle), .prompt(percent: 1, provider: "p", conversation: "c"),
  ]

  private func pane(_ messages: [MicaMessage]) -> (ProtocolPane, Channel) {
    let channel = Channel()
    let pane = ProtocolPane()
    pane.agentChannel = { channel }
    pane.start(LaunchCommand(executable: "/usr/bin/true", arguments: [], environment: [:]))
    pane.receive(.message(.hello(protocolVersion: 2, version: "1.200.0", features: [])))
    for message in messages { pane.receive(.message(message)) }
    return (pane, channel)
  }

  private func stopTheTurnItem(_ owner: AgentMenuOwner) throws -> NSMenuItem {
    try #require(owner.menu.items.first { $0.action == #selector(AgentMenuOwner.stopTheTurn(_:)) })
  }

  /// At an approval ⌘. denies, with the comment typed on the card, which then empties.
  @Test func atAnApprovalItDeniesWithTheComment() {
    let (pane, channel) = pane([.approve(command: "git push", detail: "")])
    #expect(pane.turnStop == .deny("n"))
    pane.approvalComment.text = "not yet"
    #expect(pane.stopTheTurn())
    #expect(channel.sent == [.decision("n: not yet")])
    #expect(pane.approvalComment.text.isEmpty)
  }

  /// A comment belongs to its approval: answered elsewhere (the phone, the terminal), the
  /// next approval's card starts empty, and its ⌘. sends no stale comment.
  @Test func aCommentDoesNotCarryOverToTheNextApproval() {
    let (pane, channel) = pane([.approve(command: "git push", detail: "")])
    pane.approvalComment.text = "not yet"
    pane.receive(.gateResolved("approve"))
    pane.receive(.message(.approve(command: "git tag", detail: "")))
    #expect(pane.approvalComment.text.isEmpty)
    #expect(pane.stopTheTurn())
    #expect(channel.sent == [.decision("n")])
  }

  /// Nor when the next approval follows with no other gate between; while one stays open,
  /// its comment stays.
  @Test func aCommentStaysWithItsOwnApprovalOnly() {
    let (pane, _) = pane([.approve(command: "git push", detail: "")])
    pane.approvalComment.text = "not yet"
    pane.receive(.message(.title(activity: .approval)))
    #expect(pane.approvalComment.text == "not yet")
    pane.receive(.message(.approve(command: "git tag", detail: "")))
    #expect(pane.approvalComment.text.isEmpty)
  }

  /// A gate with choices answers its cancel choice; with none, ⌘. does nothing there.
  @Test func atAChoiceGateItPicksCancel() throws {
    let cold = MicaChoices(
      items: [MicaChoice(id: "send", label: "Send"), MicaChoice(id: "cancel", label: "Cancel")],
      defaultID: "send")
    #expect(pane([.approve(command: "resume", detail: "", choices: cold)]).0.turnStop == .deny("cancel"))
    let noCancel = try #require(
      MicaChoices(items: [MicaChoice(id: "a", label: "A"), MicaChoice(id: "b", label: "B")]))
    #expect(pane([.approve(command: "resume", detail: "", choices: noCancel)]).0.turnStop == nil)
  }

  @Test func midTurnItStops() {
    let (pane, channel) = pane([.title(activity: .working)])
    #expect(pane.turnStop == .interrupt)
    #expect(pane.stopTheTurn())
    #expect(channel.sent == [.interrupt])
  }

  @Test func atAQuestionOrIdleThereIsNothingToStop() {
    #expect(pane(Self.idle).0.turnStop == nil)
    #expect(pane([.reply(request: "Which one?")]).0.turnStop == nil)
  }

  /// The item says Deny while an approval waits, else Stop the Turn, greyed with nothing to
  /// stop or no agent in the key window.
  @Test func theItemFollowsTheKeyWindowsAgent() throws {
    let owner = AgentMenuOwner(manager: manager)
    let item = try stopTheTurnItem(owner)
    #expect(item.keyEquivalent == "." && item.keyEquivalentModifierMask == .command)
    owner.keyWindowPane = { nil }
    #expect(!owner.validateMenuItem(item))
    #expect(item.title == "Stop the Turn")
    let (approving, approvingChannel) = pane([.approve(command: "git push", detail: "")])
    owner.keyWindowPane = { approving }
    #expect(owner.validateMenuItem(item))
    #expect(item.title == "Deny")
    owner.stopTheTurn(item)
    #expect(approvingChannel.sent == [.decision("n")])
    let (working, _) = pane([.title(activity: .working)])
    owner.keyWindowPane = { working }
    #expect(owner.validateMenuItem(item))
    #expect(item.title == "Stop the Turn")
    let (idle, _) = pane(Self.idle)
    owner.keyWindowPane = { idle }
    #expect(!owner.validateMenuItem(item))
  }
}
