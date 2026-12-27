import Foundation
import MacroHarness
import MacsSharedCore
import MacsTestSupport
import Testing

@testable import fx_macroscope
import MacsModel

/// The list's Last active column for the rows that aren't agents' (the navigation columns
/// design, step 3): a microspace and the macrospace by their latest agent, the rest blank,
/// files and folders included (120819).
@MainActor
struct ListLastActiveTests {
  let manager: WindowManager
  let model: AppModel

  init() {
    let manager = WindowManager(
      notifier: nil, factory: FakeSessionPaneFactory(), hosts: HostStore(fileURL: nil))
    manager.validate = { .success($0) }
    manager.settings = MacroSpaceSettings(
      defaults: UserDefaults(suiteName: "last-active-\(UUID())")!)
    self.manager = manager
    model = manager.makeModel(factory: FakeSessionPaneFactory())
    manager.register(model: model, window: nil)
  }

  private func date(_ seconds: Double) -> Date { Date(timeIntervalSince1970: seconds) }

  private func touch(_ url: URL, _ when: Date) throws {
    try FileManager.default.setAttributes([.modificationDate: when], ofItemAtPath: url.path)
  }

  private func conversation(_ name: String, at seconds: Double) -> Conversation {
    Conversation(
      id: "2026-11-01-090000+1100-\(name)", lastActive: date(seconds), lock: .free)
  }

  private func microspace(_ path: String) -> MicroSpace.ID? {
    model.store.microspaces.first { $0.url?.standardizedFileURL.path == path }?.id
  }

  /// Last active belongs to agents (120819): a file, folder, directory or favourite is blank,
  /// however recently it was modified.
  @Test func aFileAndAFolderAreBlank() throws {
    let scratch = try ScratchDir()
    let folder = try scratch.dir("notes")
    let file = try scratch.file("notes/plan.md")
    try touch(file, date(1_000_000))
    try touch(folder, date(2_000_000))
    model.openTestMacrospace(scratch.url.path, microspaces: [])

    let sidebarFile = AppModel.SidebarFile(
      key: "notes/plan.md", name: "plan.md", url: file, opens: true)
    #expect(model.listLastActive(of: .file(sidebarFile)) == nil)
    let node = MacroSpaceTree.Node(path: "notes", name: "notes", kind: .folder)
    #expect(model.listLastActive(of: .folder(node)) == nil)
    #expect(model.listLastActive(of: .directory(node)) == nil)
    let favourite = AppModel.Favourite(key: "notes", name: "notes", url: folder)
    #expect(model.listLastActive(of: .favourite(favourite)) == nil)
    // Their cells skip the 10 s tick.
    let kinds: [AppModel.SidebarItem.Kind] = [
      .file(sidebarFile), .folder(node), .directory(node), .favourite(favourite),
    ]
    for kind in kinds {
      #expect(!AppModel.listMayHaveLastActive(kind))
    }
  }

  /// A microspace shows its latest agent's time, never a limit's lift time; one with no
  /// agents is blank; the macrospace shows the latest of them all.
  @Test func aMicrospaceAndTheMacrospaceShowTheirLatestAgent() throws {
    let a = "/tmp/last-active/ms/a"
    let b = "/tmp/last-active/ms/b"
    let empty = "/tmp/last-active/ms/empty"
    model.openTestMacrospace(
      "/tmp/last-active/ms", microspaces: [a, b, empty],
      conversations: [
        a: [conversation("a1", at: 100), conversation("a2", at: 300)],
        b: [conversation("b1", at: 200)],
      ])
    let idA = try #require(microspace(a))
    let idB = try #require(microspace(b))
    let idEmpty = try #require(microspace(empty))
    // A limit lifting far ahead changes nothing.
    let limited = try #require(model.store.sessions(in: idB).first)
    model.store.recordLimit(
      limited.id, LimitStatus(kind: .window, resetsAt: date(9_000_000)))

    func row(_ id: MicroSpace.ID, _ name: String) -> AppModel.SidebarItem.Kind {
      .microspace(id, MacroSpaceTree.Node(path: name, name: name, kind: .microspace(id)))
    }
    #expect(model.listLastActive(of: row(idA, "a")) == date(300))
    #expect(model.listLastActive(of: row(idB, "b")) == date(200))
    #expect(model.listLastActive(of: row(idEmpty, "empty")) == nil)
    #expect(model.listLastActive(of: .root) == date(300))
    #expect(AppModel.listMayHaveLastActive(row(idA, "a")))
    #expect(AppModel.listMayHaveLastActive(.root))
  }

  /// The rows the design leaves blank stay blank: the shared rows and the headings.
  /// A file's agent row with nothing open: its conversation's last write (084222).
  @Test func aFilesAgentShowsItsConversationsLastWrite() throws {
    let a = "/tmp/last-active/file-agent/a"
    let conversation = Conversation(
      id: "2026-11-01-090000+1100-plan", lastActive: date(300), lock: .free,
      about: .init(path: "plan.md"))
    model.openTestMacrospace(
      "/tmp/last-active/file-agent", microspaces: [a], conversations: [a: [conversation]])
    let id = try #require(microspace(a))
    let place = AppModel.FileAgentPlace(
      fileKey: "a/plan.md", microspaceID: id, path: "plan.md", url: nil, viewer: nil,
      conversation: conversation.id)
    #expect(model.listLastActive(of: .fileAgent(place)) == date(300))
    let none = AppModel.FileAgentPlace(
      fileKey: "a/x.md", microspaceID: id, path: "x.md", url: nil, viewer: nil,
      conversation: nil)
    #expect(model.listLastActive(of: .fileAgent(none)) == nil, "no conversation, nothing open")
    #expect(AppModel.listMayHaveLastActive(.fileAgent(place)))
  }

  @Test func theOtherRowsStayBlank() {
    let a = "/tmp/last-active/blank/a"
    model.openTestMacrospace(
      "/tmp/last-active/blank", microspaces: [a],
      conversations: [a: [conversation("a1", at: 100)]])
    let blank: [AppModel.SidebarItem.Kind] = [
      .audit, .resuming, .favourites, .macromail, .mailNotMoved, .pacer, .providers, .mcpServers,
      .process(AppModel.ProcessPlace(microspace: "/m", name: "serve")),
      .location, .defaultProvider, .notes,
    ]
    for kind in blank {
      #expect(model.listLastActive(of: kind) == nil)
      #expect(!AppModel.listMayHaveLastActive(kind))
    }
  }
}
