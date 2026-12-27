import Foundation
import MacroHarness
import MacsSharedCore
import Testing

@testable import fx_macroscope
import MacsModel
@testable import MacsTerminal

/// Mail on the harness path (fx-macroharness 0.8, step 6a): the harness's registry of
/// agent sessions and its waiting mail, a pane attaching to a session the harness started
/// for mail, the on-idle queue on the panel, and the window's rows and marks driven from
/// it while its own mail logic stands down.
@MainActor
struct HarnessMailTests {
  typealias FakeConnection = WindowHarnessTests.FakeConnection

  let root = URL(fileURLWithPath: "/tmp/macs-mail-root")
  private let made = Made()
  final class Made { var value: [FakeConnection] = [] }

  private func harness() -> WindowHarness {
    let made = self.made
    return WindowHarness(root: root) { _, deliver in
      let connection = FakeConnection(deliver: deliver)
      made.value.append(connection)
      return connection
    }
  }

  private func settle() async {
    await settleMainQueue()
  }

  private static let hello =
    #"{"type":"hello","protocol":1,"version":"0.8.1","kinds":["agent","mover","terminal"],"root":"/tmp/macs-mail-root","client":1,"features":["nav-tree"]}"#
  static let stamp = "2026-11-07-101010+1100"
  static let conversation = "2026-11-07-101010+1100-tabs"

  /// The running harness's connection, after its `hello`.
  private func connected(_ h: WindowHarness) async throws -> FakeConnection {
    try h.start()
    let c = try #require(made.value.last)
    c.feed(Self.hello)
    await settle()
    return c
  }

