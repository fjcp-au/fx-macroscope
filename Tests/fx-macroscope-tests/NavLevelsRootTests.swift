import Foundation
import MacroHarness
import MacsModel
import MacsSharedCore
import MacsTestSupport
import Testing

@testable import fx_macroscope

/// The levels' stand-in as the real window's client keeps them (`WindowHarness.syncLevels`
/// over scopekit's `HarnessClient`): a level closed is dropped from the tree at once, and the
/// answer is true only then; a level asked for arrives later, when `answer` is called, as
/// maha's reply would (the window then redraws and asks again, `navTreeChanged`).
@MainActor
final class ClientNavLevels: NavLevelChannel {
  let offersNavLevels = true
  let outline: NavTreeStore
  /// What maha answers for each row asked open.
  let answers: [String: NavLevel]
  /// The rows asked open now.
  private(set) var asked: Set<String> = []
  private var held: [String: NavLevel] = [:]

  init(outline: NavTreeStore, answers: [String: NavLevel]) {
    self.outline = outline
    self.answers = answers
  }

  /// The client's tree: the outline and the levels held.
  var tree: NavTreeStore {
    var tree = outline
    for level in held.values { tree.apply(.level(level)) }
    return tree
  }

  func syncLevels(open: Set<String>, showsHidden: Bool) -> Bool {
    let closing = asked.subtracting(open)
    for key in closing { held[key] = nil }
    asked = open
    return !closing.isEmpty
  }

  /// maha's replies: each row asked open whose level isn't held gets it. True when one came.
  func answer() -> Bool {
    let due = asked.filter { held[$0] == nil }.compactMap { answers[$0] }
    for level in due { held[level.key] = level }
    return !due.isEmpty
  }
}

/// A plain folder as the list's root (item 184425): Open in Navigation Panel or a
/// double-click on a folder no agent is in (so maha's outline lacks it, and only its parent's
/// level holds it). The levels asked for must settle, with the root's level shown.
@MainActor
struct NavLevelsRootTests {
  let model = AppModel(factory: FakeSessionPaneFactory(), validate: { .success($0) })
  let root = "/tmp/nav-levels-root-ms"

  /// The outline: microspace `c` and the folder `group`. The levels: the macrospace's (with a
  /// plain folder `notes` beside them), `c`'s (with its directory `docs`), and each plain
  /// folder's own file.
  private let client: ClientNavLevels = {
    var outline = NavTreeStore()
    let top = [
      NavNode(key: "c", kind: .microspace, label: "c", location: "c"),
      NavNode(key: "group", kind: .folder, label: "group"),
    ]
    outline.apply(.root(nodes: top))
    outline.apply(.microspace(location: "c", nodes: []))
    func file(_ key: String, _ path: String) -> NavNode {
      NavNode(
        key: "file:" + key, kind: .file, label: (path as NSString).lastPathComponent, path: path)
    }
    let notes = NavNode(key: "notes", kind: .folder, label: "notes")
    let answers = [
      ".": NavLevel(key: ".", nodes: top + [notes]),
      "c": NavLevel(key: "c", nodes: [NavNode(key: "c/docs", kind: .directory, label: "docs")]),
      "c/docs": NavLevel(key: "c/docs", nodes: [file("c/docs/guide.md", "docs/guide.md")]),
      "notes": NavLevel(key: "notes", nodes: [file("notes/todo.md", "notes/todo.md")]),
    ]
    return ClientNavLevels(outline: outline, answers: answers)
  }()

  /// Opens the macrospace on All Files, makes `key` the root once its row is listed, and lets
  /// maha answer until nothing more is asked; the rounds that took (10: it never settled).
  private func rootAt(_ key: String, parent: String) -> Int {
    model.navLevelChannelOverride = client
    model.openTestMacrospace(root, microspaces: [root + "/c"])
    model.navTreeSource = { [client] _ in client.tree }
    if parent != "." { model.setExpanded(parent, true) }
    model.syncNavLevels()
    _ = client.answer()
    model.syncNavLevels()
    model.setListRoot(key)
    var rounds = 0
    while rounds < 10, client.answer() {
      model.syncNavLevels()
      rounds += 1
    }
    return rounds
  }

  private func names() -> [String] {
    model.sidebarItems.compactMap { item in
      if case .file(let file) = item.kind { return file.name }
      return nil
    }
  }

  @Test func aDirectoryOfAMicrospaceAsTheRootSettles() {
    let rounds = rootAt("c/docs", parent: "c")
    #expect(rounds < 10, "the levels asked for never settle: \(client.asked.sorted())")
    #expect(client.asked.isSuperset(of: ["c", "c/docs"]), "\(client.asked.sorted())")
    #expect(names() == ["guide.md"])
  }

  @Test func aPlainTopFolderAsTheRootSettles() {
    let rounds = rootAt("notes", parent: ".")
    #expect(rounds < 10, "the levels asked for never settle: \(client.asked.sorted())")
    #expect(client.asked.isSuperset(of: [".", "notes"]), "\(client.asked.sorted())")
    #expect(names() == ["todo.md"])
  }
}
