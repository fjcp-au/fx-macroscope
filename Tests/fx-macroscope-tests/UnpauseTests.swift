import AppKit
import Foundation
import MicroProtocol
import Testing

@testable import fx_macroscope
import MacsModel
@testable import MacsTerminal

/// Wake, once Unpause (UX wave 3, macs-3; the asleep design's words, 072042): an asleep agent
/// offers Wake in Put to Sleep's place, enabled only
/// when its harness (the hub's `hello` and the summary's `canUnpause`) or its own MICA
/// (`hello` named `unpause`) offers it; greyed out, never hidden, otherwise.
@MainActor
struct UnpauseTests {
  /// A MICA that records what the pane sends it, and what it asks the harness for.
  final class Channel: MicaChannel {
    var sent: [MicaInput] = []
    var unpauses = 0
    var liftedStops = 0
    var dismissed: [String] = []
    let unpausesInHarness: Bool
    var harnessOffersUnpause: Bool
    var dismissesInHarness: Bool
    var deliver: (@MainActor (MicaChannelEvent) -> Void)?
    init(inHarness: Bool, offered: Bool = true, dismisses: Bool = false) {
      unpausesInHarness = inHarness
      harnessOffersUnpause = offered
      dismissesInHarness = dismisses
    }
    func start(_ deliver: @escaping @MainActor (MicaChannelEvent) -> Void) throws {
      self.deliver = deliver
    }
    func send(_ input: MicaInput) { sent.append(input) }
    func end() {}
    var processID: pid_t? { nil }
    func unpause(liftStop: Bool) {
      unpauses += 1
      if liftStop { liftedStops += 1 }
    }
    func dismiss(ask: String) { dismissed.append(ask) }
  }

  private static let command = LaunchCommand(
    executable: "/usr/bin/true", arguments: [], environment: [:])

  /// A pane on `channel`, its MICA's `hello` naming `features`, paused (away at its prompt)
  /// unless `paused` is false.
  private func pane(
    _ channel: Channel, features: [String] = [], paused: Bool = true
  ) -> ProtocolPane {
    let pane = ProtocolPane()
    pane.agentChannel = { channel }
    pane.start(Self.command)
    pane.receive(.message(.hello(protocolVersion: 2, version: "5.17.0", features: features)))
    pane.receive(.message(.title(activity: paused ? .away : .idle)))
    pane.receive(.message(.testPrompt()))
    return pane
  }

  // MARK: The pane

  @Test func aDirectMICAThatNamedUnpauseIsSentItsInput() {
    let channel = Channel(inHarness: false)
    let pane = pane(channel, features: [MicaFeature.unpause])
    #expect(pane.isPaused)
    #expect(pane.canUnpause)
    #expect(pane.unpause())
    #expect(channel.sent == [.unpause])
    #expect(channel.unpauses == 0)
  }

  @Test func aDirectMICAThatDidNotNameUnpauseIsSentNothing() {
    let channel = Channel(inHarness: false)
    let pane = pane(channel, features: [MicaFeature.pause])
    #expect(pane.isPaused)
    #expect(!pane.canUnpause, "greyed out: its hello didn't name unpause")
    #expect(!pane.unpause())
    #expect(channel.sent.isEmpty)
  }

  @Test func anIdleAgentHasNothingToUnpause() {
    let channel = Channel(inHarness: false)
    let pane = pane(channel, features: [MicaFeature.unpause], paused: false)
    #expect(!pane.isPaused)
    #expect(!pane.canUnpause)
    #expect(!pane.unpause())
    #expect(channel.sent.isEmpty)
  }

  /// macs-10: a confirmed Wake on a stopped agent lifts its stop through the hub.
  @Test func aWakeThatLiftsAStopSaysSoToTheHub() {
    let channel = Channel(inHarness: true)
    let pane = pane(channel)
    pane.receive(.canUnpause(true))
    #expect(pane.unpause(liftStop: true))
    #expect(channel.unpauses == 1)
    #expect(channel.liftedStops == 1)
  }

