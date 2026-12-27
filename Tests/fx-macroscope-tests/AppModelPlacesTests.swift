import Foundation
import MacroHarness
import MacsModel
import MacsTestSupport
import Testing

@testable import fx_macroscope

/// Back and forward through a window's places (backlog 20261121081842), recorded from
/// what the detail column shows.
@MainActor
struct AppModelPlacesTests {
  let factory = FakeSessionPaneFactory()
  let model: AppModel
  let wsA = URL(fileURLWithPath: "/tmp/ws-a")

  init() {
    model = AppModel(factory: factory, validate: { .success($0) })
  }

  private var store: MicroSpaceStore { model.store }

  /// Lets the observer's record, queued for the main queue's next turn, run.
  private func settle() async {
    for _ in 0..<2 {
      await withCheckedContinuation { done in DispatchQueue.main.async { done.resume() } }
    }
  }

  /// The microspace (at `url`, else `wsA`), its first (live) session named `dev-docs`, and
  /// two inactive rows.
  private func rig(
    at url: URL? = nil
  ) async throws -> (ms: MicroSpace.ID, live: Session.ID, b: Session.ID, c: Session.ID) {
    model.openMicroSpace(at: url ?? wsA)
    let live = try #require(store.selectedSessionID)
    try #require(factory.made.first).emit(.conversationChanged("dev-docs"))
    let ms = try #require(store.microspaces.first?.id)
    let b = try #require(store.addSession(to: ms, conversation: "conv-b", selecting: false)).id
    let c = try #require(store.addSession(to: ms, conversation: "conv-c", selecting: false)).id
    await settle()
    return (ms, live, b, c)
  }

  @Test func backAndForwardRetraceTheSelections() async throws {
    let (ms, _, b, c) = try await rig()
    model.select(b)
    await settle()
    model.select(c)
    await settle()
    model.selectMacromail()
    await settle()
    #expect(model.macroWindow.placeNav.canBack && !model.macroWindow.placeNav.canForward)
    model.goBack()
    await settle()
    #expect(model.currentPlace == .agent(microspace: ms, conversation: "conv-c"))
    model.goBack()
    await settle()
    #expect(store.selectedSessionID == b)
    model.goForward()
    await settle()
    #expect(store.selectedSessionID == c)
    #expect(model.macroWindow.places.forward.map(\.place) == [.macromail], "going records nothing new: forward survives")
    #expect(model.macroWindow.placeNav.canBack && model.macroWindow.placeNav.canForward)
  }

  @Test func aNewAgentsEntryTakesItsConversationOnceNamed() async throws {
    let (ms, live, _, _) = try await rig()
    #expect(model.macroWindow.places.current?.place == .agent(microspace: ms, conversation: "dev-docs"))
    #expect(model.macroWindow.places.back.allSatisfy { $0.place != .newAgent(live) })
  }

  @Test func aDeletedConversationIsSkipped() async throws {
    let (_, live, b, c) = try await rig()
    model.select(b)
    await settle()
    model.select(c)
    await settle()
    store.removeSession(b)
    await settle()
    model.goBack()
    await settle()
    #expect(store.selectedSessionID == live, "b is gone: back goes past it")
    #expect(!model.macroWindow.places.canGoBack)
  }

  @Test func goingBackToAnInactiveAgentDoesNotStartIt() async throws {
    let (_, _, b, _) = try await rig()
    model.select(b)
    await settle()
    model.selectMacromail()
    await settle()
    let made = factory.made.count
    let state = store.session(b)?.state
    model.goBack()
    await settle()
    #expect(store.selectedSessionID == b && !model.macroWindow.isMacromailSelected)
    #expect(factory.made.count == made, "no pane made: nothing started")
    #expect(store.session(b)?.state == state, "its state is untouched")
  }

  @Test func goingBackToAClosedFileOpensItAgain() async throws {
    let scratch = try ScratchDir()
    try scratch.dir("docs")
    try scratch.file("docs/plan.md")
    let (ms, _, b, _) = try await rig(at: scratch.url)
    let file = FilePlace(microspaceID: ms, path: "docs/plan.md")
    model.macroWindow.places.visit(Stop(.file(file, front: .editor), root: model.macroWindow.listRoot))
    var reopened: [FilePlace] = []
    model.reopenFile = { reopened.append($0) }
    model.select(b)
    await settle()
    model.goBack()
    await settle()
    #expect(reopened == [file])
    #expect(model.macroWindow.places.current?.place == .file(file, front: .editor))
  }

