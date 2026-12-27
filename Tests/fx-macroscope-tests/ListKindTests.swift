import AppKit
import Foundation
import MacroHarness
import MacsModel
import MacsShared
import MacsTestSupport
import Testing
import UniformTypeIdentifiers

@testable import fx_macroscope

/// The list's Kind column: what each row's cell says (macs-21, the navigation columns
/// design, step 1).
@MainActor
struct ListKindTests {
  /// A window of one microspace, with no macrospace.
  private func model() -> AppModel {
    let model = AppModel(factory: FakeSessionPaneFactory(), validate: { .success($0) })
    model.openMicroSpace(at: URL(fileURLWithPath: "/tmp/list-kind-\(UUID())"))
    return model
  }

  /// A macrospace window with one microspace.
  private func macrospaceModel() -> AppModel {
    let model = AppModel(factory: FakeSessionPaneFactory(), validate: { .success($0) })
    let root = "/tmp/list-kind-ms"
    model.openTestMacrospace(root, microspaces: [root + "/a"], collapsedWrites: CollapsedWrites())
    return model
  }

  /// A reader that names every file "Read", and counts its reads.
  private final class CountingReader {
    var reads: [String] = []
    func read(_ url: URL) -> String? {
      reads.append(url.lastPathComponent)
      return "Read"
    }
  }

  private func node(_ path: String) -> MacroSpaceTree.Node {
    MacroSpaceTree.Node(path: path, name: path, kind: .folder)
  }

  // MARK: The rows

  @Test func theRootIsTheMacrospaceOrAFolder() {
    let kinds = FileKinds(read: { _ in nil })
    #expect(macrospaceModel().listKind(of: .root, fileKinds: kinds) == "Macrospace")
    #expect(model().listKind(of: .root, fileKinds: kinds) == "Folder", "a window with no macrospace")
  }

  @Test func aMicrospaceIsAMicrospaceAndAPlainFolderAFolder() throws {
    let model = model()
    let kinds = FileKinds(read: { _ in nil })
    let id = try #require(model.store.microspaces.first?.id)
    #expect(model.listKind(of: .microspace(id, node("a")), fileKinds: kinds) == "Microspace")
    // A folder opened in the window with no macrospace, with no `.microspace/` in it.
    model.anonymous = AnonymousMacroSpace(folders: [])
    #expect(model.listKind(of: .microspace(id, node("a")), fileKinds: kinds) == "Folder")
  }

  @Test func foldersDirectoriesAndFavouritesAreFolders() {
    let model = model()
    let kinds = FileKinds(read: { _ in nil })
    let favourite = AppModel.Favourite(key: "f", name: "f", url: URL(fileURLWithPath: "/tmp/f"))
    #expect(model.listKind(of: .folder(node("g")), fileKinds: kinds) == "Folder")
    #expect(model.listKind(of: .directory(node("d")), fileKinds: kinds) == "Folder")
    #expect(model.listKind(of: .favourite(favourite), fileKinds: kinds) == "Folder")
  }

  @Test func anAgentIsAnAgentAndAShellAShell() throws {
    let model = model()
    let kinds = FileKinds(read: { _ in nil })
    let id = try #require(model.store.microspaces.first?.id)
    let agent = try #require(model.store.addSession(to: id, selecting: false)?.id)
    #expect(model.listKind(of: .session(agent), fileKinds: kinds) == "Agent")
    let place = ShellPlace(owner: agent, name: "1")
    #expect(model.listKind(of: .shell(place), fileKinds: kinds) == "Shell", "one of an agent's shells")
    let orphan = FileOrphan(microspaceID: id, conversation: "gone", path: "x.md")
    #expect(model.listKind(of: .orphan(orphan), fileKinds: kinds) == "Agent", "a lost file agent")
    let agentPlace = AppModel.FileAgentPlace(
      fileKey: "x.md", microspaceID: id, path: "x.md", url: nil, viewer: nil, conversation: nil)
    #expect(model.listKind(of: .fileAgent(agentPlace), fileKinds: kinds) == "Agent", "a file's agent")
  }

  @Test func aFileAndItsViewerHaveTheFilesKind() throws {
    let scratch = try ScratchDir()
    let model = model()
    let kinds = FileKinds(read: { "Kind of \($0.pathExtension)" })
    let md = scratch.url.appendingPathComponent("plan.md")
    try Data("# Plan\n".utf8).write(to: md)
    let file = AppModel.SidebarFile(key: "plan", name: "plan.md", url: md, opens: true)
    #expect(model.listKind(of: .file(file), fileKinds: kinds) == "Kind of md")
    let handle = HarnessFileSession(
      harness: WindowHarness(root: scratch.url) { _, deliver in WindowHarnessTests.FakeConnection(deliver: deliver) },
      kind: "viewer", location: scratch.url.path, path: "plan.md", payload: "{}", attachingTo: nil)
    let viewer = ViewerSession(
      microspaceID: scratch.url.path, path: "plan.md", rootURL: scratch.url, handle: handle)
    model.viewers.append(viewer)
    #expect(model.listKind(of: .viewer(viewer.id), fileKinds: kinds) == "Kind of md")
    #expect(model.listKind(of: .viewer(UUID()), fileKinds: kinds) == nil, "a viewer that has gone")
  }

