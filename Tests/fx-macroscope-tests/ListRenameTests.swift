import Foundation
import MacsModel
import MacsTestSupport
import Testing

@testable import fx_macroscope

/// Rename… and ⌘⌫ on the list's rows (macs-3): names that can't be used, the rows never
/// renamed or binned, an agent in the way, a package binned with its file, and several rows
/// all or nothing. Over a scratch folder, with the `.agent-test` package suffix and a
/// stand-in Bin.
@MainActor
struct ListRenameTests {
  let scratch: ScratchDir
  let microspace: URL
  let model: AppModel

  init() throws {
    scratch = try ScratchDir()
    microspace = try scratch.dir("ms")
    model = AppModel(factory: FakeSessionPaneFactory(), validate: { .success($0) })
    model.packageSuffix = ".agent-test"
    model.openTestMacrospace(scratch.url.path, microspaces: [microspace.path])
  }

  private var microspaceID: MicroSpace.ID { MicroSpace(url: microspace).id }

  @discardableResult
  private func file(_ name: String) throws -> URL {
    try scratch.file("ms/\(name)")
  }

  private func exists(_ url: URL) -> Bool {
    FileManager.default.fileExists(atPath: url.path)
  }

  /// A stand-in Bin: moves the item into a folder, as the Trash does.
  private func bin() throws -> (URL, (URL) throws -> Void) {
    let dir = try scratch.dir("bin")
    return (dir, { url in
      try FileManager.default.moveItem(at: url, to: dir.appendingPathComponent(url.lastPathComponent))
    })
  }

  /// A file agent's conversation on `path`, held by a live process when `held`.
  private func agent(on path: String, held: Bool) {
    model.fileConversations[microspaceID] = [
      Conversation(
        id: "2026-11-29-220000+1100", lastActive: .now, lock: held ? .held(pid: 1) : .free,
        about: .init(path: path))
    ]
  }

  // MARK: Rename

  /// The folder-root design: the root, and Back's stops, follow a rename of the root or
  /// of a folder above it.
  @Test func theRootFollowsARenameOfItselfOrAFolderAboveIt() throws {
    let old = try scratch.dir("ms/old")
    try scratch.dir("ms/old/deep")
    model.setListRoot("ms/old")
    model.setListRoot("ms/old/deep")
    let renamed = try #require(model.renameItem(at: old, to: "new"))
    #expect(model.macroWindow.listRoot == "ms/new/deep", "a folder above the root")
    #expect(model.macroWindow.places.back.last?.root == "ms/new", "Back's stop follows it")
    _ = try #require(model.renameItem(at: renamed.appendingPathComponent("deep"), to: "deeper"))
    #expect(model.macroWindow.listRoot == "ms/new/deeper", "the root itself")
  }

  @Test func aRenameBesideTheRootLeavesItAlone() throws {
    try scratch.dir("ms/kept")
    let other = try scratch.dir("ms/kept-not")
    model.setListRoot("ms/kept")
    _ = try #require(model.renameItem(at: other, to: "elsewhere"))
    #expect(model.macroWindow.listRoot == "ms/kept", "a sibling sharing the name's start")
  }

  @Test func aNewNameRenamesTheFileInItsFolder() throws {
    let old = try file("a.txt")
    let new = try #require(model.renameItem(at: old, to: " b.txt "))
    #expect(new.lastPathComponent == "b.txt")
    #expect(!exists(old) && exists(new))
    #expect(model.alert == nil)
    #expect(model.renamingRowID == nil, "the field closes")
  }

  @Test func theSameNameMovesNothingAndSaysNothing() throws {
    let old = try file("a.txt")
    #expect(model.renameItem(at: old, to: "a.txt") == nil)
    #expect(exists(old))
    #expect(model.alert == nil)
  }

  @Test(arguments: ["", "  ", "x/y", "..", "taken.txt"])
  func aNameThatCantBeUsedIsAnAlertAndNothingMoves(_ name: String) throws {
    let old = try file("a.txt")
    try file("taken.txt")
    var moved = false
    #expect(model.renameItem(at: old, to: name, move: { _, _ in moved = true }) == nil)
    #expect(!moved)
    let alert = try #require(model.alert)
    #expect(alert.title.contains("a.txt"))
  }

