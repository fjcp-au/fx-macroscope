import Foundation
import MacsModel
import MacsSharedCore
import MacsTestSupport
import Testing

@testable import fx_macroscope

/// 085515: a folder opened as the window opens (the Finder, Open Recent, `macs`) comes before
/// the harness has listed its microspace's agents. The open waits for the listing, so the
/// microspace never looks empty and no new agent starts beside the ones on disk. Packages
/// use the `.agent-test` suffix (the sandbox refuses a `*.agent` path).
@MainActor
struct OpenBeforeListingTests {
  typealias FakeConnection = WindowHarnessTests.FakeConnection
  final class Made { var value: [FakeConnection] = [] }

  static let stamp = "2026-12-09-164434+0800"

  let scratch: ScratchDir
  let root: URL
  let space: URL
  let spaceB: URL

  init() throws {
    scratch = try ScratchDir()
    root = scratch.url.appendingPathComponent("ms").standardizedFileURL
    space = try scratch.dir("ms/a").standardizedFileURL
    spaceB = try scratch.dir("ms/b").standardizedFileURL
    _ = try scratch.dir("ms/a/sub")
  }

  /// A launch: a new model on the macrospace (its walk `spaces`, its old store `onDisk`),
  /// its harness not yet started.
  private func launch(
    spaces: [URL]? = nil, onDisk: [String: [Conversation]] = [:]
  ) -> (AppModel, Made) {
    let made = Made()
    let model = AppModel(factory: FakeSessionPaneFactory(), validate: { .success($0) })
    model.packageSuffix = ".agent-test"
    model.makeHarness = { root in
      WindowHarness(root: root) { _, deliver in
        let connection = FakeConnection(deliver: deliver)
        made.value.append(connection)
        return connection
      }
    }
    model.openTestMacrospace(
      root.path, microspaces: (spaces ?? [space]).map(\.path), conversations: onDisk)
    return (model, made)
  }

  /// A launch of the "(no macrospace)" window holding `space` alone, its harness not yet
  /// started (091747).
  private func launchAnonymous() -> (AppModel, Made) {
    let made = Made()
    let model = AppModel(factory: FakeSessionPaneFactory(), validate: { .success($0) })
    model.packageSuffix = ".agent-test"
    let settings = MacroSpaceSettings(defaults: UserDefaults(suiteName: "open-before-\(UUID())")!)
    settings.anonymous = AnonymousMacroSpace(folders: [space])
    model.settings = settings
    model.isAnonymousFolder = { _ in true }
    model.listConversations = { _ in [] }
    model.readLock = { _ in .free }
    model.makeAnonymousHarness = { folders in
      WindowHarness(anonymousFolders: folders) { _, deliver in
        let connection = FakeConnection(deliver: deliver)
        made.value.append(connection)
        return connection
      }
    }
    model.makeHarness = { _ in
      Issue.record("no macrospace harness")
      return nil
    }
    model.openAnonymous()
    return (model, made)
  }

  private var id: MicroSpace.ID { MicroSpace(url: space).id }