  /// The Kind column has no blanks left (the services groups design, item 105750): every
  /// service says "Service", the "Mail isn't moved" note too, as it stands in Macromail's
  /// place; each Services group says "Group", and Notes "Folder".
  @Test func theServicesTheirGroupsAndNotesSayWhatTheyAre() {
    let model = model()
    let kinds = FileKinds(read: { _ in "Read" })
    let services: [AppModel.SidebarItem.Kind] = [
      .pacer, .audit, .providers, .mcpServers, .location, .defaultProvider, .macromail, .mailNotMoved, .resuming,
      .process(AppModel.ProcessPlace(microspace: "/m", name: "serve")),
    ]
    for kind in services {
      #expect(model.listKind(of: kind, fileKinds: kinds) == "Service", "\(kind)")
    }
    #expect(model.listKind(of: .services(.top), fileKinds: kinds) == "Group")
    #expect(model.listKind(of: .services(.macrospace), fileKinds: kinds) == "Group")
    #expect(model.listKind(of: .notes, fileKinds: kinds) == "Folder")
  }

  /// Column 0's Favourites heading has no Kind column: it stays blank.
  @Test func theFavouritesHeadingIsBlank() {
    #expect(model().listKind(of: .favourites, fileKinds: FileKinds(read: { _ in "Read" })) == nil)
  }

  // MARK: The files' kinds

  /// Each path is read once; a new path (a rename) is read again; a file that has gone
  /// has no kind, and isn't read.
  @Test func aFilesKindIsReadOncePerPath() throws {
    let scratch = try ScratchDir()
    let reader = CountingReader()
    let kinds = FileKinds(read: reader.read)
    let plan = scratch.url.appendingPathComponent("plan.md")
    try Data("# Plan\n".utf8).write(to: plan)
    #expect(kinds.kind(of: plan) == "Read")
    #expect(kinds.kind(of: plan) == "Read")
    #expect(reader.reads == ["plan.md"], "read once")
    let renamed = scratch.url.appendingPathComponent("notes.md")
    try FileManager.default.moveItem(at: plan, to: renamed)
    #expect(kinds.kind(of: renamed) == "Read")
    #expect(reader.reads == ["plan.md", "notes.md"], "the new path is read")
    #expect(kinds.kind(of: plan) == nil, "gone")
    #expect(reader.reads.count == 2)
  }

  /// A kind macOS can't name is remembered too, so it isn't asked again on every redraw.
  @Test func anUnnamedKindIsReadOnceToo() throws {
    let scratch = try ScratchDir()
    var reads = 0
    let kinds = FileKinds(read: { _ in
      reads += 1
      return nil
    })
    let file = scratch.url.appendingPathComponent("data.zzq")
    try Data().write(to: file)
    #expect(kinds.kind(of: file) == nil)
    #expect(kinds.kind(of: file) == nil)
    #expect(reads == 1)
  }

  /// Finder's kind for a Markdown file names Markdown. Inside the sandbox Launch Services is
  /// out of reach, so the type and the kind are both nil there. Outside, Finder's kind
  /// ("Markdown document") need not be the type's description ("Markdown").
  @Test func finderNamesAMarkdownFileAsMarkdown() throws {
    let scratch = try ScratchDir()
    let md = scratch.url.appendingPathComponent("plan.md")
    try Data("# Plan\n".utf8).write(to: md)
    let type = (try? md.resourceValues(forKeys: [URLResourceKey.contentTypeKey]))?.contentType
    let kind = FileKinds.finderKind(of: md)
    if type == nil {
      #expect(kind == nil)
    } else {
      #expect(kind?.contains("Markdown") == true, "kind \(kind ?? "nil")")
    }
  }

  // MARK: The cell

  @Test func theCellFitsItsWords() {
    #expect(ListKindCell.fittingWidth("Microspace") > ListKindCell.fittingWidth("Agent"))
    let cell = ListKindCell(frame: .zero)
    cell.show("Agent")
    #expect(cell.textField?.stringValue == "Agent")
    cell.show(nil)
    #expect(cell.textField?.stringValue == "")
  }
}
