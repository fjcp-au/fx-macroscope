import Foundation
import MacsModel
import MacsSharedCore
import MacsTestSupport
import Testing

@testable import fx_macroscope

/// macs-12 (fx-agents-arch's panel drag and filter design, "Detach on drag" and "Copies"),
/// over a fake harness: a file agent's package dropped on its own asks to detach, then moves;
/// a copy's packages become new agents; a copy's row makes one. Over a scratch macrospace
/// `ms` with the microspace `ms/a`; packages use the `.agent-test` suffix (the sandbox refuses
/// a `*.agent` path).
@MainActor
struct AgentCopiesTests {
  typealias FakeConnection = WindowHarnessTests.FakeConnection
  final class Made { var value: [FakeConnection] = [] }
  final class Asked { var value: [String] = [] }

  let made = Made()
  let model: AppModel
  let scratch: ScratchDir
  let root: URL
  let microspace: URL
  let src: URL
  let notes: URL
  let package: URL
  let plain: URL

  private static let fileStamp = "2026-12-02-100000+1100"
  private static let both = ["attach-agent", "new-agent-from-copy"]
  private static let copyPackage = "src/x copy.agent-test"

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
    microspace = root.appendingPathComponent("a")
    src = try scratch.dir("ms/a/src").standardizedFileURL
    notes = try scratch.file("ms/a/notes.md").standardizedFileURL
    package = try scratch.dir("ms/a/notes.md.agent-test").standardizedFileURL
    plain = try scratch.file("ms/a/plain.txt").standardizedFileURL
    var copy = Conversation(id: Self.copyPackage, lastActive: nil, lock: .free)
    copy.package = Self.copyPackage
    copy.listedStamp = "2026-12-02-090000+1100-x"
    copy.notice = .copy
    model.openTestMacrospace(
      root.path, microspaces: [microspace.path], conversations: [microspace.path: [copy]])
    model.fileConversations[microspaceID] = [
      Conversation(id: Self.fileStamp, lastActive: .now, lock: .free, about: .init(path: "notes.md"))
    ]
  }

  private var microspaceID: MicroSpace.ID { MicroSpace(url: microspace).id }

  private func hello(_ features: [String]) -> String {
    let list = features.map { "\"\($0)\"" }.joined(separator: ",")
    return
      #"{"type":"hello","protocol":1,"version":"1.179.0","kinds":["agent","mover","terminal","viewer","editor"],"root":"\#(root.path)","client":1,"features":[\#(list)]}"#
  }

  /// Starts the window's harness, whose `hello` lists `features`.
  private func start(_ features: [String]) async throws -> FakeConnection {
    try #require(model.windowHarness).start()
    let connection = try #require(made.value.last)
    connection.feed(hello(features))
    await settleMainQueue()
    return connection
  }

  private func verdict(_ urls: [URL], into folder: URL, option: Bool = false) -> ListDropVerdict {
    model.dropVerdict(of: urls, into: folder, macrospaces: [root.path], option: option, command: false)
  }

  private func exists(_ url: URL) -> Bool { FileManager.default.fileExists(atPath: url.path) }

  private func request(_ type: String, in c: FakeConnection) throws -> (body: [String: Any], req: String) {
    let body = try #require(c.requests.last { $0["type"] as? String == type })
    return (body, try #require(body["req"] as? String))
  }

  private static func noQuestion(_ name: String, _ folder: String) -> Bool {
    Issue.record("asked about \(name) in \(folder)")
    return false
  }

  private func copyRow() throws -> Session {
    try #require(model.store.sessions(in: microspaceID).first { $0.packageNotice == .copy })
  }

  // MARK: The verdicts

  @Test func aFileAgentsPackageOnItsOwnAsksToDetach() async throws {
    _ = try await start(Self.both)
    #expect(verdict([package], into: src) == .askDetach(package))
    #expect(verdict([package, plain], into: src) == .blocked(.move, AppModel.detachOnItsOwn(package)), "never with others")
    #expect(verdict([notes], into: src) == .accept(.move), "the file still takes it along")
  }

  @Test func aCopyCarryingAPackageGoesAhead() async throws {
    _ = try await start(Self.both)
    #expect(verdict([notes], into: src, option: true) == .accept(.copy))
    #expect(
      verdict([package], into: src, option: true) == .blocked(.copy, AppModel.fileAgentCopyHeldBack(package)),
      "a file's agent is copied with its file")
  }

  /// An older harness: the refusals before macs-12.
  @Test func withoutTheFeaturesTheDropsAreHeldBackAsBefore() async throws {
    _ = try await start([])
    #expect(verdict([notes], into: src, option: true) == .blocked(.copy, AppModel.copyHeldBack(notes)))
    guard case .blocked(.move, let text) = verdict([package], into: src) else {
      Issue.record("not held back")
      return
    }
    #expect(text.contains("Drag the file"))
  }

  // MARK: Coming to the front (115939)

  private func rescans(_ c: FakeConnection) -> [[String: Any]] {
    c.requests.filter { $0["type"] as? String == "rescan" }
  }

  @Test func comingToTheFrontRescansOnlyAMicrospaceWhoseFolderChanged() async throws {
    let c = try await start(["agent-packages"])
    model.appDidBecomeActive()
    await settleMainQueue()
    #expect(rescans(c).count == 1, "the first time: everything")
    model.appDidBecomeActive()
    await settleMainQueue()
    #expect(rescans(c).count == 1, "nothing changed: no rescan")
    _ = try scratch.dir("ms/a/made-in-the-finder.agent-test")
    model.appDidBecomeActive()
    await settleMainQueue()
    let all = rescans(c)
    #expect(all.count == 2, "a new package: one rescan")
    #expect(all.last?["location"] as? String == "a", "of that microspace")
  }

  // MARK: Detach on drag

  @Test func cancelLeavesBoth() async throws {
    let c = try await start(Self.both)
    let asked = Asked()
    let why = await model.detachAndMove(
      package, into: src,
      ask: { file, folder in
        asked.value.append("\(file) into \(folder)")
        return false
      }, keepBoth: Self.noQuestion)
    #expect(why == nil)
    #expect(asked.value == ["notes.md into src"])
    #expect(!c.requests.contains { $0["type"] as? String == "detach-agent" })
    #expect(exists(notes) && exists(package))
  }

  /// The design's test: Detach and Move gives `Untitled N.agent` in the new folder.
  @Test func detachAndMoveMovesTheUntitledPackage() async throws {
    let c = try await start(Self.both)
    let (model, package, src) = (model, package, src)
    let task = Task { await model.detachAndMove(package, into: src, ask: { _, _ in true }, keepBoth: Self.noQuestion) }
    await settleMainQueue()
    let (body, req) = try request("detach-agent", in: c)
    #expect(body["agent"] as? String == Self.fileStamp)
    #expect(body["location"] as? String == "a")
    // The harness renames the package where it is, then answers.
    let untitled = microspace.appendingPathComponent("Untitled.agent-test")
    try FileManager.default.moveItem(at: package, to: untitled)
    c.feed(#"{"type":"agent-detached","req":"\#(req)","agent":"\#(Self.fileStamp)","package":"Untitled.agent-test"}"#)
    #expect(await task.value == nil)
    #expect(exists(src.appendingPathComponent("Untitled.agent-test")))
    #expect(!exists(untitled))
    #expect(exists(notes), "the file stays where it is")
  }

  @Test func aBusyAgentIsRefusedInTheDesignsWords() async throws {
    let c = try await start(Self.both)
    let (model, package, src) = (model, package, src)
    let task = Task { await model.detachAndMove(package, into: src, ask: { _, _ in true }, keepBoth: Self.noQuestion) }
    await settleMainQueue()
    let (_, req) = try request("detach-agent", in: c)
    c.feed(#"{"type":"error","req":"\#(req)","message":"it is working","reason":"agent-busy"}"#)
    #expect(await task.value == "\u{201C}notes.md\u{201D}\u{2019}s agent is busy. It can be detached when its turn ends.")
    #expect(exists(package))
  }

  // MARK: A copy becomes a new agent

  @Test func aCopysPackagesAreFoundButNotInsidePackagesOrBuildTrees() throws {
    let docs = try scratch.dir("ms/a/docs")
    let deep = try scratch.dir("ms/a/docs/deep/y.md.agent-test").standardizedFileURL
    try scratch.dir("ms/a/docs/deep/y.md.agent-test/inner.agent-test")
    try scratch.dir("ms/a/docs/.build/z.agent-test")
    func found(_ urls: [URL]) -> [String] { model.packages(in: urls).map(\.standardizedFileURL.path) }
    #expect(found([docs]) == [deep.path])
    #expect(found([notes, plain]) == [package.path], "the package beside a copied file")
    #expect(found([package]) == [package.path], "a package itself")
  }

  @Test func aCopysPackageIsMadeANewAgent() async throws {
    let c = try await start(Self.both)
    let model = self.model
    let copied = model.performDrop([notes], into: src, operation: .copy, keepBoth: Self.noQuestion)
    let task = Task { await model.newAgentsFromCopies(copied) }
    await settleMainQueue()
    let (body, req) = try request("new-agent-from-copy", in: c)
    #expect(body["location"] as? String == "a")
    #expect(body["path"] as? String == "src/notes.md.agent-test")
    c.feed(#"{"type":"new-agent-made","req":"\#(req)","location":"a","path":"src/notes.md.agent-test"}"#)
    await task.value
    #expect(model.alert == nil)
  }

  @Test func aRefusedCopyStaysACopyWithAnAlert() async throws {
    let c = try await start(Self.both)
    let model = self.model
    let copied = model.performDrop([notes], into: src, operation: .copy, keepBoth: Self.noQuestion)
    let task = Task { await model.newAgentsFromCopies(copied) }
    await settleMainQueue()
    let (_, req) = try request("new-agent-from-copy", in: c)
    c.feed(#"{"type":"error","req":"\#(req)","message":"it is open elsewhere","reason":"held-elsewhere"}"#)
    await task.value
    #expect(model.alert?.title == "A copied agent stays a copy")
    #expect(model.alert?.message.contains("it is open elsewhere") == true)
  }

  // MARK: File › Duplicate (macs-13)

  /// Duplicates `url` as File › Duplicate does, and answers the `new-agent-from-copy` it
  /// sends; returns that request's path, or nil when none was sent.
  private func duplicated(_ url: URL, in c: FakeConnection) async throws -> String? {
    model.duplicateItem(at: url)
    await settleMainQueue()
    guard let body = c.requests.last(where: { $0["type"] as? String == "new-agent-from-copy" }) else {
      return nil
    }
    let req = try #require(body["req"] as? String)
    let path = try #require(body["path"] as? String)
    c.feed(#"{"type":"new-agent-made","req":"\#(req)","location":"a","path":"\#(path)"}"#)
    await settleMainQueue()
    return path
  }

  @Test func aDuplicatedPackageIsMadeANewAgent() async throws {
    let c = try await start(Self.both)
    try scratch.dir("ms/a/src/w.agent-test")
    let path = try await duplicated(src.appendingPathComponent("w.agent-test"), in: c)
    #expect(path == "src/w copy.agent-test", "a package keeps its suffix, numbered before it")
    #expect(model.alert == nil)
  }

  @Test func aDuplicatedFolderMakesItsPackagesNewAgents() async throws {
    let c = try await start(Self.both)
    try scratch.dir("ms/a/docs/v.agent-test")
    let path = try await duplicated(microspace.appendingPathComponent("docs"), in: c)
    #expect(path == "docs copy/v.agent-test")
  }

  @Test func aDuplicatedFileLeavesItsAgentWithTheOriginal() async throws {
    let c = try await start(Self.both)
    let path = try await duplicated(notes, in: c)
    #expect(path == nil)
    #expect(exists(microspace.appendingPathComponent("notes copy.md")))
    #expect(!exists(microspace.appendingPathComponent("notes copy.md.agent-test")))
  }

  /// macs-15: a folder agent's row has Duplicate, which copies its package; a file's agent
  /// has none, its copy naming no file.
  @Test func aFolderAgentsRowDuplicatesItsPackage() throws {
    let id = try copyRow().id
    let url = try #require(model.duplicableURL(for: .session(id)))
    #expect(url.path == microspace.appendingPathComponent(Self.copyPackage).standardizedFileURL.path)
    let row = AppModel.SidebarItem(kind: .session(id), depth: 0, id: "row")
    let duplicate = model.rowMenuPlan(for: [.session(id)], row: row).joined().first { $0.command == .duplicate }
    #expect(duplicate?.title == NavbarView.duplicateTitle)
    #expect(model.binnableURL(for: .session(id)) == nil, "Move to Bin and Rename… still take no package")
  }

  // MARK: Make a New Agent from This Copy (no menu item since macs-15; the model's)

  @Test func aCopyCantBeMadeNewUntilTheHarnessCan() async throws {
    let id = try copyRow().id
    #expect(!model.canMakeNewAgentFromCopy(id))
    #expect(
      model.newAgentFromCopyNote(id)
        == "This window\u{2019}s harness can\u{2019}t make a new agent from a copy")
    _ = try await start(Self.both)
    #expect(model.canMakeNewAgentFromCopy(id))
    #expect(model.newAgentFromCopyNote(id) == "")
  }

  @Test func aCopysRowSendsItsPackage() async throws {
    let c = try await start(Self.both)
    let row = try copyRow()
    model.makeNewAgentFromCopy(row.id)
    await settleMainQueue()
    let (body, req) = try request("new-agent-from-copy", in: c)
    #expect(body["location"] as? String == "a")
    #expect(body["path"] as? String == Self.copyPackage)
    c.feed(#"{"type":"error","req":"\#(req)","message":"not found","reason":"not-found"}"#)
    await settleMainQueue()
    #expect(model.alert?.title == "\(row.title) stays a copy")
  }

  @Test func itIsOnlyForACopy() {
    #expect(!model.canMakeNewAgentFromCopy(UUID()))
  }

  // MARK: Listings that cross

  private static func listing(_ req: String, package: String, short: String) -> String {
    #"{"type":"conversations","req":"\#(req)","items":[{"location":"a","id":"\#(package)","stamp":"2026-12-02-110000+1100","short":"\#(short)","active_elsewhere":false,"package":"\#(package)"}]}"#
  }

  /// Two listings of one microspace cross (the app came to the front while a copy was made a
  /// new agent): the first is answered last, and the second's packages stay.
  @Test func anOlderListingAnsweredLastIsDropped() async throws {
    let c = try await start(Self.both + ["agent-packages"])
    func sent() -> [String] {
      c.requests.filter { $0["type"] as? String == "conversations" }
        .compactMap { $0["req"] as? String }
    }
    // The `hello` lists once too (`packagesOffered`); its request may be written after the
    // two below, and then it, not the second listing, was answered first (040716, run 5).
    // Wait for it and answer it, and wait on each step with a deadline, not a fixed settle.
    await settle(until: { sent().count == 1 })
    try #require(sent().count == 1)
    c.feed(#"{"type":"conversations","req":"\#(sent()[0])","items":[]}"#)
    await settleMainQueue()
    // Each listing's request is written from its own task, in no fixed order: send the second
    // only once the first's is written, so the request order is the call order.
    model.listPackageAgents(in: [microspaceID])
    await settle(until: { sent().count == 2 })
    model.listPackageAgents(in: [microspaceID])
    await settle(until: { sent().count == 3 })
    let reqs = Array(sent().suffix(2))
    try #require(reqs.count == 2)
    c.feed(Self.listing(reqs[1], package: "new.agent-test", short: "new"))
    await settle(until: { model.packageAgents[microspaceID]?.map(\.package) == ["new.agent-test"] })
    c.feed(Self.listing(reqs[0], package: "old.agent-test", short: "old"))
    await settleMainQueue()
    await settleMainQueue()
    #expect(model.packageAgents[microspaceID]?.map(\.package) == ["new.agent-test"])
  }

  /// Settles the main queue until `done` holds, or ten seconds pass.
  private func settle(until done: () -> Bool) async {
    let deadline = Date().addingTimeInterval(10)
    while !done(), Date() < deadline { await settleMainQueue() }
  }
}