  @Test func aDiskThatRefusesIsAnAlert() throws {
    struct Refused: Error {}
    let old = try file("a.txt")
    #expect(model.renameItem(at: old, to: "b.txt", move: { _, _ in throw Refused() }) == nil)
    #expect(model.alert != nil)
    #expect(exists(old))
  }

  @Test func theRootAMicrospaceAndAPackageAreNeverRenamedOrBinned() throws {
    let notes = try file("notes.md")
    let package = try scratch.dir("ms/notes.md.agent-test")
    let packageRow = AppModel.SidebarFile(key: "p", name: package.lastPathComponent, url: package, opens: false)
    #expect(model.renamableURL(for: .file(packageRow)) == nil)
    #expect(model.binnableURL(of: .file(packageRow)) == nil)
    #expect(model.binnableURL(of: .microspace(microspaceID)) == nil)
    #expect(model.binnableURL(of: .other) == nil)
    let notesRow = AppModel.SidebarFile(key: "n", name: "notes.md", url: notes, opens: true)
    #expect(model.renamableURL(for: .file(notesRow)) == notes)
    #expect(model.binnableURL(of: .file(notesRow)) == notes)
  }

  @Test func anInactiveAgentsPackageRefusesTheRename() throws {
    let notes = try file("notes.md")
    try scratch.dir("ms/notes.md.agent-test")
    var moved = false
    #expect(model.renameItem(at: notes, to: "renamed.md", move: { _, _ in moved = true }) == nil)
    #expect(!moved, "the package would be left behind (item 001946)")
    #expect(try #require(model.alert).message.contains("001946"))
  }

  @Test func anActiveAgentRefusesTheRenameAndNamesIt() throws {
    let notes = try file("notes.md")
    agent(on: "notes.md", held: true)
    #expect(model.renameItem(at: notes, to: "renamed.md", move: { _, _ in }) == nil)
    #expect(try #require(model.alert).message.contains("is active"))
  }

  @Test(arguments: ["notes.agent", "notes.md.agent-test"])
  func aNameThatLooksLikeAPackageIsRefused(_ name: String) throws {
    let old = try file("a.txt")
    var moved = false
    #expect(model.renameItem(at: old, to: name, move: { _, _ in moved = true }) == nil)
    #expect(!moved)
    #expect(try #require(model.alert).message.contains("package"))
  }

  @Test func aFolderHoldingAnAgentsFileRefusesTheRename() throws {
    let docs = try scratch.dir("ms/docs")
    try file("docs/notes.md")
    agent(on: "docs/notes.md", held: false)
    #expect(model.renameRefusal(of: docs, to: "papers") != nil)
  }

  // MARK: ⌘⌫

  @Test func thePackageGoesToTheBinWithItsFile() async throws {
    let notes = try file("notes.md")
    let package = try scratch.dir("ms/notes.md.agent-test")
    let (binDir, trash) = try bin()
    #expect(await model.binItems([notes], trash: trash) == [notes])
    #expect(!exists(notes) && !exists(package))
    #expect(exists(binDir.appendingPathComponent("notes.md.agent-test")))
    #expect(model.alert == nil)
  }

  @Test func anActiveAgentStopsTheMoveAndNamesTheAgent() async throws {
    let notes = try file("notes.md")
    agent(on: "notes.md", held: true)
    var binned: [URL] = []
    #expect(await model.binItems([notes], trash: { binned.append($0) }).isEmpty)
    #expect(binned.isEmpty)
    let alert = try #require(model.alert)
    #expect(alert.title.contains("notes.md"))
    #expect(alert.message.contains("the agent of"))
  }

  @Test func severalRowsGoAllOrNothing() async throws {
    let a = try file("a.txt")
    let notes = try file("notes.md")
    agent(on: "notes.md", held: true)
    var binned: [URL] = []
    #expect(await model.binItems([a, notes], trash: { binned.append($0) }).isEmpty)
    #expect(binned.isEmpty, "one row in the way: nothing moves, not even the first")

    model.alert = nil
    agent(on: "notes.md", held: false)
    let (_, trash) = try bin()
    #expect(await model.binItems([a, notes], trash: trash) == [a, notes])
    #expect(model.alert == nil, "no question asked")
  }

