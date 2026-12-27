import Foundation
import MacroHarness
import MacsSharedCore
import MacsTestSupport
import Testing

@testable import fx_macroscope
import MacsModel

/// Agents of the same name in two microspaces (item 131631): an agent's id is a package's
/// path from its microspace's root, so `reviewer` in `a` and in `c` share it; maha scopes
/// their keys by microspace (`agent:<ms>|<id>`). Each row must stand for its own
/// microspace's agent: a click selects it alone, and Move to Bin bins only the rows
/// selected.
@MainActor
struct NavTreeSelectionTests {
  let factory = FakeSessionPaneFactory()
  let model: AppModel
  let root = "/tmp/nav-tree-selection-ms"
  /// The package id both microspaces' `reviewer` has.
  let reviewer = ".microspace/agents/reviewer.agent"
  let x = "2026-11-01-090000+1100-x"

  init() {
    model = AppModel(factory: factory, validate: { .success($0) })
    model.openTestMacrospace(
      root, microspaces: [root + "/a", root + "/c"],
      conversations: [
        root + "/a": [Conversation(id: reviewer, lastActive: .now, lock: .free)],
        root + "/c": [
          Conversation(id: reviewer, lastActive: .now, lock: .free),
          Conversation(id: x, lastActive: .now, lock: .free),
        ],
      ], filter: .all)
    sendTree()
  }

  private var a: MicroSpace.ID { MicroSpace(url: URL(fileURLWithPath: root + "/a")).id }
  private var c: MicroSpace.ID { MicroSpace(url: URL(fileURLWithPath: root + "/c")).id }

  /// maha's tree: `a` holds `reviewer`; `c` holds `reviewer` and `x`; each agent has a
  /// shell, `sandboxed`; every key scoped by its microspace, as maha sends it.
  private func sendTree() {
    var tree = NavTreeStore()
    let lines = [
      #"{"type":"nav-root","nodes":[{"key":"a","kind":"microspace","label":"a","children":[],"location":"a"},{"key":"c","kind":"microspace","label":"c","children":[],"location":"c"}]}"#,
      #"{"type":"nav-microspace","location":"a","nodes":["# + agent(reviewer, in: "a") + "]}",
      #"{"type":"nav-microspace","location":"c","nodes":["#
        + agent(reviewer, in: "c") + "," + agent(x, in: "c") + "]}",
    ]
    for line in lines {
      let message = NavTreeMessage(line: line)
      #expect(message != nil, "scopekit reads the line")
      if let message { tree.apply(message) }
    }
    model.navTree = tree
  }

  private func agent(_ id: String, in microspace: String) -> String {
    let shell =
      #"{"key":"shell:\#(microspace)|\#(id)/sandboxed","kind":"shell","label":"sandboxed","children":[],"shell":"sandboxed"}"#
    return #"{"key":"agent:\#(microspace)|\#(id)","kind":"agent","label":"\#(id)","children":["#
      + shell + #"],"id":"\#(id)"}"#
  }

  /// The session row of `conversation` in `microspace`.
  private func session(_ conversation: String, in microspace: MicroSpace.ID) throws -> Session.ID {
    try #require(
      model.store.sessions(in: microspace).first { $0.savedConversation == conversation }?.id)
  }

  /// The session rows under the microspace row `name`, in order.
  private func sessionRows(under name: String) throws -> [Session.ID] {
    let items = model.listItems
    let index = try #require(
      items.firstIndex {
        if case .microspace(_, let node) = $0.kind { node.name == name } else { false }
      })
    let depth = items[index].depth
    return items[(index + 1)...].prefix { $0.depth > depth }.compactMap {
      if case .session(let id) = $0.kind { id } else { nil }
    }
  }

  @Test func eachRowStandsForItsOwnMicrospacesAgent() throws {
    #expect(model.navTree?.isEmpty == false)
    let ids = model.listItems.map(\.id)
    #expect(Set(ids).count == ids.count, "no two rows share an id")
    #expect(try sessionRows(under: "a") == [session(reviewer, in: a)])
    #expect(try sessionRows(under: "c") == [session(reviewer, in: c), session(x, in: c)])
  }

  /// maha's keys are each the tree's own: the agents' and their shells' too.
  @Test func mahasScopedKeysAreUnique() throws {
    let tree = try #require(model.navTree)
    let nodes = tree.joined().flatMap(\.descendants)
    #expect(Set(nodes.map(\.key)).count == nodes.count)
    #expect(nodes.filter { $0.kind == .shell }.count == 3)
  }

  /// A click on `a`'s reviewer row selects that row alone, and stands for `a`'s agent.
  @Test func aClickSelectsTheOneRow() throws {
    let clicked = try #require(try sessionRows(under: "a").first)
    model.setSidebarSelection([AnyHashable(clicked)])
    #expect(model.selectedTargets == [.session(try session(reviewer, in: a))])
    let rows = model.listItems.filter { model.selectedRowIDs.contains($0.id) }
    #expect(rows.count == 1, "one row drawn selected")
  }

  /// `a`'s reviewer row and `c`'s x row, ⌘-clicked, then Move to Bin: those two
  /// agents, never `c`'s reviewer.
  @Test func moveAgentsToBinTakesOnlyTheRowsSelected() throws {
    let clicked = [
      try #require(try sessionRows(under: "a").first), try #require(try sessionRows(under: "c").last),
    ]
    model.setSidebarSelection(Set(clicked.map { AnyHashable($0) }))
    let chosen = [try session(reviewer, in: a), try session(x, in: c)]
    #expect(model.selectedTargets == chosen.map { .session($0) })
    _ = model.performSelection(.moveToBin, on: model.selectedTargets, confirm: { _ in true })
    let question = try #require(model.deleteQuestion)
    #expect(question.items.map(\.subject) == chosen.map { .session($0) })
  }

  /// Whatever lists a row twice, the list shows it once: the later one goes, with its rows.
  @Test func theListShowsEachRowOnce() {
    let one = UUID()
    let two = UUID()
    let rows = [
      AppModel.SidebarItem(kind: .session(one), depth: 1, id: one),
      AppModel.SidebarItem(kind: .session(two), depth: 1, id: two),
      AppModel.SidebarItem(kind: .session(one), depth: 1, id: one),
      AppModel.SidebarItem(kind: .notes, depth: 2, id: "under the copy"),
      AppModel.SidebarItem(kind: .notes, depth: 1, id: "after it"),
    ]
    #expect(AppModel.uniqueRows(rows).map(\.id) == [AnyHashable(one), AnyHashable(two), AnyHashable("after it")])
  }
}
