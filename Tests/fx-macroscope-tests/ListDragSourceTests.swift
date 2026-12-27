import AppKit
import Foundation
import MacsModel
import MacsSharedCore
import MacsTestSupport
import Testing

@testable import fx_macroscope

/// Column 1 as a drag source (macs-10): what each row writes to the pasteboard, which
/// agents hold a drag back, and the operations offered inside and outside the app. Over a
/// scratch macrospace `ms` with microspace `ms/a`; the agent's package is never made on
/// disk (the sandbox refuses a `*.agent` path), since its row comes from the conversation.
@MainActor
struct ListDragSourceTests {
  let model: AppModel
  let scratch: ScratchDir
  let root: URL
  let microspace: URL

  init() throws {
    model = AppModel(factory: FakeSessionPaneFactory(), validate: { .success($0) })
    scratch = try ScratchDir()
    root = scratch.url.appendingPathComponent("ms").standardizedFileURL
    microspace = root.appendingPathComponent("a")
    try scratch.dir("ms/a/src")
    try scratch.file("ms/a/README.md")
  }

  private static let stamp = "2026-12-02-090000+1100-x"

  /// The macrospace, its microspace holding one folder agent packaged in `a/src`.
  private func open() {
    model.openTestMacrospace(
      root.path, microspaces: [microspace.path],
      conversations: [
        microspace.path: [
          Conversation(
            id: Self.stamp, lastActive: .now, lock: .free, workdir: ".", home: ".", package: "src/x.agent")
        ]
      ])
    model.useDiskLevels()
  }

  private var microspaceID: MicroSpace.ID { MicroSpace(url: microspace).id }

  private func agent() throws -> Session {
    try #require(model.store.sessions(in: microspaceID).first { $0.kind == .microAgent })
  }

  private func agentRow() throws -> AppModel.SidebarItem {
    AppModel.SidebarItem(kind: .session(try agent().id), depth: 1, id: "agent")
  }

  private func fileRow(_ url: URL, key: String) -> AppModel.SidebarItem {
    let file = AppModel.SidebarFile(key: key, name: url.lastPathComponent, url: url, opens: true)
    return AppModel.SidebarItem(kind: .file(file), depth: 1, id: AnyHashable(key))
  }

  /// The old tree's row for `key`, once the files' levels have landed.
  private func treeRow(_ key: String) async throws -> AppModel.SidebarItem {
    model.setAgentFilter(.allFiles)
    for _ in 0..<300 where !model.sidebarItems.contains(where: { $0.id == AnyHashable(key) }) {
      try? await Task.sleep(for: .milliseconds(10))
    }
    return try #require(model.sidebarItems.first { $0.id == AnyHashable(key) })
  }