  /// The harness says hello (packages), then lists microspace `a` with `packages`.
  private func hello(_ model: AppModel, _ made: Made, listing packages: [String]) async throws {
    try #require(model.windowHarness).start()
    let connection = try #require(made.value.last)
    connection.feed(
      #"{"type":"hello","protocol":1,"version":"1.179.0","kinds":["agent","mover","terminal","viewer","editor"],"root":"\#(root.path)","client":1,"features":["agent-packages"]}"#
    )
    await settleMainQueue()
    let items = packages.map {
      #"{"location":"a","id":"\#($0)","stamp":"\#(Self.stamp)","short":"x","slug":"engineer","active_elsewhere":false,"package":"\#($0)"}"#
    }
    let reqs = connection.requests.filter {
      $0["type"] as? String == "conversations" && $0["location"] as? String == "a"
    }.compactMap { $0["req"] as? String }
    try #require(!reqs.isEmpty, "the listing of a was asked for")
    for req in reqs {
      connection.feed(
        #"{"type":"conversations","req":"\#(req)","items":[\#(items.joined(separator: ","))]}"#)
    }
    await settleMainQueue()
  }

  /// Answers every listing asked of `connection` so far, each at its own location: the
  /// packages `listings` names there, or none; `failing` answers each with an error.
  private func answerListings(
    _ connection: FakeConnection, _ listings: [String: [String]], failing: Bool = false
  ) async {
    for request in connection.requests where request["type"] as? String == "conversations" {
      guard let req = request["req"] as? String, let location = request["location"] as? String
      else { continue }
      if failing {
        connection.feed(#"{"type":"error","req":"\#(req)","message":"no listing"}"#)
        continue
      }
      let items = (listings[location] ?? []).map {
        #"{"location":"\#(location)","id":"\#($0)","stamp":"\#(Self.stamp)","short":"x","slug":"engineer","active_elsewhere":false,"package":"\#($0)"}"#
      }
      connection.feed(
        #"{"type":"conversations","req":"\#(req)","items":[\#(items.joined(separator: ","))]}"#)
    }
    await settleMainQueue()
  }

  /// The hello of a harness offering packages: at `root`, or with none (anonymous).
  private func helloLine(root: String?) -> String {
    let rootField = root.map { #","root":"\#($0)""# } ?? ""
    return
      #"{"type":"hello","protocol":1,"version":"1.179.0","kinds":["agent","mover","terminal","viewer","editor"]\#(rootField),"client":1,"features":["agent-packages"]}"#
  }

  private func agents(_ model: AppModel) -> [Session] {
    agents(model, in: id)
  }

  private func agents(_ model: AppModel, in id: MicroSpace.ID) -> [Session] {
    model.store.sessions(in: id).filter { $0.kind == .microAgent }
  }

  /// One agent at the microspace's root: open, start, quit, reopen. Each launch shows that
  /// one agent, with its own stamp and name, started; no new agent beside it.
  @Test func oneRootAgentStaysOneThroughAReopen() async throws {
    _ = try scratch.dir("ms/a/engineer.agent-test")
    for _ in 0..<2 {
      let (model, made) = launch()
      model.openPath(space)
      #expect(agents(model).isEmpty, "nothing starts before the listing")
      try await hello(model, made, listing: ["engineer.agent-test"])
      let rows = agents(model)
      #expect(rows.count == 1, "exactly the agent on disk")
      let row = try #require(rows.first)
      #expect(row.stamp == Self.stamp)
      #expect(row.package?.hasSuffix("engineer.agent-test") == true, "its own package")
      #expect(row.state != .inactive, "the open started it")
    }
  }

  /// A conversation named before the listing is found once it lands, not refused.
  @Test func aNamedConversationWaitsForTheListing() async throws {
    _ = try scratch.dir("ms/a/engineer.agent-test")
    let (model, made) = launch()
    model.openPath(space, conversation: Self.stamp)
    #expect(model.alert == nil, "no 'No such agent' before the listing")
    try await hello(model, made, listing: ["engineer.agent-test"])
    #expect(model.alert == nil)
    let rows = agents(model)
    #expect(rows.count == 1)
    #expect(rows.first?.stamp == Self.stamp)
    #expect(rows.first?.state != .inactive)
  }

  /// One agent in a subfolder: still exactly that one.
  @Test func oneAgentInASubfolderStaysOne() async throws {
    _ = try scratch.dir("ms/a/sub/engineer.agent-test")
    let (model, made) = launch()
    model.openPath(space.appendingPathComponent("sub"))
    #expect(agents(model).isEmpty)
    try await hello(model, made, listing: ["sub/engineer.agent-test"])
    let rows = agents(model)
    #expect(rows.count == 1)
    #expect(rows.first?.stamp == Self.stamp)
  }

  /// Zero agents: the macrospace opened at its root lists none and starts none.
  @Test func zeroAgentsListsNone() async throws {
    let (model, made) = launch()
    try await hello(model, made, listing: [])
    #expect(agents(model).isEmpty)
  }

  /// Zero agents, the microspace's folder opened: nothing starts until the listing says
  /// there is no agent; then the bare-launch rule starts one new agent, and only one.
  @Test func zeroAgentsOpenedStartsOneOnlyAfterTheListing() async throws {
    let (model, made) = launch()
    model.openPath(space)
    #expect(agents(model).isEmpty, "nothing starts before the listing")
    try await hello(model, made, listing: [])
    #expect(agents(model).count == 1)
  }

  // MARK: 091747

  /// The "(no macrospace)" window: an open there starts the harness for its listing (no
  /// mover starts it), and then shows the one agent on disk, started.
  @Test func anOpenInTheWindowWithNoMacrospaceStartsItsHarness() async throws {
    _ = try scratch.dir("ms/a/engineer.agent-test")
    let (model, made) = launchAnonymous()
    model.openPath(space)
    #expect(agents(model).isEmpty, "nothing starts before the listing")
    let connection = try #require(made.value.last, "the open started the harness")
    connection.feed(helloLine(root: nil))
    await settleMainQueue()
    await answerListings(connection, [space.path: ["engineer.agent-test"]])
    let rows = agents(model)
    #expect(rows.count == 1, "exactly the agent on disk")
    #expect(rows.first?.stamp == Self.stamp)
    #expect(rows.first?.state != .inactive, "the open started it")
  }

  /// Two opens before the listing: each waits for its own, and neither is lost.
  @Test func twoOpensBeforeTheListingBothLand() async throws {
    _ = try scratch.dir("ms/a/engineer.agent-test")
    _ = try scratch.dir("ms/b/engineer.agent-test")
    let (model, made) = launch(spaces: [space, spaceB])
    model.openPath(space)
    model.openPath(spaceB)
    try #require(model.windowHarness).start()
    let connection = try #require(made.value.last)
    connection.feed(helloLine(root: root.path))
    await settleMainQueue()
    await answerListings(
      connection, ["a": ["engineer.agent-test"], "b": ["engineer.agent-test"]])
    for (name, url) in [("a", space), ("b", spaceB)] {
      let rows = agents(model, in: MicroSpace(url: url).id)
      #expect(rows.count == 1, "\(name): exactly the agent on disk")
      #expect(rows.first?.state != .inactive, "\(name): its open started it")
    }
  }

  /// A listing that fails settles the open: the agent the old store knows starts, and no
  /// new agent starts beside the packages that went unlisted.
  @Test func aFailedListingSettlesTheOpen() async throws {
    let old = Conversation(
      id: "2026-11-01-090000+1100-older", lastActive: Date(timeIntervalSince1970: 1), lock: .free)
    let (model, made) = launch(onDisk: [space.path: [old]])
    model.openPath(space)
    try #require(model.windowHarness).start()
    let connection = try #require(made.value.last)
    connection.feed(helloLine(root: root.path))
    await settleMainQueue()
    await answerListings(connection, [:], failing: true)
    let rows = agents(model)
    #expect(rows.count == 1, "the old store's agent, and no new one")
    #expect(rows.first?.state != .inactive, "the open started it")
  }
}
