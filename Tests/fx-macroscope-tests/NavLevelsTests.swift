import Foundation
import MacroHarness
import MacsModel
import MacsSharedCore
import MacsTestSupport
import Testing

@testable import fx_macroscope

/// The levels' stand-in: it offers them, and keeps what the app last asked for.
@MainActor
final class FakeNavLevelChannel: NavLevelChannel {
  var offersNavLevels = true
  /// Each change asked for, in order.
  private(set) var asks: [(open: Set<String>, showsHidden: Bool)] = []
  var open: Set<String> { asks.last?.open ?? [] }
  var showsHidden: Bool { asks.last?.showsHidden ?? false }

  func syncLevels(open: Set<String>, showsHidden: Bool) -> Bool {
    if open != self.open || showsHidden != self.showsHidden {
      asks.append((open, showsHidden))
    }
    // The tests' tree is their own: nothing to drop from a client's copy.
    return false
  }
}

/// All Files from maha's levels (macs-12, fx-agents-arch's
/// `2026-12-04-tree-on-expand-design.md`): the rows a level holds, hidden ones, a refusal,
/// the "and N more" row, and the levels asked for as rows open and close.
@MainActor
struct NavLevelsTests {
  let factory = FakeSessionPaneFactory()
  let model: AppModel
  let channel = FakeNavLevelChannel()
  let root = "/tmp/nav-levels-ms"

  init() {
    model = AppModel(factory: factory, validate: { .success($0) })
  }

  private func open(filter: AgentFilter = .allFiles, showsHidden: Bool = false) {
    model.navLevelChannelOverride = channel
    model.openTestMacrospace(
      root, microspaces: [root + "/c"], filter: filter, showsHiddenFiles: showsHidden)
  }

  /// The outline (`c` alone, and the folder `group` holding nothing yet), with `levels`.
  private func send(_ levels: [NavLevel]) {
    var tree = NavTreeStore()
    tree.apply(
      .root(nodes: [
        NavNode(key: "c", kind: .microspace, label: "c", location: "c"),
        NavNode(key: "group", kind: .folder, label: "group"),
      ]))
    tree.apply(.microspace(location: "c", nodes: []))
    for level in levels { tree.apply(.level(level)) }
    model.navTree = tree
    model.syncNavLevels()
  }

  private func directory(_ key: String, hidden: Bool = false) -> NavNode {
    NavNode(
      key: key, kind: .directory, label: (key as NSString).lastPathComponent, hidden: hidden)
  }

  private func file(_ path: String, in microspace: String = "c", hidden: Bool = false) -> NavNode {
    let key = microspace.isEmpty ? path : microspace + "/" + path
    return NavNode(
      key: "file:" + key, kind: .file, label: (path as NSString).lastPathComponent, path: path,
      hidden: hidden)
  }

  /// The rows as `depth:name`: a container's ends `/`, a hidden row starts `~`, a refused
  /// one ends `!`; the more row is `more N`.
  private func rows() -> [String] {
    model.sidebarItems.compactMap { item in
      var label: String
      switch item.kind {
      case .root: label = "root"
      case .folder(let node), .directory(let node): label = node.name + "/"
      case .microspace(_, let node): label = node.name + "/"
      case .file(let file): label = file.name
      case .more(let count): label = "more \(count)"
      default: return nil
      }
      if item.isHidden { label = "~" + label }
      if item.note != nil { label += "!" }
      return "\(item.depth):" + label
    }
  }

  @Test func allFilesDrawsALevelEveryFolderAndFile() {
    open()
    send([
      NavLevel(key: "c", nodes: [directory("c/docs"), file("README.md")]),
    ])
    #expect(rows() == ["0:root", "1:c/", "2:docs/", "2:README.md", "1:group/"])
  }

  @Test func aFileAboveTheMicrospacesIsListed() {
    open()
    send([
      NavLevel(
        key: ".",
        nodes: [
          NavNode(key: "c", kind: .microspace, label: "c", location: "c"),
          NavNode(key: "group", kind: .folder, label: "group"),
          file("notes.md", in: ""),
        ]),
    ])
    #expect(rows() == ["0:root", "1:c/", "1:group/", "1:notes.md"])
    let notes = model.sidebarItems.compactMap { item -> AppModel.SidebarFile? in
      if case .file(let file) = item.kind { return file }
      return nil
    }
    #expect(notes.map(\.key) == ["notes.md"])
    #expect(notes.first?.url.path == root + "/notes.md")
    #expect(notes.first?.opens == false)
  }

  @Test func hiddenRowsShowDimmedOnlyWhenTheWindowShowsThem() {
    let level = NavLevel(
      key: "c", nodes: [directory("c/.git", hidden: true), file(".env", hidden: true), file("a.md")])
    open()
    send([level])
    #expect(rows() == ["0:root", "1:c/", "2:a.md", "1:group/"])
    model.setShowsHiddenFiles(true)
    #expect(rows() == ["0:root", "1:c/", "2:~.git/", "2:~.env", "2:a.md", "1:group/"])
  }

