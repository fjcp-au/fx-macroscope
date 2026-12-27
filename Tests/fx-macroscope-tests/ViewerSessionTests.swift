import Foundation
import MacroHarness
import MacsSharedCore
import MicroProtocol
import Testing

@testable import fx_macroscope
import MacsModel

/// Viewer sessions in a window (fx-agents-arch's viewer sessions design, phase 1),
/// over a fake harness connection: starting one, its row in the tree at its file's
/// folder, the content arriving, an agent's viewer joining, and closing.
@MainActor
struct ViewerSessionTests {
  typealias FakeConnection = WindowHarnessTests.FakeConnection

  let root = URL(fileURLWithPath: "/tmp/macs-viewer-root")
  let path = "/tmp/macs-viewer-root/ms"
  private let made = Made()
  final class Made { var value: [FakeConnection] = [] }
  let factory = FakeSessionPaneFactory()
  let notifier = FakeAttentionNotifier()

  private var microspaceID: MicroSpace.ID { MicroSpace(url: URL(fileURLWithPath: path)).id }

  private func settle() async {
    await settleMainQueue()
  }

  /// Another window selects `viewer`, so that this window can select another row without
  /// closing it (103321: selecting another row closes the viewer left behind, unless an
  /// editor, a strip column or another window holds the file).
  private func keepOpen(_ viewer: ViewerSession, in model: AppModel) async {
    let other = model.addWindow()
    await settle()
    model.within(other) { model.selectViewer(viewer.id) }
  }

  private static func hello(_ kinds: String) -> String {
    #"{"type":"hello","protocol":1,"version":"0.9.0","kinds":[\#(kinds)],"root":"/tmp/macs-viewer-root","client":1}"#
  }

