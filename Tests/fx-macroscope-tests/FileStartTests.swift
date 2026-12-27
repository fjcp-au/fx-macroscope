import Foundation
import MacroHarness
import MacsModel
import MacsSharedCore
import MacsTestSupport
import Testing

@testable import fx_macroscope

/// A file view's Start box (103935, macs-3): a file runs no agent of its own, so with no live
/// attached agent its agent side offers Start. The box's states, the `start` it sends, its
/// pending note until an agent attaches, a refusal's words, and no harness to start with.
@MainActor
struct FileStartTests {
  typealias FakeConnection = WindowHarnessTests.FakeConnection

  private final class Made { var value: [FakeConnection] = [] }

  private static let stamp = "2026-11-14-020000+1100"

  /// A window over a stand-in harness, with real agent panes, its microspace `ms/a` holding
  /// `notes.md`, and `conversations` listed there.
  private func rig(conversations: [Conversation] = []) async throws
    -> (AppModel, MicroSpace.ID, FakeConnection, ScratchDir)
  {
    let scratch = try ScratchDir()
    let root = scratch.url.appendingPathComponent("ms").standardizedFileURL
    try scratch.dir("ms/a")
    try scratch.file("ms/a/notes.md")
    let manager = WindowManager(
      notifier: nil, factory: ProtocolPaneFactory(), hosts: HostStore(fileURL: nil))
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
    let microspace = root.appendingPathComponent("a").path
    model.openTestMacrospace(
      root.path, microspaces: [microspace], conversations: [microspace: conversations])
    try #require(model.windowHarness).start()
    let connection = try #require(made.value.last)
    connection.feed(
      #"{"type":"hello","protocol":1,"version":"1.0.0","kinds":["agent","mover","terminal","viewer","editor"],"root":"\#(root.path)","client":1}"#
    )
    await settle()
    model.refreshConversations()
    let id = try #require(model.store.microspaces.first?.id)
    return (model, id, connection, scratch)
  }

  private func settle() async {
    for _ in 0..<3 {
      await withCheckedContinuation { done in DispatchQueue.main.async { done.resume() } }
    }
  }

