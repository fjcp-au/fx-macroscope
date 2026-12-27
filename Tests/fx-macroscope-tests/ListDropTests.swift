import Foundation
import MacsModel
import MacsSharedCore
import MacsTestSupport
import Testing

@testable import fx_macroscope

/// Column 1 as a drop target on disk (macs-11): the Finder's operation, the folder each row
/// takes a drop into, what is refused or held back, and the move or copy with the file's
/// agent package, Keep Both and Stop, and the package put back when its file can't follow.
/// Over a scratch macrospace `ms` with microspaces `ms/a` and `ms/g/b`; packages use the
/// `.agent-test` suffix (the sandbox refuses a `*.agent` path), and the folder agent's
/// package is never made on disk, since its row comes from the conversation.
@MainActor
struct ListDropTests {
  let model: AppModel
  let scratch: ScratchDir
  let root: URL
  let microspace: URL
  let notes: URL
  let package: URL
  let src: URL
  /// A plain file, with no agent.
  let plain: URL
  /// The second microspace, `ms/g/b`.
  let other: URL

  init() throws {
    model = AppModel(factory: FakeSessionPaneFactory(), validate: { .success($0) })
    model.packageSuffix = ".agent-test"
    scratch = try ScratchDir()
    root = scratch.url.appendingPathComponent("ms").standardizedFileURL
    microspace = root.appendingPathComponent("a")
    src = try scratch.dir("ms/a/src").standardizedFileURL
    notes = try scratch.file("ms/a/notes.md").standardizedFileURL
    package = try scratch.dir("ms/a/notes.md.agent-test").standardizedFileURL
    plain = try scratch.file("ms/a/plain.txt").standardizedFileURL
    other = try scratch.dir("ms/g/b").standardizedFileURL
    model.openTestMacrospace(
      root.path, microspaces: [microspace.path, other.path],
      conversations: [
        microspace.path: [
          Conversation(
            id: Self.stamp, lastActive: .now, lock: .free, workdir: ".", home: ".", package: "src/x.agent")
        ]
      ])
  }

  private static let stamp = "2026-12-02-090000+1100-x"

  private var microspaceID: MicroSpace.ID { MicroSpace(url: microspace).id }

  private var ours: String { root.path }

  private func exists(_ url: URL) -> Bool {
    FileManager.default.fileExists(atPath: url.path)
  }

  private func agent() throws -> Session {
    try #require(model.store.sessions(in: microspaceID).first { $0.kind == .microAgent })
  }

  private func fileRow(_ url: URL) -> AppModel.SidebarItem {
    let file = AppModel.SidebarFile(key: url.path, name: url.lastPathComponent, url: url, opens: true)
    return AppModel.SidebarItem(kind: .file(file), depth: 1, id: AnyHashable(url.path))
  }

  private func verdict(_ urls: [URL], into folder: URL, option: Bool = false, command: Bool = false)
    -> ListDropVerdict
  {
    model.dropVerdict(of: urls, into: folder, macrospaces: [ours], option: option, command: command)
  }

  /// Never asked: a test that expects no question fails if one comes.
  private static func noQuestion(_ name: String, _ folder: String) -> Bool {
    Issue.record("asked about \(name) in \(folder)")
    return false
  }

  // MARK: The operation

  @Test func optionCopiesCommandMovesElseTheVolumeDecides() {
    #expect(SidebarDrop.operation(option: true, command: false, sameVolume: true) == .copy)
    #expect(SidebarDrop.operation(option: true, command: true, sameVolume: true) == .copy, "Option wins")
    #expect(SidebarDrop.operation(option: false, command: true, sameVolume: false) == .move)
    #expect(SidebarDrop.operation(option: false, command: false, sameVolume: true) == .move)
    #expect(SidebarDrop.operation(option: false, command: false, sameVolume: false) == .copy)
  }

  @Test func oneScratchFolderIsOnOneVolume() {
    #expect(SidebarDrop.sameVolume(notes, src))
  }