  @Test func aHarnessSessionUnpausesThroughTheHubWhenTheSummarySaysItCan() {
    let channel = Channel(inHarness: true)
    let pane = pane(channel)
    #expect(!pane.canUnpause, "the summary hasn't said canUnpause yet")
    pane.receive(.canUnpause(true))
    #expect(pane.canUnpause)
    #expect(pane.unpause())
    #expect(channel.unpauses == 1)
    #expect(channel.liftedStops == 0, "a plain Wake lifts no stop")
    #expect(channel.sent.isEmpty, "never as input to MICA")
    #expect(!pane.canUnpause, "one in flight")
    pane.receive(.unpauseAnswered(refusal: nil))
    #expect(pane.canUnpause, "answered; still away until MICA's title says otherwise")
    pane.receive(.message(.title(activity: .idle)))
    #expect(!pane.isPaused)
    #expect(!pane.canUnpause)
  }

  @Test func aHubThatDoesNotOfferUnpauseIsSentNothing() {
    let channel = Channel(inHarness: true, offered: false)
    let pane = pane(channel, features: [MicaFeature.unpause])
    pane.receive(.canUnpause(true))
    #expect(pane.isPaused)
    #expect(!pane.canUnpause)
    #expect(!pane.unpause())
    #expect(channel.unpauses == 0)
    #expect(channel.sent.isEmpty, "not as input either: the hub's hello rules")
  }

  @Test func aRefusalShowsInTheTranscript() {
    let channel = Channel(inHarness: true)
    let pane = pane(channel)
    pane.receive(.canUnpause(true))
    pane.unpause()
    pane.receive(.unpauseAnswered(refusal: "not paused"))
    #expect(pane.transcript.plainText.contains("Not woken: not paused."))
    #expect(pane.canUnpause, "it can be tried again")
  }

  // MARK: The menus

  private let ws = URL(fileURLWithPath: "/tmp/unpause-a")

  /// A model whose sessions are real protocol panes on `channel`.
  private func model(_ channel: Channel) throws -> (AppModel, Session.ID, ProtocolPane) {
    let model = AppModel(
      factory: ProtocolPaneFactory(),
      launch: { _, microspace, _ in
        LaunchCommand(
          executable: "/nonexistent/fx-microharness", arguments: [], environment: [:],
          currentDirectory: microspace.url ?? URL(fileURLWithPath: "/tmp"))
      },
      validate: { .success($0) })
    model.openMicroSpace(at: ws)
    let id = try #require(model.store.sessions(in: ws.path).first?.id)
    let pane = try #require(model.pane(for: id) as? ProtocolPane)
    // The launch failed (no such MICA): start it again, on the test's channel.
    pane.agentChannel = { channel }
    pane.start(Self.command)
    pane.receive(.message(.hello(protocolVersion: 2, version: "5.17.0", features: [])))
    pane.receive(.message(.title(activity: .idle)))
    pane.receive(.message(.testPrompt()))
    return (model, id, pane)
  }

  @Test func anAsleepAgentOffersWakeNotPutToSleep() throws {
    let channel = Channel(inHarness: true)
    let (model, id, pane) = try model(channel)
    let subject = AgentSubject.session(id)
    #expect(model.canDo(.putToSleep, on: subject))
    #expect(!model.canDo(.wake, on: subject), "awake: Wake greyed out")
    pane.receive(.message(.title(activity: .away)))
    #expect(!model.canDo(.putToSleep, on: subject), "asleep: Put to Sleep greyed out")
  }

  @Test func wakeIsGreyedOutUntilItIsOffered() throws {
    let channel = Channel(inHarness: true)
    let (model, id, pane) = try model(channel)
    let subject = AgentSubject.session(id)
    pane.receive(.message(.title(activity: .away)))
    #expect(!model.canDo(.wake, on: subject), "disabled, not hidden: no canUnpause yet")
    model.perform(.wake, on: subject)
    #expect(channel.unpauses == 0)
    pane.receive(.canUnpause(true))
    #expect(model.canDo(.wake, on: subject))
    model.perform(.wake, on: subject)
    #expect(channel.unpauses == 1)
    #expect(channel.sent.isEmpty, "Unpause, not a Pause's blank Enters")
  }