  /// A window over a harness that lists `kinds`, its microspace `ms` with no
  /// conversations.
  private func model(kinds: String = #""agent","mover","terminal","viewer""#) async throws -> (
    AppModel, FakeConnection
  ) {
    let model = AppModel(factory: factory, validate: { .success($0) }, notifier: notifier)
    let made = self.made
    model.makeHarness = { root in
      WindowHarness(root: root) { _, deliver in
        let connection = FakeConnection(deliver: deliver)
        made.value.append(connection)
        return connection
      }
    }
    model.openTestMacrospace(root.path, microspaces: [path])
    try #require(model.windowHarness).start()
    let c = try #require(made.value.last)
    c.feed(Self.hello(kinds))
    await settle()
    // The mail mover's start is out from the hello on, and no run is offered a pane while a
    // start is out (084757): its reply is taken first, as the harness's would be.
    if let req = c.requests.last(where: { $0["type"] as? String == "start" && $0["kind"] as? String == "mover" })?[
      "req"] as? String
    {
      c.feed(#"{"type":"started","req":"\#(req)","session":"m1","kind":"mover","location":"."}"#)
      await settle()
    }
    return (model, c)
  }

  /// The rows as `depth:label`: `items`, else the old tree's (`sidebarItems`).
  private func rows(_ model: AppModel, _ items: [AppModel.SidebarItem]? = nil) -> [String] {
    (items ?? model.sidebarItems).map { item in
      let label: String =
        switch item.kind {
        case .root: "root"
        case .macromail: "macromail"
        case .pacer: "pacer"
        case .audit: "audit"
        case .resuming: "resuming"
        case .favourites: "favourites"
        case .favourite(let favourite): "favourite:" + favourite.key
        case .mailNotMoved: "mail-not-moved"
        case .providers: "providers"
        case .location: "location"
        case .defaultProvider: "default-provider"
        case .services: "services"
        case .mcpServers: "mcp-servers"
        case .folder(let node): node.name + "/"
        case .microspace(_, let node): node.name + "*"
        case .directory(let node): node.name + "/"
        case .file(let file): "file:" + file.name
        case .orphan(let orphan): "orphan:" + orphan.name
        case .shell(let place): "shell:" + place.name
        case .notes: "notes"
        case .session: "session"
        case .viewer(let id): "view:" + (model.viewer(id)?.name ?? "?")
        case .fileAgent(let place): "agent:" + AppModel.fileAgentName(place)
        case .reminder: "reminder"
        case .process(let place): "process:" + place.name
        case .more(let count): "more \(count)"
        }
      return "\(item.depth):" + label
    }
  }

  private func starts(_ c: FakeConnection) -> [[String: Any]] {
    c.requests.filter { $0["type"] as? String == "start" && $0["kind"] as? String == "viewer" }
  }

  /// The harness's `started` for the latest viewer start.
  private func started(_ c: FakeConnection, _ session: String = "v1") async {
    let req = starts(c).last?["req"] as? String ?? "?"
    c.feed(
      #"{"type":"started","req":"\#(req)","session":"\#(session)","kind":"viewer","location":"ms"}"#
    )
    await settle()
  }

  private func event(_ c: FakeConnection, _ payload: String, session: String = "v1") async {
    c.feed(#"{"type":"event","session":"\#(session)","payload":\#(payload)}"#)
    await settle()
  }

  private func content(
    _ text: String, path: String, type: String, seq: Int = 1
  ) -> String {
    let data = Data(text.utf8)
    return
      #"{"type":"viewer-content","seq":\#(seq),"path":"\#(path)","media_type":"\#(type)","size":\#(data.count),"sha256":"00","modified":"2026-11-10T21:00:00+11:00","chunk":0,"chunks":1,"data":"\#(data.base64EncodedString())"}"#
  }

  /// The viewer frames sent up so far (the payloads of the `input` requests).
  private func inputs(_ c: FakeConnection) -> [[String: Any]] {
    c.requests.filter { $0["type"] as? String == "input" }.compactMap {
      $0["payload"] as? [String: Any]
    }
  }

  // MARK: Offered or not

  @Test func aHarnessWithoutTheKindOffersNoViewers() async throws {
    let (model, c) = try await model(kinds: #""agent","mover","terminal""#)
    #expect(!model.offersViewers)
    #expect(model.openViewer(path: "docs/plan.md", in: microspaceID) == nil)
    await settle()
    #expect(starts(c).isEmpty)
    #expect(model.viewers.isEmpty)
    #expect(!model.viewerLinks(in: microspaceID).offered())
  }

  @Test func aHarnessWithTheKindOffersThem() async throws {
    let (model, _) = try await model()
    #expect(model.offersViewers)
    #expect(model.viewerLinks(in: microspaceID).offered())
  }

  // MARK: Opening

  @Test func openingStartsAViewerSessionAndSelectsItsRow() async throws {
    let (model, c) = try await model()
    let viewer = try #require(model.openViewer(path: "docs/design/plan.md", in: microspaceID))
    await settle()
    let start = try #require(starts(c).last)
    #expect(start["location"] as? String == "ms")
    #expect((start["payload"] as? [String: Any])?["path"] as? String == "docs/design/plan.md")
    #expect(model.macroWindow.selectedViewerID == viewer.id)
    #expect(model.sidebarSelection == AnyHashable(viewer.id))
    #expect(viewer.name == "plan.md")
    #expect(viewer.folder == "docs/design")
    #expect(viewer.format == .markdown, "by its name, before any content")
    #expect(viewer.fileURL?.path == "/tmp/macs-viewer-root/ms/docs/design/plan.md")
    #expect(model.windowTitle.hasSuffix("\(AppModel.titleSeparator)plan.md"), "the title ends with the viewer's name (111915)")
  }

  @Test func theRowSitsAtItsFilesFolderWhichAppearsAndGoesWithIt() async throws {
    let (model, c) = try await model()
    #expect(rows(model) == ["0:root", "1:macromail", "1:pacer", "1:ms*"])
    let viewer = try #require(model.openViewer(path: "docs/design/plan.md", in: microspaceID))
    await settle()
    await started(c)
    #expect(
      rows(model) == [
        "0:root", "1:macromail", "1:pacer", "1:ms*", "2:docs/", "3:design/", "4:view:plan.md",
      ])

    // Another window holds plan.md, so opening README here doesn't close it (103321).
    await keepOpen(viewer, in: model)
    let top = try #require(model.openViewer(path: "README.md", in: microspaceID))
    await settle()
    await started(c, "v2")
    #expect(
      rows(model) == [
        "0:root", "1:macromail", "1:pacer", "1:ms*", "2:docs/", "3:design/", "4:view:plan.md",
        "2:view:README.md",
      ], "a file at the root sits under the microspace itself, after its folders")

    model.closeViewer(viewer.id)
    await settle()
    #expect(
      rows(model) == ["0:root", "1:macromail", "1:pacer", "1:ms*", "2:view:README.md"],
      "the folders went")
    model.closeViewer(top.id)
    await settle()
    #expect(rows(model) == ["0:root", "1:macromail", "1:pacer", "1:ms*"])
  }

