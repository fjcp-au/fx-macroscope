import Foundation
import MacroHarness
import MicroProtocol
import Testing

@testable import fx_macroscope
import MacsModel
import MacsTestSupport

/// Lets the harness's calls (each written from a task that awaits the client) and every
/// main-queue hop queued so far, and the ones they queue, run: short sleeps interleaved
/// with main-queue hops.
@MainActor
func settleMainQueue() async {
  for _ in 0..<6 {
    try? await Task.sleep(for: .milliseconds(3))
    await withCheckedContinuation { done in DispatchQueue.main.async { done.resume() } }
  }
}

/// Waits for `condition` by polling, up to a generous ceiling, never a tight wall-clock
/// one: a loaded full run can stall a test for tens of seconds (080728). Returns whether
/// it came true.
@MainActor
@discardableResult
func waitUntil(
  ceiling: Duration = .seconds(120), _ condition: @MainActor () -> Bool
) async -> Bool {
  let deadline = ContinuousClock.now + ceiling
  while !condition(), ContinuousClock.now < deadline {
    try? await Task.sleep(for: .milliseconds(50))
    await settleMainQueue()
  }
  return condition()
}

/// Agent sessions through the window's macro harness (step 5 of the macro harness):
/// `WindowHarness` over a fake connection, the pane it drives, and which sessions the
/// app routes through it.
@MainActor
struct WindowHarnessTests {
  /// A harness that never runs: what the client writes is recorded, and the test feeds
  /// the harness's lines through `feed`.
  final class FakeConnection: HarnessConnection, @unchecked Sendable {
    /// What the client wrote.
    final class Lines: @unchecked Sendable {
      private let lock = NSLock()
      private var lines: [String] = []
      private var closed = false
      var all: [String] { lock.withLock { lines } }
      /// As the real process: once its stdin is closed, a write goes nowhere.
      func append(_ line: String) { lock.withLock { if !closed { lines.append(line) } } }
      func close() { lock.withLock { closed = true } }
    }

    private let lock = NSLock()
    private let lines = Lines()
    private var _closed = false
    let client: HarnessClient
    let deliver: @Sendable (HarnessProcess.Event) -> Void
    var pid: pid_t? = 4242

    init(deliver: @escaping @Sendable (HarnessProcess.Event) -> Void) {
      self.deliver = deliver
      let lines = self.lines
      client = HarnessClient(write: lines.append, deliver: { deliver(.message($0)) })
    }

    var written: [String] { lines.all }
    var closed: Bool { lock.withLock { _closed } }
    var processID: pid_t? { closed ? nil : pid }

    func start() throws {}
    func close() {
      lines.close()
      lock.withLock { _closed = true }
    }

    /// One line from the harness.
    func feed(_ line: String) { client.receive(line: line) }

    /// The written requests, as objects.
    var requests: [[String: Any]] {
      written.compactMap {
        try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any]
      }
    }

    func lastReq(of type: String) -> String? {
      requests.last { $0["type"] as? String == type }?["req"] as? String
    }

