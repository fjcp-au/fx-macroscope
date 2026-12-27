import Foundation
import MacsTestSupport
import Testing

@testable import fx_macroscope
import MacsModel

/// No macrospace, steps 2 and 3 (fx-agents-arch's `open-without-macrospace`): a
/// microspace, or a plain folder, outside every macrospace opens in the one "(no
/// macrospace)" window, whose list and
/// sidebar state are this Mac's settings, never a file in the folders. The scratch
/// folders sit inside the human's real macrospace under MICA, so the manager's macrospace
/// finder stands in: it finds none.
@MainActor
struct AnonymousMacroSpaceTests {
  let manager: WindowManager
  let factory = FakeSessionPaneFactory()
  let settings = MacroSpaceSettings(defaults: UserDefaults(suiteName: "anon-tests-\(UUID())")!)
  let scratch: ScratchDir

  init() throws {
    scratch = try ScratchDir()
    manager = Self.makeManager(factory: factory, settings: settings)
  }

  private static func makeManager(
    factory: FakeSessionPaneFactory, settings: MacroSpaceSettings
  ) -> WindowManager {
    let manager = WindowManager(notifier: nil, factory: factory, hosts: HostStore(fileURL: nil))
    manager.settings = settings
    manager.findMacroSpaceRoot = { _ in nil }
    // The open URL's questions (205002) are `URLOpenConfirmTests`'; here each says yes.
    manager.confirmURLOpen = { _ in true }
    manager.spawn = { [weak manager] model, _ in
      // The harness's tree, built from the store as maha would (macs-12).
      model.navTreeSource = { FakeNavTree.tree(of: $0) }
      manager?.register(model: model, window: nil)
    }
    return manager
  }

  /// A microspace `name` in the scratch folder (with a `sub` folder), resolved as the
  /// app resolves paths.
  private func microspace(_ name: String) throws -> URL {
    try scratch.dir("\(name)/.microspace")
    try scratch.dir("\(name)/sub")
    return scratch.url.appendingPathComponent(name).resolvingSymlinksInPath()
  }

  private var anonymousModels: [AppModel] {
    manager.entries.map(\.model).filter { $0.anonymous != nil }
  }

  // MARK: The model

  @Test func addingIsOnceAndRemovingTakesItOut() {
    let a = URL(fileURLWithPath: "/x/a")
    let b = URL(fileURLWithPath: "/x/b")
    let space = AnonymousMacroSpace().adding(a).adding(b).adding(a)
    #expect(space.folders == [a, b])
    #expect(space.removing(a).folders == [b])
    #expect(space.kept(isFolder: { $0 == b }).folders == [b])
  }

  @Test func theMicrospaceHoldingAPathIsTheNearestAtOrAboveIt() throws {
    let lone = try microspace("lone")
    #expect(AnonymousMacroSpace.microspace(containing: lone) == lone)
    #expect(AnonymousMacroSpace.microspace(containing: lone.appendingPathComponent("sub")) == lone)
    try scratch.dir("plain")
    let plain = scratch.url.appendingPathComponent("plain")
    // Above the scratch folder is the workspace, itself a microspace under MICA: only
    // check that the plain folder isn't taken for one.
    #expect(AnonymousMacroSpace.microspace(containing: plain) != plain.resolvingSymlinksInPath())
  }