  /// The agent `start` requests sent, each with its payload's fields.
  private func agentStarts(_ c: FakeConnection) -> [[String: Any]] {
    c.requests.filter { $0["type"] as? String == "start" && $0["kind"] as? String == "agent" }
      .map { request in
        if let payload = request["payload"] as? [String: Any] { return payload }
        guard let text = request["payload"] as? String,
          let object = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any]
        else { return [:] }
        return object
      }
  }

  private func fileAgent(lock: Conversation.Lock = .free, lastActive: Date = .now) -> Conversation {
    Conversation(
      id: Self.stamp, lastActive: lastActive, lock: lock,
      about: Conversation.About(path: "notes.md"))
  }

  // MARK: The box

  @Test func aFileWithNoAgentOffersANewOne() async throws {
    let (model, ms, _, scratch) = try await rig()
    _ = scratch
    let viewer = try #require(model.openViewer(path: "notes.md", in: ms))
    let box = model.fileStartBox(of: viewer)
    #expect(box == FileStartBox(startEnabled: true, note: nil))
    #expect(model.fileStartStatus(of: viewer) == nil, "nothing to say before a Start")
  }

  @Test func aFilesInactiveAgentCanBeStarted() async throws {
    let (model, ms, _, scratch) = try await rig(conversations: [fileAgent()])
    _ = scratch
    let viewer = try #require(model.openViewer(path: "notes.md", in: ms))
    #expect(model.fileStartBox(of: viewer).startEnabled)
  }

  @Test func anAgentAnotherAppHoldsGreysStart() async throws {
    let (model, ms, c, scratch) = try await rig(conversations: [fileAgent(lock: .held(pid: 99999))])
    _ = scratch
    let viewer = try #require(model.openViewer(path: "notes.md", in: ms))
    let box = model.fileStartBox(of: viewer)
    #expect(!box.startEnabled)
    #expect(box.note == AppModel.startHeldElsewhereNote)
    #expect(!model.startAgent(onFile: viewer))
    await settle()
    #expect(agentStarts(c).isEmpty)
  }

  @Test func noHarnessForTheMicrospaceGreysStart() async throws {
    let model = AppModel(
      factory: FakeSessionPaneFactory(), validate: { .success($0) },
      notifier: FakeAttentionNotifier())
    model.makeHarness = { _ in nil }
    model.openTestMacrospace(
      "/tmp/macs-file-start-root", microspaces: ["/tmp/macs-file-start-root/ms"])
    let ms = try #require(model.store.microspaces.first?.id)
    #expect(!model.canStartOnFile(in: ms))
  }

  // MARK: Starting

  /// Start sends a new agent with the file and its view, once; the box is pending until
  /// the agent attaches, and then the agent's transcript takes its place.
  @Test func startSendsANewAgentOnTheFileAndWaitsForItToAttach() async throws {
    let (model, ms, c, scratch) = try await rig()
    _ = scratch
    let viewer = try #require(model.openViewer(path: "notes.md", in: ms))
    #expect(model.startAgent(onFile: viewer))
    await settle()
    let payload = try #require(agentStarts(c).last)
    #expect(payload["file"] as? String == "notes.md")
    #expect(payload["view"] as? String == "viewer")
    #expect(payload["conversation"] == nil, "a new agent")
    let pending = model.fileStartBox(of: viewer)
    #expect(!pending.startEnabled)
    #expect(pending.note == FileStartBox.pendingNote)
    #expect(model.fileStartStatus(of: viewer) == FileStartBox.pendingNote, "the strip says so")
    #expect(!model.startAgent(onFile: viewer), "pending: a second Start isn't sent")
    await settle()
    #expect(agentStarts(c).count == 1)
    // The agent attaches: the box's Start is done, and its pane is beside the file.
    let agent = try #require(model.store.sessions(in: ms).first { $0.kind == .microAgent })
    model.store.recordAttachedFile(agent.id, path: "notes.md")
    model.closeEditorsOfStoppedAgents()
    #expect(!viewer.startPending)
    #expect(model.filePane(of: viewer) === model.pane(for: agent.id))
  }

  /// Start on a file's inactive agent resumes it, not a new one; its first line carries the
  /// file's cursor, as a new start's does (review of 103935).
  @Test func startResumesTheFilesInactiveAgent() async throws {
    let (model, ms, c, scratch) = try await rig(conversations: [fileAgent()])
    _ = scratch
    let viewer = try #require(model.openViewer(path: "notes.md", in: ms))
    #expect(model.startAgent(onFile: viewer))
    await settle()
    let payload = try #require(agentStarts(c).last)
    #expect(payload["conversation"] as? String == Self.stamp)
    #expect(payload["file"] == nil, "it is attached already")
    let agent = try #require(model.store.sessions(in: ms).first { $0.kind == .microAgent })
    let pane = try #require(model.pane(for: agent.id) as? ProtocolPane)
    #expect(pane.transcript.takesEditorContextBeforeHello)
  }

  /// A resume through Start is done once the harness says the agent is attached (review of
  /// 103935, fix 3): its `started`, then its summary naming the file (`package` and `about`),
  /// as the harness sends them; the box's Start is done, with no refusal, and the agent's
  /// pane is beside the file, all before the timeout.
  @Test func aResumeThroughStartIsDoneWhenTheHarnessSaysItIsAttached() async throws {
    let (model, ms, c, scratch) = try await rig(conversations: [fileAgent()])
    _ = scratch
    let viewer = try #require(model.openViewer(path: "notes.md", in: ms))
    #expect(model.startAgent(onFile: viewer, timeout: .seconds(600)))
    await settle()
    #expect(viewer.startPending)
    let start = try #require(
      c.requests.last { $0["type"] as? String == "start" && $0["kind"] as? String == "agent" })
    let req = start["req"] as? String ?? "?"
    let location = start["location"] as? String ?? ""
    c.feed(
      #"{"type":"started","req":"\#(req)","session":"a1","kind":"agent","location":"\#(location)","pid":4300}"#
    )
    await settle()
    #expect(viewer.startPending, "started, but not yet attached")
    let summary = #"{"state":"idle","package":"notes.md.agent","about":"notes.md"}"#
    c.feed(#"{"type":"session-updated","session":"a1","summary":\#(summary)}"#)
    await settle()
    await settle()
    let agent = try #require(model.store.sessions(in: ms).first { $0.kind == .microAgent })
    #expect(agent.attachedFile == "notes.md", "learnt from the summary, not recorded by hand")
    #expect(!viewer.startPending)
    #expect(viewer.startRefusal == nil)
    #expect(model.filePane(of: viewer) === model.pane(for: agent.id))
  }

  /// A refused start's words go in the box, and Start is enabled again; the next Start
  /// clears them.
  @Test func aRefusedStartShowsInTheBoxAndEnablesStart() async throws {
    let (model, ms, _, scratch) = try await rig()
    _ = scratch
    let viewer = try #require(model.openViewer(path: "notes.md", in: ms))
    #expect(model.startAgent(onFile: viewer))
    let agent = try #require(model.store.sessions(in: ms).first { $0.kind == .microAgent })
    model.fileStartRefused(agent.id, message: "no such microspace")
    let refused = model.fileStartBox(of: viewer)
    #expect(refused.startEnabled)
    #expect(refused.note == "no such microspace")
    #expect(model.fileStartStatus(of: viewer) == "no such microspace", "the strip shows it")
    #expect(viewer.diagnostic == nil, "not in the file's side")
    #expect(model.startAgent(onFile: viewer))
    #expect(model.fileStartBox(of: viewer).note == FileStartBox.pendingNote)
  }

  /// A start that never attaches: the timeout clears the pending Start and says so.
  @Test func aStartThatNeverAttachesTimesOut() async throws {
    let (model, ms, _, scratch) = try await rig()
    _ = scratch
    let viewer = try #require(model.openViewer(path: "notes.md", in: ms))
    #expect(model.startAgent(onFile: viewer, timeout: .milliseconds(20)))
    #expect(viewer.startPending)
    try await Task.sleep(for: .milliseconds(300))
    await settle()
    #expect(!viewer.startPending)
    #expect(model.fileStartBox(of: viewer).note == ViewerSession.noAnswerNote)
    #expect(model.fileStartStatus(of: viewer) == ViewerSession.noAnswerNote)
  }

  /// A greyed Start (another app holds the agent) is not a status: its reason isn't a strip.
  @Test func aGreyedStartHasNoStrip() async throws {
    let (model, ms, _, scratch) = try await rig(conversations: [fileAgent(lock: .held(pid: 99999))])
    _ = scratch
    let viewer = try #require(model.openViewer(path: "notes.md", in: ms))
    #expect(model.fileStartStatus(of: viewer) == nil)
  }

  // MARK: The row menu

  /// An open file with no agent: its row's Start is the box's.
  @Test func anOpenFilesRowOffersTheBoxsStart() async throws {
    let (model, ms, c, scratch) = try await rig()
    _ = scratch
    let viewer = try #require(model.openViewer(path: "notes.md", in: ms))
    let agent = AppModel.DormantAgent.openFile(viewer.id)
    #expect(model.canDo(.start, onDormant: agent))
    model.perform(.start, onDormant: agent)
    await settle()
    #expect(agentStarts(c).count == 1)
    #expect(!model.canDo(.start, onDormant: agent), "pending: greyed, as the box is")
  }
}