  /// macs-18: a file moved since (a scratch folder merged into `scratch/`) is dropped
  /// quietly, as at launch; reopened, its viewer would show "No such file".
  @Test func goingBackToAFileSinceMovedDropsIt() async throws {
    let scratch = try ScratchDir()
    let (ms, live, b, _) = try await rig(at: scratch.url)
    let file = FilePlace(microspaceID: ms, path: "moved.md")
    model.macroWindow.places.visit(Stop(.file(file, front: .viewer), root: model.macroWindow.listRoot))
    var reopened: [FilePlace] = []
    model.reopenFile = { reopened.append($0) }
    model.select(b)
    await settle()
    model.goBack()
    await settle()
    #expect(reopened.isEmpty, "no viewer of a file that isn't there")
    #expect(store.selectedSessionID == live, "back goes past it")
    #expect(model.macroWindow.places.current?.place == .agent(microspace: ms, conversation: "dev-docs"))
    #expect(!model.macroWindow.places.canGoBack)
  }

  @Test func anOrphanNoLongerListedIsDropped() async throws {
    let (ms, live, b, _) = try await rig()
    model.macroWindow.places.visit(
      Stop(.orphan(FileOrphan(microspaceID: ms, conversation: "gone", path: "x.md")), root: model.macroWindow.listRoot))
    model.select(b)
    await settle()
    model.goBack()
    await settle()
    #expect(store.selectedSessionID == live)
    #expect(model.macroWindow.places.current?.place == .agent(microspace: ms, conversation: "dev-docs"))
  }

  @Test func aMicrospaceRowIsNotAPlace() async throws {
    let (ms, _, _, _) = try await rig()
    let before = model.macroWindow.places
    model.macroWindow.selectedTreeKey = "anything"
    await settle()
    #expect(model.macroWindow.places == before)
    #expect(model.currentPlace == .agent(microspace: ms, conversation: "dev-docs"))
  }

  // MARK: The place selected is saved (macs-7, tour finding 81)

  @Test func aPlaceOfTheWindowsOwnIsTheSelectionSaved() async throws {
    let (_, _, b, _) = try await rig()
    var saves = 0
    model.onSelectionChanged = { saves += 1 }
    model.selectMacromail()
    await settle()
    #expect(saves > 0, "a place that changes nothing in the store is saved too")
    #expect(model.selectionToSave == .init(place: .macromail))
    model.selectProviders()
    #expect(model.selectionToSave == .init(place: .providers))
    model.selectLocation()
    #expect(model.selectionToSave == .init(place: .location))
    model.selectResuming()
    #expect(model.selectionToSave == .init(place: .resuming), "item 053842")
    model.select(b)
    #expect(model.selectionToSave?.place == nil, "an agent's row is saved as before")
  }

  @Test func aSavedPlaceComesBack() async throws {
    let (_, _, b, _) = try await rig()
    model.select(b)
    model.restoreSelection(.init(place: .macromail))
    #expect(model.currentPlace == .macromail)
    model.restoreSelection(.init(place: .providers))
    #expect(model.currentPlace == .providers)
    model.restoreSelection(.init(place: .resuming))
    #expect(model.currentPlace == .resuming)
    model.restoreSelection(.init(place: .location))
    #expect(model.currentPlace == .location)
    model.restoreSelection(.init(place: .pacer))
    #expect(model.currentPlace == .location, "no harness, no Pacer: nothing changes")
  }

  @Test func aSavedFileOpensAgain() async throws {
    let scratch = try ScratchDir()
    try scratch.dir("docs")
    try scratch.file("docs/plan.md")
    model.openMicroSpace(at: scratch.url)
    let ms = try #require(store.microspaces.first?.id)
    model.offersViewers = true
    var reopened: [FilePlace] = []
    model.reopenFile = { reopened.append($0) }
    let path = try #require(store.microspace(ms)?.url?.path)
    model.restoreSelection(.init(microspace: path, place: .file, file: "docs/plan.md"))
    #expect(reopened == [FilePlace(microspaceID: ms, path: "docs/plan.md")])
    #expect(model.macroWindow.pendingPlace == nil, "the harness offers viewers: nothing waits")
  }

  /// A window restored at launch, before the harness's hello (item 133304), and the
  /// harness's answers after it, each test from here on.
  private struct Waiting {
    let scratch: ScratchDir
    let file: FilePlace
    let saved: MacroSpaceSettings.Selection
  }