  @Test func aViewerHasARowUnderItsMicrospaceInTheActiveView() async throws {
    let (model, c) = try await model()
    model.setAgentFilter(.active)
    #expect(!rows(model).contains("1:ms*"), "nothing live in it yet (034051)")
    model.openViewer(path: "a.pdf", in: microspaceID)
    await settle()
    await started(c)
    #expect(rows(model).contains("1:ms*") && rows(model).contains("2:view:a.pdf"))
  }

  @Test func allListsAViewerUnderItsFolders() async throws {
    let (model, c) = try await model()
    model.openViewer(path: "docs/design/plan.md", in: microspaceID)
    await settle()
    await started(c)
    model.setAgentFilter(.allFiles)
    #expect(rows(model).contains("4:view:plan.md"), "All Files lists it")
  }

  /// Selected (item 042437, review F2): a selected viewer shows under its folders, and
  /// another viewer doesn't.
  @Test func selectedListsASelectedViewerUnderItsFolders() async throws {
    let (model, c) = try await model()
    model.openViewer(path: "README.md", in: microspaceID)
    await settle()
    await started(c)
    let plan = try #require(model.openViewer(path: "docs/plan.md", in: microspaceID))
    await settle()
    await started(c, "v2")
    #expect(model.macroWindow.selectedViewerID == plan.id)
    model.setAgentFilter(.selected)
    #expect(rows(model, model.listItems) == ["0:root", "1:ms*", "2:docs/", "3:view:plan.md"])
  }

  @Test func openingAFileAlreadyOpenRevealsIt() async throws {
    let (model, c) = try await model()
    let first = try #require(model.openViewer(path: "docs/plan.md", in: microspaceID))
    await settle()
    await started(c)
    await keepOpen(first, in: model)
    model.selectMacromail()
    #expect(model.macroWindow.selectedViewerID == nil)
    let again = try #require(model.openViewer(path: "./docs//plan.md", in: microspaceID))
    await settle()
    #expect(again === first)
    #expect(starts(c).count == 1, "no second session")
    #expect(model.macroWindow.selectedViewerID == first.id)
  }

  @Test func selectingASessionOrMacromailLeavesTheViewer() async throws {
    let (model, c) = try await model()
    let viewer = try #require(model.openViewer(path: "a.png", in: microspaceID))
    await settle()
    await started(c)
    #expect(model.selectedViewer === viewer)
    await keepOpen(viewer, in: model)
    model.selectMacromail()
    #expect(model.selectedViewer == nil)
    model.selectViewer(viewer.id)
    #expect(model.selectedViewer === viewer)
    #expect(!model.macroWindow.isMacromailSelected)
  }

  @Test func revealingOpensCollapsedRowsAboveIt() async throws {
    let (model, c) = try await model()
    let viewer = try #require(model.openViewer(path: "docs/plan.md", in: microspaceID))
    await settle()
    await started(c)
    await keepOpen(viewer, in: model)
    model.selectMacromail()
    model.macroWindow.collapsedFolders = Set(model.treeKeys(down: microspaceID, workdir: "docs"))
    #expect(!rows(model).contains("3:view:plan.md"))
    let before = model.revealCount
    // Opening the open file again selects its row (the transcript line's click shows it
    // beside the transcript since 074108).
    _ = model.openViewer(path: "docs/plan.md", in: microspaceID)
    await settle()
    #expect(rows(model).contains("3:view:plan.md"))
    #expect(model.macroWindow.selectedViewerID == viewer.id)
    #expect(model.revealCount > before)
  }

  // MARK: Content

