import Foundation
import MacroHarness
import MacsModel
import MacsTerminal
import MacsTestSupport
import Testing

@testable import fx_macroscope

/// The defaults file and Reset Layout (050702, macs-5).
@MainActor
struct DefaultTreesTests {
  private func model() -> AppModel {
    let manager = WindowManager(notifier: nil, factory: FakeSessionPaneFactory(), hosts: HostStore(fileURL: nil))
    manager.validate = { .success($0) }
    return manager.makeModel()
  }

  /// A scratch folder holding `fx-macroscope/`, which the file's folder is.
  private func folder(_ scratch: ScratchDir) throws -> URL { try scratch.dir("fx-macroscope") }

  private func isSetAside(_ loaded: DefaultTrees.Loaded) -> Bool {
    if case .setAside = loaded { true } else { false }
  }

  @Test func eachItemHasAKind() {
    #expect(DefaultTrees.kind(of: .agent(microspace: "m", stamp: "s")) == .folderAgent)
    #expect(DefaultTrees.kind(of: .viewer(microspace: "m", path: "a.md")) == .fileAgent)
    #expect(DefaultTrees.kind(of: .macromail) == .macromail)
    #expect(DefaultTrees.kind(of: .audit) == .audit)
    #expect(DefaultTrees.kind(of: .macrospace) == .other, "the macrospace row shows nothing: no kind of its own")
    #expect(DefaultTrees.kind(of: .pacer) == .other)
  }

  @Test func theFileLivesInTheConfigFolder() {
    #expect(DefaultTrees.defaultDirectory().path.hasSuffix("/.config/fx-macroscope"))
  }

  @Test func theFileRoundTripsAndAMissingOneIsToday() throws {
    let scratch = try ScratchDir()
    let directory = try folder(scratch)
    #expect(DefaultTrees.load(directory: directory) == .missing)
    let trees = DefaultTrees(trees: [.macromail: .single(.conversation)])
    try JSONEncoder().encode(trees).write(to: directory.appending(path: DefaultTrees.fileName))
    #expect(DefaultTrees.load(directory: directory) == .file(trees))
    #expect(trees.tree(for: DefaultTrees.Kind.macromail) == .single(.conversation))
    #expect(trees.tree(for: DefaultTrees.Kind.audit) == nil)
  }

  @Test func aBadOrNewerFileIsSetAsideWithAReason() throws {
    let scratch = try ScratchDir()
    let directory = try folder(scratch)
    let file = directory.appending(path: DefaultTrees.fileName)
    try Data("not json".utf8).write(to: file)
    let bad = DefaultTrees.load(directory: directory)
    #expect(isSetAside(bad))
    if case .setAside(let reason) = bad { #expect(reason.contains("not readable")) }
    #expect(!FileManager.default.fileExists(atPath: file.path))
    #expect(FileManager.default.fileExists(atPath: file.appendingPathExtension("bad").path))
    try Data(#"{"version": 99, "trees": {}}"#.utf8).write(to: file)
    let newer = DefaultTrees.load(directory: directory)
    if case .setAside(let reason) = newer { #expect(reason.contains("newer")) } else { Issue.record("not set aside") }
  }

  @Test func aLinkAtTheNameIsSetAside() throws {
    let scratch = try ScratchDir()
    let directory = try folder(scratch)
    let target = directory.appending(path: "elsewhere.json")
    try Data(#"{"version": 1, "trees": {}}"#.utf8).write(to: target)
    try FileManager.default.createSymbolicLink(
      at: directory.appending(path: DefaultTrees.fileName), withDestinationURL: target)
    #expect(isSetAside(DefaultTrees.load(directory: directory)))
  }

  @Test func aFreshItemTakesItsKindsDefaultAndResetReturnsToIt() {
    let model = model()
    model.selectMacromail()
    model.showInRow(.toolCalls)
    #expect(model.selectedTree == nil, "no defaults: today's look")
    #expect(!model.canResetLayout)
    model.layouts.useDefaults(DefaultTrees(trees: [.macromail: .single(.conversation)]))
    let fresh = model.selectedTree
    #expect(fresh?.contents.count == 2)
    #expect(!model.canResetLayout, "the default is not its own")
    model.splitLeaf(holding: .conversation, along: .row, showing: .toolCalls)
    #expect(model.canResetLayout)
    #expect(model.selectedTree != fresh)
    model.resetLayout()
    #expect(!model.canResetLayout)
    #expect(model.selectedTree == fresh)
  }

  /// The default, made to fit the row, is what the view reads; writing it back unchanged
  /// must not make it the item's own (the front tab counts as part of the tree, so a change
  /// of front is stored).
  @Test func writingTheFittedDefaultBackStoresNothing() {
    let model = model()
    model.selectMacromail()
    model.layouts.useDefaults(DefaultTrees(trees: [.macromail: .single(.conversation)]))
    model.showInRow(.toolCalls)
    model.resetLayout()
    #expect(!model.canResetLayout)
    model.setSelectedTree(model.selectedTree)
    #expect(!model.canResetLayout, "a tree equal to the default is not stored")
  }

  @Test func anotherKindKeepsTodaysLook() {
    let model = model()
    model.layouts.useDefaults(DefaultTrees(trees: [.macromail: .single(.conversation)]))
    model.selectAudit()
    #expect(model.selectedTree == nil)
  }
}
