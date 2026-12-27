import Foundation
import MacroHarness
import MacsSharedCore
import MacsTestSupport
import MicroProtocol
import Testing

@testable import fx_macroscope
import MacsModel

/// An agent's viewer in a window of its own (arch's design 095948, item 112415): the
/// harness's `show-window` opens the viewer alone in a new window, once; an `openFile` with
/// `window` leaves the side slots alone; an unknown session opens nothing.
@MainActor
struct ViewerWindowTests {
  typealias FakeConnection = WindowHarnessTests.FakeConnection

  let root = URL(fileURLWithPath: "/tmp/macs-viewer-window-root")
  let path = "/tmp/macs-viewer-window-root/ms"
  private let made = Made()
  final class Made { var value: [FakeConnection] = [] }
  final class Spawned {
    var loud: [MacroWindow] = []
    var quiet: [MacroWindow] = []
  }
  let factory = FakeSessionPaneFactory()

  private static let hello =
    #"{"type":"hello","protocol":1,"version":"0.9.0","kinds":["agent","mover","terminal","viewer"],"root":"/tmp/macs-viewer-window-root","client":1}"#

  private static func viewerStarted(_ session: String, path: String) -> String {
    #"{"type":"session-started","session":"\#(session)","kind":"viewer","location":"ms","summary":{"path":"\#(path)","microspace":"ms","state":"ok"}}"#
  }

  private static func showWindow(_ session: String) -> String {
    #"{"type":"show-window","session":"\#(session)"}"#
  }