  /// Restores a saved `docs/plan.md` with no viewers offered yet; `reopened` gets each
  /// file the window opens.
  private func restoreBeforeTheHello(_ reopened: @escaping (FilePlace) -> Void) throws -> Waiting {
    let scratch = try ScratchDir()
    try scratch.dir("docs")
    try scratch.file("docs/plan.md")
    model.openMicroSpace(at: scratch.url)
    let ms = try #require(store.microspaces.first?.id)
    // A window restored at launch has nothing selected yet; `openMicroSpace` selected the
    // new agent it started, which a launch never does.
    store.select(nil)
    model.reopenFile = reopened
    let path = try #require(store.microspace(ms)?.url?.path)
    let saved = MacroSpaceSettings.Selection(microspace: path, place: .file, file: "docs/plan.md")
    model.restoreSelection(saved)
    return Waiting(scratch: scratch, file: FilePlace(microspaceID: ms, path: "docs/plan.md"), saved: saved)
  }

  @Test func aSavedFileWaitsForTheHarnessToOfferViewers() async throws {
    var reopened: [FilePlace] = []
    let waiting = try restoreBeforeTheHello { reopened.append($0) }
    #expect(reopened.isEmpty, "a viewer would be refused before the hello")
    #expect(model.macroWindow.pendingPlace == .file(waiting.file, front: nil))
    #expect(model.currentPlace == nil)
    #expect(model.selectionToSave == waiting.saved, "a window saved meanwhile keeps its file")
    await settle()
    model.settlePendingFiles(answered: false)
    #expect(model.macroWindow.pendingPlace != nil, "no hello yet: still waiting")
    model.offersViewers = true
    model.settlePendingFiles(answered: true)
    #expect(reopened == [waiting.file], "opened once the harness offers viewers")
    #expect(model.macroWindow.pendingPlace == nil)
  }

  @Test func aClickDropsAWaitingFile() async throws {
    var reopened: [FilePlace] = []
    let waiting = try restoreBeforeTheHello { reopened.append($0) }
    model.selectSidebarRow(AnyHashable(AppModel.macromailRowID))
    await settle()
    #expect(model.macroWindow.pendingPlace == nil)
    #expect(model.selectionToSave != waiting.saved, "the click is what is saved")
    model.offersViewers = true
    model.settlePendingFiles(answered: true)
    #expect(reopened.isEmpty, "what the human chose stays")
    #expect(model.currentPlace == .macromail)
  }

  @Test func aWaitingFileDeletedBeforeTheHelloPutsBackTheMicrospacesRow() async throws {
    var reopened: [FilePlace] = []
    let waiting = try restoreBeforeTheHello { reopened.append($0) }
    try FileManager.default.removeItem(at: waiting.scratch.url.appendingPathComponent("docs/plan.md"))
    model.offersViewers = true
    model.settlePendingFiles(answered: true)
    #expect(reopened.isEmpty, "no viewer for a file that isn't there")
    #expect(model.macroWindow.pendingPlace == nil)
    #expect(store.selectedSession?.microspaceID == waiting.file.microspaceID, "the microspace's row")
  }

  @Test func aHarnessWithoutViewersPutsBackTheMicrospacesRow() async throws {
    var reopened: [FilePlace] = []
    let waiting = try restoreBeforeTheHello { reopened.append($0) }
    model.settlePendingFiles(answered: true)
    #expect(reopened.isEmpty)
    #expect(model.macroWindow.pendingPlace == nil, "no waiting state forever")
    #expect(store.selectedSession?.microspaceID == waiting.file.microspaceID, "the microspace's row")
  }

  /// A window over a fake harness, `ms/docs/plan.md` saved as its place and restored before
  /// the harness starts (item 133304, the reviewer's wiring test): the harness's answers
  /// come through `harnessRegistryChanged` and `onLinkFailed`, not by hand.
  private struct OverTheHarness {
    let scratch: ScratchDir
    let model: AppModel
    let connection: WindowHarnessTests.FakeConnection
    let file: FilePlace
    let reopened: Reopened
  }

  private final class Reopened { var value: [FilePlace] = [] }

  private func restoreOverTheHarness() throws -> OverTheHarness {
    let scratch = try ScratchDir()
    try scratch.dir("ms/docs")
    try scratch.file("ms/docs/plan.md")
    let root = scratch.url.resolvingSymlinksInPath().path
    let model = AppModel(factory: FakeSessionPaneFactory(), validate: { .success($0) })
    let made = WindowHarnessTests.Made()
    model.makeHarness = { root in
      WindowHarness(root: root) { _, deliver in
        let connection = WindowHarnessTests.FakeConnection(deliver: deliver)
        made.value.append(connection)
        return connection
      }
    }
    // One inactive agent: the microspace's row to put back.
    let agent = Conversation(id: "2026-12-07-010000+0800-one", lastActive: Date(), lock: .free)
    model.openTestMacrospace(root, microspaces: [root + "/ms"], conversations: [root + "/ms": [agent]])
    let reopened = Reopened()
    model.reopenFile = { reopened.value.append($0) }
    model.restoreSelection(.init(microspace: root + "/ms", place: .file, file: "docs/plan.md"))
    try #require(model.windowHarness).start()
    let connection = try #require(made.value.last)
    let ms = MicroSpace(url: URL(fileURLWithPath: root + "/ms")).id
    return OverTheHarness(
      scratch: scratch, model: model, connection: connection,
      file: FilePlace(microspaceID: ms, path: "docs/plan.md"), reopened: reopened)
  }