  /// One set of titles, the same on a row and in the menu bar (the agent menus design).
  @Test func theTitlesAreFixed() {
    #expect(AppModel.title(of: .putToSleep) == "Sleep")
    #expect(AppModel.title(of: .wake) == "Wake")
    #expect(AppModel.title(of: .keepAwake) == "Keep Awake")
  }

  // MARK: Keep Awake (the asleep design, 072042; arch 041225; the agent menus design)

  @Test func keepAwakeIsGreyedOutUntilItsMICAOffersIt() throws {
    let channel = Channel(inHarness: true)
    let (model, id, pane) = try model(channel)
    let subject = AgentSubject.session(id)
    #expect(!model.canDo(.keepAwake, on: subject), "greyed out, not hidden")
    #expect(model.note(for: .keepAwake, on: subject) == AppModel.keepAwakeNote)
    #expect(!model.staysAwake(subject))
    pane.receive(.stayAwake(stays: false, can: true))
    #expect(model.canDo(.keepAwake, on: subject))
  }

  @Test func keepAwakeIsTickedWhileTheAgentStaysAwake() throws {
    let channel = Channel(inHarness: true)
    let (model, id, pane) = try model(channel)
    let subject = AgentSubject.session(id)
    #expect(!model.isChosen(.keepAwake, for: subject), "not ticked until MICA offers it")
    pane.receive(.stayAwake(stays: false, can: true))
    #expect(!model.isChosen(.keepAwake, for: subject))
    pane.receive(.stayAwake(stays: true, can: true))
    #expect(model.isChosen(.keepAwake, for: subject))
    #expect(!model.isChosen(.putToSleep, for: subject), "only the settings tick")
    // The menu bar's item carries the same tick.
    let manager = WindowManager(
      notifier: nil, factory: FakeSessionPaneFactory(), hosts: HostStore(fileURL: nil))
    manager.noteBecameKey(model)
    model.select(id)
    let owner = AgentMenuOwner(manager: manager)
    let keep = try #require(owner.menu.items.first { $0.title == "Keep Awake" })
    #expect(owner.validateMenuItem(keep))
    #expect(keep.state == .on)
    pane.receive(.stayAwake(stays: false, can: true))
    _ = owner.validateMenuItem(keep)
    #expect(keep.state == .off)
  }

  @Test func keepAwakeFlipsStayAwake() throws {
    let channel = Channel(inHarness: true)
    let (model, id, pane) = try model(channel)
    let subject = AgentSubject.session(id)
    pane.receive(.stayAwake(stays: false, can: true))
    model.perform(.keepAwake, on: subject)
    #expect(lines(channel) == ["/stay-awake-on"])
    pane.receive(.stayAwake(stays: true, can: true))
    pane.receive(.message(.testPrompt()))  // back at the prompt: the next line goes now
    model.perform(.keepAwake, on: subject)
    #expect(lines(channel) == ["/stay-awake-on", "/stay-awake-off"])
  }

  private func lines(_ channel: Channel) -> [String] {
    channel.sent.compactMap { if case .line(let text, _, _) = $0 { text } else { nil } }
  }

  @Test func anAgentThatStaysAwakeIsNotPutToSleep() throws {
    let channel = Channel(inHarness: true)
    let (model, id, pane) = try model(channel)
    let subject = AgentSubject.session(id)
    #expect(model.canDo(.putToSleep, on: subject))
    pane.receive(.stayAwake(stays: true, can: true))
    #expect(model.staysAwake(subject))
    #expect(!model.canDo(.putToSleep, on: subject), "Put to Sleep greyed out")
    #expect(model.note(for: .putToSleep, on: subject) == AppModel.keptAwakeNote)
    #expect(!model.inactiveSessionIDs().contains(id), "Put Idle Agents to Sleep skips it")
  }
}