  /// A window over a fake harness, its microspace `ms`, and the windows it spawns.
  private func model() async throws -> (AppModel, FakeConnection, Spawned) {
    let model = AppModel(factory: factory, validate: { .success($0) })
    let made = self.made
    model.makeHarness = { root in
      WindowHarness(root: root) { _, deliver in
        let connection = FakeConnection(deliver: deliver)
        made.value.append(connection)
        return connection
      }
    }
    let spawned = Spawned()
    model.spawnWindow = { [spawned] window in spawned.loud.append(window) }
    model.spawnWindowQuietly = { [spawned] window in spawned.quiet.append(window) }
    model.openTestMacrospace(root.path, microspaces: [path])
    try #require(model.windowHarness).start()
    let c = try #require(made.value.last)
    c.feed(Self.hello)
    await settleMainQueue()
    // The mail mover's start is out from the hello on, and no run is offered a pane while a
    // start is out (084757): its reply is taken first, as the harness's would be.
    if let req = c.requests.last(where: { $0["type"] as? String == "start" && $0["kind"] as? String == "mover" })?[
      "req"] as? String
    {
      c.feed(#"{"type":"started","req":"\#(req)","session":"m1","kind":"mover","location":"."}"#)
      await settleMainQueue()
    }
    return (model, c, spawned)
  }

  @Test func showWindowOpensTheViewerAloneInANewWindowWithoutActivatingTheApp() async throws {
    let (model, c, spawned) = try await model()
    c.feed(Self.viewerStarted("v7", path: "docs/queues/backlog-board.html"))
    await settleMainQueue()
    let viewer = try #require(model.viewers.first)
    c.feed(Self.showWindow("v7"))
    await settleMainQueue()
    #expect(spawned.loud.isEmpty, "the app isn't activated")
    let window = try #require(spawned.quiet.first)
    #expect(spawned.quiet.count == 1)
    #expect(window.navigationHidden, "the viewer alone: no navigation")
    #expect(window.favouritesHidden == true)
    #expect(model.windowAlone(showing: .item(.viewer(microspace: viewer.microspaceID, path: viewer.path))) === window)
  }

  @Test func aSecondShowWindowForTheSameViewerOpensNoSecondWindow() async throws {
    let (model, c, spawned) = try await model()
    c.feed(Self.viewerStarted("v7", path: "docs/queues/backlog-queues.svg"))
    await settleMainQueue()
    c.feed(Self.showWindow("v7"))
    await settleMainQueue()
    c.feed(Self.showWindow("v7"))
    await settleMainQueue()
    #expect(spawned.quiet.count == 1, "the window it has comes forward instead")
    #expect(model.viewers.count == 1)
  }

  @Test func aShowWindowBeforeItsViewerIsAttachedOpensItWhenItIs() async throws {
    let (model, c, spawned) = try await model()
    // The harness's `show-window` ahead of a viewer this window has no row for yet.
    model.showViewerWindow("v9")
    #expect(spawned.quiet.isEmpty)
    c.feed(Self.viewerStarted("v9", path: "notes.md"))
    await settleMainQueue()
    #expect(spawned.quiet.count == 1)
    #expect(model.viewerWindowsWaiting.isEmpty)
  }

  @Test func aViewerAttachedAfterTheWaitOpensNoWindow() async throws {
    let (model, c, spawned) = try await model()
    model.showViewerWindow("v9", now: Date().addingTimeInterval(-(AppModel.viewerWindowWait + 1)))
    c.feed(Self.viewerStarted("v9", path: "notes.md"))
    await settleMainQueue()
    #expect(spawned.quiet.isEmpty && spawned.loud.isEmpty, "too late: no window")
    #expect(model.viewerWindowsWaiting.isEmpty, "the ask is gone")
  }

  /// The design's "a file already open": an agent's file beside its transcript (044225) has
  /// no row; its `show-window` opens the file alone in a new window, quietly, once: a second
  /// brings that window forward (found by the place, not the URL, which a symlink could
  /// change).
  @Test func aFileBesideTheTranscriptOpensAloneInANewWindow() async throws {
    let scratch = try ScratchDir()
    let root = scratch.url.appendingPathComponent("ms").standardizedFileURL
    try scratch.dir("ms/a")
    try scratch.file("ms/a/notes.md")
    let model = AppModel(factory: factory, validate: { .success($0) })
    let made = self.made
    model.makeHarness = { root in
      WindowHarness(root: root) { _, deliver in
        let connection = FakeConnection(deliver: deliver)
        made.value.append(connection)
        return connection
      }
    }
    let spawned = Spawned()
    model.spawnWindow = { [spawned] window in spawned.loud.append(window) }
    model.spawnWindowQuietly = { [spawned] window in spawned.quiet.append(window) }
    model.openTestMacrospace(root.path, microspaces: [root.appendingPathComponent("a").path])
    try #require(model.windowHarness).start()
    let c = try #require(made.value.last)
    c.feed(
      #"{"type":"hello","protocol":1,"version":"0.9.0","kinds":["agent","mover","terminal","viewer"],"root":"\#(root.path)","client":1}"#
    )
    await settleMainQueue()
    let ms = try #require(model.store.microspaces.first?.id)
    let agent = try #require(model.newSession(in: ms))
    model.select(agent)
    model.handle(.openedViewer(path: "notes.md"), from: agent)
    await settleMainQueue()
    let start = c.requests.last { $0["type"] as? String == "start" && $0["kind"] as? String == "viewer" }
    let req = try #require(start?["req"] as? String)
    c.feed(#"{"type":"started","req":"\#(req)","session":"s5","kind":"viewer","location":"a"}"#)
    await settleMainQueue()
    #expect(model.sideViewer(of: "s5") != nil, "precondition: the file is beside the transcript")
    #expect(model.viewers.isEmpty, "precondition: with no row")

    c.feed(Self.showWindow("s5"))
    await settleMainQueue()
    #expect(spawned.loud.isEmpty, "the app isn't activated")
    let window = try #require(spawned.quiet.first, "the file opens in a window of its own")
    #expect(spawned.quiet.count == 1)
    #expect(window.navigationHidden)
    #expect(model.viewerWindowsWaiting.isEmpty, "nothing left waiting")
    #expect(model.sideViewer(of: "s5") != nil, "the slot keeps its own")

    c.feed(Self.showWindow("s5"))
    await settleMainQueue()
    #expect(spawned.quiet.count == 1, "a second show-window brings that window forward")
    #expect(spawned.loud.isEmpty)
  }

  @Test func aShowWindowForAnUnknownSessionOpensNothing() async throws {
    let (model, c, spawned) = try await model()
    c.feed(Self.showWindow("nobody"))
    await settleMainQueue()
    #expect(spawned.quiet.isEmpty && spawned.loud.isEmpty)
    #expect(model.viewerWindowsWaiting["nobody"] != nil, "it waits a moment for its viewer")
  }

  @Test func anAskOlderThanTheWaitIsDropped() throws {
    let model = AppModel(factory: factory, validate: { .success($0) })
    let spawned = Spawned()
    model.spawnWindowQuietly = { [spawned] window in spawned.quiet.append(window) }
    let asked = Date()
    model.showViewerWindow("v3", now: asked)
    #expect(model.viewerWindowsWaiting["v3"] == asked)
    let later = asked.addingTimeInterval(AppModel.viewerWindowWait + 1)
    model.showViewerWindow("v4", now: later)
    #expect(model.viewerWindowsWaiting["v3"] == nil, "a stale ask is dropped")
    #expect(model.viewerWindowsWaiting["v4"] == later)
  }

  /// The pane's 044225 handler: an `openFile` asking for a window isn't put in a side slot.
  @Test func anOpenFileWithWindowIsNotPassedOnForASideSlot() {
    let pane = ProtocolPane()
    var opened: [String] = []
    pane.onEvent = { if case .openedViewer(let path) = $0 { opened.append(path) } }
    pane.receive(.message(.openFile(path: "beside.md")))
    pane.receive(.message(.openFile(path: "alone.md", window: true)))
    #expect(opened == ["beside.md"])
  }
}
