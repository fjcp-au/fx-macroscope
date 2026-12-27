import Foundation
import MacroHarness
import MacsSharedCore
import MacsTestSupport
import Testing

@testable import fx_macroscope
import MacsModel

/// 153921 (142506): a harness run joins the row of the node that names it, then that node's
/// package: never the row its start summary's stamp names. A copy shares its original's
/// stamp, so the stamp would put the run on the wrong row.
@MainActor
struct RunJoinsItsOwnRowTests {
  let factory = FakeSessionPaneFactory()
  let model: AppModel

  init() { model = AppModel(factory: factory, validate: { .success($0) }) }
  let root = "/tmp/run-joins-ms"
  static let stamp = "2026-11-01-090000+1100-twin"

  private var space: MicroSpace.ID { MicroSpace(url: URL(fileURLWithPath: root + "/c")).id }

  private func rows() throws -> (original: Session, copy: Session) {
    model.openTestMacrospace(root, microspaces: [root + "/c"], conversations: [:], filter: .all)
    let first = try #require(model.store.addSession(to: space, conversation: Self.stamp, selecting: false))
    let second = try #require(model.store.addSession(to: space, conversation: Self.stamp, selecting: false))
    model.store.recordPackage(first.id, package: "twin.agent-test", notice: nil)
    model.store.recordPackage(second.id, package: "twin-copy.agent-test", notice: .copy)
    return (try #require(model.store.session(first.id)), try #require(model.store.session(second.id)))
  }

  private func sendTree() {
    var tree = NavTreeStore()
    let agent = { (package: String, session: String) in
      #"{"key":"agent:\#(package)","kind":"agent","label":"x","children":[],"id":"\#(package)","session":"\#(session)"}"#
    }
    let lines = [
      #"{"type":"nav-root","nodes":[{"key":"c","kind":"microspace","label":"c","children":[],"location":"c"}]}"#,
      #"{"type":"nav-microspace","location":"c","nodes":["#
        + [agent("twin.agent-test", "S1"), agent("twin-copy.agent-test", "S2")].joined(separator: ",")
        + "]}",
    ]
    for line in lines {
      if let message = NavTreeMessage(line: line) { tree.apply(message) }
    }
    model.navTree = tree
  }

  @Test func aRunJoinsTheRowOfItsOwnPackageNotOfItsStamp() throws {
    let (original, copy) = try rows()
    sendTree()
    #expect(model.navRow(ofHarnessSession: "S1", in: space)?.id == original.id)
    #expect(model.navRow(ofHarnessSession: "S2", in: space)?.id == copy.id)
  }

  /// designer-11 (142506): a New Agent whose package can't be made shows an alert with the
  /// harness's error line, and the tree gains no row.
  @Test func aNewAgentThatFailsBeforeItsRowShowsAnAlertNotARow() throws {
    model.openTestMacrospace(root, microspaces: [root + "/c"], conversations: [:], filter: .all)
    let id = try #require(model.newSession(in: space))
    let pane = try #require(factory.made.last)
    let line = "can't make \(root)/c/new-agent.agent: not writable"
    pane.onEvent?(.startRefused(line))
    #expect(model.alert?.message == line)
    #expect(!model.newAgentsAwaitingRow.contains(id))
    #expect(model.sidebarItems.allSatisfy { item in
      if case .session(let row) = item.kind { return row != id }
      return true
    }, "no row for it")
  }

  @Test func aRunWithNoNodeJoinsNoRow() throws {
    _ = try rows()
    sendTree()
    #expect(model.navRow(ofHarnessSession: "S9", in: space) == nil)
  }

  /// designer-11: "when its session ends before any node joins it" (reviewer G5).
  @Test func aNewAgentThatExitsBeforeItsNodeShowsAnAlertNotARow() throws {
    model.openTestMacrospace(root, microspaces: [root + "/c"], conversations: [:], filter: .all)
    let id = try #require(model.newSession(in: space))
    let pane = try #require(factory.made.last)
    pane.onEvent?(.exited(code: 3))
    #expect(model.alert?.title == "The new agent couldn\u{2019}t start")
    #expect(model.alert?.message.contains("exit code 3") == true)
    #expect(!model.newAgentsAwaitingRow.contains(id))
  }
}

/// 153921 (142506), through the harness's own path (`attachUnwatchedHarnessSessions`): a
/// copy and its original share one stamp, and each run goes to its own package's row.
@MainActor
struct HarnessRunsJoinTheirOwnPackagesTests {
  typealias FakeConnection = WindowHarnessTests.FakeConnection
  final class Made { var value: [FakeConnection] = [] }

  static let stamp = "2026-12-07-100000+0800"
  static let original = "twin.agent-test"
  static let copy = "twin-copy.agent-test"

  let made = Made()
  let model: AppModel
  let scratch: ScratchDir
  let root: URL
  let microspace: URL