  @Test func aFolderIsInsideItselfAndItsOwnFoldersOnly() {
    #expect(SidebarDrop.isInside(src, src))
    #expect(SidebarDrop.isInside(src.appendingPathComponent("deep"), src))
    #expect(!SidebarDrop.isInside(microspace.appendingPathComponent("src-not"), src), "a name's start")
    #expect(!SidebarDrop.isInside(microspace, src), "the folder above")
  }

  // MARK: Names

  @Test func keepBothNumbersTheFileWithItsPackageFree() throws {
    try scratch.file("ms/a/src/notes.md")
    #expect(
      SidebarDrop.keepBothName(of: notes, hasPackage: true, suffix: ".agent-test", in: src) == "notes 2.md")
    try scratch.dir("ms/a/src/notes 2.md.agent-test")
    #expect(
      SidebarDrop.keepBothName(of: notes, hasPackage: true, suffix: ".agent-test", in: src) == "notes 3.md",
      "a package left by itself takes the name too")
  }

  @Test func keepBothNumbersAFolderAtTheEnd() throws {
    let folder = try scratch.dir("ms/a/docs.v2")
    try scratch.dir("ms/a/src/docs.v2")
    #expect(SidebarDrop.keepBothName(of: folder, hasPackage: false, suffix: ".agent-test", in: src) == "docs.v2 2")
  }

  /// J3: a folder agent's package is numbered as the harness names agents (D13).
  @Test func keepBothNumbersAFolderAgentsPackageAsTheHarnessDoes() throws {
    let agentPackage = try scratch.dir("ms/a/helper.agent-test")
    try scratch.dir("ms/a/src/helper.agent-test")
    #expect(
      SidebarDrop.keepBothName(of: agentPackage, hasPackage: false, suffix: ".agent-test", in: src)
        == "helper-2.agent-test")
    try scratch.dir("ms/a/src/helper-2.agent-test")
    #expect(
      SidebarDrop.keepBothName(of: agentPackage, hasPackage: false, suffix: ".agent-test", in: src)
        == "helper-3.agent-test")
    // The real suffix, never made on disk: the sandbox refuses it.
    let taken: Set<String> = ["/s/helper.agent"]
    #expect(
      SidebarDrop.keepBothName(
        of: URL(fileURLWithPath: "/m/helper.agent"), hasPackage: false, suffix: ".agent-test",
        in: URL(fileURLWithPath: "/s"), exists: { taken.contains($0.path) }) == "helper-2.agent")
  }

  // MARK: Where a row's drop goes

  @Test func aFileRowGivesItsDropToItsFolder() {
    #expect(model.dropFolder(of: fileRow(notes))?.standardizedFileURL == microspace.standardizedFileURL)
  }

  @Test func anAgentRowGivesItsDropToItsPackagesFolder() throws {
    let row = AppModel.SidebarItem(kind: .session(try agent().id), depth: 1, id: "agent")
    #expect(model.dropFolder(of: row)?.standardizedFileURL.path == src.path)
  }

  /// 105021: a package in an `agents/` folder has its row at the folder above, so a drop
  /// on the row goes there, not into `agents/`.
  @Test func anAgentInAnAgentsFolderGivesItsDropToTheFolderAbove() throws {
    let id = try agent().id
    model.store.recordPackage(id, package: "src/agents/x.agent", notice: nil)
    let row = AppModel.SidebarItem(kind: .session(id), depth: 1, id: "agent")
    #expect(model.dropFolder(of: row)?.standardizedFileURL.path == src.path)
  }

  @Test func theRootRowTakesItsDropIntoTheMacrospace() {
    let row = AppModel.SidebarItem(kind: .root, depth: 0, id: "root")
    #expect(model.dropFolder(of: row)?.standardizedFileURL.path == root.path)
  }

  // MARK: Refused

  @Test func aFolderIsNeverDroppedIntoItselfOrBelow() throws {
    let deep = try scratch.dir("ms/a/src/deep")
    #expect(verdict([src], into: src) == .refuse)
    #expect(verdict([src], into: deep) == .refuse)
    #expect(verdict([src], into: deep, option: true) == .refuse, "nor copied there")
  }

  @Test func anotherMacrospacesRowsAreRefused() {
    #expect(
      model.dropVerdict(of: [notes], into: src, macrospaces: ["/elsewhere"], option: false, command: false)
        == .refuse)
    #expect(
      model.dropVerdict(of: [notes], into: src, macrospaces: [], option: false, command: false) == .accept(.move),
      "the Finder's files carry none")
  }

  @Test func aMicrospaceOrTheMacrospaceNeverMovesByADrop() throws {
    let elsewhere = try scratch.dir("other")
    #expect(verdict([microspace], into: elsewhere) == .refuse)
    #expect(verdict([microspace], into: elsewhere, option: true) == .refuse, "nor is copied")
    #expect(verdict([root], into: elsewhere) == .refuse)
  }

  @Test func aMoveToWhereItIsIsRefusedButACopyIsNot() {
    #expect(verdict([plain], into: microspace) == .refuse)
    #expect(verdict([plain], into: microspace, option: true) == .accept(.copy))
  }

  /// J2: an agent has no home outside every microspace.
  @Test func anAgentIsNeverDroppedOutsideEveryMicrospace() throws {
    let shared = try scratch.dir("ms/shared")
    #expect(verdict([notes], into: shared) == .refuse, "a file with its agent")
    #expect(verdict([notes], into: shared, option: true) == .refuse, "nor copied there")
    #expect(verdict([src], into: shared) == .refuse, "a folder holding a folder agent's package")
    #expect(verdict([plain], into: shared) == .accept(.move), "a plain file may")
  }

  // MARK: Held back

  @Test func aWorkingAgentsPackageIsHeldBackFromAMoveOnly() throws {
    let id = try agent().id
    model.store.markStarting(id)
    model.store.recordAgentStatus(id, .waitingOnAI)
    let agentPackage = src.appendingPathComponent("x.agent")
    let docs = try scratch.dir("ms/a/docs")
    let working = ListDropVerdict.blocked(
      .move, "\u{201C}\(try agent().title)\u{201D} is working. It can move when its turn ends.")
    #expect(verdict([agentPackage], into: microspace) == working)
    #expect(verdict([src], into: docs) == working, "nor the folder holding it")
  }

  /// J1: before a harness that makes a new agent of a copy (macs-12; this window has none),
  /// a copy that carries a package is held back, with the copy's cursor.
  @Test func aCopyCarryingAPackageIsHeldBack() throws {
    func heldBack(_ url: URL) -> ListDropVerdict { .blocked(.copy, AppModel.copyHeldBack(url)) }
    let agentPackage = src.appendingPathComponent("x.agent")
    #expect(verdict([agentPackage], into: microspace, option: true) == heldBack(agentPackage))
    #expect(verdict([notes], into: src, option: true) == heldBack(notes), "a file's")
    try scratch.dir("ms/a/docs/deep/y.md.agent-test")
    let docs = microspace.appendingPathComponent("docs")
    #expect(verdict([docs], into: src, option: true) == heldBack(docs), "one deep in a folder")
    #expect(verdict([plain, notes], into: src, option: true) == heldBack(notes), "any of several")
    #expect(verdict([plain], into: src, option: true) == .accept(.copy), "a plain file copies")
  }

  /// The harness renames and restarts a moved agent (maha-4), so a move carrying a package
  /// into another microspace goes ahead.
  @Test func aMoveCarryingAnAgentIntoAnotherMicrospaceGoesAhead() throws {
    #expect(verdict([notes], into: other) == .accept(.move), "a file's")
    #expect(verdict([src], into: other) == .accept(.move), "a folder agent's")
    #expect(verdict([plain], into: other) == .accept(.move), "a plain file")
  }

  /// K1: the search inside a folder is bounded; past its cap the folder counts as carrying
  /// a package.
  @Test func aFolderTooBigToSearchCountsAsCarryingAPackage() throws {
    let big = try scratch.dir("ms/a/big")
    for name in ["1", "2", "3", "4"] { try scratch.file("ms/a/big/\(name).txt") }
    #expect(!PackageScan.holdsPackage(big, suffix: ".agent-test", cap: 10))
    #expect(PackageScan.holdsPackage(big, suffix: ".agent-test", cap: 3))
  }

  /// `.build` stands for `.git` too, which the sandbox may not let a test write.
  @Test func theSearchSkipsBuildTreesButNotOtherHiddenFolders() throws {
    let repo = try scratch.dir("ms/a/repo")
    try scratch.dir("ms/a/repo/.build/y.agent-test")
    #expect(!PackageScan.holdsPackage(repo, suffix: ".agent-test"), "SwiftPM's build tree")
    try scratch.dir("ms/a/repo/.hidden/z.agent-test")
    #expect(PackageScan.holdsPackage(repo, suffix: ".agent-test"), "another hidden folder")
  }

  @Test func expiredSearchAnswersAreDropped() {
    let then = Date(timeIntervalSinceNow: -60)
    PackageScan.keep(true, for: "old-\(UUID())", now: then)
    PackageScan.keep(false, for: "new", now: Date())
    #expect(PackageScan.kept.values.allSatisfy { Date().timeIntervalSince($0.at) < PackageScan.keepFor })
  }

  /// H1: a folder holding a microspace never moves out of the macrospace.
  @Test func aFolderHoldingAMicrospaceDragsOutAsACopyOnly() {
    let group = fileRow(root.appendingPathComponent("g"))
    #expect(model.dragOperations(of: [group], outside: true) == .copy)
    #expect(model.dragOperations(of: [fileRow(plain)], outside: true).contains(.move))
  }

  @Test func aFileAgentsPackageAloneIsHeldBack() {
    guard case .blocked(.move, let text) = verdict([package], into: src) else {
      Issue.record("not held back")
      return
    }
    #expect(text.contains("Drag the file"), "no harness here, so no detach")
    #expect(verdict([notes], into: src) == .accept(.move), "the file takes it along")
    #expect(
      verdict([package], into: src, option: true) == .blocked(.copy, AppModel.fileAgentCopyHeldBack(package)),
      "nor is it copied without its file")
  }

  // MARK: Why a drop is refused (103108)

  private func openViewer(on url: URL) {
    let relative = url.lastPathComponent
    let handle = HarnessFileSession(
      harness: WindowHarness(root: microspace) { _, deliver in WindowHarnessTests.FakeConnection(deliver: deliver) },
      kind: "viewer", location: microspace.path, path: relative, payload: "{}", attachingTo: nil)
    model.viewers.append(
      ViewerSession(microspaceID: microspaceID, path: relative, rootURL: microspace, handle: handle))
  }

  @Test func aFileOpenInAViewerIsRefusedWithWords() {
    openViewer(on: notes)
    guard case .blocked(.move, let text) = verdict([notes], into: src) else {
      Issue.record("an open file moves")
      return
    }
    #expect(text.contains("notes.md"))
    #expect(text.contains("Close it first"))
  }

  @Test func aFileJustDetachedFromItsAgentMovesWhenNoViewerIsOpen() throws {
    let agent = try #require(model.store.addSession(to: microspaceID, selecting: false))
    model.store.recordAttachedFile(agent.id, path: "notes.md")
    model.store.recordAttachedFile(agent.id, path: nil)
    #expect(model.moveRefusal(of: notes) == nil)
    #expect(verdict([notes], into: src) == .accept(.move))
  }

  @Test func aFileThatNeverHadAnAgentMoves() {
    #expect(model.moveRefusal(of: plain) == nil)
    #expect(verdict([plain], into: src) == .accept(.move))
  }

  // MARK: The drop

  @Test func aMoveTakesTheFilesPackageAlong() {
    let moved = model.performDrop([notes], into: src, operation: .move, keepBoth: Self.noQuestion)
    #expect(moved.map(\.lastPathComponent) == ["notes.md"])
    #expect(exists(src.appendingPathComponent("notes.md")))
    #expect(exists(src.appendingPathComponent("notes.md.agent-test")))
    #expect(!exists(notes) && !exists(package))
    #expect(model.alert == nil)
  }

  /// The disk's copy, which an Option-copy of an agent uses before its packages become new
  /// agents (`AgentCopiesTests`).
  @Test func theDisksCopyLeavesBothAndCopiesBoth() {
    model.performDrop([notes], into: src, operation: .copy, keepBoth: Self.noQuestion)
    #expect(exists(notes) && exists(package))
    #expect(exists(src.appendingPathComponent("notes.md")))
    #expect(exists(src.appendingPathComponent("notes.md.agent-test")))
  }

  @Test func aCopyIntoItsOwnFolderIsNamedACopyWithoutAsking() {
    let copied = model.performDrop([notes], into: microspace, operation: .copy, keepBoth: Self.noQuestion)
    #expect(copied.map(\.lastPathComponent) == ["notes copy.md"])
    #expect(exists(microspace.appendingPathComponent("notes copy.md.agent-test")))
  }

  @Test func aNameTakenAsksAndKeepBothNumbersIt() throws {
    try scratch.file("ms/a/src/notes.md")
    var asked: [String] = []
    let moved = model.performDrop([notes], into: src, operation: .move) { name, folder in
      asked.append("\(name) in \(folder)")
      return true
    }
    #expect(asked == ["notes.md in src"])
    #expect(moved.map(\.lastPathComponent) == ["notes 2.md"])
    #expect(exists(src.appendingPathComponent("notes 2.md.agent-test")))
    #expect(exists(src.appendingPathComponent("notes.md")), "the one there stays")
  }

  @Test func stopEndsTheDropThere() throws {
    try scratch.file("ms/a/src/notes.md")
    let other = try scratch.file("ms/a/other.txt")
    let moved = model.performDrop([notes, other], into: src, operation: .move) { _, _ in false }
    #expect(moved.isEmpty)
    #expect(exists(notes) && exists(package) && exists(other), "nothing after it moves either")
  }

  @Test func aFileThatCantFollowPutsItsPackageBack() {
    let disk = SidebarDrop.Disk(
      move: { from, to in
        if from.lastPathComponent == "notes.md" { throw CocoaError(.fileWriteNoPermission) }
        try FileManager.default.moveItem(at: from, to: to)
      },
      copy: { try FileManager.default.copyItem(at: $0, to: $1) },
      remove: { try FileManager.default.removeItem(at: $0) })
    let moved = model.performDrop([notes], into: src, operation: .move, keepBoth: Self.noQuestion, disk: disk)
    #expect(moved.isEmpty)
    #expect(exists(notes) && exists(package), "the package is back")
    #expect(!exists(src.appendingPathComponent("notes.md.agent-test")))
    #expect(model.alert?.title == "\u{201C}notes.md\u{201D} wasn\u{2019}t moved")
  }

  @Test func aPackageThatCantBePutBackSaysWhereItIs() {
    let disk = SidebarDrop.Disk(
      move: { from, to in
        guard from.path == package.path else { throw CocoaError(.fileWriteNoPermission) }
        try FileManager.default.moveItem(at: from, to: to)
      },
      copy: { try FileManager.default.copyItem(at: $0, to: $1) },
      remove: { try FileManager.default.removeItem(at: $0) })
    model.performDrop([notes], into: src, operation: .move, keepBoth: Self.noQuestion, disk: disk)
    #expect(model.alert?.message.contains("couldn\u{2019}t follow its agent\u{2019}s package") == true)
    #expect(exists(src.appendingPathComponent("notes.md.agent-test")))
  }

  @Test func aFailedCopyRemovesItsPackagesCopy() {
    let disk = SidebarDrop.Disk(
      move: { try FileManager.default.moveItem(at: $0, to: $1) },
      copy: { from, to in
        if from.lastPathComponent == "notes.md" { throw CocoaError(.fileWriteNoPermission) }
        try FileManager.default.copyItem(at: from, to: to)
      },
      remove: { try FileManager.default.removeItem(at: $0) })
    model.performDrop([notes], into: src, operation: .copy, keepBoth: Self.noQuestion, disk: disk)
    #expect(!exists(src.appendingPathComponent("notes.md.agent-test")))
    #expect(model.alert?.title == "\u{201C}notes.md\u{201D} wasn\u{2019}t copied")
  }

  @Test func theSelectionFollowsAMovedRow() throws {
    let key = try #require(model.fileKey(for: notes))
    model.selectTreeRow(key)
    model.performDrop([notes], into: src, operation: .move, keepBoth: Self.noQuestion)
    #expect(model.macroWindow.selectedTreeKey == model.fileKey(for: src.appendingPathComponent("notes.md")))
  }
}