  /// Answers the latest `list` with `sessions` (JSON array text).
  private func answerList(_ c: FakeConnection, _ sessions: String) async {
    c.feed(#"{"type":"sessions","req":"\#(c.lastReq(of: "list") ?? "?")","sessions":\#(sessions)}"#)
    await settle()
  }

  private static func agent(
    _ session: String, pid: Int = 4400, summary: String = #"{"state":"idle","conversation":"\#(stamp)"}"#
  ) -> String {
    #"{"session":"\#(session)","kind":"agent","location":"ms","watchers":0,"pid":\#(pid),"summary":\#(summary)}"#
  }

  // MARK: The harness's registry

  @Test func theRegistryFollowsTheListAndTheBroadcasts() async throws {
    let h = harness()
    var changes = 0
    h.onRegistryChanged = { changes += 1 }
    let c = try await connected(h)
    #expect(c.requests.filter { $0["type"] as? String == "list" }.count == 1, "listed after hello")
    await answerList(
      c, "[\(Self.agent("s3")),{\"session\":\"m1\",\"kind\":\"mover\",\"location\":\".\",\"watchers\":1}]")
    #expect(Set(h.agents.keys) == ["s3"], "agents only")
    #expect(h.owns(4400), "a session started for mail holds its conversation for this window")
    #expect(!h.isWatched("s3"))
    #expect(changes > 0, "the list tells the window the registry changed")
    let afterList = changes

    c.feed(#"{"type":"session-updated","session":"s3","summary":{"state":"working","activity":"working"}}"#)
    await settle()
    #expect(h.agents["s3"]?.summary?.state == "working")
    #expect(changes > afterList, "an update tells it too")

    c.feed(#"{"type":"session-started","session":"s4","kind":"agent","location":"ms","summary":{}}"#)
    await settle()
    #expect(h.agents["s4"] != nil)
    #expect(c.requests.filter { $0["type"] as? String == "list" }.count == 2, "listed again, for its pid")

    c.feed(#"{"type":"session-ending","session":"s3","reason":"stopped"}"#)
    await settle()
    #expect(h.agents["s3"] == nil)
    #expect(!h.owns(4400))
    // The list asked for at s4's start, answered from before s3 ended.
    await answerList(c, "[\(Self.agent("s3")),\(Self.agent("s4", pid: 4401, summary: "{}"))]")
    #expect(Set(h.agents.keys) == ["s4"], "an ended session isn't brought back")
    #expect(h.owns(4401))

    c.feed(#"{"type":"session-started","session":"t1","kind":"terminal","location":"ms","summary":{}}"#)
    await settle()
    #expect(h.agents["t1"] == nil, "a terminal isn't an agent")
  }

  @Test func waitingMailStandsUntilItsClear() async throws {
    let h = harness()
    let c = try await connected(h)
    c.feed(
      #"{"type":"mail-waiting","microspace":"ms","conversation":"\#(Self.conversation)","count":2,"reason":"held-elsewhere"}"#
    )
    c.feed(#"{"type":"mail-waiting","microspace":"ms","count":1,"reason":"no-agent"}"#)
    await settle()
    let held = HarnessMailKey(microspace: "ms", conversation: Self.conversation)
    let fresh = HarnessMailKey(microspace: "ms", conversation: nil)
    #expect(h.mailBoard.waiting[held] == HarnessMailWaiting(count: 2, reason: .heldElsewhere))
    #expect(h.mailBoard.waiting[fresh] == HarnessMailWaiting(count: 1, reason: .noAgent))
    c.feed(#"{"type":"mail-cleared","microspace":"ms","conversation":"\#(Self.conversation)"}"#)
    await settle()
    #expect(h.mailBoard.waiting[held] == nil)
    #expect(h.mailBoard.waiting[fresh] != nil)
  }

  @Test func theHarnessGoingClearsTheRegistry() async throws {
    let h = harness()
    let c = try await connected(h)
    await answerList(c, "[\(Self.agent("s3"))]")
    c.feed(#"{"type":"mail-waiting","microspace":"ms","count":1,"reason":"no-agent"}"#)
    await settle()
    c.client.transportClosed()
    c.deliver(.exited(0))
    await settle()
    #expect(h.agents.isEmpty)
    #expect(h.mailBoard.waiting.isEmpty)
    #expect(!h.owns(4400))
  }

  // MARK: Attaching, and the queue

  @Test func aChannelAttachesToASessionStartedForMailAndShowsItsQueue() async throws {
    let h = harness()
    let c = try await connected(h)
    await answerList(
      c,
      "[\(Self.agent("s3", summary: #"{"state":"working","queued":[{"id":"q1","source":"mail","text":"check your macromail"}]}"#))]"
    )
    let channel = h.channel(attachingTo: "s3")
    #expect(channel.location == "ms")
    var events: [MicaChannelEvent] = []
    try channel.start { events.append($0) }
    await settle()
    let attach = try #require(c.requests.last)
    #expect(attach["type"] as? String == "attach")
    #expect(attach["session"] as? String == "s3")
    #expect(!c.requests.contains { $0["type"] as? String == "start" }, "no second MICA")
    c.feed(#"{"type":"attached","req":"\#(attach["req"] as! String)","session":"s3","kind":"agent","location":"ms"}"#)
    await settle()
    #expect(h.isWatched("s3"))
    #expect(channel.processID == 4400, "its pid is the listed one")
    // The first summary also tells whether it ends itself, the package, the attached file,
    // the star, the agent's state, the emergency provider and the model (023218): none is
    // told as nil, no `starred` is not starred, `working` is waiting on the AI, no
    // `emergency` is off, and a summary without a `model` tells `.model(nil)`.
    #expect(events == [
      .endsItself(false), .package(nil, notice: nil), .attached(nil), .starred(false),
      .agentStatus(.waitingOnAI),
      .emergency(AgentEmergency(on: false, provider: nil)), .model(nil),
      .queued([MicaQueuedLine(id: "q1", text: "check your macromail")]),
    ])

    c.feed(#"{"type":"session-updated","session":"s3","summary":{"state":"working","queued":[{"id":"q1","source":"mail","text":"check your macromail"}]}}"#)
    await settle()
    #expect(events.count == 8, "an unchanged queue, star, state and model aren't told again")
    c.feed(#"{"type":"session-updated","session":"s3","summary":{"state":"idle"}}"#)
    await settle()
    #expect(events.last == .queued([]))
  }

  /// An attached agent's summary names its file (`about`, from its package's folder): the
  /// channel tells the file from the microspace root, once, and nil when it detaches
  /// (084222, macs-14). A fresh channel's first summary always tells it, nil included, so a
  /// row attached in an earlier run doesn't stay beside its old file.
  @Test func aChannelTellsTheFileItsAgentIsAttachedTo() async throws {
    let h = harness()
    let c = try await connected(h)
    await answerList(c, "[\(Self.agent("s3", summary: #"{"state":"idle"}"#))]")
    let channel = h.channel(attachingTo: "s3")
    var events: [MicaChannelEvent] = []
    try channel.start { events.append($0) }
    await settle()
    let attach = try #require(c.requests.last)
    c.feed(#"{"type":"attached","req":"\#(attach["req"] as! String)","session":"s3","kind":"agent","location":"ms"}"#)
    await settle()
    c.feed(#"{"type":"session-updated","session":"s3","summary":{"state":"idle"}}"#)
    await settle()
    let told = events.filter { if case .attached = $0 { true } else { false } }
    #expect(told == [.attached(nil)], "the first summary tells, detached")

    let summary = #"{"state":"idle","package":"docs/plan.md.agent","about":"plan.md"}"#
    c.feed(#"{"type":"session-updated","session":"s3","summary":\#(summary)}"#)
    await settle()
    #expect(events.last == .attached("docs/plan.md"))
    c.feed(#"{"type":"session-updated","session":"s3","summary":\#(summary)}"#)
    await settle()
    #expect(events.filter { $0 == .attached("docs/plan.md") }.count == 1, "told once")
    c.feed(#"{"type":"session-updated","session":"s3","summary":{"state":"idle","package":"docs/plan.md.agent"}}"#)
    await settle()
    #expect(events.last == .attached(nil))
  }

  /// An agent's summary names its role (`roleName`, 133221): the channel tells it once, and
  /// nil when the summary drops it; `other` is nil already. A first summary with no role
  /// tells nothing.
  @Test func aChannelTellsTheRoleOfItsAgent() async throws {
    let h = harness()
    let c = try await connected(h)
    await answerList(c, "[\(Self.agent("s3", summary: #"{"state":"idle"}"#))]")
    let channel = h.channel(attachingTo: "s3")
    var events: [MicaChannelEvent] = []
    try channel.start { events.append($0) }
    await settle()
    let attach = try #require(c.requests.last)
    c.feed(#"{"type":"attached","req":"\#(attach["req"] as! String)","session":"s3","kind":"agent","location":"ms"}"#)
    await settle()
    c.feed(#"{"type":"session-updated","session":"s3","summary":{"state":"idle"}}"#)
    await settle()
    let none = events.filter { if case .role = $0 { true } else { false } }
    #expect(none.isEmpty, "no role, nothing told")

    let summary = #"{"state":"idle","role":"coordinator"}"#
    c.feed(#"{"type":"session-updated","session":"s3","summary":\#(summary)}"#)
    await settle()
    #expect(events.last == .role("coordinator"))
    c.feed(#"{"type":"session-updated","session":"s3","summary":\#(summary)}"#)
    await settle()
    #expect(events.filter { $0 == .role("coordinator") }.count == 1, "told once")
    c.feed(#"{"type":"session-updated","session":"s3","summary":{"state":"idle","role":"other"}}"#)
    await settle()
    #expect(events.last == .role(nil), "other is no role")
  }

  // MARK: A `scratch-new`'s agent (the harness makes this client its watcher)

  /// Asks for a scratch agent and answers `scratch-made` for `session`, then feeds
  /// `follow` (what the harness sends after it: its greeting, `session-started`).
  private func scratchMade(
    _ h: WindowHarness, _ c: FakeConnection, session: String, follow: [String] = []
  ) async throws {
    h.scratch(.scratchNew(name: nil)) { _ in }
    await settle()
    let asked = try #require(c.requests.last { $0["type"] as? String == "scratch-new" })
    c.feed(
      #"{"type":"scratch-made","req":"\#(asked["req"] as? String ?? "?")","location":"/tmp/scratch/a","name":"a","session":"\#(session)"}"#
    )
    for line in follow { c.feed(line) }
    await settle()
  }

  @Test func aChannelTakesAScratchAgentWithoutAttachingAndGetsItsGreeting() async throws {
    let h = harness()
    let c = try await connected(h)
    // The harness's greeting follows `scratch-made` at once, before any pane exists.
    try await scratchMade(
      h, c, session: "s9",
      follow: [
        #"{"type":"session-started","session":"s9","kind":"agent","location":"/tmp/scratch/a"}"#,
        #"{"type":"event","session":"s9","payload":{"type":"title","activity":"working"}}"#,
      ])
    let channel = h.channel(attachingTo: "s9")
    var events: [MicaChannelEvent] = []
    try channel.start { events.append($0) }
    await settle()
    #expect(
      !c.requests.contains { ["attach", "start"].contains($0["type"] as? String ?? "") },
      "this client watches it already: an attach would be refused")
    #expect(h.isWatched("s9"))
    #expect(channel.session == "s9")
    #expect(!events.isEmpty, "the greeting that came before the pane is delivered to it")
    c.feed(#"{"type":"event","session":"s9","payload":{"type":"title","activity":"idle"}}"#)
    await settle()
    #expect(events.count >= 2, "and what follows")
  }

  @Test func noPaneIsOfferedAScratchAgentWhileItsRequestIsOut() async throws {
    let h = harness()
    let c = try await connected(h)
    h.scratch(.scratchNew(name: nil)) { _ in }
    await settle()
    c.feed(
      #"{"type":"session-started","session":"s9","kind":"agent","location":"/tmp/scratch/a"}"#
    )
    await settle()
    #expect(h.unwatched.isEmpty, "its attach would be refused, and it isn't known as the scratch's yet")
  }

  @Test func theUnwatchedAreEveryAgentAndTerminalNoPaneWatchesOrIsAttachingTo() async throws {
    let h = harness()
    let c = try await connected(h)
    await answerList(
      c,
      "[\(Self.agent("s3")), {\"session\":\"t1\",\"kind\":\"terminal\",\"location\":\"ms\",\"watchers\":1,\"pid\":4500}, {\"session\":\"m1\",\"kind\":\"mover\",\"location\":\".\",\"watchers\":1}]"
    )
    #expect(h.unwatched.map(\.session) == ["s3", "t1"], "the mover isn't one")
    #expect(Array(h.agents.keys) == ["s3"])
    #expect(h.owns(4500), "a terminal's pid is the harness's too")
    let channel = h.channel(attachingTo: "s3")
    try channel.start { _ in }
    #expect(h.isWatched("s3"), "attaching counts")
    #expect(h.unwatched.map(\.session) == ["t1"], "only the one in flight is held (133652)")
    await settle()
    let attach = try #require(c.lastReq(of: "attach"))
    c.feed(#"{"type":"attached","req":"\#(attach)","session":"s3","kind":"agent","location":"ms"}"#)
    await settle()
    #expect(h.unwatched.map(\.session) == ["t1"], "once its reply is taken")
  }

  // MARK: A start in flight (084757)

  /// 133652: an attach nobody answers must not hide the other new sessions from the
  /// tree's rows and asks (the 16 agents of 21:32 on 12 Dec).
  @Test func aNeverAnsweredAttachDoesNotHideOtherNewSessions() async throws {
    let h = harness()
    let c = try await connected(h)
    await answerList(c, "[\(Self.agent("s3")), \(Self.agent("s4")), \(Self.agent("s5"))]")
    let channel = h.channel(attachingTo: "s3")
    try channel.start { _ in }
    await settle()
    _ = try #require(c.lastReq(of: "attach"))  // never answered
    #expect(h.unwatched.map(\.session) == ["s4", "s5"], "only s3, in flight, is held")
  }

  /// 133652: a start nobody answers holds the others back, but only for the timeout.
  @Test func aNeverAnsweredViewerStartIsGivenUpAfterTheTimeout() async throws {
    let h = harness()
    h.requestTimeout = .seconds(2)
    let c = try await connected(h)
    let begun = ContinuousClock.now
    let viewer = h.viewer(location: "ms", path: "a.md")  // a viewer fails at the timer (220501)
    try viewer.open()
    await settle()
    c.feed(#"{"type":"session-started","session":"s8","kind":"agent","location":"ms"}"#)
    await settle()
    // A loaded full run can stall this test past the timeout: claim "held" only when
    // the check really came well before it; then wait for the end by polling.
    if ContinuousClock.now - begun < .seconds(1) {
      #expect(h.unwatched.isEmpty, "held while the start is out")
    }
    await waitUntil { h.unwatched.map(\.session) == ["s8"] }
    #expect(h.unwatched.map(\.session) == ["s8"], "offered once the start timed out")
  }

  /// 133652: an attach nobody answers fails its handle after the timeout, and a reply that
  /// comes later offers the session a pane of its own and changes nothing else.
  @Test func aNeverAnsweredViewerAttachTimesOutAndALateReplyIsOffered() async throws {
    let h = harness()
    h.requestTimeout = .milliseconds(150)
    let c = try await connected(h)
    await answerList(c, "[\(Self.agent("s3")), \(Self.agent("s4"))]")
    var offered = 0
    h.onRegistryChanged = { offered += 1 }
    let viewer = h.viewer(location: "ms", path: "a.md", attachingTo: "s3")
    try viewer.open()
    await settle()
    let attach = try #require(c.lastReq(of: "attach"))
    await waitUntil { viewer.isFinished }
    #expect(viewer.isFinished, "the handle was told it failed")
    #expect(!h.isWatched("s3"), "its attach is no longer in flight")
    let before = offered
    c.feed(#"{"type":"attached","req":"\#(attach)","session":"s3","kind":"agent","location":"ms"}"#)
    await settle()
    #expect(offered > before, "the late reply offers the sessions again")
    #expect(h.unwatched.map(\.session).contains("s4"))
  }

  /// The human, 7 Dec (1.280.0): starting an inactive agent added a red "already attached to
  /// s7" row. The harness makes this client the new session's watcher, tells every client
  /// `session-started`, and answers the start; the first can be handled before the
  /// answer is taken, and the session then looked unwatched.
  @Test func aSessionStartedBeforeItsStartsReplyIsNotOfferedAPane() async throws {
    let h = harness()
    let c = try await connected(h)
    var offered = 0
    h.onRegistryChanged = { offered += 1 }
    let channel = h.channel(location: "ms")
    try channel.start { _ in }
    await settle()
    c.feed(#"{"type":"session-started","session":"s7","kind":"agent","location":"ms"}"#)
    await settle()
    #expect(h.unwatched.isEmpty, "the start's own session, its reply not yet taken")
    let before = offered
    c.started("s7", at: "ms")
    await settle()
    #expect(h.isWatched("s7"))
    #expect(h.unwatched.isEmpty)
    #expect(offered > before, "the last reply taken offers what was held back")
    #expect(!c.requests.contains { $0["type"] as? String == "attach" }, "no second attach")
  }

  @Test func aSessionAnotherClientStartedMeanwhileIsOfferedWhenTheLastReplyIsTaken() async throws {
    let h = harness()
    let c = try await connected(h)
    let channel = h.channel(location: "ms")
    try channel.start { _ in }
    await settle()
    c.feed(#"{"type":"session-started","session":"s8","kind":"agent","location":"ms"}"#)
    await settle()
    #expect(h.unwatched.isEmpty)
    c.started("s7", at: "ms")
    await settle()
    #expect(h.unwatched.map(\.session) == ["s8"], "nobody watches it: it gets its pane")
  }

  @Test func aFailedStartStillReleasesTheHeldSessions() async throws {
    let h = harness()
    let c = try await connected(h)
    var offered = 0
    h.onRegistryChanged = { offered += 1 }
    let channel = h.channel(location: "ms")
    try channel.start { _ in }
    await settle()
    c.feed(#"{"type":"session-started","session":"s8","kind":"agent","location":"ms"}"#)
    await settle()
    let before = offered
    let start = try #require(c.lastReq(of: "start"))
    c.feed(#"{"type":"error","req":"\#(start)","message":"no room"}"#)
    await settle()
    #expect(h.unwatched.map(\.session) == ["s8"])
    #expect(offered > before)
  }

  /// A refused `attach` for a session this client already watches (the start's reply was
  /// lost to a reset, or an older harness): no failed row, and the refusal is logged.
  @Test func anAttachRefusedAsAlreadyAttachedLeavesNoFailedRow() async throws {
    let h = harness()
    let c = try await connected(h)
    // The start's handle watches s7.
    let first = h.channel(location: "ms")
    try first.start { _ in }
    await settle()
    c.started("s7", at: "ms")
    await settle()
    // A second handle's attach to it, refused.
    let second = h.channel(attachingTo: "s7")
    var events: [MicaChannelEvent] = []
    try second.start { events.append($0) }
    await settle()
    let attach = try #require(c.lastReq(of: "attach"))
    c.feed(
      #"{"type":"error","req":"\#(attach)","message":"already attached to s7"}"#)
    await settle()
    let diagnosed = events.contains {
      if case .output(.diagnostic) = $0 { true } else { false }
    }
    #expect(!diagnosed, "no failed row: nothing says it could not start")
    #expect(events.contains { if case .conversationDeleted = $0 { true } else { false } }, "its row goes")
    #expect(h.isWatched("s7"), "the first handle still has it")
  }

  @Test func aPaneShowsTheHarnessQueueAndDropsItWhenItEnds() {
    let pane = ProtocolPane(activityInterval: 3600)
    let mail = MicaQueuedLine(id: "q1", text: "check your macromail")
    pane.receive(.queued([mail]))
    #expect(pane.harnessQueue.lines == [mail])
    #expect(pane.transcript.queuedMessages.isEmpty, "the harness sends it, not the pane")
    pane.receive(.output(.exited(0)))
    #expect(pane.harnessQueue.lines.isEmpty)
  }

  @Test func aWatchersEntriesAreMarkedByClientAndCanBeTakenBack() async throws {
    let h = harness()
    let c = try await connected(h)
    await answerList(c, "[\(Self.agent("s3", summary: #"{"state":"working"}"#))]")
    let pane = ProtocolPane(activityInterval: 3600)
    pane.agentChannel = { h.channel(attachingTo: "s3") }
    pane.start(
      LaunchCommand.session(
        .microAgent, in: MicroSpace(url: URL(fileURLWithPath: path))))
    await settle()
    let attach = try #require(c.lastReq(of: "attach"))
    c.feed(#"{"type":"attached","req":"\#(attach)","session":"s3","kind":"agent","location":"ms"}"#)
    await settle()
    #expect(pane.queuesInHarness)

    c.feed(
      #"{"type":"session-updated","session":"s3","summary":{"state":"working","queued":[{"id":"q2","source":"watcher","client":1,"text":"and tabs"},{"id":"q3","source":"watcher","client":2,"text":"from the phone"},{"id":"q1","source":"mail","text":"check your macromail"}]}}"#
    )
    await settle()
    #expect(
      pane.harnessQueue.lines == [
        MicaQueuedLine(id: "q2", text: "and tabs", isWithdrawable: true),
        MicaQueuedLine(
          id: "q3", text: "from the phone", isWithdrawable: true, isFromAnotherClient: true,
          isAppendTarget: true),
        MicaQueuedLine(id: "q1", text: "check your macromail"),
      ], "this window is client 1; the last withdrawable entry takes an appended line")
    #expect(!pane.canPause, "nothing to pause while the harness has lines to send")

    pane.withdraw(pane.harnessQueue.lines[1])
    await settle()
    let unqueue = try #require(c.requests.last)
    #expect(unqueue["type"] as? String == "unqueue")
    #expect(unqueue["session"] as? String == "s3")
    #expect(unqueue["id"] as? String == "q3", "any watcher's entry can be taken back")
    let count = c.requests.count
    pane.withdraw(pane.harnessQueue.lines[2])
    #expect(c.requests.count == count, "mail's can't")

    c.feed(#"{"type":"error","req":"\#(unqueue["req"] as! String)","session":"s3","message":"q3 was sent"}"#)
    await settle()
    #expect(pane.transcript.entries.last?.content == .status("Not taken back: q3 was sent."))

  }

  // MARK: The window

  let notifier = FakeAttentionNotifier()
  let factory = FakeSessionPaneFactory()
  let path = "/tmp/macs-mail-root/ms"
  private var microspaceID: MicroSpace.ID { MicroSpace(url: URL(fileURLWithPath: path)).id }

  /// A window over the harness, its microspace `ms` holding `conversations`.
  private func model(
    _ conversations: [String] = [conversation], filter: AgentFilter = .allFiles,
    nodes: [(id: String, session: String)] = [(conversation, "s3")]
  ) async throws -> (AppModel, FakeConnection) {
    let model = AppModel(factory: factory, validate: { .success($0) }, notifier: notifier)
    let made = self.made
    model.makeHarness = { root in
      WindowHarness(root: root) { _, deliver in
        let connection = FakeConnection(deliver: deliver)
        made.value.append(connection)
        return connection
      }
    }
    model.openTestMacrospace(
      root.path, microspaces: [path],
      conversations: [
        path: conversations.map { Conversation(id: $0, lastActive: Date(timeIntervalSince1970: 1000), lock: .free) }
      ], filter: filter)
    let c = try await connected(try #require(model.windowHarness))
    // The mail mover's start is out from the hello on, and no run is offered a pane while a
    // start is out (084757): its reply is taken first, as the harness's would be.
    let mover = c.requests.last { $0["type"] as? String == "start" && $0["kind"] as? String == "mover" }
    if let req = mover?["req"] as? String {
      c.feed(#"{"type":"started","req":"\#(req)","session":"m1","kind":"mover","location":"."}"#)
      await settle()
    }
    await feedNavTree(c, nodes: nodes)
    return (model, c)
  }

  /// The tree the harness sends: microspace `ms`, an agent node per `(package id, session)`.
  /// A run joins its row only through the node naming its session (macs-1, 153921); the
  /// rows here are the old store's (no package), so a node's id is its conversation.
  private func feedNavTree(_ c: FakeConnection, nodes: [(id: String, session: String)]) async {
    let agents = nodes.map {
      #"{"key":"agent:\#($0.id)","kind":"agent","label":"x","children":[],"id":"\#($0.id)","session":"\#($0.session)"}"#
    }
    c.feed(
      #"{"type":"nav-root","nodes":[{"key":"ms","kind":"microspace","label":"ms","children":[],"location":"ms"}]}"#)
    c.feed(
      #"{"type":"nav-microspace","location":"ms","nodes":[\#(agents.joined(separator: ","))]}"#)
    await settle()
  }

  private func row(_ model: AppModel, _ conversation: String = conversation) throws -> Session {
    try #require(model.store.conversationRow(conversation, in: microspaceID))
  }

  @Test func aSessionStartedForMailIsAttachedAtOnceWithoutSelectingIt() async throws {
    let (model, c) = try await model(filter: .active)
    #expect(!model.isListed(try row(model)), "hidden while inactive")
    await answerList(c, "[\(Self.agent("s3", summary: #"{"state":"working","activity":"working","conversation":"\#(Self.stamp)"}"#))]")
    let attached = try row(model)
    #expect(attached.state == .starting, "a pane of its own")
    #expect(attached.harnessRun == nil, "taken by the pane")
    #expect(model.isListed(attached))
    let pane = try #require(factory.made.last)
    #expect(factory.made.count == 1)
    #expect(model.pane(for: attached.id) === pane)
    let channel = try #require(pane.agentChannel?() as? HarnessMicaChannel)
    #expect(channel.attachingTo == "s3")
    #expect(model.store.selectedSessionID != attached.id, "never selected")

    c.feed(#"{"type":"session-updated","session":"s3","summary":{"state":"approval","conversation":"\#(Self.stamp)"}}"#)
    await settle()
    #expect(factory.made.count == 1, "attached once")
  }

  /// A window put back at launch shows the agent the harness resumed (item 123420): its
  /// selected row, put back before the harness lists its sessions, shows the resumed
  /// session's pane, attached to it rather than started again: whether the first list holds
  /// it, or it starts later (maha's paced restore starts a few at once). Since 153923 the
  /// agent's columns are its row's, so the selection alone brings them back.
  @Test(arguments: [true, false])
  func aRestoredWindowShowsTheSessionTheHarnessResumed(inFirstList: Bool) async throws {
    let (model, c) = try await model()
    let item = try #require(model.placed(try row(model).id))
    let key = ItemKey.agent(microspace: microspaceID, stamp: Self.stamp)
    model.restoreSelection(.init(microspace: path, conversation: Self.conversation))
    #expect(model.selectedItemKey == key, "the agent's own row, by its conversation's stamp")
    #expect(model.selectedRow != nil)
    #expect(try row(model).state == .inactive, "launch starts none")
    #expect(factory.made.isEmpty)

    if inFirstList {
      await answerList(c, "[\(Self.agent("s3"))]")
    } else {
      await answerList(c, "[]")
      #expect(try row(model).state == .inactive)
      #expect(factory.made.isEmpty, "no pane before it starts")
      c.feed(
        #"{"type":"session-started","session":"s3","kind":"agent","location":"ms","watchers":0,"pid":4400,"summary":{"state":"idle","conversation":"\#(Self.stamp)"}}"#)
      await settle()
    }
    let resumed = try row(model)
    let pane = try #require(factory.made.last)
    #expect(factory.made.count == 1)
    #expect(
      model.store.sessions(in: microspaceID).filter { $0.conversationID == Self.conversation }.count == 1,
      "no second row")
    #expect(model.pane(for: resumed.id) === pane)
    let channel = try #require(pane.agentChannel?() as? HarnessMicaChannel)
    #expect(channel.attachingTo == "s3")
    let agentStarts = c.requests.filter { $0["type"] as? String == "start" && $0["kind"] as? String == "agent" }
    #expect(agentStarts.isEmpty, "attached, not started again")
    #expect(model.store.selectedSessionID == resumed.id)
    #expect(model.selectedItemKey == key, "still the agent's row once it runs")
    #expect(model.selectedRow != nil)
    #expect((model.deckSelection as AnyObject?) === (pane as AnyObject), "its row's conversation")
    guard case .agent(let shown, let shownPane) = model.columnContent(item) else {
      Issue.record("the column shows no agent")
      return
    }
    #expect(shown.id == resumed.id)
    #expect(shownPane === pane)
  }

  @Test func anUnwatchedRunsInactiveRowShowsItsProgress() async throws {
    let (model, c) = try await model()
    model.autoAttachedHarnessSessions = ["s3"]
    await answerList(c, "[\(Self.agent("s3", summary: #"{"state":"working","activity":"working","conversation":"\#(Self.stamp)","progress":{"done":2,"total":5,"label":"tests"}}"#))]")
    let run = try row(model)
    #expect(run.state == .inactive)
    let progress = HarnessAgentProgress(done: 2, total: 5, label: "tests")
    #expect(run.harnessRun?.progress == progress)
    #expect(SessionRowPresentation(run).progress == progress)
    // The list draws it too: the bar in Name, the words in Progress (item 074815).
    #expect(model.rowLook(of: .session(run.id)).progress == progress)
    #expect(model.listProgress(of: .session(run.id)) == progress)
    c.feed(#"{"type":"session-updated","session":"s3","summary":{"state":"working","conversation":"\#(Self.stamp)"}}"#)
    await settle()
    #expect(SessionRowPresentation(try row(model)).progress == nil, "cleared with the summary's")
    #expect(model.listProgress(of: .session(run.id)) == nil)
  }

  @Test func aRowWhoseSessionWasAttachedOnceAttachesWhenOpened() async throws {
    let (model, c) = try await model()
    // The human closed its pane while another client still watches it: not attached again
    // by itself, so the row shows it running, and opening the row attaches.
    model.autoAttachedHarnessSessions = ["s3"]
    await answerList(c, "[\(Self.agent("s3", summary: #"{"state":"working","activity":"working","conversation":"\#(Self.stamp)"}"#))]")
    let run = try row(model)
    #expect(run.state == .inactive)
    #expect(run.harnessRun == Session.HarnessRun(
      session: "s3", status: .working, isStarred: false,
      agentStatus: .waitingOnAI, staysAwake: false))
    #expect(run.status == .working)
    #expect(factory.made.isEmpty)
    c.feed(#"{"type":"session-updated","session":"s3","summary":{"state":"approval","conversation":"\#(Self.stamp)"}}"#)
    await settle()
    #expect(try row(model).status == .approval)

    let id = try row(model).id
    model.select(id)
    let pane = try #require(factory.made.last)
    #expect(model.pane(for: id) === pane)
    #expect(try row(model).state == .starting)
    #expect(try row(model).harnessRun == nil, "taken by the pane")
    let channel = try #require(pane.agentChannel?() as? HarnessMicaChannel)
    #expect(channel.attachingTo == "s3")
    #expect(model.store.selectedSessionID == id)
  }

  /// A row comes only from the listing (macs-1, 142506): a session no node names has no
  /// row and no pane, and no placeholder row is made for it. It joins its row when a node
  /// names it.
  @Test func aSessionNoNodeNamesGetsNoRowUntilItsNodeComes() async throws {
    let (model, c) = try await model()
    let before = model.store.selectedSessionID
    c.feed(#"{"type":"session-started","session":"s4","kind":"agent","location":"ms","summary":{"state":"working"}}"#)
    await settle()
    #expect(factory.made.isEmpty, "no node names it: no pane")
    #expect(model.store.sessions(in: microspaceID).count == 1, "and no placeholder row")

    // The node's arrival alone re-offers the run (194329): no registry change follows it.
    await feedNavTree(c, nodes: [(Self.conversation, "s4")])
    await settle()
    let pane = try #require(factory.made.last, "its node names it: the row's pane")
    let channel = try #require(pane.agentChannel?() as? HarnessMicaChannel)
    #expect(channel.attachingTo == "s4")
    #expect(model.store.sessions(in: microspaceID).count == 1, "the listed row, not a second")
    #expect(model.pane(for: try row(model).id) === pane)
    #expect(model.store.selectedSessionID == before, "never selected")
  }

  @Test func aTerminalAnotherClientStartedIsNeverAttached() async throws {
    let (model, c) = try await model()
    let before = model.store.sessions(in: microspaceID).count
    c.feed(#"{"type":"session-started","session":"t2","kind":"terminal","location":"ms","summary":{"rows":40,"cols":120,"controller":2,"cwd":"/tmp/macs-mail-root/ms/docs"}}"#)
    await settle()
    #expect(factory.made.isEmpty, "no pane (macs-20)")
    #expect(model.store.sessions(in: microspaceID).count == before, "no row")
  }

  @Test func aSessionOutsideTheListedMicrospacesIsLeftAlone() async throws {
    let (_, c) = try await model()
    c.feed(#"{"type":"session-started","session":"s5","kind":"agent","location":"elsewhere","summary":{}}"#)
    await settle()
    #expect(factory.made.isEmpty)
  }

  @Test func aStampNotListedYetReListsItsMicrospaceOnce() async throws {
    var lists = 0
    let (model, c) = try await model([])
    model.listConversations = { _ in
      lists += 1
      return [Conversation(id: Self.conversation, lastActive: nil, lock: .free)]
    }
    await answerList(c, "[\(Self.agent("s3"))]")
    #expect(lists == 1)
    let pane = try #require(model.pane(for: try row(model).id), "its row, attached")
    #expect((pane.agentChannel?() as? HarnessMicaChannel)?.attachingTo == "s3")
    c.feed(#"{"type":"session-updated","session":"s3","summary":{"state":"idle","conversation":"\#(Self.stamp)"}}"#)
    await settle()
    #expect(lists == 1, "not re-read for a stamp it already has")
  }

  @Test func mailHeldElsewhereMarksTheRowAndNotifies() async throws {
    let (model, c) = try await model()
    c.feed(
      #"{"type":"mail-waiting","microspace":"ms","conversation":"\#(Self.conversation)","count":2,"reason":"held-elsewhere"}"#
    )
    await settle()
    let id = try row(model).id
    #expect(model.mail.isMarked(id))
    #expect(model.mail.markedRows(in: microspaceID) == [id])
    #expect(model.mail.hasMail(in: microspaceID))
    #expect(model.attentionCount >= 1, "a place in the Dock badge")
    #expect(notifier.notifiedMail.count == 1)
    #expect(notifier.notifiedMail.last?.body == "2 messages for tabs, which is active in another app")

    c.feed(
      #"{"type":"mail-waiting","microspace":"ms","conversation":"\#(Self.conversation)","count":2,"reason":"held-elsewhere"}"#
    )
    await settle()
    #expect(notifier.notifiedMail.count == 1, "the same report doesn't notify again")

    model.showMail(in: microspaceID)
    #expect(model.store.selectedSessionID == id, "the notification's click selects the row")

    c.feed(#"{"type":"mail-cleared","microspace":"ms","conversation":"\#(Self.conversation)"}"#)
    await settle()
    #expect(!model.mail.isMarked(id))
    #expect(notifier.withdrawnMail.contains(microspaceID))
  }

  /// fx-macromail 0.9.0 reports a conversation by its stamp; an older full name, or one
  /// whose slug has changed since, marks the same row.
  @Test(arguments: [
    "2026-11-07-101010+1100", "2026-11-07-101010+1100-tabs", "2026-11-07-101010+1100-old-name",
  ])
  func mailMarksTheRowItsStampNames(_ named: String) async throws {
    let (model, c) = try await model()
    c.feed(
      #"{"type":"mail-waiting","microspace":"ms","conversation":"\#(named)","count":1,"reason":"stopped"}"#
    )
    await settle()
    let id = try row(model).id
    #expect(model.mail.markedRows(in: microspaceID) == [id])
    #expect(!model.mail.isMarkedWithoutRow(microspaceID))
    c.feed(#"{"type":"mail-cleared","microspace":"ms","conversation":"\#(named)"}"#)
    await settle()
    #expect(!model.mail.isMarked(id))
  }

  @Test func mailForANewConversationThatWouldntStartMarksTheHeader() async throws {
    let (model, c) = try await model()
    c.feed(#"{"type":"mail-waiting","microspace":"ms","count":1,"reason":"no-agent"}"#)
    await settle()
    #expect(model.mail.isMarkedWithoutRow(microspaceID))
    #expect(notifier.notifiedMail.last?.body == "1 message in its inbox")
  }

  // MARK: Which mail gives a banner (015351)

  @Test func aStoppedKeyMarksTheRowButPostsNoBanner() async throws {
    let (model, c) = try await model()
    c.feed(
      #"{"type":"mail-waiting","microspace":"ms","conversation":"\#(Self.conversation)","count":1,"reason":"stopped"}"#
    )
    await settle()
    #expect(model.mail.isMarked(try row(model).id), "the mark stays")
    #expect(model.attentionCount >= 1, "and the Dock badge")
    #expect(notifier.notifiedMail.isEmpty)
  }

  @Test func aNoAgentKeyOfANonRecipientPostsNoBanner() async throws {
    let (model, c) = try await model()
    model.reportedRecipients[microspaceID] = "2026-01-01-000000+1100"
    c.feed(
      #"{"type":"mail-waiting","microspace":"ms","conversation":"\#(Self.conversation)","count":1,"reason":"no-agent"}"#
    )
    await settle()
    #expect(model.mail.isMarked(try row(model).id))
    #expect(notifier.notifiedMail.isEmpty)
  }

  @Test func aNoAgentKeyOfTheRecipientStillNotifies() async throws {
    let (model, c) = try await model()
    model.reportedRecipients[microspaceID] = Self.stamp
    c.feed(
      #"{"type":"mail-waiting","microspace":"ms","conversation":"\#(Self.conversation)","count":1,"reason":"no-agent"}"#
    )
    await settle()
    #expect(notifier.notifiedMail.count == 1)
  }

  @Test func aChangedStageWithTheSameCountPostsNoSecondBanner() async throws {
    let (model, c) = try await model()
    model.reportedRecipients[microspaceID] = Self.stamp
    let waiting =
      #"{"type":"mail-waiting","microspace":"ms","conversation":"\#(Self.conversation)","count":1,"reason":"no-agent"}"#
    c.feed(waiting)
    await settle()
    #expect(notifier.notifiedMail.count == 1)
    // The archive drops the agent's row: the key's stage goes from ended(row) to ended(nil).
    model.store.removeSession(try row(model).id)
    // Any later report (a stopped one gives no banner itself) applies the board again.
    c.feed(
      #"{"type":"mail-waiting","microspace":"ms","conversation":"2026-02-02-020202+1100","count":1,"reason":"stopped"}"#
    )
    await settle()
    #expect(notifier.notifiedMail.count == 1, "the stage changed, the count did not")
  }

  @Test func aKeyThatBecomesWantedAtTheSameCountNotifies() async throws {
    let (model, c) = try await model()
    model.reportedRecipients[microspaceID] = "2026-01-01-000000+1100"
    let waiting =
      #"{"type":"mail-waiting","microspace":"ms","conversation":"\#(Self.conversation)","count":1,"reason":"no-agent"}"#
    c.feed(waiting)
    await settle()
    #expect(notifier.notifiedMail.isEmpty, "not the recipient yet")
    // The mover's report names it the recipient; a later report applies the board again.
    model.reportedRecipients[microspaceID] = Self.stamp
    c.feed(
      #"{"type":"mail-waiting","microspace":"ms","conversation":"2026-02-02-020202+1100","count":1,"reason":"stopped"}"#
    )
    await settle()
    #expect(notifier.notifiedMail.count == 1)
  }

  @Test func aHigherCountNotifiesAgain() async throws {
    let (model, c) = try await model()
    model.reportedRecipients[microspaceID] = Self.stamp
    for count in [1, 2] {
      c.feed(
        #"{"type":"mail-waiting","microspace":"ms","conversation":"\#(Self.conversation)","count":\#(count),"reason":"no-agent"}"#
      )
      await settle()
    }
    #expect(notifier.notifiedMail.count == 2)
  }

  @Test func bannerWantedByReason() {
    let w = AppModel.bannerWanted
    #expect(!w(.stopped, "c", true))
    #expect(!w(.noAgent, "c", false))
    #expect(w(.noAgent, "c", true))
    #expect(w(.noAgent, nil, false), "mail for a new conversation")
    #expect(w(.heldElsewhere, "c", false))
    #expect(w(.other("x"), "c", false))
  }

  @Test func aSummarysMailShowsOnTheFolder() async throws {
    let (model, c) = try await model()
    #expect(!model.mail.hasMail(in: microspaceID))
    await answerList(c, "[\(Self.agent("s3", summary: #"{"state":"working","mail":1,"conversation":"\#(Self.stamp)"}"#))]")
    #expect(model.mail.hasMail(in: microspaceID))
    #expect(model.mail.markedCount == 0, "posted mail is no mark")
  }

  // MARK: An agent waits for a slow hub (220501)

  /// The 30 s timer is a note, not a failure: the agent's handle waits for the reply.
  @Test func anAgentStartPastTheTimerWaitsAndTakesALateReply() async throws {
    let h = harness()
    h.requestTimeout = .milliseconds(150)
    let c = try await connected(h)
    let channel = h.channel(location: "ms")
    var texts: [String] = []
    try channel.start { event in
      if case .output(.diagnostic(let text)) = event { texts.append(text) }
    }
    await settle()
    let req = try #require(c.lastReq(of: "start"))
    await waitUntil { texts.contains { $0.contains("still waiting") } }
    try await Task.sleep(for: .milliseconds(500))  // a few timer periods: the note must not repeat
    #expect(!channel.isFinished, "no failure for a slow answer")
    #expect(texts.filter { $0.contains("still waiting") }.count == 1, "\(texts)")
    c.feed(#"{"type":"started","req":"\#(req)","session":"a1","kind":"agent","location":"ms","pid":4300}"#)
    await settle()
    #expect(h.isWatched("a1"), "the late reply is the handle's own")
    #expect(!channel.isFinished)
  }

  /// A hub that never answers: the wait ends at the ceiling, with the message naming the hub.
  @Test func anAgentStartThatNeverGetsAnAnswerFailsAtTheCeiling() async throws {
    let h = harness()
    h.requestTimeout = .milliseconds(100)
    h.requestCeiling = .milliseconds(400)
    let c = try await connected(h)
    let channel = h.channel(location: "ms")
    var texts: [String] = []
    var exits: [Int32?] = []
    try channel.start { event in
      if case .output(.diagnostic(let text)) = event { texts.append(text) }
      if case .output(.exited(let code)) = event { exits.append(code) }
    }
    await settle()
    _ = try #require(c.lastReq(of: "start"))
    try await Task.sleep(for: .milliseconds(250))
    await settle()
    c.feed(#"{"type":"session-started","session":"s8","kind":"agent","location":"ms"}"#)
    await settle()
    #expect(h.unwatched.map(\.session) == ["s8"], "offered once the timer released the counts")
    await waitUntil { channel.isFinished }
    #expect(channel.isFinished, "given up at the ceiling")
    #expect(exits.count == 1, "one exit: \(exits)")
    #expect(texts.contains { $0.contains("no answer in") }, "\(texts)")
    #expect(h.unwatched.map(\.session) == ["s8"], "still offered once the hold has ended")
  }

  /// The session ends before its late reply: the row's end is not lost.
  @Test func anAgentThatEndsBeforeItsLateReplyEndsItsHandle() async throws {
    let h = harness()
    h.requestTimeout = .milliseconds(100)
    let c = try await connected(h)
    let channel = h.channel(location: "ms")
    var exits: [Int32?] = []
    try channel.start { event in
      if case .output(.exited(let code)) = event { exits.append(code) }
    }
    await settle()
    let req = try #require(c.lastReq(of: "start"))
    try await Task.sleep(for: .milliseconds(400))
    await settle()
    c.feed(#"{"type":"session-ended","session":"a1","reason":"exited","code":2}"#)
    await settle()
    c.feed(#"{"type":"started","req":"\#(req)","session":"a1","kind":"agent","location":"ms","pid":4300}"#)
    await settle()
    #expect(channel.isFinished, "the early end is kept for the waiting handle")
    #expect(exits == [2], "\(exits)")
  }

  /// After the timer, a late session in the registry gets no second attach while the row's
  /// handle waits (the app's own check, a live row, is in `AppModelRestartTests`).
  @Test func aWaitingAgentsLateSessionGetsNoSecondAttach() async throws {
    let h = harness()
    h.requestTimeout = .milliseconds(100)
    let c = try await connected(h)
    let channel = h.channel(location: "ms")
    try channel.start { _ in }
    await settle()
    let req = try #require(c.lastReq(of: "start"))
    try await Task.sleep(for: .milliseconds(400))
    await settle()
    c.feed(#"{"type":"session-started","session":"a1","kind":"agent","location":"ms"}"#)
    await settle()
    #expect(!c.requests.contains { $0["type"] as? String == "attach" }, "no attach of its own")
    c.feed(#"{"type":"started","req":"\#(req)","session":"a1","kind":"agent","location":"ms","pid":4300}"#)
    await settle()
    #expect(h.isWatched("a1"))
    #expect(!c.requests.contains { $0["type"] as? String == "attach" }, "still no attach")
  }
}