    /// The harness's `started` for the start at `location`, naming its MICA `pid`.
    func started(_ session: String, at location: String, pid: pid_t = 4300) {
      let req = requests.last {
        $0["type"] as? String == "start" && $0["location"] as? String == location
      }?["req"] as? String ?? "?"
      feed(
        #"{"type":"started","req":"\#(req)","session":"\#(session)","kind":"agent","location":"\#(location)","pid":\#(pid)}"#
      )
    }
  }

  let root = URL(fileURLWithPath: "/tmp/macs-harness-root")
  var connections: [FakeConnection] { made.value }
  private let made = Made()

  final class Made { var value: [FakeConnection] = [] }

  /// A harness over fake connections.
  private func harness() -> WindowHarness {
    let made = self.made
    let harness = WindowHarness(root: root) { _, deliver in
      let connection = FakeConnection(deliver: deliver)
      made.value.append(connection)
      return connection
    }
    return harness
  }

  /// Lets every main-queue hop queued so far (and the ones they queue) run.
  private func settle() async { await settleMainQueue() }

  private func command() -> LaunchCommand {
    LaunchCommand.session(
      .microAgent, in: MicroSpace(url: root.appendingPathComponent("ms")))
  }

  /// A pane whose agent session runs through `harness`, started.
  private func pane(_ harness: WindowHarness, location: String = "ms") async -> ProtocolPane {
    let pane = ProtocolPane(activityInterval: 3600)
    pane.agentChannel = { harness.channel(location: location) }
    pane.start(command())
    await settle()
    return pane
  }

  private func event(_ session: String, _ payload: String) -> String {
    #"{"type":"event","session":"\#(session)","payload":\#(payload)}"#
  }

  private static let hello =
    #"{"type":"hello","protocol":2,"version":"1.70.0","features":["replay-requests","live-entries"]}"#
  private static let prompt =
    #"{"type":"prompt","percent":3,"marker":"","time":"t","provider":"p","conversation":"c"}"#

  // MARK: The main-thread hop (115728)

  /// A burst of the harness's lines reaches the main thread in a few hops, not one block
  /// queued per line: the queue's backlog stays small while the main thread is busy.
  @Test func aBurstOfLinesTakesFewMainHops() async throws {
    let h = harness()
    _ = await pane(h)
    let c = try #require(connections.first)
    let before = (events: h.traffic.events, hops: h.traffic.hops)
    let lines = 1000
    let deliver = c.deliver
    await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
      DispatchQueue.global().async {
        for line in 0..<lines { deliver(.stderr("line \(line)")) }
        done.resume()
      }
    }
    await settle()
    let events = h.traffic.events - before.events
    let hops = h.traffic.hops - before.hops
    print("MEASURE: \(hops) main-queue hops for \(events) harness lines")
    #expect(events == lines)
    #expect(hops <= 10)
  }

  // MARK: Locations and payloads

  @Test func locationsAreRelativeToTheRoot() {
    let h = harness()
    #expect(h.location(of: root) == ".")
    #expect(h.location(of: root.appendingPathComponent("a/b")) == "a/b")
    #expect(h.location(of: URL(fileURLWithPath: "/elsewhere")) == nil)
  }

  @Test func thePayloadNamesTheConversationAndNeverACore() {
    let h = harness()
    #expect(h.channel(location: "ms").payload == nil)
    #expect(h.channel(location: "ms", conversation: "dev").payload == #"{"conversation":"dev"}"#)
    #expect(
      h.channel(location: "ms", conversation: "dev", cwd: "crates/core").payload
        == #"{"conversation":"dev","cwd":"crates/core"}"#)
    #expect(h.channel(location: "ms", cwd: ".").payload == nil, "the root is the default")
  }

  @Test func aNewAgentStartedInAFolderNamesItAsItsHomeToo() {
    let h = harness()
    #expect(
      h.channel(location: "ms", cwd: "docs", home: "docs").payload
        == #"{"cwd":"docs","home":"docs"}"#)
    #expect(h.channel(location: "ms", cwd: ".", home: ".").payload == nil, "the root home is the default")
    let payload = WindowHarness.agentStartPayload(conversation: "dev", cwd: nil, home: "x")
    #expect(payload["home"] as? String == "x")
    #expect(payload["cwd"] == nil)
  }

  /// 103935: a new agent started on a file names the file and the view its column shows.
  @Test func aNewAgentOnAFileNamesTheFileAndItsView() {
    let h = harness()
    let editor = FileStart(path: "docs/notes.md", view: .editor)
    #expect(
      h.channel(location: "ms", file: editor).payload
        == #"{"file":"docs/notes.md","view":"editor"}"#)
    let viewer = FileStart(path: "docs/notes.md", view: .viewer)
    #expect(
      h.channel(location: "ms", conversation: "dev", file: viewer).payload
        == #"{"conversation":"dev","file":"docs/notes.md","view":"viewer"}"#)
  }

  // MARK: A pane over the harness

  @Test func aPaneStartsASessionAndDrawsItsEvents() async throws {
    let h = harness()
    let pane = await pane(h)
    let c = try #require(connections.first)
    let start = try #require(c.requests.first)
    #expect(start["type"] as? String == "start")
    #expect(start["kind"] as? String == "agent")
    #expect(start["location"] as? String == "ms")
    c.started("s1", at: "ms")
    await settle()
    c.feed(event("s1", Self.hello))
    c.feed(event("s1", Self.prompt))
    await settle()
    #expect(pane.transcript.features.contains(MicaFeature.liveEntries))
    #expect(pane.transcript.gate == .prompt)

    // Live entries: the submission shows at once, and MICA's `entry` claims its row rather than
    // drawing another (scopekit 25, item 153645).
    #expect(pane.submit("hello there"))
    await settle()
    let input = try #require(c.requests.last)
    #expect(input["type"] as? String == "input")
    #expect(input["session"] as? String == "s1")
    let sent = pane.transcript.entries.filter { $0.content == .submission("hello there") }
    #expect(sent.count == 1, "the sent line shows at once")
    #expect(pane.transcript.pendingSubmissionRows == sent.map(\.id))
    c.feed(event("s1", #"{"type":"entry","entry":{"kind":"user","seq":3,"at":"t","text":"hello there\n\n[cwd: $/]"}}"#))
    await settle()
    #expect(pane.transcript.entries.last?.content == .submission("hello there"))
    #expect(
      pane.transcript.entries.filter { $0.content == .submission("hello there") }.count == 1,
      "the echo claims the row")
    #expect(pane.transcript.pendingSubmissionRows.isEmpty)
  }

  @Test func aSubmissionThatLosesTheRaceIsQueued() async throws {
    let h = harness()
    let pane = await pane(h)
    let c = try #require(connections.first)
    c.started("s1", at: "ms")
    await settle()
    c.feed(event("s1", Self.hello))
    c.feed(event("s1", Self.prompt))
    await settle()
    pane.draft = "typed since"
    #expect(pane.submit("try this"))
    await settle()
    let sent = { pane.transcript.entries.filter { $0.content == .submission("try this") } }
    #expect(sent().count == 1, "the sent line shows at once")
    let req = try #require(c.lastReq(of: "input"))
    c.feed(#"{"type":"error","req":"\#(req)","session":"s1","message":"the `prompt` gate was already answered"}"#)
    await settle()
    let queue = try #require(c.requests.last)
    #expect(queue["type"] as? String == "queue")
    #expect(queue["session"] as? String == "s1")
    #expect(queue["text"] as? String == "try this")
    #expect(pane.draft == "typed since", "the field is left alone")
    #expect(pane.transcript.returnedText == nil)
    // Its row goes, so the queue's echo draws it where it really happens (item 102447).
    #expect(sent().isEmpty, "the queued line's sent row is withdrawn")
    #expect(pane.transcript.pendingSubmissionRows.isEmpty)
  }

  /// macs-10: a confirmed Start's `start` lifts the agent's stop; any other leaves it out.
  @Test func aStartThatLiftsAStopSaysSo() async throws {
    let h = harness()
    let panes = [false, true].map { lift in
      let pane = ProtocolPane(activityInterval: 3600)
      pane.agentChannel = { h.channel(location: lift ? "lifted" : "ms", liftStop: lift) }
      pane.start(command())
      return pane
    }
    await settle()
    #expect(panes.count == 2)
    let c = try #require(connections.first)
    let starts = c.requests.filter { $0["type"] as? String == "start" }
    let plain = try #require(starts.first { $0["location"] as? String == "ms" })
    let lifted = try #require(starts.first { $0["location"] as? String == "lifted" })
    #expect(plain["lift_stop"] == nil)
    #expect(lifted["lift_stop"] as? Bool == true)
  }

  // MARK: Pausing (fx-macroharness 1.5.0)

  /// A pane over the harness, idle at MICA's prompt.
  private func idlePane(_ h: WindowHarness) async throws -> (ProtocolPane, FakeConnection) {
    let pane = await pane(h)
    let c = try #require(connections.first)
    c.started("s1", at: "ms")
    await settle()
    c.feed(event("s1", Self.hello))
    c.feed(event("s1", #"{"type":"title","activity":"idle"}"#))
    c.feed(event("s1", Self.prompt))
    await settle()
    return (pane, c)
  }

  @Test func aHarnessSessionsPauseIsTheHarnesss() async throws {
    let (pane, c) = try await idlePane(harness())
    #expect(pane.canPause)
    #expect(pane.pause())
    await settle()
    let pause = try #require(c.requests.last)
    #expect(pause["type"] as? String == "pause")
    #expect(pause["session"] as? String == "s1")
    #expect(!c.requests.contains { $0["type"] as? String == "input" }, "no blank Enters of its own")
    #expect(pane.isPausing, "asked")
    #expect(!pane.canPause, "one pause at a time")

    let req = try #require(c.lastReq(of: "pause"))
    c.feed(#"{"type":"pausing","req":"\#(req)","session":"s1"}"#)
    c.feed(#"{"type":"session-updated","session":"s1","summary":{"state":"idle","pausing":true}}"#)
    await settle()
    #expect(pane.isPausing, "the summary says it's going")
    c.feed(#"{"type":"session-updated","session":"s1","summary":{"state":"paused"}}"#)
    await settle()
    #expect(!pane.isPausing, "MICA is away")
  }

  @Test func aSummarysHomeReachesTheRowOncePerChange() async throws {
    let (pane, c) = try await idlePane(harness())
    var homes: [String] = []
    pane.onEvent = { if case .homeChanged(let home) = $0 { homes.append(home) } }
    c.feed(#"{"type":"session-updated","session":"s1","summary":{"state":"idle","home":"docs"}}"#)
    await settle()
    #expect(homes == ["docs"])
    c.feed(#"{"type":"session-updated","session":"s1","summary":{"state":"busy","home":"docs"}}"#)
    c.feed(#"{"type":"session-updated","session":"s1","summary":{"state":"idle"}}"#)
    await settle()
    #expect(homes == ["docs"], "unchanged, or not said: nothing new")
    c.feed(#"{"type":"session-updated","session":"s1","summary":{"state":"idle","home":"src"}}"#)
    await settle()
    #expect(homes == ["docs", "src"])
  }

  @Test func aRefusedPauseWasntInactive() async throws {
    let (pane, c) = try await idlePane(harness())
    #expect(pane.pause())
    await settle()
    let req = try #require(c.lastReq(of: "pause"))
    c.feed(#"{"type":"error","req":"\#(req)","session":"s1","message":"s1 has a line queued"}"#)
    await settle()
    #expect(!pane.isPausing, "refused: nothing going")
    #expect(pane.canPause, "and Pause still applies as far as the pane can tell")
  }

  @Test func aPauseWhoseSummaryCameAndWentInASecondStillEnds() async throws {
    // The summary is coalesced: a pause that begins and ends within a second may never
    // show `pausing` at all. The reply alone ends the asking.
    let (pane, c) = try await idlePane(harness())
    #expect(pane.pause())
    await settle()
    let req = try #require(c.lastReq(of: "pause"))
    c.feed(#"{"type":"pausing","req":"\#(req)","session":"s1"}"#)
    await settle()
    #expect(!pane.isPausing)
  }

  @Test func aLineTheHarnessWontQueueGoesBackInTheField() async throws {
    let h = harness()
    let pane = await pane(h)
    let c = try #require(connections.first)
    c.started("s1", at: "ms")
    await settle()
    c.feed(event("s1", Self.hello))
    await settle()
    #expect(pane.transcript.gate != .prompt)
    pane.draft = "typed since"
    #expect(pane.queue("try this"))
    await settle()
    #expect(pane.transcript.queuedMessages.isEmpty, "the harness's queue, not the pane's")
    let req = try #require(c.lastReq(of: "queue"))
    c.feed(#"{"type":"error","req":"\#(req)","session":"s1","message":"no such session"}"#)
    await settle()
    #expect(pane.draft == "try this\ntyped since")
    #expect(pane.transcript.returnedText?.text == "try this")
    #expect(pane.transcript.entries.last?.content == .status("Not sent: no such session."))
  }

  /// The summary's queue reaches the composer's list, and its cancel unqueues (backlog
  /// 20261121203648; from the file agents' tests, 103935).
  @Test func theSummarysQueueReachesTheListAndItsCancelUnqueues() async throws {
    let h = harness()
    let pane = await pane(h)
    let c = try #require(connections.first)
    c.started("s1", at: "ms")
    await settle()
    c.feed(event("s1", Self.hello))
    await settle()
    #expect(pane.queuesInHarness)
    c.feed(
      #"{"type":"session-updated","session":"s1","summary":{"queued":[{"id":"q1","source":"watcher","text":"try this"}]}}"#
    )
    await settle()
    #expect(pane.harnessQueue.lines.map(\.id) == ["q1"])
    pane.withdraw(try #require(pane.harnessQueue.lines.first))
    await settle()
    let unqueue = try #require(c.requests.last { $0["type"] as? String == "unqueue" })
    #expect(unqueue["session"] as? String == "s1")
    #expect(unqueue["id"] as? String == "q1")
  }

  @Test func aLineJoinsTheQueuedMessageUnlessAskedForANewOne() async throws {
    let h = harness()
    let pane = await pane(h)
    let c = try #require(connections.first)
    c.started("s1", at: "ms")
    await settle()
    c.feed(event("s1", Self.hello))
    await settle()
    #expect(pane.appendTarget == nil)
    #expect(pane.queue("first"))
    await settle()
    let first = try #require(c.requests.last { $0["type"] as? String == "queue" })
    #expect(first["append"] == nil, "nothing to add to: a new entry")
    c.feed(
      #"{"type":"session-updated","session":"s1","summary":{"queued":[{"id":"q1","source":"watcher","text":"first"},{"id":"q2","source":"mail","text":"check your macromail"}]}}"#
    )
    await settle()
    #expect(pane.appendTarget?.id == "q1", "the last watcher entry, not mail's")
    func lastQueue() -> [String: Any]? { c.requests.last { $0["type"] as? String == "queue" } }
    #expect(pane.queue("second"))
    await settle()
    #expect(lastQueue()?["text"] as? String == "second")
    #expect(lastQueue()?["append"] as? Bool == true)
    #expect(pane.queue("third", asNew: true))
    await settle()
    #expect(lastQueue()?["text"] as? String == "third")
    #expect(lastQueue()?["append"] == nil)
    #expect(pane.queue("$ ls"))
    await settle()
    #expect(lastQueue()?["append"] == nil, "a $ line always goes alone")
  }

  @Test func aQueuedMessageCarriesTheEditorContextTheChipShows() async throws {
    let h = harness()
    let pane = await pane(h)
    let c = try #require(connections.first)
    c.started("s1", at: "ms")
    await settle()
    c.feed(
      event(
        "s1",
        #"{"type":"hello","protocol":2,"version":"1.95.0","features":["editor-context","replay-requests"]}"#
      ))
    await settle()
    #expect(pane.transcript.gate != .prompt)
    // Off (the default): no editor_context goes up. Then on: today's behaviour. One
    // test, in order. The pane asks its macrospace's `send-editor-context` (macs-5).
    pane.sendsEditorContext = { false }
    #expect(pane.queue("quiet", editorContext: .viewer(path: "docs/c1.svg")))
    await settle()
    let quiet = try #require(c.requests.last { $0["type"] as? String == "queue" })
    #expect(quiet["editor_context"] == nil, "off: none sent")
    pane.sendsEditorContext = { true }
    #expect(pane.queue("thicker", editorContext: .viewer(path: "docs/c1.svg")))
    await settle()
    let sent = try #require(c.requests.last { $0["type"] as? String == "queue" })
    #expect(sent["text"] as? String == "thicker")
    let context = try #require(sent["editor_context"] as? [String: Any])
    #expect(context["kind"] as? String == "viewer")
    #expect(context["path"] as? String == "docs/c1.svg")
    #expect(sent["shell"] == nil)
    // A `/command` goes without it, as a line at the prompt would.
    #expect(pane.queue("/compact", editorContext: .viewer(path: "docs/c1.svg")))
    await settle()
    let command = try #require(c.requests.last { $0["type"] as? String == "queue" })
    #expect(command["editor_context"] == nil)
  }

  /// An attached agent's message carries its file's context whatever
  /// `send-editor-context` says (084231, 103935); a `$` line still goes without it.
  @Test func anAttachedAgentsMessageCarriesItsFilesContextWithTheSettingOff() async throws {
    let h = harness()
    let pane = await pane(h)
    let c = try #require(connections.first)
    c.started("s1", at: "ms")
    await settle()
    c.feed(
      event(
        "s1",
        #"{"type":"hello","protocol":2,"version":"1.95.0","features":["editor-context","replay-requests"]}"#
      ))
    await settle()
    let own = try #require(
      EditorContext.editor(
        path: "notes.txt", text: "one\ntwo\n", selected: NSRange(location: 4, length: 3), rev: 7))
    pane.ownFileContext = { own }
    pane.sendsEditorContext = { false }
    #expect(pane.queue("look", editorContext: own))
    await settle()
    let sent = try #require(c.requests.last { $0["type"] as? String == "queue" })
    let context = try #require(sent["editor_context"] as? [String: Any])
    #expect(context["path"] as? String == "notes.txt")
    #expect(context["rev"] as? Int == 7)
    #expect(pane.queue("$ ls", editorContext: own))
    await settle()
    let line = try #require(c.requests.last { $0["type"] as? String == "queue" })
    #expect(line["editor_context"] == nil, "a `$` line: no context")
  }

  @Test func aSwitchClearsThePanel() async throws {
    let h = harness()
    let pane = await pane(h)
    let c = try #require(connections.first)
    c.started("s1", at: "ms")
    await settle()
    for line in [
      Self.hello,
      #"{"type":"history-begin","conversation":"one","reason":"start"}"#,
      #"{"type":"history","entry":{"kind":"user","seq":1,"at":"t","text":"old"}}"#,
      #"{"type":"history-done","omitted":0}"#,
      #"{"type":"history-begin","conversation":"two","reason":"switch"}"#,
      #"{"type":"history","entry":{"kind":"user","seq":1,"at":"t","text":"new"}}"#,
      #"{"type":"history-done","omitted":0}"#,
    ] {
      c.feed(event("s1", line))
    }
    await settle()
    let contents = pane.transcript.entries.map(\.content)
    #expect(!contents.contains(.submission("old")))
    #expect(contents.contains(.submission("new")))
  }

  /// 080940: an end by the idle rule is made on purpose, so it reads Exited (code 0), not
  /// Failed; an end for an unknown reason still has no code.
  @Test(arguments: [("idle", Int32?.some(0)), ("some-new-reason", Int32?.none)])
  func anEndByTheHarnessGivesItsExitCode(reason: String, expected: Int32?) async throws {
    let h = harness()
    let pane = await pane(h)
    var exits: [Int32?] = []
    pane.onEvent = { if case .exited(let code) = $0 { exits.append(code) } }
    let c = try #require(connections.first)
    c.started("s1", at: "ms")
    await settle()
    c.feed(#"{"type":"session-ended","session":"s1","reason":"\#(reason)"}"#)
    await settle()
    #expect(exits == [expected])
  }

  @Test func closingDetachesAndTheEndExits() async throws {
    let h = harness()
    let pane = await pane(h)
    var exits: [Int32?] = []
    pane.onEvent = { if case .exited(let code) = $0 { exits.append(code) } }
    let c = try #require(connections.first)
    c.started("s1", at: "ms")
    await settle()
    pane.terminate()
    await settle()
    let detach = try #require(c.requests.last)
    #expect(detach["type"] as? String == "detach")
    #expect(detach["session"] as? String == "s1")
    c.feed(#"{"type":"detached","req":"\#(detach["req"] as! String)","session":"s1"}"#)
    c.feed(#"{"type":"session-ended","session":"s1","reason":"last-watcher-left"}"#)
    await settle()
    #expect(exits == [0])
    #expect(!pane.isRunning)
  }

  @Test func quittingReleasesTheSessionWithoutDetachingAndClosesStdin() async throws {
    let h = harness()
    let pane = await pane(h)
    let c = try #require(connections.first)
    c.started("s1", at: "ms")
    await settle()
    h.releaseSessions()
    pane.terminate()
    h.shutDown()
    await settle()
    let types = c.requests.compactMap { $0["type"] as? String }
    #expect(!types.contains("detach"))
    #expect(!types.contains("stop"))
    #expect(c.closed)
  }

  @Test func aSessionStillStartingWhenQuitReleasesIsNotDetachedEither() async throws {
    let h = harness()
    let pane = await pane(h)
    let c = try #require(connections.first)
    h.releaseSessions()
    pane.terminate()
    c.started("s1", at: "ms")
    await settle()
    #expect(!c.requests.contains { $0["type"] as? String == "detach" })
  }

  // MARK: A window close stops its agents

  private func stops(_ c: FakeConnection) -> [[String: Any]] {
    c.requests.filter { $0["type"] as? String == "stop" }
  }

  private func answerStop(_ c: FakeConnection, _ session: String) {
    guard let stop = stops(c).last(where: { $0["session"] as? String == session }) else { return }
    c.feed(#"{"type":"stopped","req":"\#(stop["req"] as! String)","session":"\#(session)"}"#)
  }

  @Test func aWindowCloseStopsEachAgentWaitsForTheAnswersThenClosesStdin() async throws {
    let h = harness()
    let one = await pane(h)
    let two = await pane(h, location: "other")
    let c = try #require(connections.first)
    c.started("s1", at: "ms")
    c.started("s2", at: "other")
    await settle()
    h.stopAgentsThenShutDown()
    one.terminate()
    two.terminate()
    await settle()
    #expect(Set(stops(c).compactMap { $0["session"] as? String }) == ["s1", "s2"])
    #expect(stops(c).count == 2, "one stop per session")
    #expect(!c.requests.contains { $0["type"] as? String == "detach" })
    #expect(!c.closed, "the answers are waited for")
    answerStop(c, "s1")
    await settle()
    #expect(!c.closed, "one answer is not both")
    answerStop(c, "s2")
    await settle()
    #expect(c.closed)
  }

  /// 081024: a kept-awake agent gets no `stop` from a close (it would carry a stop mark and
  /// stay down after the reopen); its session ends with the harness, as in a quit.
  @Test func aWindowCloseStopsAPlainAgentAndNotAKeptAwakeOne() async throws {
    let h = harness()
    let one = await pane(h)
    let two = await pane(h, location: "other")
    let c = try #require(connections.first)
    c.started("s1", at: "ms")
    c.started("s2", at: "other")
    await settle()
    c.feed(#"{"type":"session-updated","session":"s2","summary":{"state":"idle","stay_awake":true}}"#)
    await settle()
    h.stopAgentsThenShutDown()
    one.terminate()
    two.terminate()
    await settle()
    #expect(stops(c).compactMap { $0["session"] as? String } == ["s1"])
    #expect(!c.requests.contains { $0["type"] as? String == "detach" })
    answerStop(c, "s1")
    await settle()
    #expect(c.closed, "the kept-awake agent is not waited for")
  }

  @Test func aWindowCloseWithOnlyAKeptAwakeAgentClosesStdinAtOnce() async throws {
    let h = harness()
    let one = await pane(h)
    let c = try #require(connections.first)
    c.started("s1", at: "ms")
    await settle()
    c.feed(#"{"type":"session-updated","session":"s1","summary":{"state":"working","stay_awake":true}}"#)
    await settle()
    h.stopAgentsThenShutDown()
    one.terminate()
    await settle()
    #expect(stops(c).isEmpty)
    #expect(c.closed)
  }

  /// 175802: a standing agent is spared like a kept-awake one; a plain one is still stopped.
  @Test func aWindowCloseSendsNoStopToAStandingAgent() async throws {
    let h = harness()
    let one = await pane(h)
    let two = await pane(h, location: "other")
    let c = try #require(connections.first)
    c.started("s1", at: "ms")
    c.started("s2", at: "other")
    await settle()
    c.feed(#"{"type":"session-updated","session":"s2","summary":{"state":"idle","standing":true}}"#)
    await settle()
    #expect(h.closeSpares("s2"))
    #expect(!h.closeSpares("s1"))
    h.stopAgentsThenShutDown()
    one.terminate()
    two.terminate()
    await settle()
    #expect(stops(c).compactMap { $0["session"] as? String } == ["s1"])
    #expect(!c.requests.contains { $0["type"] as? String == "detach" })
    answerStop(c, "s1")
    await settle()
    #expect(c.closed, "the standing agent is not waited for")
  }

  /// 175802: the close's wait and its count leave a standing agent mid-turn out.
  @Test func aStandingAgentMidTurnIsNotInTheClosesWaitOrCount() async throws {
    let h = harness()
    _ = await pane(h)
    let c = try #require(connections.first)
    c.started("s1", at: "ms")
    await settle()
    c.feed(#"{"type":"session-updated","session":"s1","summary":{"state":"working","standing":true}}"#)
    await settle()
    #expect(h.midTurnAgentNames(forClose: true).isEmpty)
    #expect(h.midTurnAgentNames().count == 1)
    #expect(h.activeAgentCount() == 1)
    #expect(h.activeAgentCount(forClose: true) == 0)
  }

  /// 175802: a pane close of a kept-awake agent detaches; the hub keeps the agent.
  @Test func closingAKeptAwakePaneDetachesAndSendsNoStop() async throws {
    let h = harness()
    let pane = await pane(h)
    let c = try #require(connections.first)
    c.started("s1", at: "ms")
    await settle()
    c.feed(#"{"type":"session-updated","session":"s1","summary":{"state":"idle","stay_awake":true}}"#)
    await settle()
    pane.terminate()
    await settle()
    let types = c.requests.compactMap { $0["type"] as? String }
    #expect(types.contains("detach"))
    #expect(!types.contains("stop"))
  }

  @Test func aWindowCloseGoesOnAfterTheBoundWhenAStopIsNeverAnswered() async throws {
    let h = harness()
    _ = await pane(h)
    _ = await pane(h, location: "other")
    let c = try #require(connections.first)
    c.started("s1", at: "ms")
    c.started("s2", at: "other")
    await settle()
    let begun = ContinuousClock.now
    h.stopAgentsThenShutDown(within: .seconds(2))
    await settle()
    answerStop(c, "s1")
    await settle()
    // Only claim "still held" when the check really came well before the bound.
    if ContinuousClock.now - begun < .seconds(1) {
      #expect(!c.closed)
    }
    await waitUntil { c.closed }
    #expect(c.closed, "s2 never answered: the close goes on")
  }

  @Test func aStopTheHarnessRefusesDoesNotHoldTheClose() async throws {
    let h = harness()
    _ = await pane(h)
    let c = try #require(connections.first)
    c.started("s1", at: "ms")
    await settle()
    h.stopAgentsThenShutDown()
    await settle()
    let stop = try #require(stops(c).last)
    c.feed(#"{"type":"error","req":"\#(stop["req"] as! String)","session":"s1","message":"no such session"}"#)
    await settle()
    #expect(c.closed)
  }

  @Test func aWindowCloseWithNoAgentClosesStdinAtOnce() async throws {
    let h = harness()
    try h.start()
    let c = try #require(connections.first)
    h.stopAgentsThenShutDown()
    #expect(c.closed)
    #expect(stops(c).isEmpty)
  }

  @Test func anAgentStillStartingWhenTheWindowClosesIsStoppedOnceItHasStarted() async throws {
    let h = harness()
    let starting = await pane(h)
    let c = try #require(connections.first)
    h.stopAgentsThenShutDown()
    starting.terminate()
    await settle()
    #expect(stops(c).isEmpty, "nothing to stop yet")
    #expect(!c.closed, "the start is outstanding: stdin stays open")
    c.started("s1", at: "ms")
    await settle()
    #expect(stops(c).compactMap { $0["session"] as? String } == ["s1"], "the stop is sent before the close")
    #expect(!c.closed, "the stop is not answered yet")
    #expect(!c.requests.contains { $0["type"] as? String == "detach" })
    answerStop(c, "s1")
    await settle()
    #expect(c.closed)
  }

  @Test func anAgentWhoseStartFailsAfterTheWindowClosedDoesNotHoldTheClose() async throws {
    let h = harness()
    let starting = await pane(h)
    let c = try #require(connections.first)
    h.stopAgentsThenShutDown()
    starting.terminate()
    await settle()
    #expect(!c.closed)
    c.feed(#"{"type":"error","req":"\#(c.lastReq(of: "start")!)","message":"not a microspace: ms"}"#)
    await settle()
    #expect(stops(c).isEmpty)
    #expect(c.closed)
  }

  @Test func aStartThatNeverAnswersIsCutOffByTheBound() async throws {
    let h = harness()
    let starting = await pane(h)
    let c = try #require(connections.first)
    let begun = ContinuousClock.now
    h.stopAgentsThenShutDown(within: .seconds(2))
    starting.terminate()
    await settle()
    // Claim "still held" only when the check really came well before the bound.
    if ContinuousClock.now - begun < .seconds(1) {
      #expect(!c.closed)
    }
    await waitUntil { c.closed }
    #expect(c.closed, "the start never answered: the close goes on")
    #expect(stops(c).isEmpty)
  }

  @Test func aStartingAndAStartedAgentAreBothWaitedFor() async throws {
    let h = harness()
    let one = await pane(h)
    let c = try #require(connections.first)
    c.started("s1", at: "ms")
    await settle()
    let two = await pane(h, location: "other")
    h.stopAgentsThenShutDown()
    one.terminate()
    two.terminate()
    await settle()
    answerStop(c, "s1")
    await settle()
    #expect(!c.closed, "the one still starting is not answered")
    c.started("s2", at: "other")
    await settle()
    answerStop(c, "s2")
    await settle()
    #expect(c.closed)
    #expect(Set(stops(c).compactMap { $0["session"] as? String }) == ["s1", "s2"])
  }

  @Test func theManagersQuitSendsNoStopAndNoDetachAndClosesStdinAtOnce() async throws {
    let h = harness()
    _ = await pane(h)
    let c = try #require(connections.first)
    c.started("s1", at: "ms")
    await settle()
    let model = AppModel(factory: FakeSessionPaneFactory(), validate: { .success($0) })
    model.windowHarness = h
    let manager = WindowManager(
      notifier: nil, factory: FakeSessionPaneFactory(), hosts: HostStore(fileURL: nil))
    manager.register(model: model, window: nil)
    _ = manager.shutDown()
    #expect(c.closed, "closed at once, not after any answer")
    await settle()
    #expect(stops(c).isEmpty)
    #expect(!c.requests.contains { $0["type"] as? String == "detach" })
  }

  @Test func theModelsWindowCloseStopsAndItsQuitDoesNot() async throws {
    let quitting = harness()
    _ = await pane(quitting)
    let quitConnection = try #require(connections.last)
    quitConnection.started("s1", at: "ms")
    await settle()
    let quitModel = AppModel(factory: FakeSessionPaneFactory(), validate: { .success($0) })
    quitModel.windowHarness = quitting
    quitModel.shutDown(.quit)
    await settle()
    #expect(stops(quitConnection).isEmpty)
    #expect(!quitConnection.requests.contains { $0["type"] as? String == "detach" })
    #expect(quitConnection.closed, "a quit closes stdin at once")

    let closing = harness()
    _ = await pane(closing)
    let closeConnection = try #require(connections.last)
    closeConnection.started("s2", at: "ms")
    await settle()
    let closeModel = AppModel(factory: FakeSessionPaneFactory(), validate: { .success($0) })
    closeModel.windowHarness = closing
    closeModel.shutDown(.windowClose)
    closeModel.shutDown(.windowClose)
    await settle()
    #expect(stops(closeConnection).count == 1, "twice is once")
    #expect(!closeConnection.requests.contains { $0["type"] as? String == "detach" })
    #expect(!closeConnection.closed)
    answerStop(closeConnection, "s2")
    await settle()
    #expect(closeConnection.closed)
  }

  @Test func theSessionsExitCodeComesThrough() async throws {
    let h = harness()
    let pane = await pane(h)
    var exits: [Int32?] = []
    pane.onEvent = { if case .exited(let code) = $0 { exits.append(code) } }
    let c = try #require(connections.first)
    c.started("s1", at: "ms")
    await settle()
    c.feed(#"{"type":"session-ended","session":"s1","reason":"exited","code":3}"#)
    await settle()
    #expect(exits == [3])
  }

  @Test func whenTheHarnessDiesEveryPaneHearsWhy() async throws {
    let h = harness()
    let one = await pane(h)
    let two = await pane(h, location: "other")
    let c = try #require(connections.first)
    #expect(connections.count == 1, "one harness for the window")
    c.started("s1", at: "ms")
    await settle()
    c.deliver(.stderr("boom"))
    c.client.transportClosed()
    c.deliver(.exited(2))
    await settle()
    for pane in [one, two] {
      #expect(!pane.isRunning)
      #expect(
        pane.transcript.entries.contains {
          $0.content == .diagnostic("fx-macroharness ended (exit code 2): boom")
        })
    }
    // The next session starts a new harness.
    _ = await pane(h)
    #expect(connections.count == 2)
  }

  @Test func startsGoTogetherAndEachMICAIsNamedByItsStarted() async throws {
    let h = harness()
    let one = await pane(h)
    let two = await pane(h, location: "other")
    let c = try #require(connections.first)
    #expect(c.requests.filter { $0["type"] as? String == "start" }.count == 2)
    c.started("s2", at: "other", pid: 102)
    c.started("s1", at: "ms", pid: 101)
    await settle()
    #expect(one.processID == 101)
    #expect(two.processID == 102)
    #expect(h.owns(102))
    #expect(!h.owns(999))
    c.feed(#"{"type":"session-ended","session":"s2","reason":"exited","code":0}"#)
    await settle()
    #expect(!h.owns(102), "an ended session's MICA has gone")
    #expect(two.processID == nil)
  }

  @Test func anEndingSessionThatNeverEndsIsLetGo() async throws {
    let h = harness()
    // The early checks run only when they really came before the timeout (a loaded
    // full run stalls a test for seconds); the end is waited for by polling.
    h.endTimeout = .seconds(2)
    let begun = ContinuousClock.now
    let pane = await pane(h)
    var exits: [Int32?] = []
    pane.onEvent = { if case .exited(let code) = $0 { exits.append(code) } }
    let c = try #require(connections.first)
    c.started("s1", at: "ms", pid: 101)
    await settle()
    c.feed(#"{"type":"session-ending","session":"s1","reason":"stopped"}"#)
    await settle()
    if ContinuousClock.now - begun < .seconds(1) {
      #expect(pane.isRunning, "ending isn't ended: MICA may still be saving")
      #expect(h.owns(101))
    }
    await waitUntil { !exits.isEmpty }
    #expect(exits == [0])
    #expect(!h.owns(101))
    #expect(
      pane.transcript.entries.contains {
        $0.content
          == .diagnostic(
            "fx-macroharness: the agent's MICA (pid 101) hasn't exited; it may still hold its conversation.")
      })
  }

  @Test func anEndingSessionThatEndsInTimeSaysNothingMore() async throws {
    let h = harness()
    h.endTimeout = .milliseconds(200)  // both feeds are queued before the timer can fire
    let pane = await pane(h)
    var exits: [Int32?] = []
    pane.onEvent = { if case .exited(let code) = $0 { exits.append(code) } }
    let c = try #require(connections.first)
    c.started("s1", at: "ms", pid: 101)
    await settle()
    c.feed(#"{"type":"session-ending","session":"s1","reason":"stopped"}"#)
    c.feed(#"{"type":"session-ended","session":"s1","reason":"stopped","code":0}"#)
    await settle()
    try await Task.sleep(for: .milliseconds(600))
    await settle()
    #expect(exits == [0])
    #expect(!pane.transcript.entries.contains {
      if case .diagnostic = $0.content { true } else { false }
    })
  }

  @Test func aDeletedConversationSaysSoOnceThenExits() async throws {
    let h = harness()
    let pane = await pane(h)
    var events: [String] = []
    pane.onEvent = {
      switch $0 {
      case .conversationDeleted: events.append("deleted")
      case .exited(let code): events.append("exited \(code.map(String.init) ?? "nil")")
      default: break
      }
    }
    let c = try #require(connections.first)
    c.started("s1", at: "ms", pid: 101)
    await settle()
    c.feed(#"{"type":"session-ending","session":"s1","reason":"conversation-deleted"}"#)
    await settle()
    #expect(events == ["deleted"], "at once, before the exit")
    c.feed(#"{"type":"session-ended","session":"s1","reason":"conversation-deleted","code":0}"#)
    await settle()
    #expect(events == ["deleted", "exited nil"])
    #expect(!h.owns(101))
  }

  @Test func aSessionStoppedByAnotherClientSaysSoOnceThenExits() async throws {
    let h = harness()
    let pane = await pane(h)
    var events: [String] = []
    pane.onEvent = {
      switch $0 {
      case .stopped: events.append("stopped")
      case .exited(let code): events.append("exited \(code.map(String.init) ?? "nil")")
      default: break
      }
    }
    let c = try #require(connections.first)
    c.started("s1", at: "ms", pid: 101)
    await settle()
    c.feed(#"{"type":"session-ending","session":"s1","reason":"stopped"}"#)
    await settle()
    #expect(events.isEmpty, "told once the instance has gone")
    c.feed(#"{"type":"session-ended","session":"s1","reason":"stopped","code":0}"#)
    await settle()
    #expect(events == ["stopped", "exited 0"])
  }

  @Test func anExitSaysNothingOfAStop() async throws {
    let h = harness()
    let pane = await pane(h)
    var stopped = 0
    pane.onEvent = { if case .stopped = $0 { stopped += 1 } }
    let c = try #require(connections.first)
    c.started("s1", at: "ms", pid: 101)
    await settle()
    c.feed(#"{"type":"session-ended","session":"s1","reason":"exited","code":0}"#)
    await settle()
    #expect(stopped == 0)
  }

  @Test func aRestartHandsThePaneOverToTheReplacementWithoutEnding() async throws {
    let h = harness()
    let pane = await pane(h)
    var exits = 0
    var outputs = 0
    pane.onEvent = {
      switch $0 {
      case .exited: exits += 1
      case .output: outputs += 1
      default: break
      }
    }
    let c = try #require(connections.first)
    c.started("s1", at: "ms", pid: 101)
    await settle()
    // maha 1.97.0's order: the new session, the old one ending, an unsolicited `attached`,
    // the old one ended.
    c.feed(#"{"type":"session-started","session":"s2","kind":"agent","location":"ms"}"#)
    c.feed(
      #"{"type":"session-ending","session":"s1","reason":"restarting","replaced_by":"s2"}"#)
    c.feed(#"{"type":"attached","session":"s2","kind":"agent","location":"ms"}"#)
    c.feed(#"{"type":"session-ended","session":"s1","reason":"restarting","code":0,"replaced_by":"s2"}"#)
    await settle()
    #expect(exits == 0, "the pane never sees an end")
    let before = outputs
    c.feed(event("s2", Self.prompt))
    await settle()
    #expect(outputs > before, "the new session's lines reach the same pane")
    let after = outputs
    c.feed(event("s1", Self.prompt))
    await settle()
    #expect(outputs == after, "the old session's lines go nowhere")
    pane.terminate()
    await settle()
    await settle()
    #expect(c.requests.last?["type"] as? String == "detach")
    #expect(c.requests.last?["session"] as? String == "s2", "closing detaches from the new one")
  }

  /// A pane attaching to the replacement, made when its `session-started` came before the
  /// `session-ending` naming it (item 20261124063850: a ghost "Agent N" row that ended
  /// with a red cross), recording what it's told.
  private func ghost(_ h: WindowHarness) throws -> (HarnessMicaChannel, Ghost) {
    let ghost = Ghost()
    let channel = h.channel(attachingTo: "s2")
    try channel.start { event in
      switch event {
      case .conversationDeleted: ghost.rowGone += 1
      case .output(.exited): ghost.exits += 1
      default: break
      }
    }
    return (channel, ghost)
  }

  final class Ghost {
    var rowGone = 0
    var exits = 0
  }

  @Test(arguments: [false, true])
  func aRestartSupersedesAPaneAttachingToTheReplacement(attachedFirst: Bool) async throws {
    let h = harness()
    let pane = await pane(h)
    var exits = 0
    pane.onEvent = { if case .exited = $0 { exits += 1 } }
    let c = try #require(connections.first)
    c.started("s1", at: "ms", pid: 101)
    await settle()
    c.feed(#"{"type":"session-started","session":"s2","kind":"agent","location":"ms","pid":202}"#)
    await settle()
    let (channel, ghost) = try ghost(h)
    await settle()
    let attach = c.lastReq(of: "attach") ?? "?"
    let attached =
      #"{"type":"attached","req":"\#(attach)","session":"s2","kind":"agent","location":"ms"}"#
    if attachedFirst {
      c.feed(attached)
      await settle()
    }
    c.feed(
      #"{"type":"session-ending","session":"s1","reason":"restarting","replaced_by":"s2"}"#)
    if !attachedFirst { c.feed(attached) }
    c.feed(#"{"type":"session-ended","session":"s1","reason":"restarting","code":0,"replaced_by":"s2"}"#)
    await settle()
    #expect(exits == 0, "the restarted pane carries on")
    #expect(ghost.rowGone == 1, "the ghost's row goes")
    #expect(ghost.exits == 1)
    #expect(channel.isSuperseded)
    #expect(channel.processID == nil, "the replacement's pid isn't the ghost's")
    #expect(h.isWatched("s2"))
    let detaches = c.requests.filter { $0["type"] as? String == "detach" }.count
    channel.end()
    await settle()
    #expect(
      c.requests.filter { $0["type"] as? String == "detach" }.count == detaches,
      "the ghost's close sends nothing: the session is the restarted pane's")
    pane.terminate()
    await settle()
    await settle()
    #expect(c.requests.last?["type"] as? String == "detach")
    #expect(c.requests.last?["session"] as? String == "s2", "the restarted pane has s2")
  }

  @Test func aRestartWhoseRelaunchFailedEndsTheSessionAsUsual() async throws {
    let h = harness()
    let pane = await pane(h)
    var exits: [Int32?] = []
    pane.onEvent = { if case .exited(let code) = $0 { exits.append(code) } }
    let c = try #require(connections.first)
    c.started("s1", at: "ms", pid: 101)
    await settle()
    c.feed(#"{"type":"session-ending","session":"s1","reason":"restarting"}"#)
    c.feed(#"{"type":"session-ended","session":"s1","reason":"restarting","code":0}"#)
    await settle()
    #expect(exits == [nil])
    #expect(!h.owns(101))
  }

  @Test func aRestartNamingAnUnknownReplacementEndsTheSessionAsUsual() async throws {
    let h = harness()
    let pane = await pane(h)
    var exits: [Int32?] = []
    pane.onEvent = { if case .exited(let code) = $0 { exits.append(code) } }
    let c = try #require(connections.first)
    c.started("s1", at: "ms", pid: 101)
    await settle()
    // A session started but never replaced s1 by name does not stand in for it.
    c.feed(#"{"type":"session-started","session":"s3","kind":"agent","location":"ms"}"#)
    c.feed(
      #"{"type":"session-ending","session":"s1","reason":"restarting","replaced_by":"s2"}"#)
    c.feed(#"{"type":"session-ended","session":"s1","reason":"restarting","code":0,"replaced_by":"s2"}"#)
    await settle()
    #expect(exits == [nil])
    #expect(!h.owns(101))
  }

  @Test func anotherEndSaysNothingOfADeletedConversation() async throws {
    let h = harness()
    let pane = await pane(h)
    var deleted = 0
    pane.onEvent = { if case .conversationDeleted = $0 { deleted += 1 } }
    let c = try #require(connections.first)
    c.started("s1", at: "ms", pid: 101)
    await settle()
    c.feed(#"{"type":"session-ended","session":"s1","reason":"exited","code":0}"#)
    await settle()
    #expect(deleted == 0)
  }

  @Test func aPaneClosedWhileStartingDetachesOnceStarted() async throws {
    let h = harness()
    let pane = await pane(h)
    let c = try #require(connections.first)
    pane.terminate()
    await settle()
    #expect(!c.requests.contains { $0["type"] as? String == "detach" })
    c.started("s1", at: "ms")
    await settle()
    #expect(c.requests.last?["type"] as? String == "detach")
    #expect(c.requests.last?["session"] as? String == "s1")
  }

  @Test func aRefusedStartSaysWhy() async throws {
    let h = harness()
    let pane = await pane(h)
    let c = try #require(connections.first)
    c.feed(#"{"type":"error","req":"\#(c.lastReq(of: "start")!)","message":"not a microspace: ms"}"#)
    await settle()
    #expect(!pane.isRunning)
    #expect(pane.transcript.entries.contains { $0.content == .diagnostic("fx-macroharness: not a microspace: ms") })
  }

  @Test func aHarnessOfAnotherProtocolIsRefused() async throws {
    let h = harness()
    let pane = await pane(h)
    let c = try #require(connections.first)
    c.feed(#"{"type":"hello","protocol":99,"version":"9.0.0","kinds":["agent"],"root":"/r","client":1}"#)
    await settle()
    #expect(c.closed)
    c.client.transportClosed()
    c.deliver(.exited(0))
    await settle()
    #expect(!pane.isRunning)
    #expect(pane.transcript.entries.contains {
      if case .diagnostic(let text) = $0.content { text.contains("speaks protocol 99") } else { false }
    })
    // And the next session fails at once.
    let next = await self.pane(h)
    #expect(!next.isRunning)
    #expect(connections.count == 1)
  }

  // MARK: Which sessions go through it

  @Test func onlyLocalAgentSessionsInsideTheRootGoThroughTheHarness() {
    let model = AppModel(factory: FakeSessionPaneFactory(), validate: { .success($0) })
    let inside = MicroSpace(url: root.appendingPathComponent("ms"))
    let outside = MicroSpace(url: URL(fileURLWithPath: "/elsewhere/ms"))
    let remote = MicroSpace(
      host: SSHHost(name: "laptop", destination: "user@laptop.local"), path: "/tmp/macs-harness-root/ms")
    func session(_ kind: Session.Kind, in ms: MicroSpace) -> Session {
      Session(id: UUID(), microspaceID: ms.id, kind: kind, ordinal: 1, createdAt: Date())
    }
    #expect(model.harnessChannel(for: session(.microAgent, in: inside), in: inside, resume: .fresh) == nil,
      "no harness: the setting is off")
    model.windowHarness = harness()
    #expect(model.harnessChannel(for: session(.microAgent, in: inside), in: inside, resume: .fresh) != nil)
    #expect(model.harnessChannel(for: session(.microAgent, in: outside), in: outside, resume: .fresh) == nil)
    #expect(model.harnessChannel(for: session(.microAgent, in: remote), in: remote, resume: .fresh) == nil)
    let make = model.harnessChannel(
      for: session(.microAgent, in: inside), in: inside, resume: .init(conversation: "dev"))
    let channel = make?() as? HarnessMicaChannel
    #expect(channel?.location == "ms")
    #expect(channel?.payload == #"{"conversation":"dev"}"#)
  }

  @Test func aSavedSubdirectoryIsTheStartsCwd() throws {
    let base = FileManager.default.temporaryDirectory
      .appendingPathComponent("macs-harness-\(UUID().uuidString)")
    let docs = base.appendingPathComponent("ms/docs")
    try FileManager.default.createDirectory(at: docs, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: base) }
    let model = AppModel(factory: FakeSessionPaneFactory(), validate: { .success($0) })
    model.windowHarness = WindowHarness(root: base) { _, _ in fatalError("never started") }
    let ms = MicroSpace(url: base.appendingPathComponent("ms"))
    let session = Session(id: UUID(), microspaceID: ms.id, kind: .microAgent, ordinal: 1, createdAt: Date())
    func payload(_ directory: String?) -> String? {
      let make = model.harnessChannel(
        for: session, in: ms, resume: .init(conversation: "dev", directory: directory))
      return (make?() as? HarnessMicaChannel)?.payload
    }
    #expect(payload(docs.path) == #"{"conversation":"dev","cwd":"docs"}"#)
    #expect(payload(docs.appendingPathComponent("gone").path) == #"{"conversation":"dev"}"#, "gone: the root")
    #expect(payload("/elsewhere") == #"{"conversation":"dev"}"#, "outside: the root")
    #expect(payload(nil) == #"{"conversation":"dev"}"#)
  }

  @Test func aNewAgentsFolderIsItsHomeAndAResumedOneKeepsItsOwn() throws {
    let scratch = try ScratchDir()
    let base = scratch.url
    let docs = base.appendingPathComponent("ms/docs")
    try scratch.dir("ms/docs")
    let model = AppModel(factory: FakeSessionPaneFactory(), validate: { .success($0) })
    model.windowHarness = WindowHarness(root: base) { _, _ in fatalError("never started") }
    let ms = MicroSpace(url: base.appendingPathComponent("ms"))
    let session = Session(id: UUID(), microspaceID: ms.id, kind: .microAgent, ordinal: 1, createdAt: Date())
    func payload(_ resume: LaunchCommand.Resume) -> String? {
      (model.harnessChannel(for: session, in: ms, resume: resume)?() as? HarnessMicaChannel)?.payload
    }
    #expect(payload(.init(directory: docs.path)) == #"{"cwd":"docs","home":"docs"}"#, "new: its folder")
    #expect(
      payload(.init(conversation: "dev", directory: docs.path)) == #"{"conversation":"dev","cwd":"docs"}"#,
      "resumed: no home sent")
    #expect(payload(.fresh) == nil, "new at the root: the default home")
  }

}

/// The mail mover as a session of the window's harness (step 6): the controller's
/// process, so the monitor and mail views see what the direct mover gives them.
@MainActor
struct HarnessMoverTests {
  typealias FakeConnection = WindowHarnessTests.FakeConnection
  final class Made { var value: [FakeConnection] = [] }
  private let made = Made()
  let root = URL(fileURLWithPath: "/tmp/macs-harness-root")

  private static let hello =
    #"{"type":"hello","version":"0.4.0","protocol":1,"interval_seconds":1.0}"#
  private static let microboxes =
    #"{"type":"microboxes","microboxes":[{"path":"/tmp/macs-harness-root/a","address":"a","state":"ok","waiting":0,"held":0,"inbox":0,"inbox_messages":[]}]}"#

  /// A controller whose mover runs in a harness over a fake connection.
  private func controller() -> (MacromailController, WindowHarness) {
    let made = self.made
    let harness = WindowHarness(root: root) { _, deliver in
      let connection = FakeConnection(deliver: deliver)
      made.value.append(connection)
      return connection
    }
    let controller = MacromailController { _, _ in
      Issue.record("the direct mover was started")
      return FakeMacromailProcess(command: LaunchCommand.macromail(root: URL(fileURLWithPath: "/")), deliver: { _ in })
    }
    controller.harnessMover = { harness.mover(deliver: $0) }
    return (controller, harness)
  }

  private func settle() async { await settleMainQueue() }

  private func event(_ session: String, _ payload: String) -> String {
    #"{"type":"event","session":"\#(session)","payload":\#(payload)}"#
  }

  @Test func theMoverStartsAsASessionAndItsLinesReachTheMonitor() async throws {
    let (controller, _) = controller()
    controller.rootChanged(to: root)
    await settle()
    let c = try #require(made.value.first)
    let start = try #require(c.requests.first)
    #expect(start["type"] as? String == "start")
    #expect(start["kind"] as? String == "mover")
    #expect(start["location"] as? String == ".")
    #expect(start["payload"] == nil)
    #expect(controller.monitor.phase == .starting)
    c.started("s1", at: ".")
    c.feed(event("s1", Self.hello))
    c.feed(event("s1", Self.microboxes))
    await settle()
    #expect(controller.monitor.phase == .watching)
    #expect(controller.monitor.moverVersion == "0.4.0")
    #expect(controller.monitor.microboxes.map(\.path) == ["/tmp/macs-harness-root/a"])
    #expect(controller.processID == nil, "the mover is the harness's child, not the app's")

    controller.deliverNow()
    await settle()
    let input = try #require(c.requests.last)
    #expect(input["type"] as? String == "input")
    #expect(input["session"] as? String == "s1")
    #expect((input["payload"] as? [String: Any])?["type"] as? String == "collect-deliver")
  }

  @Test func aRunningMoverIsJoinedAndItsCatchUpShown() async throws {
    let (controller, _) = controller()
    controller.rootChanged(to: root)
    await settle()
    let c = try #require(made.value.first)
    let req = try #require(c.lastReq(of: "start"))
    c.feed(#"{"type":"attached","req":"\#(req)","session":"s3","kind":"mover","location":"."}"#)
    c.feed(event("s3", Self.hello))
    c.feed(event("s3", Self.microboxes))
    c.feed(event("s3", #"{"type":"held","id":"m.md","path":"/tmp/macs-harness-root/a/.microbox/outbox/m.md","reason":"no-such-address","detail":"to: zz"}"#))
    await settle()
    #expect(controller.monitor.phase == .holding)
    #expect(controller.monitor.heldCount == 1)
  }

  @Test func restartStopsTheSessionAndStartsAnotherOnceItHasGone() async throws {
    let (controller, _) = controller()
    controller.rootChanged(to: root)
    await settle()
    let c = try #require(made.value.first)
    c.started("s1", at: ".")
    c.feed(event("s1", Self.hello))
    c.feed(event("s1", Self.microboxes))
    await settle()
    controller.restart()
    await settle()
    let stop = try #require(c.requests.last)
    #expect(stop["type"] as? String == "stop", "a restart ends it for every watcher")
    #expect(stop["session"] as? String == "s1")
    #expect(c.requests.filter { $0["type"] as? String == "start" }.count == 1)
    c.feed(#"{"type":"stopped","req":"\#(stop["req"] as! String)","session":"s1"}"#)
    c.feed(#"{"type":"session-ending","session":"s1","reason":"stopped"}"#)
    c.feed(#"{"type":"session-ended","session":"s1","reason":"stopped","code":0}"#)
    await settle()
    #expect(c.requests.filter { $0["type"] as? String == "start" }.count == 2)
    #expect(controller.monitor.phase == .starting)
  }

  // MARK: A late start (175510)

  /// 220501: the mover's wait has the ceiling too: the Mailer gets `.exited` once, with the
  /// hub named. A Restart asked while it waited runs on that exit (`MacromailController`'s
  /// own flag, as for a refusal), so this changes nothing there.
  @Test func theMoversWaitEndsAtTheCeiling() async throws {
    let (controller, harness) = controller()
    harness.requestTimeout = .milliseconds(100)
    harness.requestCeiling = .seconds(5)
    let begun = ContinuousClock.now
    controller.rootChanged(to: root)
    await settle()
    try await Task.sleep(for: .milliseconds(400))
    await settle()
    // A loaded full run can stall this test past the ceiling (47 s seen): only claim
    // "waiting, not down" when the check really came well before it.
    if ContinuousClock.now - begun < .seconds(3) {
      #expect(controller.monitor.phase == .starting, "waiting, not down")
    }
    // Then wait for the ceiling by polling, not by a fixed sleep.
    let deadline = ContinuousClock.now + .seconds(120)
    while controller.monitor.phase != .exited(1), ContinuousClock.now < deadline {
      try await Task.sleep(for: .milliseconds(100))
      await settle()
    }
    #expect(controller.monitor.phase == .exited(1))
    #expect(controller.monitor.log.filter { "\($0.kind)".contains("no answer in") }.count == 1)
  }

  private func lateMover() async throws -> (MacromailController, WindowHarness, FakeConnection, String) {
    let (controller, harness) = controller()
    harness.requestTimeout = .milliseconds(150)
    controller.rootChanged(to: root)
    await settle()
    let c = try #require(made.value.first)
    let req = try #require(c.lastReq(of: "start"))
    try await Task.sleep(for: .milliseconds(500))
    await settle()
    return (controller, harness, c, req)
  }

  private func lateReply(_ c: FakeConnection, _ req: String) {
    c.feed(#"{"type":"started","req":"\#(req)","session":"m1","kind":"mover","location":".","pid":4300}"#)
  }

  /// The hub answered the mover's start after the app's timeout (12:07 and 17:33, 17 Dec).
  @Test func aLateMoverAnswerIsAdoptedAndTheMailerIsNotShownDown() async throws {
    let (controller, _, c, req) = try await lateMover()
    #expect(controller.monitor.phase == .starting, "no exit for the timeout")
    lateReply(c, req)
    c.feed(event("m1", Self.hello))
    c.feed(event("m1", Self.microboxes))
    await settle()
    #expect(controller.monitor.phase == .watching)
  }

  @Test func theMoversFirstLinesBeforeItsLateReplyAreKeptForIt() async throws {
    let (controller, _, c, req) = try await lateMover()
    c.feed(event("m1", Self.hello))
    c.feed(event("m1", Self.microboxes))
    await settle()
    lateReply(c, req)
    await settle()
    #expect(controller.monitor.phase == .watching)
  }

  @Test func aRestartWhileTheMoverWaitsStartsNothingUntilItAnswers() async throws {
    let (controller, _, c, req) = try await lateMover()
    controller.restart()
    controller.reload()
    controller.microspacesChanged()
    controller.deliverNow()
    await settle()
    #expect(c.requests.filter { $0["type"] as? String == "start" }.count == 1, "no second start")
    #expect(!c.requests.contains { $0["type"] as? String == "input" }, "nothing sent")
    #expect(!controller.monitor.log.contains { "\($0.kind)".contains("refused") }, "no refused line")
    #expect(!c.requests.contains { $0["type"] as? String == "stop" })
    lateReply(c, req)
    c.feed(event("m1", Self.hello))
    await settle()
    let stop = try #require(c.requests.last)
    #expect(stop["type"] as? String == "stop", "the Restart runs once it has answered")
    #expect(controller.monitor.phase == .starting || controller.monitor.phase == .watching)
  }

  @Test func aReloadWhileTheMoverWaitsSendsOneRestartLine() async throws {
    let (controller, _, c, req) = try await lateMover()
    controller.reload()
    controller.microspacesChanged()
    lateReply(c, req)
    c.feed(event("m1", Self.hello))
    await settle()
    let inputs = c.requests.filter { $0["type"] as? String == "input" }
    #expect(inputs.count == 1)
    #expect((inputs[0]["payload"] as? [String: Any])?["type"] as? String == "restart")
  }

  @Test func aLateRefusalShowsTheHubsReasonOnce() async throws {
    let (controller, _, c, req) = try await lateMover()
    c.feed(#"{"type":"error","req":"\#(req)","message":"no room"}"#)
    await settle()
    #expect(controller.monitor.phase == .exited(1))
    #expect(controller.monitor.log.contains { "\($0.kind)".contains("no room") }, "the hub's reason")
    #expect(controller.monitor.log.filter { "\($0.kind)".lowercased().contains("exit") }.count <= 1)
  }

  /// A Restart flagged while the mover waits still launches when the hub refuses the start.
  @Test func aRestartFlaggedWhileWaitingLaunchesAfterALateRefusal() async throws {
    let (controller, _, c, req) = try await lateMover()
    controller.restart()
    c.feed(#"{"type":"error","req":"\#(req)","message":"no room"}"#)
    await settle()
    #expect(c.requests.filter { $0["type"] as? String == "start" }.count == 2)
  }

  /// The timeout releases the start's count: another new session isn't held back for it.
  @Test func theMoversTimeoutReleasesTheCountsOfAnotherStart() async throws {
    let (_, harness, c, _) = try await lateMover()
    c.feed(#"{"type":"session-started","session":"s9","kind":"agent","location":"."}"#)
    await settle()
    #expect(harness.unwatched.map(\.session) == ["s9"])
  }

  @Test func theHarnessGoingWhileTheMoverWaitsEndsItAsUsual() async throws {
    let (controller, _, c, _) = try await lateMover()
    c.client.transportClosed()
    c.deliver(.exited(2))
    await settle()
    #expect(controller.monitor.phase == .exited(nil))
  }

  @Test func quittingReleasesTheMoverBeforeItsShutDownSoNoStopIsSent() async throws {
    let (controller, harness) = controller()
    controller.rootChanged(to: root)
    await settle()
    let c = try #require(made.value.first)
    c.started("s1", at: ".")
    c.feed(event("s1", Self.hello))
    await settle()
    harness.releaseSessions()
    controller.shutDown()
    await settle()
    #expect(!c.requests.contains { $0["type"] as? String == "stop" })
    #expect(!c.requests.contains { $0["type"] as? String == "detach" })
  }

  @Test func aMoverThatExitsShowsItsExitAndIsNotRestarted() async throws {
    let (controller, _) = controller()
    controller.rootChanged(to: root)
    await settle()
    let c = try #require(made.value.first)
    c.started("s1", at: ".")
    // The `started` is taken on the main actor, after a hop: the session's own traffic that
    // follows is dropped if it comes before the handle is known, so let it be taken first.
    await settle()
    c.feed(event("s1", Self.hello))
    c.feed(#"{"type":"diagnostic","session":"s1","text":"fx-macromail: bad config"}"#)
    c.feed(#"{"type":"session-ended","session":"s1","reason":"exited","code":2}"#)
    await settle()
    // The frames reach the monitor over several main-queue hops; under a loaded full run a
    // fixed few are not always enough, so wait for the exit (up to a generous ceiling).
    await waitUntil {
      controller.monitor.phase == .exited(2)
        && controller.monitor.log.contains(where: { $0.kind == .error("fx-macromail: bad config") })
    }
    #expect(controller.monitor.phase == .exited(2))
    #expect(controller.monitor.log.contains { $0.kind == .error("fx-macromail: bad config") })
    #expect(c.requests.filter { $0["type"] as? String == "start" }.count == 1)
  }

  @Test func theModelRunsTheMoverInItsHarnessOnlyWhenItHasOne() {
    let model = AppModel(factory: FakeSessionPaneFactory(), validate: { .success($0) })
    let hook = model.macromail.harnessMover
    #expect(hook != nil)
    #expect(hook?({ _ in }) == nil, "no harness: the direct mover")
    model.windowHarness = WindowHarness(root: root) { _, _ in fatalError("never started") }
    #expect(hook?({ _ in }) is HarnessMover)
  }
}