  @Test func theContentArrivesAndAChangeReplacesIt() async throws {
    let (model, c) = try await model()
    let viewer = try #require(model.openViewer(path: "notes.txt", in: microspaceID))
    await settle()
    await started(c)
    #expect(viewer.document.state == nil)
    await event(c, #"{"type":"viewer-state","state":"ok"}"#)
    await event(c, content("# Plan", path: "notes.txt", type: "text/markdown"))
    #expect(viewer.document.state == .ok)
    #expect(viewer.document.file?.seq == 1)
    #expect(viewer.format == .markdown, "by the content's media type, not the name")
    await event(c, content("# Plan B", path: "notes.txt", type: "text/markdown", seq: 2))
    #expect(viewer.document.file.map { String(decoding: $0.data, as: UTF8.self) } == "# Plan B")
  }

  @Test func aMissingFileGreysItsRowAndComesBack() async throws {
    let (model, c) = try await model()
    let viewer = try #require(model.openViewer(path: "a.md", in: microspaceID))
    await settle()
    await started(c)
    await event(c, #"{"type":"viewer-state","state":"ok"}"#)
    await event(c, content("x", path: "a.md", type: "text/markdown"))
    #expect(!viewer.isMissing)
    await event(
      c, #"{"type":"viewer-state","state":"missing","detail":{"message":"File removed"}}"#)
    #expect(viewer.isMissing)
    #expect(viewer.document.file == nil)
    #expect(model.viewer(viewer.id) != nil, "the row stays")
    await event(c, #"{"type":"viewer-state","state":"ok"}"#)
    await event(c, content("y", path: "a.md", type: "text/markdown", seq: 2))
    #expect(!viewer.isMissing)
  }

  @Test func theStarterAsksForTheContentOnlyWhenNoneComes() async throws {
    let (model, c) = try await model()
    let viewer = try #require(model.openViewer(path: "a.md", in: microspaceID))
    await settle()
    // Long enough that a busy run can't get there before the check below.
    try #require(viewer.handle as? HarnessViewer).refreshDelay = .milliseconds(500)
    await started(c)
    #expect(inputs(c).isEmpty, "the process sends the first reading unasked")
    for _ in 0..<100 where inputs(c).isEmpty {
      try await Task.sleep(for: .milliseconds(50))
      await settle()
    }
    let refresh = try #require(inputs(c).last)
    #expect(refresh["type"] as? String == "viewer-refresh")
    #expect((refresh["tag"] as? String)?.isEmpty == false, "tagged, so the answer is its own")
  }

  // MARK: An agent's viewer

  private static func viewerStarted(_ session: String, path: String, state: String = "ok") -> String
  {
    #"{"type":"session-started","session":"\#(session)","kind":"viewer","location":"ms","summary":{"path":"\#(path)","microspace":"ms","state":"\#(state)"}}"#
  }

  @Test func aViewerAnAgentOpenedGetsARowButNotTheSelection() async throws {
    let (model, c) = try await model()
    c.feed(Self.viewerStarted("v7", path: "docs/report.pdf"))
    await settle()
    let viewer = try #require(model.viewers.first)
    #expect(viewer.path == "docs/report.pdf")
    #expect(model.macroWindow.selectedViewerID == nil, "never selected")
    #expect(rows(model).contains("3:view:report.pdf"))
    let attach = try #require(c.requests.last { $0["type"] as? String == "attach" })
    #expect(attach["session"] as? String == "v7")

    // The harness keeps no copy: a late joiner asks, with a tag.
    c.feed(
      #"{"type":"attached","req":"\#(attach["req"] as! String)","session":"v7","kind":"viewer","location":"ms"}"#
    )
    await settle()
    let refresh = try #require(inputs(c).last)
    #expect(refresh["type"] as? String == "viewer-refresh")
    #expect((refresh["tag"] as? String)?.isEmpty == false)

    c.feed(
      #"{"type":"session-updated","session":"v7","summary":{"path":"docs/report.pdf","state":"ok"}}"#
    )
    await settle()
    #expect(model.viewers.count == 1, "attached once")
  }

  @Test func aListedViewerIsPlacedByItsSummarysMicrospace() async throws {
    // fx-macroharness 1.0.0: a viewer's location is its file's folder, and its
    // summary names the microspace its path is relative to.
    let (model, c) = try await model()
    c.feed(
      #"{"type":"session-started","session":"v8","kind":"viewer","location":"ms/docs/deep","summary":{"path":"docs/deep/report.pdf","microspace":"ms"}}"#
    )
    await settle()
    let viewer = try #require(model.viewers.first)
    #expect(viewer.microspaceID == microspaceID)
    #expect(viewer.path == "docs/deep/report.pdf")
    #expect(rows(model).contains("4:view:report.pdf"))
    let attach = try #require(c.requests.last { $0["type"] as? String == "attach" })
    #expect(attach["session"] as? String == "v8")
  }

  /// Since 074108 the line's click shows the file in a side slot beside the transcript;
  /// the agent's viewer keeps its row, unselected.
  @Test func theTranscriptsLineShowsTheAgentsFileBesideIt() async throws {
    let (model, c) = try await model()
    c.feed(Self.viewerStarted("v7", path: "docs/report.pdf"))
    await settle()
    let viewer = try #require(model.viewers.first)
    model.viewerLinks(in: microspaceID).reveal("docs/report.pdf")
    #expect(model.slot(showing: FilePlace(microspaceID: microspaceID, path: "docs/report.pdf")) != nil)
    #expect(model.macroWindow.selectedViewerID != viewer.id, "the selection stays")
    #expect(model.viewers.count == 1, "no second row")
  }

  @Test func theSummarysStateGreysARowBeforeItsContent() async throws {
    let (model, c) = try await model()
    c.feed(Self.viewerStarted("v7", path: "gone.md", state: "missing"))
    await settle()
    #expect(try #require(model.viewers.first).isMissing)
  }

  @Test func aViewerWithNoPathYetWaitsForOne() async throws {
    let (model, c) = try await model()
    c.feed(
      #"{"type":"session-started","session":"v8","kind":"viewer","location":"ms","summary":{}}"#)
    await settle()
    #expect(model.viewers.isEmpty)
    c.feed(
      #"{"type":"session-updated","session":"v8","summary":{"path":"a.svg","microspace":"ms","state":"ok"}}"#
    )
    await settle()
    #expect(model.viewers.map(\.path) == ["a.svg"])
  }

  // MARK: Closing and ending

  @Test func closingStopsTheSessionForEveryone() async throws {
    let (model, c) = try await model()
    let viewer = try #require(model.openViewer(path: "a.md", in: microspaceID))
    await settle()
    await started(c)
    model.closeViewer(viewer.id)
    await settle()
    // The close asks who watches it (macs-28): macs alone, so it stops.
    c.feed(
      #"{"type":"sessions","req":"\#(c.lastReq(of: "list") ?? "?")","sessions":[{"session":"v1","kind":"viewer","location":"ms","watchers":1,"summary":{"path":"a.md","microspace":"ms","state":"ok"}}]}"#
    )
    await settle()
    await settle()
    let stop = try #require(c.requests.last { $0["type"] as? String == "stop" })
    #expect(stop["session"] as? String == "v1")
    #expect(model.viewers.isEmpty)
    #expect(model.macroWindow.selectedViewerID == nil)
  }

  @Test func aViewerAnotherFrontEndClosedGoesHereToo() async throws {
    let (model, c) = try await model()
    let viewer = try #require(model.openViewer(path: "a.md", in: microspaceID))
    await settle()
    await started(c)
    c.feed(#"{"type":"session-ended","session":"v1","reason":"stopped","code":0}"#)
    await settle()
    #expect(model.viewer(viewer.id) == nil)
    #expect(model.macroWindow.selectedViewerID == nil)
    #expect(model.alert == nil)
  }

  @Test func aStartTheHarnessRefusesAlertsAndLeavesNoRow() async throws {
    let (model, c) = try await model()
    model.openViewer(path: "a.md", in: microspaceID)
    await settle()
    let req = try #require(starts(c).last?["req"] as? String)
    c.feed(#"{"type":"error","req":"\#(req)","message":"no microspace at ms"}"#)
    await settle()
    #expect(model.viewers.isEmpty)
    #expect(model.alert?.title.contains("a.md") == true)
    #expect(model.alert?.message.contains("no microspace at ms") == true)
  }

  @Test func theHarnessGoingTakesItsViewers() async throws {
    let (model, c) = try await model()
    model.openViewer(path: "a.md", in: microspaceID)
    await settle()
    await started(c)
    c.deliver(.exited(1))
    await settle()
    #expect(model.viewers.isEmpty)
    #expect(!model.offersViewers)
  }

  // MARK: Links and Open with Default App

  @Test func openInDefaultAppOpensTheFileItself() async throws {
    let (model, c) = try await model()
    var opened: [URL] = []
    model.openInDefaultApp = { opened.append($0) }
    let viewer = try #require(model.openViewer(path: "docs/a.pdf", in: microspaceID))
    await settle()
    await started(c)
    model.openViewerInDefaultApp(viewer.id)
    #expect(opened.map(\.path) == ["/tmp/macs-viewer-root/ms/docs/a.pdf"])
  }

  @Test func aWebLinkInADocumentGoesToTheDefaultBrowser() async throws {
    let (model, c) = try await model()
    var opened: [URL] = []
    model.openInDefaultApp = { opened.append($0) }
    let viewer = try #require(model.openViewer(path: "docs/a.md", in: microspaceID))
    await settle()
    await started(c)
    model.openViewerLink("https://example.com/x?y=1", from: viewer)
    await settle()
    #expect(opened.map(\.absoluteString) == ["https://example.com/x?y=1"])
    #expect(starts(c).count == 1)
    model.openViewerLink("javascript:alert(1)", from: viewer)
    await settle()
    #expect(opened.count == 1, "no other scheme goes anywhere")
    #expect(model.alert == nil)
  }

  @Test func aRelativeLinkOpensAnotherViewerOfAFileOnDisk() async throws {
    let folder = FileManager.default.temporaryDirectory
      .appendingPathComponent("macs-viewer-\(UUID().uuidString)").resolvingSymlinksInPath()
    let space = folder.appendingPathComponent("ms")
    try FileManager.default.createDirectory(
      at: space.appendingPathComponent("docs/img"), withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    try Data("a".utf8).write(to: space.appendingPathComponent("docs/a.md"))
    try Data("b".utf8).write(to: space.appendingPathComponent("docs/b c.md"))
    try Data("r".utf8).write(to: space.appendingPathComponent("README.md"))

    let model = AppModel(factory: factory, validate: { .success($0) }, notifier: notifier)
    let made = self.made
    model.makeHarness = { root in
      WindowHarness(root: root) { _, deliver in
        let connection = FakeConnection(deliver: deliver)
        made.value.append(connection)
        return connection
      }
    }
    model.openTestMacrospace(folder.path, microspaces: [space.path])
    try #require(model.windowHarness).start()
    let c = try #require(made.value.last)
    c.feed(Self.hello(#""agent","viewer""#))
    await settle()

    // A drop, or File › Open…: by the file's URL.
    #expect(model.canOpenViewer(of: space.appendingPathComponent("docs/a.md")))
    #expect(!model.canOpenViewer(of: space.appendingPathComponent("docs")), "not a folder")
    #expect(!model.canOpenViewer(of: folder.appendingPathComponent("outside.md")))
    #expect(model.openViewer(of: space.appendingPathComponent("docs/a.md")))
    await settle()
    let viewer = try #require(model.selectedViewer)
    #expect(viewer.path == "docs/a.md")

    model.openViewerLink("b%20c.md#part", from: viewer)
    await settle()
    #expect(model.selectedViewer?.path == "docs/b c.md")
    model.openViewerLink("../README.md", from: viewer)
    await settle()
    #expect(model.selectedViewer?.path == "README.md")
    #expect(starts(c).count == 3)
    #expect(model.alert == nil)

    model.openViewerLink("nowhere.md", from: viewer)
    await settle()
    #expect(model.alert?.title.contains("nowhere.md") == true)
    #expect(starts(c).count == 3)
  }

  // MARK: A panel with no live session (092143, 093429)

  private func attaches(_ c: FakeConnection) -> [[String: Any]] {
    c.requests.filter { $0["type"] as? String == "attach" }
  }

  @Test func aStaleRowGivesWayToTheRunningSession() async throws {
    let (model, c) = try await model()
    let viewer = try #require(model.openViewer(path: "a.md", in: microspaceID))
    await settle()
    await started(c)
    // Nothing feeds the row any more: its handle is closed, the row still there.
    viewer.handle.onEnded = nil
    viewer.handle.close()
    c.feed(Self.viewerStarted("v9", path: "a.md"))
    await settle()
    #expect(model.viewers.count == 1)
    let row = try #require(model.viewers.first)
    #expect(row !== viewer, "the stale row was replaced")
    #expect(row.handle.attachingTo == "v9")
    #expect(attaches(c).last?["session"] as? String == "v9")
  }

  @Test func aStartingRowIsNotReplaced() async throws {
    let (model, c) = try await model()
    let viewer = try #require(model.openViewer(path: "a.md", in: microspaceID))
    await settle()
    c.feed(Self.viewerStarted("v9", path: "a.md"))
    await settle()
    #expect(model.viewers.first === viewer)
    #expect(model.viewers.count == 1)
    #expect(attaches(c).isEmpty)
  }

  @Test func aStaleRowWithNothingToJoinOpensItselfAndShowsNotLive() async throws {
    let (model, c) = try await model()
    let viewer = try #require(model.openViewer(path: "a.md", in: microspaceID))
    await settle()
    await started(c)
    await event(c, content("old", path: "a.md", type: "text/markdown"))
    let before = starts(c).count
    let drawn = viewer.revision
    // Its session ended and nobody closed the panel.
    viewer.handle.onEnded = nil
    c.feed(#"{"type":"session-ended","session":"v1","reason":"exited","code":0}"#)
    await settle()
    #expect(model.viewers.first === viewer, "the row and its reading stay")
    #expect(starts(c).count == before + 1, "it opened a new session")
    #expect(viewer.notLiveSince != nil)
    await started(c, "v2")
    #expect(viewer.handle.session == "v2")
    #expect(viewer.notLiveSince == nil)
    #expect(viewer.document.file.map { String(decoding: $0.data, as: UTF8.self) } == "old")
    await event(c, content("new", path: "a.md", type: "text/markdown"), session: "v2")
    #expect(viewer.revision > drawn, "the new session's first reading is a new revision to draw")
    #expect(viewer.document.file.map { String(decoding: $0.data, as: UTF8.self) } == "new")
  }

  @Test func aStaleSlotIsEmptiedAndTheRunningSessionAdopted() async throws {
    let (model, c) = try await model()
    let place = FilePlace(microspaceID: microspaceID, path: "a.md")
    model.openSideViewer(place, at: 0, placing: true)
    await settle()
    await started(c)
    let side = try #require(model.macroWindow.panels.slots.first??.viewer)
    side.handle.onEnded = nil
    side.handle.close()
    c.feed(Self.viewerStarted("v9", path: "a.md"))
    await settle()
    #expect(model.macroWindow.panels.slots.first??.viewer == nil, "the stale slot is empty")
    let row = try #require(model.viewers.first)
    #expect(row.handle.attachingTo == "v9", "the running session is adopted")
  }

  @Test func closingOneOfTwoPanelsOfAFileLeavesTheOtherFed() async throws {
    let (model, c) = try await model()
    let first = try #require(model.openViewer(path: "a.md", in: microspaceID))
    await settle()
    await started(c)
    let harness = try #require(model.windowHarness)
    let microspace = try #require(model.store.microspace(microspaceID))
    let second = model.addViewer(
      harness.viewer(location: "ms", path: "a.md", attachingTo: "v1"), path: "a.md",
      in: microspace, alertsOnFailure: false)
    await settle()
    model.closeViewer(second.id)
    await settle()
    c.feed(
      #"{"type":"sessions","req":"\#(c.lastReq(of: "list") ?? "?")","sessions":[{"session":"v1","kind":"viewer","location":"ms","watchers":2,"summary":{"path":"a.md","microspace":"ms","state":"ok"}}]}"#
    )
    await settle()
    await event(c, content("after", path: "a.md", type: "text/markdown"))
    #expect(first.handle.session == "v1")
    #expect(first.notLiveSince == nil)
    #expect(first.document.file.map { String(decoding: $0.data, as: UTF8.self) } == "after")
  }
}