  @Test func aRefusedFolderShowsItsReason() {
    open()
    model.setExpanded("c/private", true)
    send([
      NavLevel(key: "c", nodes: [directory("c/private")]),
      NavLevel(key: "c/private", denied: "Operation not permitted"),
    ])
    #expect(rows() == ["0:root", "1:c/", "2:private/!", "1:group/"])
    let item = model.sidebarItems.first { $0.id == AnyHashable("c/private") }
    #expect(item.map { model.listRowLook(of: $0).help.contains("Operation not permitted") } == true)
  }

  @Test func theMoreRowComesLastQuietAndUnselectable() {
    open()
    send([NavLevel(key: "c", nodes: [file("a.md"), file("b.md")], more: 7)])
    #expect(rows() == ["0:root", "1:c/", "2:a.md", "2:b.md", "2:more 7", "1:group/"])
    guard let more = model.sidebarItems.first(where: { if case .more = $0.kind { true } else { false } })
    else {
      Issue.record("no more row")
      return
    }
    let look = model.listRowLook(of: more)
    #expect(look.name == "and 7 more")
    #expect(look.isQuiet)
    #expect(!AppModel.isSelectableRow(more.kind))
    #expect(AppModel.isSelectableRow(.root))
    #expect(AppModel.disclosureKey(more.kind) == nil)
  }

  /// A click on "and N more", or Down onto it, keeps the selection where it was (review fix).
  @Test func proposingOnlyTheMoreRowKeepsTheSelection() {
    let kinds: [AppModel.SidebarItem.Kind] = [.root, .notes, .more(7)]
    func kind(_ row: Int) -> AppModel.SidebarItem.Kind? { kinds.indices.contains(row) ? kinds[row] : nil }
    let current = IndexSet(integer: 1)
    #expect(AppModel.allowedSelection(IndexSet(integer: 2), current: current, kind: kind) == current)
    #expect(AppModel.allowedSelection(IndexSet([0, 2]), current: current, kind: kind) == IndexSet(integer: 0))
    #expect(AppModel.allowedSelection(IndexSet(), current: current, kind: kind) == IndexSet())
  }

  @Test func theRowsShownOpenAreTheLevelsAskedFor() {
    open()
    send([NavLevel(key: "c", nodes: [directory("c/docs")])])
    #expect(channel.open == [".", "c", "group"])
    model.setExpanded("c/docs", true)
    #expect(channel.open == [".", "c", "group", "c/docs"])
    model.setExpanded("c/docs", false)
    #expect(channel.open == [".", "c", "group"])
    model.setExpanded("c", false)
    #expect(channel.open == [".", "group"])
  }

  @Test func aLevelsRowsAreNotOpenByDefault() {
    open()
    send([NavLevel(key: "c", nodes: [directory("c/docs")])])
    #expect(!model.sidebarOpenByDefault.contains("c/docs"))
    #expect(!model.isExpanded("c/docs"))
    #expect(model.isExpanded("c"))
  }

  @Test func theRowsSavedOpenAreAskedForAtOnce() {
    open()
    model.macroWindow.expandedFolders = ["c/docs", "c/docs/api", "c/other/deep", "shells:x"]
    send([])
    #expect(channel.open == [".", "c", "group", "c/docs", "c/docs/api"])
    // No level holds `c/docs` yet: it is asked for with the row under it, in one go.
    let first = channel.asks.first { $0.open.contains("c/docs") }
    #expect(first?.open.contains("c/docs/api") == true)
  }

  @Test func leavingAllFilesClosesEveryLevel() {
    open()
    send([NavLevel(key: "c", nodes: [directory("c/docs")])])
    model.setAgentFilter(.all)
    #expect(channel.open.isEmpty)
    model.setAgentFilter(.allFiles)
    #expect(channel.open == [".", "c", "group"])
  }

  @Test func showHiddenFilesAsksForHiddenRows() {
    open()
    send([])
    #expect(!channel.showsHidden)
    model.setShowsHiddenFiles(true)
    #expect(channel.showsHidden)
    model.setAgentFilter(.all)
    #expect(!channel.showsHidden)
  }

  /// An older maha, with no levels: All Files asks for none and shows the outline alone
  /// (macs-13: the app no longer lists the disk). scki lists a folder by what it holds, so the
  /// empty `group` is left out.
  @Test func withNoLevelsAllFilesShowsTheOutlineAlone() {
    channel.offersNavLevels = false
    open()
    send([])
    #expect(channel.asks.isEmpty)
    #expect(!model.usesNavLevels)
    #expect(rows() == ["0:root", "1:c/"], "the outline alone, the empty folder left out")
  }
}