  @Test func theSettingsKeepTheFoldersAndTheSidebar() {
    let a = URL(fileURLWithPath: "/x/a", isDirectory: true)
    settings.anonymous = AnonymousMacroSpace(folders: [a])
    #expect(settings.anonymous.folders.map(\.path) == ["/x/a"])
    #expect(settings.anonymousSidebar == .init())
    settings.anonymousSidebar = .init(
      collapsed: ["/x/a"], agentFilter: .active, showsHiddenFiles: true)
    #expect(
      settings.anonymousSidebar
        == .init(collapsed: ["/x/a"], agentFilter: .active, showsHiddenFiles: true))
  }

  // MARK: Where a path opens

  @Test func aMacrospaceWinsThenAMicrospaceThenNothing() throws {
    let lone = try microspace("lone")
    let sub = lone.appendingPathComponent("sub")
    #expect(OpenRequest.place(of: sub, macrospaceRoot: { _ in nil }) == .loneMicroSpace(lone))
    #expect(OpenRequest.place(of: sub, macrospaceRoot: { _ in lone }) == .macrospace(root: lone))
    let gone = scratch.url.appendingPathComponent("never-made")
    #expect(OpenRequest.place(of: gone, macrospaceRoot: { _ in nil }) == .missing(gone))
  }

  // MARK: The window

  @Test func aLoneMicrospaceOpensInTheAnonymousWindowAndItsWorkResumes() throws {
    let lone = try microspace("lone")
    manager.handleFolder(lone)
    let model = try #require(anonymousModels.first)
    #expect(manager.entries.count == 1)
    #expect(model.displayName == AnonymousMacroSpace.name)
    #expect(model.macrospace == nil)
    #expect(model.store.microspaces.map(\.url) == [lone])
    #expect(factory.made.count == 1, "its work resumes, as a bare mica would")
    #expect(settings.anonymous.folders == [lone])
    #expect(settings.openRoots == [AnonymousMacroSpace.openRootsEntry])
    #expect(model.macromail.root == nil, "no mover outside a macrospace")
    #expect(model.windowHarness == nil, "the direct path: no harness has no root yet")
  }

  @Test func everyLoneMicrospaceGathersInTheOneWindow() throws {
    let a = try microspace("a")
    let b = try microspace("b")
    manager.handleFolder(a)
    manager.handleFolder(b.appendingPathComponent("sub"))
    #expect(manager.entries.count == 1)
    #expect(anonymousModels.first?.store.microspaces.compactMap(\.url) == [a, b])
    #expect(settings.anonymous.folders == [a, b])
  }

  /// File › Open… with several chosen (v1.30.29): every lone microspace joins the one
  /// window, and a second folder in a microspace already opened starts nothing more.
  @Test func severalChosenAtOnceGatherInTheOneWindow() throws {
    let a = try microspace("a")
    let b = try microspace("b")
    manager.handleFolders([a, a.appendingPathComponent("sub"), b, a])
    #expect(manager.entries.count == 1)
    #expect(anonymousModels.first?.store.microspaces.compactMap(\.url) == [a, b])
    #expect(factory.made.count == 2, "a's work resumes once, b's once")
  }

  /// Folders dropped on the "(no macrospace)" sidebar (v1.30.30): one inside a listed
  /// microspace selects its row; a new one joins the window as a Dock drop's would.
  @Test func aDropSelectsAListedMicrospaceAndAddsANewOne() throws {
    let a = try microspace("a")
    let b = try microspace("b")
    manager.handleFolder(a)
    let model = try #require(anonymousModels.first)
    manager.handleDrop([a.appendingPathComponent("sub")], on: model)
    #expect(model.sidebarSelection == AnyHashable(a.path + "/sub"), "All: the folder's own row")
    model.setAgentFilter(.active)
    model.selectTreeRow(try #require(model.microspaceKey(model.store.microspaces[0].id)))
    manager.handleDrop([a.appendingPathComponent("sub")], on: model)
    #expect(
      model.sidebarSelection == AnyHashable(a.path + "/sub"), "Active lists folders too (D3)")
    #expect(factory.made.count == 1, "the listed one starts nothing more")
    manager.handleDrop([b], on: model)
    #expect(model.store.microspaces.compactMap(\.url) == [a, b])
    #expect(manager.entries.count == 1)
  }

  @Test func theEmptyWindowTakesIt() throws {
    let empty = manager.makeModel()
    manager.register(model: empty, window: nil)
    manager.handleFolder(try microspace("lone"))
    #expect(manager.entries.count == 1)
    #expect(empty.anonymous != nil)
  }

  /// An older shim's `shell=1` (plain shells went in v1.105.0) resumes the work there.
  @Test func anOldShellHandoffStartsTheAgentThere() throws {
    let lone = try microspace("lone")
    let sub = lone.appendingPathComponent("sub").path
    manager.handleURL(URL(string: "fx-macroscope://open?path=\(sub)&shell=1")!)
    let model = try #require(anonymousModels.first)
    #expect(model.store.sessions.map(\.kind) == [.microAgent])
  }

  /// A plain folder (step 3) opens as itself, a file in it as its folder; the home
  /// folder and anything holding it are refused. The workspace above the scratch folder
  /// is a microspace under MICA, so a file manager that sees only the scratch folder
  /// stands in for one outside both.
  @Test func aPlainFolderOpensAsItselfButNotTheHomeFolder() throws {
    let plain = try scratch.dir("plain").resolvingSymlinksInPath()
    let file = plain.appendingPathComponent("notes.txt")
    try Data().write(to: file)
    let seen = ScopedFileManager(scope: scratch.url.resolvingSymlinksInPath())
    let place = { (path: URL, home: URL) in
      OpenRequest.place(of: path, fileManager: seen, macrospaceRoot: { _ in nil }, home: home)
    }
    let home = URL(fileURLWithPath: "/Users/someone")
    #expect(place(plain, home) == .plainFolder(plain))
    #expect(place(file, home) == .plainFolder(plain))
    #expect(place(plain, plain) == .holdsHome(plain), "the home folder")
    #expect(
      place(plain, plain.appendingPathComponent("me")) == .holdsHome(plain), "a folder holding it")
    #expect(place(URL(fileURLWithPath: "/"), home) == .holdsHome(URL(fileURLWithPath: "/")))
  }

  @Test func holdingTheHomeFolderIsByPathComponents() {
    let home = URL(fileURLWithPath: "/Users/me")
    #expect(AnonymousMacroSpace.holdsHome(URL(fileURLWithPath: "/"), home: home))
    #expect(AnonymousMacroSpace.holdsHome(URL(fileURLWithPath: "/Users"), home: home))
    #expect(AnonymousMacroSpace.holdsHome(URL(fileURLWithPath: "/Users/me/"), home: home))
    #expect(!AnonymousMacroSpace.holdsHome(URL(fileURLWithPath: "/Users/me/notes"), home: home))
    #expect(!AnonymousMacroSpace.holdsHome(URL(fileURLWithPath: "/Users/m"), home: home))
  }

  @Test func theHomeFolderAlerts() throws {
    var alerts: [AppAlert] = []
    manager.presentWindowlessAlert = { alerts.append($0) }
    let home = FileManager.default.homeDirectoryForCurrentUser
    guard AnonymousMacroSpace.microspace(containing: home) == nil else { return }
    manager.handleFolder(home)
    #expect(alerts.first?.message.contains("holds the home folder") == true)
    #expect(manager.entries.isEmpty)
  }

  // MARK: A plain folder

  /// The slug is fx-microprotocol's `anonymous_slug`, checked against its own cases.
  @Test func aPlainFoldersSlugIsMicasOwn() {
    #expect(AnonymousMacroSpace.fnv1a64(Array("a".utf8)) == 0xaf63_dc4c_8601_ec8c)
    let myNotes = "Users-me-My_Notes-622d0cb2faf42a7d"
    #expect(AnonymousMacroSpace.slug("/Users/me/My Notes") == myNotes)
    #expect(AnonymousMacroSpace.slug("/Users/me/My Notes/") == myNotes)
    #expect(AnonymousMacroSpace.slug("/").hasPrefix("root-"))
    #expect(AnonymousMacroSpace.slug("/a-b/c") != AnonymousMacroSpace.slug("/a/b-c"))
    #expect(AnonymousMacroSpace.slug("/tmp/caf\u{E9}").hasPrefix("tmp-caf_-"))
    let deep = "/" + String(repeating: "d/", count: 150)
    let long = AnonymousMacroSpace.slug(deep)
    #expect(long.count == AnonymousMacroSpace.slugTail + 17)
    #expect(long.dropLast(17).hasSuffix("d-d"), "the readable part is cut to its tail")
  }

  @Test func aPlainFoldersConversationsAreInMicasStateDir() throws {
    let plain = try scratch.dir("plain").resolvingSymlinksInPath()
    let state = scratch.url.appendingPathComponent("state")
    let dir = AnonymousMacroSpace.conversationsDirectory(
      of: plain, environment: ["XDG_STATE_HOME": state.path])
    #expect(
      dir.path
        == state.appendingPathComponent(
          "fx-agents/anonymous/\(AnonymousMacroSpace.slug(plain.path))/convos"
        ).path)
    #expect(
      AnonymousMacroSpace.stateDirectory(environment: ["HOME": "/Users/x"]).path
        == "/Users/x/.local/state/fx-agents")
    let lone = try microspace("lone")
    #expect(
      AnonymousMacroSpace.conversationsDirectory(of: lone) == ConversationIndex.directory(of: lone))
  }

  @Test func aPlainFolderOpensInTheWindowWithItsOwnIconAndRunsAnonymously() throws {
    let plain = try scratch.dir("plain").resolvingSymlinksInPath()
    manager.openPlainFolder(plain)
    let model = try #require(anonymousModels.first)
    let id = MicroSpace(url: plain).id
    #expect(model.store.microspaces.compactMap(\.url) == [plain])
    #expect(settings.anonymous.folders == [plain])
    #expect(model.isPlainFolder(id))
    let lone = try microspace("lone")
    manager.openLoneMicroSpace(lone)
    #expect(!model.isPlainFolder(MicroSpace(url: lone).id))
    // The direct path: MICA runs anonymously in the plain folder, as itself in the other.
    let scripts = factory.made.compactMap { $0.started.first?.arguments.dropFirst(3).first }
    #expect(scripts.count == 2)
    #expect(scripts.first?.hasPrefix("exec fx-microharness --anonymous ") == true)
    #expect(scripts.last?.contains("--anonymous") == false)
    let written = try FileManager.default.contentsOfDirectory(atPath: plain.path)
    #expect(written.isEmpty, "nothing is written in the folder")
  }

  @Test func aFolderInsideAListedPlainFolderOpensInIt() throws {
    let plain = try scratch.dir("plain").resolvingSymlinksInPath()
    let inner = try scratch.dir("plain/inner").resolvingSymlinksInPath()
    manager.openPlainFolder(plain)
    manager.openPlainFolder(inner)
    let model = try #require(anonymousModels.first)
    #expect(settings.anonymous.folders == [plain])
    #expect(model.store.sessions.map(\.kind) == [.microAgent], "the outer folder's own session")
  }

  @Test func aMicrospaceThatLosesItsMarkerStaysAsAPlainFolder() throws {
    let a = try microspace("a")
    manager.handleFolder(a)
    try FileManager.default.removeItem(at: a.appendingPathComponent(".microspace"))
    let model = try #require(anonymousModels.first)
    model.refresh()
    #expect(settings.anonymous.folders == [a])
    #expect(model.isPlainFolder(MicroSpace(url: a).id))
  }

  @Test func aLaunchRunsAnonymouslyOnlyOnce() {
    let command = LaunchCommand.microAgent(in: URL(fileURLWithPath: "/x"), conversation: "c")
    let anonymous = command.anonymous()
    #expect(anonymous.arguments[3] == #"exec fx-microharness --anonymous "$1""#)
    #expect(anonymous.anonymous() == anonymous)
  }

  @Test func itReopensAtLaunchWithItsMicrospacesAndNothingStarts() throws {
    let a = try microspace("a")
    let b = try microspace("b")
    manager.handleFolder(a)
    manager.handleFolder(b)
    let relaunched = FakeSessionPaneFactory()
    let next = Self.makeManager(factory: relaunched, settings: settings)
    next.reopenMacroSpaces()
    let model = try #require(next.entries.first?.model)
    #expect(model.anonymous != nil)
    #expect(model.store.microspaces.compactMap(\.url) == [a, b])
    #expect(relaunched.made.isEmpty, "everything inactive at launch")
  }

  @Test func aFolderThatsGoneLeaves() throws {
    let a = try microspace("a")
    let b = try microspace("b")
    manager.handleFolder(a)
    manager.handleFolder(b)
    try FileManager.default.removeItem(at: b)
    let model = try #require(anonymousModels.first)
    model.refresh()
    #expect(settings.anonymous.folders == [a])
    // Its live session keeps its row until it ends, as a walk's gone microspace does.
    #expect(model.store.microspaces.compactMap(\.url) == [a, b])
    let session = try #require(model.store.sessions(in: MicroSpace(url: b).id).first)
    model.stopSession(session.id) { _ in true }
    model.refresh()
    #expect(model.store.microspaces.compactMap(\.url) == [a])
  }

  // MARK: The sidebar

  @Test func theTreeHasNoMacromailRowButANoteInItsPlace() throws {
    let lone = try microspace("lone")
    manager.handleFolder(lone)
    let model = try #require(anonymousModels.first)
    // The tree lists an agent by its package (maha's way): the lone microspace's session has
    // none yet, so give it one.
    let session = try #require(model.store.sessions.first)
    model.store.recordPackageIn(session.id, folder: ".")
    let kinds = model.sidebarItems.map { item -> String in
      switch item.kind {
      case .root: "root"
      case .macromail: "macromail"
      case .pacer: "pacer"
      case .audit: "audit"
      case .resuming: "resuming"
      case .favourites: "favourites"
      case .favourite(let favourite): "favourite:" + favourite.key
      case .mailNotMoved: "note"
      case .providers: "providers"
      case .location: "location"
      case .defaultProvider: "default-provider"
      case .services: "services"
      case .mcpServers: "mcp-servers"
      case .folder: "folder"
      case .microspace: "microspace"
      case .directory: "directory"
      case .session: "session"
      case .viewer: "viewer"
      case .fileAgent: "agent"
      case .file: "file"
      case .orphan: "orphan"
      case .shell: "shell"
      case .notes: "notes"
      case .reminder: "reminder"
      case .process(let place): "process:" + place.name
      case .more(let count): "more \(count)"
      }
    }
    // Files, by default, with no levels here: the outline alone, so not the folder `sub`
    // (macs-13: the app no longer lists the disk).
    #expect(kinds == ["root", "note", "microspace", "session"])
  }

  @Test func aMicroboxSaysItsMailIsntMoved() throws {
    let lone = try microspace("lone")
    manager.handleFolder(lone)
    let model = try #require(anonymousModels.first)
    let id = MicroSpace(url: lone).id
    model.microboxExists = { _ in false }
    #expect(!model.hasUnmovedMail(id))
    model.microboxExists = { _ in true }
    #expect(model.hasUnmovedMail(id))
  }

  @Test func collapsingIsSavedInTheSettingsNotOnDisk() throws {
    let lone = try microspace("lone")
    manager.handleFolder(lone)
    let model = try #require(anonymousModels.first)
    model.setExpanded(lone.path, false)
    #expect(settings.anonymousSidebar.collapsed == [lone.path])
    model.setAgentFilter(.active)
    model.setShowsHiddenFiles(true)
    #expect(settings.anonymousSidebar.agentFilter == .active)
    #expect(settings.anonymousSidebar.showsHiddenFiles)
    let written = try FileManager.default.contentsOfDirectory(atPath: lone.path).sorted()
    #expect(written == [".microspace", "sub"], "nothing is written in the folder")
  }

  @Test func revealingASessionOpensItsMicrospacesRow() throws {
    let lone = try microspace("lone")
    manager.handleFolder(lone)
    let model = try #require(anonymousModels.first)
    #expect(model.treeKeys(down: MicroSpace(url: lone).id) == [".", lone.path])
  }

  // MARK: Remove from Window

  @Test func removeFromWindowAsksWhileSessionsRunAndARefusalKeepsIt() throws {
    let a = try microspace("a")
    let b = try microspace("b")
    manager.handleFolder(a)
    manager.handleFolder(b)
    let model = try #require(anonymousModels.first)
    let id = MicroSpace(url: a).id
    #expect(model.canRemoveFromWindow(id))
    var asked: [StopSessionQuestion] = []
    model.removeFromWindow(id) {
      asked.append($0)
      return false
    }
    #expect(asked == [.removing("a", liveCount: 1)])
    #expect(model.store.microspaces.compactMap(\.url) == [a, b])
    model.removeFromWindow(id) { _ in true }
    #expect(model.store.microspaces.compactMap(\.url) == [b])
    #expect(settings.anonymous.folders == [b])
    #expect(factory.made.first?.terminateCount == 1, "its session ended")
  }

  @Test func aFolderMacrospaceOffersNoRemoveFromWindow() throws {
    let model = manager.makeModel()
    model.openTestMacrospace("/ms", microspaces: ["/ms/a"])
    #expect(!model.canRemoveFromWindow(MicroSpace(url: URL(fileURLWithPath: "/ms/a")).id))
  }
}

/// A file manager that sees nothing outside `scope`: the scratch folder sits inside
/// The human's workspace, a microspace, which would otherwise hold every folder in it.
final class ScopedFileManager: FileManager, @unchecked Sendable {
  let scope: String

  init(scope: URL) {
    self.scope = scope.path
    super.init()
  }

  private func inScope(_ path: String) -> Bool { path == scope || path.hasPrefix(scope + "/") }

  override func attributesOfItem(atPath path: String) throws -> [FileAttributeKey: Any] {
    guard inScope(path) else { throw CocoaError(.fileNoSuchFile) }
    return try super.attributesOfItem(atPath: path)
  }
}
