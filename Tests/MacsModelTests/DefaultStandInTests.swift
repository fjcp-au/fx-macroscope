import Foundation
import Testing

@testable import MacsModel

/// What a default says (050702): the own-file stand-in, and reconciling by what an item can show.
struct DefaultStandInTests {
  private let file = RowColumn.Content.viewer(microspace: "m", path: "a.md")

  private func besideFile() -> ContentTree {
    .split(
      axis: .row,
      parts: [
        .init(node: .leaf(tabs: [.conversation], front: nil)),
        .init(node: .leaf(tabs: [.ownFile], front: nil)),
      ])
  }

  @Test func theStandInIsNoRealViewer() {
    #expect(RowColumn.Content.ownFile == .viewer(microspace: "", path: ""))
  }

  @Test func aFileItemResolvesTheStandInToItsFile() {
    let resolved = besideFile().resolvingOwnFile(as: file)
    #expect(resolved.contents == [.conversation, file])
    #expect(resolved.path(of: file) == [1])
  }

  @Test func anItemWithNoFileDropsItAndTheGapCloses() {
    let resolved = besideFile().resolvingOwnFile(as: nil)
    #expect(resolved == .leaf(tabs: [.conversation], front: nil))
  }

  @Test func aTreeWithoutTheStandInIsUnchanged() {
    let tree = ContentTree.leaf(tabs: [.conversation, .toolCalls], front: 1)
    #expect(tree.resolvingOwnFile(as: file) == tree)
  }

  @Test func resolvedTreeReadsTheKindsDefault() {
    let defaults = DefaultTrees(trees: [.fileAgent: besideFile(), .folderAgent: besideFile()])
    let viewer = ItemKey.viewer(microspace: "m", path: "a.md")
    #expect(defaults.resolvedTree(for: viewer)?.contents == [.conversation, file])
    let agent = ItemKey.agent(microspace: "m", stamp: "t")
    #expect(defaults.resolvedTree(for: agent) == .leaf(tabs: [.conversation], front: nil))
    #expect(defaults.resolvedTree(for: .audit) == nil)
  }

  @Test func reconcileKeepsWhatTheItemCanShowAndDropsTheRest() {
    let tree = ContentTree.leaf(tabs: [.conversation, .toolCalls, file], front: nil)
    // The row has only the conversation.
    let plain = tree.reconciled(with: [.conversation])
    #expect(plain.contents == [.conversation])
    let viewer = ItemKey.viewer(microspace: "m", path: "a.md")
    let kept = tree.reconciled(
      with: [.conversation], keeping: DefaultTrees.showable(for: viewer, hasAgent: true))
    #expect(kept.contents == [.conversation, .toolCalls, file])
    // A file the item can't show (a folder agent) is dropped.
    let agent = ItemKey.agent(microspace: "m", stamp: "t")
    let folder = tree.reconciled(with: [.conversation], keeping: DefaultTrees.showable(for: agent, hasAgent: true))
    #expect(folder.contents == [.conversation, .toolCalls])
  }

  @Test func anItemWithoutAnAgentDropsToolCalls() {
    let tree = ContentTree.leaf(tabs: [.conversation, .toolCalls], front: nil)
    let mail = tree.reconciled(
      with: [.conversation], keeping: DefaultTrees.showable(for: .macromail, hasAgent: false))
    #expect(mail.contents == [.conversation])
  }

  @Test func aFileWithoutAnAgentDropsToolCalls() {
    let tree = ContentTree.leaf(tabs: [.conversation, .toolCalls], front: nil)
    let viewer = ItemKey.viewer(microspace: "m", path: "a.md")
    let without = tree.reconciled(
      with: [.conversation], keeping: DefaultTrees.showable(for: viewer, hasAgent: false))
    #expect(without.contents == [.conversation])
    let with = tree.reconciled(
      with: [.conversation], keeping: DefaultTrees.showable(for: viewer, hasAgent: true))
    #expect(with.contents == [.conversation, .toolCalls])
  }

  @Test func theFileSpellsTheStandInOwnFile() throws {
    let json = #"""
      {"version": 1, "trees": {"fileAgent": {"split": {"axis": "row", "parts": [
        {"weight": 1, "node": {"leaf": {"tabs": [{"conversation": {}}]}}},
        {"weight": 1, "node": {"leaf": {"tabs": ["ownFile"]}}}]}}}}
      """#
    let read = try DefaultTrees.decode(Data(json.utf8))
    let tree = try #require(read.tree(for: DefaultTrees.Kind.fileAgent))
    #expect(tree.contents == [.conversation, .ownFile])
    let viewer = ItemKey.viewer(microspace: "m", path: "a.md")
    #expect(read.resolvedTree(for: viewer)?.contents == [.conversation, file])
  }

  @Test func aPathSpelledOwnFileIsNoStandIn() throws {
    let json = #"""
      {"version": 1, "trees": {"fileAgent": {"leaf": {"tabs": [
        {"conversation": {}}, {"viewer": {"microspace": "m", "path": "ownFile"}}]}}}}
      """#
    let read = try DefaultTrees.decode(Data(json.utf8))
    let tree = try #require(read.tree(for: DefaultTrees.Kind.fileAgent))
    #expect(tree.contents == [.conversation, .viewer(microspace: "m", path: "ownFile")])
  }

  @Test func theStandInNeverEntersARow() {
    let contents = DefaultTrees.withoutStandIn([.conversation, .ownFile, file])
    #expect(contents == [.conversation, file])
    #expect(!DefaultTrees.showable(for: .audit, hasAgent: false).contains(.ownFile))
  }
}
