import Foundation
import MacsTestSupport
import Testing

@testable import MacsModel

/// The agents rename, step 2: the store is `.microspace/agents/` if it exists, else
/// `.microspace/convos/`; nothing writes `agents/` yet, and a store renamed while the app
/// runs is found by the next listing.
struct StoreLayoutTests {
  let scratch: ScratchDir

  init() throws { scratch = try ScratchDir() }

  private func space(_ name: String, stores: [String]) throws -> URL {
    let root = try scratch.dir(name)
    try scratch.dir("\(name)/.microspace")
    for store in stores { try scratch.dir("\(name)/.microspace/\(store)") }
    return root
  }

  private func conversation(_ name: String, in store: String, _ id: String) throws {
    try scratch.dir("\(name)/.microspace/\(store)/\(id)")
  }

  private func ids(_ root: URL) -> [String] {
    ConversationIndex.list(in: root).map(\.id).sorted()
  }

  @Test func theOldLayoutIsListed() throws {
    let root = try space("old", stores: ["convos"])
    try conversation("old", in: "convos", "2026-11-01-090000+1100")
    try conversation("old", in: "convos", "2026-11-02-090000+1100-named")
    #expect(ids(root) == ["2026-11-01-090000+1100", "2026-11-02-090000+1100-named"])
    #expect(ConversationIndex.directory(of: root).lastPathComponent == "convos")
  }

  @Test func theNewLayoutIsListed() throws {
    let root = try space("new", stores: ["agents"])
    try conversation("new", in: "agents", "2026-11-01-090000+1100")
    try conversation("new", in: "agents", "2026-11-02-090000+1100-named")
    #expect(ids(root) == ["2026-11-01-090000+1100", "2026-11-02-090000+1100-named"])
    #expect(ConversationIndex.directory(of: root).lastPathComponent == "agents")
  }

  @Test func theSameAgentsAreListedFromEitherLayout() throws {
    let old = try space("old", stores: ["convos"])
    let new = try space("new", stores: ["agents"])
    for (name, store) in [("old", "convos"), ("new", "agents")] {
      try conversation(name, in: store, "2026-11-01-090000+1100")
      try conversation(name, in: store, "2026-11-02-090000+1100-named")
      try conversation(name, in: store, "z_archive/2026-10-01-090000+1100")
    }
    #expect(ids(old) == ids(new))
    #expect(ids(new).count == 2, "the archive is left out of either")
  }

  @Test func withBothTheNewOneWins() throws {
    let root = try space("both", stores: ["convos", "agents"])
    try conversation("both", in: "convos", "2026-11-01-090000+1100")
    try conversation("both", in: "agents", "2026-11-02-090000+1100-named")
    #expect(ids(root) == ["2026-11-02-090000+1100-named"])
    #expect(ConversationIndex.directory(of: root).lastPathComponent == "agents")
  }

  @Test func withBothAnEmptyNewOneStillWins() throws {
    let root = try space("both-empty", stores: ["convos", "agents"])
    try conversation("both-empty", in: "convos", "2026-11-01-090000+1100")
    #expect(ids(root).isEmpty, "the lookup rule looks at the directory, not what is in it")
  }

  @Test func withNeitherTheOldPathIsNamedAndNothingIsListed() throws {
    let root = try space("neither", stores: [])
    #expect(ids(root).isEmpty)
    #expect(ConversationIndex.directory(of: root).lastPathComponent == "convos")
  }

  @Test func aPlainFileNamedAgentsIsNotAStore() throws {
    let root = try space("file", stores: ["convos"])
    try Data("x".utf8).write(to: root.appending(path: ".microspace/agents"))
    try conversation("file", in: "convos", "2026-11-01-090000+1100")
    #expect(ids(root) == ["2026-11-01-090000+1100"])
  }

  @Test func theStoreRenamedAwayIsFoundAgain() throws {
    let root = try space("moving", stores: ["convos"])
    try conversation("moving", in: "convos", "2026-11-01-090000+1100")
    #expect(ids(root) == ["2026-11-01-090000+1100"])
    let microspace = root.appending(path: ".microspace")
    try FileManager.default.moveItem(
      at: microspace.appending(path: "convos"), to: microspace.appending(path: "agents"))
    #expect(ids(root) == ["2026-11-01-090000+1100"], "the upgrade script moved it, and the row stays")
    try FileManager.default.moveItem(
      at: microspace.appending(path: "agents"), to: microspace.appending(path: "convos"))
    #expect(ids(root) == ["2026-11-01-090000+1100"], "and back")
  }

  @Test func aConversationsLockIsFoundThroughTheRule() throws {
    let root = try space("lock", stores: ["convos"])
    try conversation("lock", in: "convos", "2026-11-01-090000+1100")
    let id = "2026-11-01-090000+1100"
    let old = ConversationIndex.directory(of: root).appendingPathComponent(id)
    try Data("{\"pid\":1}".utf8).write(to: old.appending(path: "mica.lock"))
    let microspace = root.appending(path: ".microspace")
    try FileManager.default.moveItem(
      at: microspace.appending(path: "convos"), to: microspace.appending(path: "agents"))
    let moved = ConversationIndex.directory(of: root).appendingPathComponent(id)
    #expect(moved.path.hasSuffix(".microspace/agents/\(id)"))
    #expect(FileManager.default.fileExists(atPath: moved.appending(path: "mica.lock").path))
  }

  @Test func aPlainFoldersStoreFollowsTheSameRule() throws {
    let state = try scratch.dir("state")
    let folder = try scratch.dir("plain")
    let environment = ["XDG_STATE_HOME": state.path]
    let base = AnonymousMacroSpace.stateDirectory(environment: environment)
      .appending(path: "anonymous").appending(path: AnonymousMacroSpace.slug(AnonymousMacroSpace.standard(folder).path))
    func directory() -> String {
      AnonymousMacroSpace.conversationsDirectory(of: folder, environment: environment).lastPathComponent
    }
    #expect(directory() == "convos", "neither")
    try FileManager.default.createDirectory(at: base.appending(path: "convos"), withIntermediateDirectories: true)
    #expect(directory() == "convos", "old only")
    try FileManager.default.createDirectory(at: base.appending(path: "agents"), withIntermediateDirectories: true)
    #expect(directory() == "agents", "both")
    try FileManager.default.removeItem(at: base.appending(path: "convos"))
    #expect(directory() == "agents", "new only")
  }
}