  private func microspaceRow() throws -> AppModel.SidebarItem {
    try #require(
      model.sidebarItems.first {
        if case .microspace = $0.kind { return true } else { return false }
      })
  }

  /// The agent working on a turn: started, then waiting on the AI.
  private func setWorking() throws {
    let id = try agent().id
    model.store.markStarting(id)
    model.store.recordAgentStatus(id, .waitingOnAI)
  }

  private func written(_ item: AppModel.SidebarItem) throws -> (ListDragItem?, URL?) {
    let pasteboard = try #require(model.dragPasteboardItem(of: item))
    let url = pasteboard.string(forType: .fileURL).flatMap(URL.init(string:))
    return (ListDragItem(pasteboard), url)
  }

  // MARK: What a row writes

  @Test func anAgentRowCarriesItsItemAndItsPackage() throws {
    open()
    let (carried, url) = try written(try agentRow())
    let key = try #require(model.layoutKey(of: try agent().id)?.item)
    #expect(carried?.item == key)
    #expect(carried?.macrospace.hasSuffix("/ms") == true)
    #expect(url?.standardizedFileURL.path == microspace.appendingPathComponent("src/x.agent").path)
  }

  @Test func anAbsolutePackagePathIsTakenAsItIs() throws {
    model.openTestMacrospace(
      root.path, microspaces: [microspace.path],
      conversations: [
        microspace.path: [
          Conversation(
            id: Self.stamp, lastActive: .now, lock: .free, workdir: ".", home: ".",
            package: "/elsewhere/x.agent")
        ]
      ])
    #expect(model.packageURL(of: try agent())?.path == "/elsewhere/x.agent")
  }

  @Test func aFileRowCarriesItsViewerKeyAndItsFile() throws {
    open()
    let readme = microspace.appendingPathComponent("README.md")
    let (carried, url) = try written(fileRow(readme, key: "a/README.md"))
    #expect(carried?.item == .viewer(microspace: microspaceID, path: "README.md"))
    #expect(url?.standardizedFileURL.path == readme.standardizedFileURL.path)
  }

  @Test func aFolderRowCarriesItsFolderAlone() async throws {
    open()
    let (carried, url) = try written(try await treeRow("a/src"))
    #expect(carried != nil, "the macrospace, for a drop to check")
    #expect(carried?.item == nil)
    #expect(url?.standardizedFileURL.path == microspace.appendingPathComponent("src").path)
  }

  @Test func theMacromailRowCarriesItsKeyAndNoFile() throws {
    open()
    let row = AppModel.SidebarItem(kind: .macromail, depth: 0, id: AnyHashable("mail"))
    let (carried, url) = try written(row)
    #expect(carried?.item == .macromail)
    #expect(url == nil)
  }

  // MARK: Operations

  @Test func insideTheAppADragOffersCopyAndMove() throws {
    open()
    try setWorking()
    #expect(model.dragOperations(of: [try agentRow()], outside: false) == [.copy, .move])
  }

  @Test func anIdleAgentDragsOutAsTheFindersWould() throws {
    open()
    let operations = model.dragOperations(of: [try agentRow()], outside: true)
    #expect(operations.isSuperset(of: [.copy, .move, .generic]))
    #expect(model.dragBlockers(of: try agentRow()).isEmpty)
  }

  @Test func aWorkingAgentDragsOutAsNothingAndSaysWhy() throws {
    open()
    try setWorking()
    let row = try agentRow()
    #expect(model.dragOperations(of: [row], outside: true).isEmpty)
    let blocker = try #require(model.dragBlockers(of: row).first)
    #expect(blocker.reason == .working)
    #expect(blocker.text.hasSuffix("is working. It can move when its turn ends."))
  }

  @Test func aFolderHoldingAWorkingAgentsPackageIsHeldBack() async throws {
    open()
    try setWorking()
    let folder = try await treeRow("a/src")
    #expect(model.dragBlockers(of: folder).map(\.reason) == [.working])
    #expect(model.dragOperations(of: [folder], outside: true).isEmpty)
    let readme = fileRow(microspace.appendingPathComponent("README.md"), key: "a/README.md")
    #expect(model.dragBlockers(of: readme).isEmpty, "a file beside it isn't")
  }

  @Test func aMicrospaceRowIsHeldBackByAnyOfItsWorkingAgents() async throws {
    open()
    _ = try await treeRow("a/src")
    let row = try microspaceRow()
    #expect(model.dragBlockers(of: row).isEmpty)
    try setWorking()
    #expect(model.dragBlockers(of: row).map(\.reason) == [.working])
  }

  /// H1: a microspace never moves out of the macrospace; a folder holding one is in
  /// `ListDropTests`.
  @Test func aMicrospaceRowDragsOutAsACopyOnly() async throws {
    open()
    _ = try await treeRow("a/src")
    let row = try microspaceRow()
    #expect(model.dragOperations(of: [row], outside: true) == .copy)
    let readme = fileRow(microspace.appendingPathComponent("README.md"), key: "a/README.md")
    #expect(model.dragOperations(of: [readme, row], outside: true) == .copy, "with any other row")
    #expect(model.dragOperations(of: [row], outside: false) == [.copy, .move], "inside, the targets decide")
  }

  @Test func aFileRowOffersTheBinOutsideAndAnAgentRowDoesNot() throws {
    open()
    let readme = fileRow(microspace.appendingPathComponent("README.md"), key: "a/README.md")
    #expect(model.dragOperations(of: [readme], outside: true).contains(.delete))
    #expect(!model.dragOperations(of: [try agentRow()], outside: true).contains(.delete))
    #expect(
      !model.dragOperations(of: [readme, try agentRow()], outside: true).contains(.delete),
      "only when every row can go to the Bin")
  }

  /// 103935: the agent that holds a file back is the live one attached to it.
  @Test func aFileRowIsHeldBackByItsAttachedWorkingAgent() throws {
    open()
    let handle = HarnessFileSession(
      harness: WindowHarness(root: microspace) { _, deliver in WindowHarnessTests.FakeConnection(deliver: deliver) },
      kind: "viewer", location: microspace.path, path: "README.md", payload: "{}", attachingTo: nil)
    let viewer = ViewerSession(
      microspaceID: microspaceID, path: "README.md", rootURL: microspace, handle: handle)
    model.viewers.append(viewer)
    let readme = fileRow(microspace.appendingPathComponent("README.md"), key: "a/README.md")
    #expect(model.dragBlockers(of: readme).isEmpty, "no agent attached")
    let agent = try #require(model.store.addSession(to: microspaceID, selecting: false))
    model.store.recordAttachedFile(agent.id, path: "README.md")
    model.store.recordAgentStatus(agent.id, .waitingOnAI)
    let name = try #require(model.store.session(agent.id)).title
    #expect(model.dragBlockers(of: readme) == [DragBlocker(name: name, reason: .working)])
    #expect(model.dragOperations(of: [readme], outside: true).isEmpty)
    model.store.recordAgentStatus(agent.id, .restarting)
    #expect(model.dragBlockers(of: readme).map(\.reason) == [.working], "the hub restarting it")
  }

  @Test func noRowsOfferNothingOutside() {
    open()
    #expect(model.dragOperations(of: [], outside: true).isEmpty)
  }

  // MARK: Blockers

  @Test func theStatesThatHoldADragBack() {
    let cases: [(AgentStatus, DragBlocker.Reason?)] = [
      (.waitingOnAI, .working), (.compacting, .working), (.stopsAfterTurn, .working),
      (.waitingOnWorker, .working), (.starting, .working), (.restarting, .working),
      (.exiting, .working), (.needsApproval, .approval), (.hasQuestion, .question),
      (.activeElsewhere, .elsewhere), (.unknown, .unknown),
      (.idle, nil), (.asleep, nil), (.pausedByPacer, nil), (.inactive, nil), (.stopped, nil),
      (.pausedForCredit, nil), (.pausedTillReset, nil), (.failed, nil),
    ]
    for (status, reason) in cases {
      #expect(DragBlocker.reason(status) == reason, "\(status)")
    }
  }

  @Test func theWordsForEachReason() {
    #expect(DragBlocker(name: "x", reason: .working).text == "\u{201C}x\u{201D} is working. It can move when its turn ends.")
    #expect(DragBlocker(name: "x", reason: .approval).text.contains("is waiting on an approval."))
    #expect(DragBlocker(name: "x", reason: .question).text.contains("is waiting on an answer."))
    #expect(DragBlocker(name: "x", reason: .elsewhere).text.contains("is open elsewhere."))
    #expect(DragBlocker(name: "x", reason: .unknown).text.contains("in a state this version doesn't know"))
  }

  @Test func theItemRoundTripsThroughThePasteboard() throws {
    let item = ListDragItem(macrospace: "/m", item: .pacer)
    let pasteboard = NSPasteboardItem()
    pasteboard.setData(try JSONEncoder().encode(item), forType: ListDragItem.type)
    #expect(ListDragItem(pasteboard) == item)
    #expect(ListDragItem(NSPasteboardItem()) == nil)
  }
}