  init() throws {
    model = AppModel(factory: FakeSessionPaneFactory(), validate: { .success($0) })
    model.packageSuffix = ".agent-test"
    let made = self.made
    model.makeHarness = { root in
      WindowHarness(root: root) { _, deliver in
        let connection = FakeConnection(deliver: deliver)
        made.value.append(connection)
        return connection
      }
    }
    scratch = try ScratchDir()
    root = scratch.url.appendingPathComponent("ms").standardizedFileURL
    microspace = try scratch.dir("ms/a").standardizedFileURL
    _ = try scratch.dir("ms/a/\(Self.original)")
    _ = try scratch.dir("ms/a/\(Self.copy)")
    model.openTestMacrospace(root.path, microspaces: [microspace.path])
  }

  private var microspaceID: MicroSpace.ID { MicroSpace(url: microspace).id }

  @Test func eachRunJoinsTheRowOfItsOwnPackageNotOfItsSharedStamp() async throws {
    try #require(model.windowHarness).start()
    let connection = try #require(made.value.last)
    connection.feed(
      #"{"type":"hello","protocol":1,"version":"1.179.0","kinds":["agent","mover","terminal","viewer","editor"],"root":"\#(root.path)","client":1,"features":["agent-packages","nav-tree"]}"#
    )
    await settleMainQueue()
    // The mail mover's start is out from the hello on, and no run is offered a pane while a
    // start is out (084757): its reply is taken first, as the harness's would be.
    if let req = connection.requests.last(where: {
      $0["type"] as? String == "start" && $0["kind"] as? String == "mover"
    })?["req"] as? String {
      connection.feed(#"{"type":"started","req":"\#(req)","session":"m1","kind":"mover","location":"."}"#)
      await settleMainQueue()
    }
    let item = { (package: String) in
      #"{"location":"a","id":"\#(package)","stamp":"\#(Self.stamp)","short":"twin","active_elsewhere":false,"package":"\#(package)"}"#
    }
    let reqs = connection.requests.filter { $0["type"] as? String == "conversations" }
      .compactMap { $0["req"] as? String }
    try #require(!reqs.isEmpty, "the hello asks for the package listing")
    for req in reqs {
      connection.feed(
        #"{"type":"conversations","req":"\#(req)","items":[\#(item(Self.original)),\#(item(Self.copy))]}"#)
    }
    await settleMainQueue()
    let node = { (package: String, session: String) in
      #"{"key":"agent:\#(package)","kind":"agent","label":"x","children":[],"id":"\#(package)","session":"\#(session)"}"#
    }
    connection.feed(
      #"{"type":"nav-root","nodes":[{"key":"a","kind":"microspace","label":"a","children":[],"location":"a"}]}"#)
    connection.feed(
      #"{"type":"nav-microspace","location":"a","nodes":[\#(node(Self.original, "S1")),\#(node(Self.copy, "S2"))]}"#
    )
    await settleMainQueue()
    // The copy's run is reported first, and both carry the one stamp.
    for (session, package) in [("S2", Self.copy), ("S1", Self.original)] {
      connection.feed(
        #"{"type":"session-started","session":"\#(session)","kind":"agent","location":"a","summary":{"conversation":"\#(Self.stamp)","state":"running","package":"\#(package)"}}"#
      )
    }
    await settleMainQueue()
    let rows = model.store.sessions(in: microspaceID)
    let ofOriginal = try #require(rows.first { $0.package?.hasSuffix(Self.original) == true })
    let ofCopy = try #require(rows.first { $0.package?.hasSuffix(Self.copy) == true })
    // The fake pane has no harness session of its own; the channel it was given names the run
    // it attaches to (the row's `harnessRun` is taken when the channel is made).
    func attached(_ row: Session) -> String? {
      let pane = model.pane(for: row.id) as? FakeSessionPane
      return (pane?.agentChannel?() as? HarnessMicaChannel)?.attachingTo
    }
    #expect(attached(ofOriginal) == "S1")
    #expect(attached(ofCopy) == "S2")
  }
}

/// 111251, at the app (reviewer G6, 142506): a New Agent on a folder's row starts with
/// `home` set to that folder, from the folder menu's `newAgentSession(on:)` through `harnessChannel`.
@MainActor
struct NewAgentOnAFolderSendsItsHomeTests {
  @Test func theStartedChannelCarriesTheFolderAsCwdAndHome() throws {
    let scratch = try ScratchDir()
    let base = scratch.url
    try scratch.dir("ms/docs")
    let factory = FakeSessionPaneFactory()
    let model = AppModel(factory: factory, validate: { .success($0) })
    let ms = MicroSpace(url: base.appendingPathComponent("ms"))
    model.openTestMacrospace(base.path, microspaces: [ms.url?.path ?? ""])
    model.windowHarness = WindowHarness(root: base) { _, _ in fatalError("never started") }
    let node = MacroSpaceTree.Node(
      path: "ms/docs", name: "docs", kind: .directory(ms.id, workdir: "docs"))
    let id = model.newAgentSession(on: node)
    #expect(id != nil)
    let channel = try #require(factory.made.last?.agentChannel)
    #expect((channel() as? HarnessMicaChannel)?.payload == #"{"cwd":"docs","home":"docs"}"#)
  }
}