  private func hello(_ rig: OverTheHarness, kinds: [String]) async {
    let list = kinds.map { "\"\($0)\"" }.joined(separator: ",")
    let root = rig.scratch.url.resolvingSymlinksInPath().path
    rig.connection.feed(
      #"{"type":"hello","protocol":1,"version":"3.9.0","kinds":[\#(list)],"root":"\#(root)","client":1}"#
    )
    await settleMainQueue()
  }

  @Test func theHellosViewersOpenTheWaitingFileOnce() async throws {
    let rig = try restoreOverTheHarness()
    #expect(rig.model.macroWindow.pendingPlace == .file(rig.file, front: nil), "waiting before the hello")
    #expect(rig.reopened.value.isEmpty)
    await hello(rig, kinds: ["agent", "mover", "terminal", "viewer", "editor"])
    #expect(rig.reopened.value == [rig.file], "opened once, from the hello")
    #expect(rig.model.macroWindow.pendingPlace == nil)
    // A later registry change finds nothing waiting.
    await hello(rig, kinds: ["agent", "mover", "terminal", "viewer", "editor", "audit"])
    #expect(rig.reopened.value == [rig.file])
  }

  @Test func aHelloWithoutViewersPutsBackTheMicrospacesRow() async throws {
    let rig = try restoreOverTheHarness()
    await hello(rig, kinds: ["agent", "mover", "terminal"])
    #expect(rig.reopened.value.isEmpty)
    #expect(rig.model.macroWindow.pendingPlace == nil, "the hello answered: no viewers")
    #expect(rig.model.store.selectedSession?.microspaceID == rig.file.microspaceID, "the microspace's row")
  }

  @Test func aHarnessEndingBeforeItsHelloPutsBackTheMicrospacesRow() async throws {
    let rig = try restoreOverTheHarness()
    rig.connection.deliver(.exited(1))
    await settleMainQueue()
    #expect(rig.reopened.value.isEmpty)
    #expect(rig.model.macroWindow.pendingPlace == nil, "no viewers are coming")
    #expect(rig.model.store.selectedSession?.microspaceID == rig.file.microspaceID, "the microspace's row")
  }

  @Test func aSavedFileSinceDeletedPutsBackTheMicrospacesRow() async throws {
    let scratch = try ScratchDir()
    model.openMicroSpace(at: scratch.url)
    let ms = try #require(store.microspaces.first?.id)
    await settle()
    model.selectMacromail()
    var reopened: [FilePlace] = []
    model.reopenFile = { reopened.append($0) }
    let path = try #require(store.microspace(ms)?.url?.path)
    model.restoreSelection(.init(microspace: path, place: .file, file: "docs/gone.md"))
    #expect(reopened.isEmpty, "no viewer for a file that isn't there")
    #expect(model.currentPlace != .macromail)
    #expect(store.selectedSession?.microspaceID == ms, "the microspace's row instead")
  }

  @Test func aSavedAuditTrailWaitsForTheHarnessToServeIt() {
    model.openTestMacrospace("/tmp/places-ms", microspaces: ["/tmp/places-ms/a"])
    model.restoreSelection(.init(place: .audit))
    #expect(model.currentPlace == nil)
    #expect(model.macroWindow.pendingPlace == .audit)
    #expect(model.selectionToSave == .init(place: .audit), "what was chosen is still saved")
    model.syncOffersAudit(true)
    #expect(model.currentPlace == .audit, "shown once the harness serves the log")
    #expect(model.macroWindow.pendingPlace == nil)
  }

  @Test func aWaitingAuditTrailGivesWayToWhatIsShownMeanwhile() async {
    model.openTestMacrospace("/tmp/places-ms", microspaces: ["/tmp/places-ms/a"])
    model.restoreSelection(.init(place: .audit))
    model.selectMacromail()
    await settle()
    #expect(model.macroWindow.pendingPlace == nil, "something else was shown first")
    model.syncOffersAudit(true)
    #expect(model.currentPlace == .macromail, "the harness serving the log changes nothing")
  }
}
