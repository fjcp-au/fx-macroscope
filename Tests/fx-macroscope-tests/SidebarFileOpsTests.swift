import Foundation
import MacsSharedCore
import MacsTestSupport
import Testing

@testable import fx_macroscope
import MacsModel

extension ScratchDir {
  /// A file with `text` in it.
  @discardableResult
  fileprivate func file(_ path: String, _ text: String) throws -> URL {
    let url = try file(path)
    try Data(text.utf8).write(to: url)
    return url
  }
}

/// The Explorer's right-click file work: New Text File and New Folder (the untitled name,
/// where it lands, its row selected and renamed), Duplicate (Finder's names) and Move to Bin (never a hard delete). Real files
/// in a scratch folder; the Bin is a stand-in folder, never the real Trash.
struct SidebarFileOpsTests {
  // MARK: New Text File: the name

  @Test func aNameIsTrimmed() throws {
    let name = try SidebarFileOps.validated("  notes.txt \n", in: URL(fileURLWithPath: "/x")) { _ in
      false
    }
    #expect(name == "notes.txt")
  }

  @Test(arguments: ["", "   ", ".", "..", "a/b", "/abs", "nul\u{0}name"])
  func aNameThatIsNoNameIsRefused(_ bad: String) {
    #expect(throws: FileNameProblem.self) {
      try SidebarFileOps.validated(bad, in: URL(fileURLWithPath: "/x")) { _ in false }
    }
  }

  @Test func aNameInUseIsRefused() throws {
    let scratch = try ScratchDir()
    try scratch.file("taken.txt", "hi")
    #expect(throws: FileNameProblem.exists("taken.txt")) {
      try SidebarFileOps.validated("taken.txt", in: scratch.url) {
        FileManager.default.fileExists(atPath: $0.path)
      }
    }
  }

  @Test func theFileIsMadeEmptyAndNeverOverwritten() throws {
    let scratch = try ScratchDir()
    let url = try SidebarFileOps.createTextFile(named: "new.txt", in: scratch.url)
    #expect(url.lastPathComponent == "new.txt")
    #expect(try Data(contentsOf: url).isEmpty)
    try Data("keep".utf8).write(to: url)
    #expect(throws: (any Error).self) {
      try SidebarFileOps.createTextFile(named: "new.txt", in: scratch.url)
    }
    #expect(try String(contentsOf: url, encoding: .utf8) == "keep")
  }

  // MARK: Duplicate: Finder's names

  @Test func aCopyIsNamedAsFinderNamesIt() {
    func name(_ n: String, dir: Bool = false, taken: Set<String> = []) -> String {
      SidebarFileOps.copyName(of: n, isDirectory: dir, taken: { taken.contains($0) })
    }
    #expect(name("a.txt") == "a copy.txt")
    #expect(name("a.txt", taken: ["a copy.txt"]) == "a copy 2.txt")
    #expect(name("a.txt", taken: ["a copy.txt", "a copy 2.txt"]) == "a copy 3.txt")
    // A copy of a copy is not a copy of a copy.
    #expect(name("a copy.txt", taken: ["a copy.txt"]) == "a copy 2.txt")
    #expect(name("a copy 2.txt", taken: ["a copy.txt", "a copy 2.txt"]) == "a copy 3.txt")
    #expect(name("v1.2", dir: true) == "v1.2 copy")
    #expect(name(".gitignore") == ".gitignore copy")
    #expect(name("Makefile") == "Makefile copy")
    #expect(name("archive.tar.gz") == "archive.tar copy.gz")
  }

  @Test func aDuplicateSitsBesideTheOriginalAndLeavesItAlone() throws {
    let scratch = try ScratchDir()
    let original = try scratch.file("a.txt", "one")
    let first = try SidebarFileOps.duplicate(original)
    let second = try SidebarFileOps.duplicate(original)
    #expect(first.lastPathComponent == "a copy.txt")
    #expect(second.lastPathComponent == "a copy 2.txt")
    #expect(first.deletingLastPathComponent().standardizedFileURL == scratch.url.standardizedFileURL)
    #expect(try String(contentsOf: original, encoding: .utf8) == "one")
    #expect(try String(contentsOf: first, encoding: .utf8) == "one")
  }

  @Test func aFolderIsDuplicatedWithItsContents() throws {
    let scratch = try ScratchDir()
    let folder = try scratch.dir("docs")
    try Data("x".utf8).write(to: folder.appendingPathComponent("x.md"))
    let copy = try SidebarFileOps.duplicate(folder)
    #expect(copy.lastPathComponent == "docs copy")
    #expect(FileManager.default.fileExists(atPath: copy.appendingPathComponent("x.md").path))
    #expect(FileManager.default.fileExists(atPath: folder.appendingPathComponent("x.md").path))
  }

  // MARK: Links are refused (061732)

  /// A link at `name` in the scratch folder, to `target`.
  @discardableResult
  private func link(_ name: String, to target: URL, in scratch: ScratchDir) throws -> URL {
    let url = scratch.url.appending(path: name)
    try FileManager.default.createSymbolicLink(at: url, withDestinationURL: target)
    return url
  }

  private func names(in folder: URL) throws -> [String] {
    try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted()
  }

  @Test func nothingIsMadeInAFolderReachedThroughALink() throws {
    let scratch = try ScratchDir()
    let target = try scratch.dir("target")
    let linked = try link("linked", to: target, in: scratch)
    #expect(throws: LinkRefused.self) { try SidebarFileOps.createTextFile(named: "a.txt", in: linked) }
    #expect(throws: LinkRefused.self) { try SidebarFileOps.createFolder(named: "f", in: linked) }
    #expect(try names(in: target).isEmpty)
  }

  @Test func aDanglingLinkAtTheNameIsTakenAndItsTargetNeverMade() throws {
    let scratch = try ScratchDir()
    let nowhere = scratch.url.appending(path: "nowhere")
    try link("a.txt", to: nowhere, in: scratch)
    #expect(throws: FileNameProblem.exists("a.txt")) {
      try SidebarFileOps.createTextFile(named: "a.txt", in: scratch.url)
    }
    try link("f", to: nowhere, in: scratch)
    #expect(throws: FileNameProblem.exists("f")) {
      try SidebarFileOps.createFolder(named: "f", in: scratch.url)
    }
    #expect(!FileManager.default.fileExists(atPath: nowhere.path))
  }

  @Test func aLinkIsNotDuplicated() throws {
    let scratch = try ScratchDir()
    let original = try scratch.file("a.txt", "one")
    let linked = try link("link.txt", to: original, in: scratch)
    #expect(throws: LinkRefused.self) { try SidebarFileOps.duplicate(linked) }
    #expect(try names(in: scratch.url) == ["a.txt", "link.txt"])
  }

  @Test func aFolderWithALinkInsideIsNotDuplicatedAtAll() throws {
    let scratch = try ScratchDir()
    let outside = try scratch.file("outside.txt", "secret")
    let inner = try scratch.dir("docs/deep")
    try scratch.file("docs/a.md", "a")
    try FileManager.default.createSymbolicLink(
      at: inner.appending(path: "out.txt"), withDestinationURL: outside)
    #expect(throws: LinkRefused.self) { try SidebarFileOps.duplicate(scratch.url.appending(path: "docs")) }
    #expect(try names(in: scratch.url) == ["docs", "outside.txt"])
  }

  @Test func nothingIsDuplicatedThroughALinkedFolder() throws {
    let scratch = try ScratchDir()
    let target = try scratch.dir("target")
    try Data("one".utf8).write(to: target.appending(path: "a.txt"))
    let linked = try link("linked", to: target, in: scratch)
    #expect(throws: LinkRefused.self) { try SidebarFileOps.duplicate(linked.appending(path: "a.txt")) }
    #expect(try names(in: target) == ["a.txt"])
  }

  @Test func nothingIsRenamedThroughALinkedFolder() throws {
    let scratch = try ScratchDir()
    let target = try scratch.dir("target")
    try Data("one".utf8).write(to: target.appending(path: "a.txt"))
    let linked = try link("linked", to: target, in: scratch)
    #expect(throws: LinkRefused.self) {
      try SidebarFileOps.rename(linked.appending(path: "a.txt"), to: "b.txt")
    }
    #expect(try names(in: target) == ["a.txt"])
  }

  @Test func aLinkIsRenamedAsItselfAndItsTargetLeftAlone() throws {
    let scratch = try ScratchDir()
    let original = try scratch.file("a.txt", "one")
    let linked = try link("link.txt", to: original, in: scratch)
    let renamed = try SidebarFileOps.rename(linked, to: "other.txt")
    #expect(renamed.lastPathComponent == "other.txt")
    #expect(try names(in: scratch.url) == ["a.txt", "other.txt"])
    let points = try FileManager.default.destinationOfSymbolicLink(atPath: renamed.path)
    #expect(URL(fileURLWithPath: points).lastPathComponent == "a.txt")
  }

  @Test func aRenameNeverReplacesWhatHoldsTheName() throws {
    let scratch = try ScratchDir()
    let first = try scratch.file("a.txt", "one")
    try scratch.file("b.txt", "two")
    #expect(throws: FileNameProblem.exists("b.txt")) {
      try SidebarFileOps.rename(first, to: "b.txt")
    }
    #expect(try String(contentsOf: scratch.url.appending(path: "b.txt"), encoding: .utf8) == "two")
    #expect(try names(in: scratch.url) == ["a.txt", "b.txt"])
  }

  @Test func aChangeOfCaseAloneRenames() throws {
    let scratch = try ScratchDir()
    let file = try scratch.file("notes.md", "one")
    let renamed = try SidebarFileOps.rename(file, to: "Notes.md")
    #expect(try names(in: scratch.url) == ["Notes.md"])
    #expect(try String(contentsOf: renamed, encoding: .utf8) == "one")
  }

  // MARK: Rename: a case-only change never replaces another file (175750)

  private final class Calls {
    var log: [String] = []
  }

  private func caseRename(
    eexist: Bool, same: Bool, from old: String = "notes.md", to new: String = "Notes.md",
    calls: Calls
  ) throws -> URL {
    let scratch = try ScratchDir()
    let file = try scratch.file(old, "one")
    return try SidebarFileOps.rename(
      file, to: new,
      renameAt: { _, _, _, exclusive in
        calls.log.append(exclusive ? "exclusive" : "plain")
        if exclusive && eexist {
          throw FileActionError.system(operation: "rename", path: old, code: EEXIST)
        }
      },
      same: { _, _, _ in
        calls.log.append("same")
        return same
      })
  }

  @Test func aCaseOnlyClashThatIsTheSameEntryRenamesWithoutTheFlag() throws {
    let calls = Calls()
    _ = try caseRename(eexist: true, same: true, calls: calls)
    #expect(calls.log == ["exclusive", "same", "plain"])
  }

  @Test func aCaseOnlyClashWithAnotherFileIsTaken() throws {
    let calls = Calls()
    #expect(throws: FileNameProblem.exists("Notes.md")) {
      try caseRename(eexist: true, same: false, calls: calls)
    }
    #expect(calls.log == ["exclusive", "same"])
  }

  @Test func aCleanCaseOnlyRenameTriesTheExclusiveFlagOnly() throws {
    let calls = Calls()
    _ = try caseRename(eexist: false, same: false, calls: calls)
    #expect(calls.log == ["exclusive"])
  }

  @Test func aClashThatIsNotCaseOnlyIsTakenWithoutTheSameEntryCheck() throws {
    let calls = Calls()
    #expect(throws: FileNameProblem.exists("b.md")) {
      try caseRename(eexist: true, same: true, to: "b.md", calls: calls)
    }
    #expect(calls.log == ["exclusive"])
  }

  @Test func isSameEntryOnARealDisk() throws {
    let scratch = try ScratchDir()
    let file = try scratch.file("a.txt", "one")
    try FileManager.default.linkItem(at: file, to: scratch.url.appending(path: "link.txt"))
    let folder = try scratch.dir("sub")
    try Data("two".utf8).write(to: scratch.url.appending(path: "b.txt"))
    let directory = try NoFollow.openDirectory(scratch.url)
    #expect(!NoFollow.isSameEntry("a.txt", as: "link.txt", in: directory))
    #expect(NoFollow.isSameEntry("b.txt", as: "b.txt", in: directory))
    #expect(NoFollow.isSameEntry("b.txt", as: "B.txt", in: directory))
    #expect(NoFollow.isSameEntry(folder.lastPathComponent, as: "sub", in: directory))
    #expect(!NoFollow.isSameEntry("b.txt", as: "missing", in: directory))
  }

  @Test func theRootIsTheOutermostMicrospace() throws {
    let scratch = try ScratchDir()
    try scratch.dir("space/.macrospace")
    try scratch.dir("space/outer/.microspace")
    try scratch.dir("space/outer/inner/.microspace")
    let deep = try scratch.dir("space/outer/inner/docs")
    let root = SidebarFileOps.startFolder(of: deep, below: scratch.url)
    #expect(root?.lastPathComponent == "outer")
  }

  /// A macrospace folder outside every microspace starts its own walk: a link on the way
  /// to it (`~/Development`, say) is resolved once, and a link below it is still refused.
  @Test func aMacrospaceReachedThroughALinkIsAStartFolder() throws {
    let scratch = try ScratchDir()
    try scratch.dir("real/.macrospace")
    let notes = try scratch.dir("real/notes")
    try scratch.file("real/notes/a.txt", "a")
    let via = try link("via", to: scratch.url.appending(path: "real"), in: scratch)
    try FileManager.default.createSymbolicLink(
      at: scratch.url.appending(path: "real/inside"), withDestinationURL: notes)
    let start: (URL) -> URL? = { SidebarFileOps.startFolder(of: $0, below: scratch.url) }
    let folder = via.appending(path: "notes")
    #expect(start(folder)?.lastPathComponent == "via")
    _ = try SidebarFileOps.createTextFile(named: "b.txt", in: folder, start: start)
    _ = try SidebarFileOps.createFolder(named: "f", in: folder, start: start)
    try SidebarFileOps.duplicate(folder.appending(path: "a.txt"), start: start)
    #expect(try names(in: notes) == ["a copy.txt", "a.txt", "b.txt", "f"])
    #expect(throws: LinkRefused.self) {
      try SidebarFileOps.createTextFile(
        named: "c.txt", in: via.appending(path: "inside"), start: start)
    }
  }

  /// A copy that fails part way (here an unreadable file deep in the folder) is removed
  /// again: no half-made copy is left beside the original.
  @Test func aCopyThatFailsPartWayLeavesNothingBehind() throws {
    let scratch = try ScratchDir()
    try scratch.dir("docs/deep")
    try scratch.file("docs/a.md", "a")
    try scratch.file("docs/deep/b.md", "b")
    let locked = try scratch.file("docs/deep/locked.md", "secret")
    let files = FileManager.default
    try files.setAttributes([.posixPermissions: 0], ofItemAtPath: locked.path)
    defer { try? files.setAttributes([.posixPermissions: 0o644], ofItemAtPath: locked.path) }
    #expect(throws: FileActionError.self) {
      try SidebarFileOps.duplicate(scratch.url.appending(path: "docs"))
    }
    #expect(try names(in: scratch.url) == ["docs"])
  }

  // MARK: Move to Bin: not a delete

  /// A stand-in Bin: moves the item into a folder, as the Trash does.
  private func bin(in dir: URL) -> (URL) throws -> Void {
    { url in
      try FileManager.default.moveItem(
        at: url, to: dir.appendingPathComponent(url.lastPathComponent))
    }
  }

  /// A stand-in Bin that says where each item went, and refuses the `refusing` item.
  private func bin(in dir: URL, refusing: URL?) -> (URL) throws -> URL? {
    { url in
      struct Refused: Error {}
      if url == refusing { throw Refused() }
      let binned = dir.appendingPathComponent(url.lastPathComponent)
      try FileManager.default.moveItem(at: url, to: binned)
      return binned
    }
  }

  @Test func theBinIsAskedAndTheFileIsKept() throws {
    let scratch = try ScratchDir()
    let binDir = try scratch.dir("bin")
    let file = try scratch.file("gone.txt", "bye")
    try SidebarFileOps.moveToBin(file, trash: bin(in: binDir, refusing: nil))
    #expect(!FileManager.default.fileExists(atPath: file.path))
    let kept = binDir.appendingPathComponent("gone.txt")
    #expect(try String(contentsOf: kept, encoding: .utf8) == "bye")
  }

  @Test func aBinThatRefusesLeavesTheFileWhereItWas() throws {
    struct Refused: Error {}
    let scratch = try ScratchDir()
    let file = try scratch.file("stay.txt", "here")
    #expect(throws: Refused.self) {
      try SidebarFileOps.moveToBin(file, trash: { _ in throw Refused() })
    }
    #expect(FileManager.default.fileExists(atPath: file.path))
  }

  /// The package's name in these tests: the sandbox refuses to write any `*.agent` path,
  /// and `moveToBin` takes the package it is given, whatever its name.
  private let packageName = "notes.md.package"

  @Test func aFileAndItsPackageGoTogether() throws {
    let scratch = try ScratchDir()
    let binDir = try scratch.dir("bin")
    let file = try scratch.file("notes.md", "text")
    let package = try scratch.dir(packageName)
    try SidebarFileOps.moveToBin(file, package: package, trash: bin(in: binDir, refusing: nil))
    #expect(!FileManager.default.fileExists(atPath: file.path))
    #expect(!FileManager.default.fileExists(atPath: package.path))
    #expect(FileManager.default.fileExists(atPath: binDir.appendingPathComponent(packageName).path))
  }

  /// Review of macs-3: the file went first, so a package that then failed was left behind
  /// with no file; now a file that can't go brings its package back from the Bin.
  @Test func aFileThatCantGoBringsItsPackageBack() throws {
    let scratch = try ScratchDir()
    let binDir = try scratch.dir("bin")
    let file = try scratch.file("notes.md", "text")
    let package = try scratch.dir(packageName)
    #expect(throws: (any Error).self) {
      try SidebarFileOps.moveToBin(file, package: package, trash: bin(in: binDir, refusing: file))
    }
    #expect(FileManager.default.fileExists(atPath: file.path))
    #expect(FileManager.default.fileExists(atPath: package.path), "put back from the Bin")
    #expect(!FileManager.default.fileExists(atPath: binDir.appendingPathComponent(packageName).path))
  }

  @Test func aPackageThatCantComeBackSaysItIsInTheBin() throws {
    struct Stuck: Error {}
    let scratch = try ScratchDir()
    let binDir = try scratch.dir("bin")
    let file = try scratch.file("notes.md", "text")
    let package = try scratch.dir(packageName)
    #expect(throws: SidebarFileOps.PackageLeftInBin(package: package)) {
      try SidebarFileOps.moveToBin(
        file, package: package, trash: bin(in: binDir, refusing: file),
        putBack: { _, _ in throw Stuck() })
    }
    #expect(FileManager.default.fileExists(atPath: file.path))
  }

  @Test func aPackageThatCantGoMovesNothing() throws {
    let scratch = try ScratchDir()
    let binDir = try scratch.dir("bin")
    let file = try scratch.file("notes.md", "text")
    let package = try scratch.dir(packageName)
    #expect(throws: (any Error).self) {
      try SidebarFileOps.moveToBin(file, package: package, trash: bin(in: binDir, refusing: package))
    }
    #expect(FileManager.default.fileExists(atPath: file.path))
    #expect(FileManager.default.fileExists(atPath: package.path))
  }

  // MARK: Where the new file lands, and what the menu offers

  @MainActor
  private func model(_ scratch: ScratchDir) -> AppModel {
    let model = AppModel(factory: FakeSessionPaneFactory(), validate: { .success($0) })
    model.openTestMacrospace(scratch.url.path, microspaces: [])
    return model
  }

  @MainActor
  private func sidebarFile(_ url: URL) -> AppModel.SidebarFile {
    AppModel.SidebarFile(key: url.lastPathComponent, name: url.lastPathComponent, url: url, opens: true)
  }

  @MainActor @Test func aNewFileOnAFileLandsInTheFilesFolder() throws {
    let scratch = try ScratchDir()
    let model = model(scratch)
    let file = scratch.url.appendingPathComponent("sub/a.txt")
    #expect(model.newFileFolder(for: .file(sidebarFile(file))) == file.deletingLastPathComponent())
  }

  @MainActor @Test func aNewFileOnAFolderLandsInTheFolder() throws {
    let scratch = try ScratchDir()
    let model = model(scratch)
    let node = MacroSpaceTree.Node(path: "work", name: "work", kind: .folder)
    #expect(model.newFileFolder(for: .folder(node)) == scratch.url.appendingPathComponent("work"))
  }

  @MainActor @Test func aNewFileOnTheRootLandsInTheRoot() throws {
    let scratch = try ScratchDir()
    let model = model(scratch)
    let root = model.macrospaceRootFolder
    #expect(root?.standardizedFileURL.path == scratch.url.standardizedFileURL.path)
    #expect(model.newFileFolder(for: .root) == root)
  }

  @MainActor @Test func aRowWithNoFolderOffersNoNewFile() throws {
    let scratch = try ScratchDir()
    let model = model(scratch)
    #expect(model.newFileFolder(for: .audit) == nil)
    #expect(model.newFileFolder(for: .macromail) == nil)
  }

  @MainActor @Test func binAndDuplicateAreOfferedOnFilesAndPlainFoldersOnly() throws {
    let scratch = try ScratchDir()
    let model = model(scratch)
    let file = scratch.url.appendingPathComponent("a.txt")
    #expect(model.binnableURL(for: .file(sidebarFile(file))) == file)
    let plain = MacroSpaceTree.Node(path: "work", name: "work", kind: .folder)
    #expect(model.binnableURL(for: .folder(plain)) == scratch.url.appendingPathComponent("work"))
    let onTheWay = MacroSpaceTree.Node(
      path: "work", name: "work", kind: .folder,
      children: [MacroSpaceTree.Node(path: "work/ms", name: "ms", kind: .microspace("ms"))])
    #expect(model.binnableURL(for: .folder(onTheWay)) == nil)
    let root = MacroSpaceTree.Node(path: MacroSpaceTree.rootKey, name: "root", kind: .folder)
    #expect(model.binnableURL(for: .folder(root)) == nil)
    #expect(model.binnableURL(for: .audit) == nil)
  }

  // MARK: Through the model

  @MainActor @Test func newTextFileMakesUntitledSelectsItAndStartsItsRename() throws {
    let scratch = try ScratchDir()
    let model = model(scratch)
    model.askNewTextFile(in: scratch.url)
    let key = SidebarFileOps.defaultNewName
    #expect(FileManager.default.fileExists(atPath: scratch.url.appendingPathComponent(key).path))
    #expect(model.alert == nil)
    #expect(model.macroWindow.selectedTreeKey == key)
    #expect(model.renamingRowID == AnyHashable(key))
    #expect(model.macroWindow.newItemKey == key)
  }

  @MainActor @Test func aSecondNewTextFileTakesTheNextFreeName() throws {
    let scratch = try ScratchDir()
    try scratch.file("untitled.txt", "mine")
    let model = model(scratch)
    let url = model.makeUntitled(in: scratch.url, isFolder: false)
    #expect(url?.lastPathComponent == "untitled 2.txt")
    #expect(try String(contentsOf: scratch.url.appendingPathComponent("untitled.txt"), encoding: .utf8) == "mine")
    #expect(model.macroWindow.selectedTreeKey == "untitled 2.txt")
  }

  @MainActor @Test func noFolderMeansNothingMade() throws {
    let scratch = try ScratchDir()
    let model = model(scratch)
    model.askNewTextFile(in: nil)
    model.askNewFolder(in: nil)
    #expect(model.renamingRowID == nil && model.macroWindow.newItemKey == nil)
    #expect(try FileManager.default.contentsOfDirectory(atPath: scratch.url.path).isEmpty)
  }

  @MainActor @Test func newFolderMakesUntitledFolderAndStartsItsRename() throws {
    let scratch = try ScratchDir()
    try scratch.dir("untitled folder")
    let model = model(scratch)
    model.askNewFolder(in: scratch.url)
    let url = scratch.url.appendingPathComponent("untitled folder 2")
    var isDirectory: ObjCBool = false
    #expect(FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory))
    #expect(isDirectory.boolValue)
    #expect(model.alert == nil)
    #expect(model.macroWindow.selectedTreeKey == "untitled folder 2")
    #expect(model.renamingRowID == AnyHashable("untitled folder 2"))
  }

  @MainActor @Test func aRefusedNewItemIsAnAlert() throws {
    let scratch = try ScratchDir()
    let model = model(scratch)
    let missing = scratch.url.appendingPathComponent("not-there")
    #expect(model.makeUntitled(in: missing, isFolder: false) == nil)
    #expect(model.alert != nil)
    #expect(model.renamingRowID == nil)
  }

  /// A new item under Active shows there while it is named, and the filter stays; once
  /// deselected it goes, since Active lists no plain file (034051).
  @MainActor @Test func aNewItemShowsUnderActiveWithNoSwitch() throws {
    let scratch = try ScratchDir()
    let model = model(scratch)
    model.useDiskLevels()
    model.setAgentFilter(.active)
    model.askNewTextFile(in: scratch.url)
    #expect(model.macroWindow.agentFilter == .active, "no switch")
    let file = AnyHashable(SidebarFileOps.defaultNewName)
    #expect(model.sidebarItems.contains { $0.id == file })
    model.askNewFolder(in: scratch.url)
    let folder = AnyHashable(SidebarFileOps.defaultNewFolderName)
    #expect(model.sidebarItems.contains { $0.id == folder })
    #expect(!model.sidebarItems.contains { $0.id == file }, "deselected: Active lists no plain file")
    model.selectTreeRow(MacroSpaceTree.rootKey)
    #expect(
      !model.sidebarItems.contains { $0.id == folder }, "deselected: Active lists no plain folder")
    #expect(
      model.macroWindow.newItemKey == nil, "a later reveal of the row brings no override back")
  }

  @MainActor @Test func theSelectionFollowsANewItemsRename() throws {
    let scratch = try ScratchDir()
    let model = model(scratch)
    model.useDiskLevels()
    model.setAgentFilter(.allFiles)
    let url = try #require(model.makeUntitled(in: scratch.url, isFolder: false))
    let renamed = model.renameItem(at: url, to: "todo.txt")
    #expect(renamed?.lastPathComponent == "todo.txt")
    #expect(
      model.macroWindow.selectedTreeKey == "todo.txt"
        && model.macroWindow.newItemKey == "todo.txt")
    #expect(model.renamingRowID == nil)
    #expect(model.sidebarItems.contains { $0.id == AnyHashable("todo.txt") }, "still shown")
  }

  @Test func freeNamesCountUpAsFinderDoes() {
    let taken: Set<String> = ["untitled.txt", "untitled 2.txt", "untitled folder"]
    #expect(SidebarFileOps.freeName("untitled.txt", isDirectory: false) { taken.contains($0) } == "untitled 3.txt")
    #expect(SidebarFileOps.freeName("untitled folder", isDirectory: true) { taken.contains($0) } == "untitled folder 2")
    #expect(SidebarFileOps.freeName("notes.txt", isDirectory: false) { taken.contains($0) } == "notes.txt")
    #expect(SidebarFileOps.freeName("a.b", isDirectory: true) { $0 == "a.b" } == "a.b 2", "a folder has no extension")
  }

  @Test func untitledIsNeverMadeOverALink() throws {
    let scratch = try ScratchDir()
    try FileManager.default.createSymbolicLink(
      atPath: scratch.url.appendingPathComponent("untitled.txt").path, withDestinationPath: "/nowhere")
    let url = try SidebarFileOps.createUntitledTextFile(in: scratch.url) { _ in scratch.url }
    #expect(url.lastPathComponent == "untitled 2.txt")
  }

  @MainActor @Test func theModelsBinIsTheOneItsGiven() async throws {
    let scratch = try ScratchDir()
    let binDir = try scratch.dir("bin")
    let file = try scratch.file("gone.txt", "bye")
    let model = model(scratch)
    #expect(await model.moveToBin(file, trash: bin(in: binDir)))
    #expect(!FileManager.default.fileExists(atPath: file.path))
    #expect(FileManager.default.fileExists(atPath: binDir.appendingPathComponent("gone.txt").path))
    #expect(model.alert == nil)
  }

  @MainActor @Test func aBinThatRefusesIsAnAlertAndTheFileStays() async throws {
    struct Refused: Error {}
    let scratch = try ScratchDir()
    let file = try scratch.file("stay.txt", "here")
    let model = model(scratch)
    #expect(await !model.moveToBin(file, trash: { _ in throw Refused() }))
    #expect(model.alert != nil)
    #expect(FileManager.default.fileExists(atPath: file.path))
  }

  @MainActor @Test func theModelsDuplicateIsBesideTheOriginal() throws {
    let scratch = try ScratchDir()
    let file = try scratch.file("a.txt", "one")
    let model = model(scratch)
    let copy = model.duplicateItem(at: file)
    #expect(copy?.lastPathComponent == "a copy.txt")
    #expect(FileManager.default.fileExists(atPath: file.path))
  }
}