  /// Review of macs-3: the selection's Move to Bin binned the rows that could go and
  /// dropped the rest without a word; now, as ⌘⌫, a row that can't go stops the lot.
  @Test func moveToBinOnTheSelectionIsAllOrNothing() async throws {
    let a = try file("a.txt")
    let package = try scratch.dir("ms/notes.md.agent-test")
    let aRow = AppModel.SidebarFile(key: "a", name: "a.txt", url: a, opens: true)
    let packageRow = AppModel.SidebarFile(key: "p", name: package.lastPathComponent, url: package, opens: false)
    model.performSelection(.moveToBin, on: [.file(aRow), .file(packageRow)])
    let alert = try #require(model.alert)
    #expect(alert.title.contains(package.lastPathComponent))
    #expect(alert.message.contains("Nothing was moved"))
    await Task.yield()
    #expect(exists(a) && exists(package))
  }

  /// 105349: a file and an agent are one question, and Cancel bins nothing; Move to Bin
  /// bins the file on the same answer.
  @Test func aFileAndAnAgentAreOneQuestionAndCancelBinsNothing() async throws {
    let a = try file("a.txt")
    agent(on: "notes.md", held: false)
    let aRow = AppModel.SidebarFile(key: "a", name: "a.txt", url: a, opens: true)
    let place = AppModel.FileAgentPlace(
      fileKey: "notes", microspaceID: microspaceID, path: "notes.md", url: nil, viewer: nil,
      conversation: "2026-11-29-220000+1100")
    model.performSelection(.moveToBin, on: [.file(aRow), .dormant(place)])
    let question = try #require(model.deleteQuestion, "one question for both")
    #expect(question.binningNames == ["a.txt"])
    #expect(question.headline == "Move 2 items to the Bin?")
    model.answerDelete(confirmed: false)
    await Task.yield()
    #expect(exists(a), "cancelled: the file stays")
  }

  @Test func aRefusedRowStopsTheWholeMoveBeforeAnyQuestion() throws {
    let a = try file("a.txt")
    let package = try scratch.dir("ms/notes.md.agent-test")
    agent(on: "notes.md", held: false)
    let aRow = AppModel.SidebarFile(key: "a", name: "a.txt", url: a, opens: true)
    let packageRow = AppModel.SidebarFile(key: "p", name: package.lastPathComponent, url: package, opens: false)
    let place = AppModel.FileAgentPlace(
      fileKey: "notes", microspaceID: microspaceID, path: "notes.md", url: nil, viewer: nil,
      conversation: "2026-11-29-220000+1100")
    model.performSelection(.moveToBin, on: [.file(aRow), .file(packageRow), .dormant(place)])
    #expect(model.deleteQuestion == nil, "nothing asked")
    #expect(model.alert != nil)
    #expect(exists(a) && exists(package))
  }

  @Test func theSelectionsMoveToBinRefusesUnsavedOrActiveAsCommandDeleteDoes() throws {
    let notes = try file("notes.md")
    agent(on: "notes.md", held: true)
    let row = AppModel.SidebarFile(key: "n", name: "notes.md", url: notes, opens: true)
    #expect(!model.binSelection([.file(row)], trash: { _ in Issue.record("nothing goes") }))
    #expect(try #require(model.alert).message.contains("is active"))
  }

  @Test func moveToBinIsASelectionActionOnFilesOnly() throws {
    let a = try file("a.txt")
    let row = AppModel.SidebarFile(key: "a", name: "a.txt", url: a, opens: true)
    #expect(model.commonActions(for: [.file(row)]).contains(.moveToBin))
    #expect(model.canPerform(.moveToBin, on: .file(row)))
    #expect(!model.commonActions(for: [.file(row), .microspace(microspaceID)]).contains(.moveToBin))
    #expect(SelectionAction.moveToBin.title(for: [.file(row)]) == "Move to Bin")
  }
}
