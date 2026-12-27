import Foundation
import MacroHarness
import MacsSharedCore
import Testing

@testable import fx_macroscope
import MacsModel

/// Scratch microspaces (v1.106.0, fx-agents-arch's stream F): the scratch window's rows with
/// their titles and File › New Scratch Agent, with its refusals. The scratch macrospace is a macrospace of its own, in
/// the window whose root it is (19 Nov). Over the stand-in harness connection, with a
/// scratch folder of real folders under the repo's `tmp/`.
@MainActor
struct ScratchTests {
  typealias FakeConnection = WindowHarnessTests.FakeConnection

  let root = URL(fileURLWithPath: "/tmp/macs-scratch-root")
  let path = "/tmp/macs-scratch-root/ms"
  let scratch: URL
  private let made = Made()
  final class Made { var value: [FakeConnection] = [] }
  final class Listed { var value = false }

  init() throws {
    let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
      .deletingLastPathComponent().deletingLastPathComponent()
    scratch = repo.appendingPathComponent("tmp/scratch-tests-\(UUID().uuidString)")
    // Older first, so the natural order isn't the order made.
    try makeScratch("2026-11-14-tax-questions", conversations: [
      "2026-11-14-090000+1100-tax-questions", "2026-11-13-100834+1100-older",
    ])
    try makeScratch("2026-11-14-scratch-060509", conversations: ["2026-11-14-060509+1100"])
    try FileManager.default.createDirectory(
      at: scratch.appendingPathComponent("not-a-microspace"), withIntermediateDirectories: true)
  }

  private func makeScratch(_ name: String, conversations: [String]) throws {
    let convos = scratch.appendingPathComponent(name).appendingPathComponent(".microspace/convos")
    try FileManager.default.createDirectory(at: convos, withIntermediateDirectories: true)
    for conversation in conversations {
      try FileManager.default.createDirectory(
        at: convos.appendingPathComponent(conversation), withIntermediateDirectories: true)
    }
  }

  private func url(_ name: String) -> URL { scratch.appendingPathComponent(name) }
  private func id(_ name: String) -> MicroSpace.ID { MicroSpace(url: url(name)).id }

  private func settle() async {
    await settleMainQueue()
  }

  private static let hello =
    #"{"type":"hello","protocol":1,"version":"1.92.0","kinds":["agent"],"root":"/tmp/macs-scratch-root","client":1}"#

  /// A window over the stand-in harness: the scratch window (its macrospace the scratch
  /// folder, walked from the disk as the real walk is) unless `at` names another root,
  /// which lists `microspaces`. `conversations`: what's on disk, per microspace path.
  private func model(
    at otherRoot: String? = nil, microspaces: [String] = [],
    conversations: [String: [Conversation]] = [:]
  ) async throws -> (AppModel, FakeConnection) {
    let model = AppModel(
      factory: FakeSessionPaneFactory(), validate: { .success($0) }, notifier: FakeAttentionNotifier())
    let made = self.made
    model.makeHarness = { root in
      WindowHarness(root: root) { _, deliver in
        let connection = FakeConnection(deliver: deliver)
        made.value.append(connection)
        return connection
      }
    }
    model.scratchFolder = scratch
    if let otherRoot {
      model.openTestMacrospace(otherRoot, microspaces: microspaces)
    } else {
      model.openTestMacrospace(scratch.path, microspaces: [], conversations: conversations)
      model.walk = { [scratch] _ in
        let children =
          (try? FileManager.default.contentsOfDirectory(
            at: scratch, includingPropertiesForKeys: nil)) ?? []
        return children
          .filter {
            FileManager.default.fileExists(atPath: $0.appendingPathComponent(".microspace").path)
          }
          .sorted { $0.lastPathComponent < $1.lastPathComponent }
      }
    }
    try #require(model.windowHarness).start()
    let c = try #require(made.value.last)
    c.feed(Self.hello)
    await settle()
    model.refresh()
    return (model, c)
  }

  private func rows(_ model: AppModel) -> [String] {
    model.sidebarItems.compactMap { item in
      switch item.kind {
      case .folder(let node): "\(node.name)/"
      case .microspace(_, let node): "\(node.name)*"
      default: nil
      }
    }
  }

  private func request(_ c: FakeConnection, _ type: String) -> [String: Any]? {
    c.requests.last { $0["type"] as? String == type }
  }

  // MARK: The rows

  @Test func theScratchWindowListsTheScratchMicrospacesAlone() async throws {
    defer { try? FileManager.default.removeItem(at: scratch) }
    let (model, _) = try await model()
    #expect(model.isScratchWindow)
    #expect(Set(rows(model)) == ["2026-11-14-scratch-060509*", "2026-11-14-tax-questions*"], "no heading, no other macrospace's")
    #expect(!rows(model).contains { $0.contains("not-a-microspace") })
  }

  @Test func anotherWindowIsNotTheScratchWindowAndMarksNoRowScratch() async throws {
    defer { try? FileManager.default.removeItem(at: scratch) }
    let (model, _) = try await model(at: root.path, microspaces: [path])
    #expect(!model.isScratchWindow)
    #expect(!model.canMakeScratch)
    #expect(Set(rows(model)) == ["ms*"])
    #expect(model.store.microspace(MicroSpace(url: URL(fileURLWithPath: path)).id)?.isScratch == false)
  }

  @Test func anotherWindowTakesNoHarnessLocationInTheScratchMacrospace() async throws {
    defer { try? FileManager.default.removeItem(at: scratch) }
    let (other, _) = try await model(at: root.path, microspaces: [path])
    let (scratchWindow, _) = try await model()
    let harness = try #require(other.windowHarness)
    let place = ScratchSpace.standard(url("2026-11-14-scratch-060509"))
    // Its sessions, conversations, viewers and mail are found through this lookup: only
    // the scratch window lists the microspace.
    #expect(other.microspaceID(atHarnessLocation: place, in: harness) == nil)
    let scratchHarness = try #require(scratchWindow.windowHarness)
    #expect(scratchWindow.microspaceID(atHarnessLocation: place, in: scratchHarness) == id("2026-11-14-scratch-060509"))
  }

  /// Item 20261124120317: a scratch row named for its agent looked like an agent.
  @Test func aScratchRowShowsItsFolderNameNotItsAgentsName() async throws {
    defer { try? FileManager.default.removeItem(at: scratch) }
    try makeScratch("2026-11-15-scratch-171111", conversations: ["2026-11-15-171111+1100"])
    let (model, _) = try await model()
    func title(_ name: String) -> String? { model.store.microspace(id(name))?.title }
    #expect(title("2026-11-14-tax-questions") == "2026-11-14-tax-questions")
    #expect(title("2026-11-15-scratch-171111") == "2026-11-15-scratch-171111")
    #expect(model.store.microspace(id("2026-11-14-tax-questions"))?.isScratch == true)
    // The Files tree names its nodes as the rows are titled.
    #expect(
      Set(rows(model)) == [
        "2026-11-14-scratch-060509*", "2026-11-15-scratch-171111*", "2026-11-14-tax-questions*",
      ])
  }

  /// The human, 20 Nov (1.154.2): the scratch window's Agents tree listed every scratch
  /// microspace twice, the node named by its title never matching the folder's name on disk.
  @Test func aScratchWindowShowsEachScratchMicrospaceOnceUnderEveryFilterThatListsThem() async throws {
    defer { try? FileManager.default.removeItem(at: scratch) }
    // Its agent's name sorts first, its folder's name too: the rows go by the folder's name.
    try makeScratch("2026-11-13-zebra", conversations: ["2026-11-13-090000+1100-alpha"])
    let (model, _) = try await model()
    let names = ["2026-11-13-zebra", "2026-11-14-scratch-060509", "2026-11-14-tax-questions"]
    // All Agents and All Files list every microspace (034051).
    for tab in [AgentFilter.all, .allFiles] {
      model.setAgentFilter(tab)
      let ids = model.sidebarItems.compactMap { item -> MicroSpace.ID? in
        if case .microspace(let id, _) = item.kind { id } else { nil }
      }
      #expect(ids == names.map(id), "\(tab): one row per scratch microspace, in title order")
      #expect(
        rows(model).filter { $0.hasSuffix("*") } == names.map { "\($0)*" }, "\(tab)")
    }
  }

  /// Item 20261124120317: a scratch microspace with one agent keeps its own row (folder
  /// name, microspace symbol), its agent under it, never compacted into the agent's row.
  @Test func aScratchMicrospaceWithOneAgentIsNotCompactedIntoItsAgentsRow() async throws {
    defer { try? FileManager.default.removeItem(at: scratch) }
    let (model, _) = try await model()
    let name = "2026-11-14-scratch-060509"
    let session = try #require(model.newSession(in: id(name)))
    // The package puts the agent's row at the microspace's root (macs-1, 142506).
    model.store.recordPackageIn(session, folder: ".")
    let key = try #require(model.microspaceKey(id(name)))
    model.setExpanded(key, true)
    for tab in [AgentFilter.active, .all] {
      model.setAgentFilter(tab)
      #expect(rows(model).contains("\(name)*"), "\(tab): the microspace's own row")
      let items = model.sidebarItems
      let at = try #require(
        items.firstIndex { if case .session(session) = $0.kind { true } else { false } }, "\(tab)")
      #expect(at > 0 && items[at - 1].id == AnyHashable(key), "\(tab): its agent's row is under it")
    }
  }

  @Test func anOrdinaryMicrospaceKeepsItsOwnRowWhenTheAgentHasItsName() async throws {
    defer { try? FileManager.default.removeItem(at: scratch) }
    let (model, _) = try await model(at: root.path, microspaces: [path])
    let microspace = MicroSpace(url: URL(fileURLWithPath: path)).id
    let session = try #require(model.newSession(in: microspace))
    // The package puts the agent's row at the microspace's root (macs-1, 142506).
    model.store.recordPackageIn(session, folder: ".")
    let key = try #require(model.microspaceKey(microspace))
    model.setExpanded(key, true)
    model.store.renameSession(session, to: "ms")
    let items = model.sidebarItems
    let at = try #require(items.firstIndex { $0.id == AnyHashable(key) })
    guard case .microspace = items[at].kind else {
      Issue.record("the microspace's row is its own")
      return
    }
    // A row past the end is a failure to record, never an index trap that kills the run.
    try #require(items.indices.contains(at + 1), "its agent's row is listed after the microspace's")
    #expect(items[at + 1].id == AnyHashable(session), "its agent, ms too, on the next row")
  }

  @Test func aScratchLocationIsAbsolute() async throws {
    defer { try? FileManager.default.removeItem(at: scratch) }
    let (model, _) = try await model()
    let harness = try #require(model.windowHarness)
    let folder = url("2026-11-14-tax-questions")
    #expect(harness.location(of: folder) == ScratchSpace.standard(folder))
    #expect(harness.directory(ofLocation: ScratchSpace.standard(folder)).path == ScratchSpace.standard(folder))
    #expect(harness.location(of: URL(fileURLWithPath: path)) == nil, "outside the root")
  }

  // MARK: The shared scratch microspace (fx-macroharness 1.125.0)

  @Test func theSharedScratchRowIsScratchAndListedLast() async throws {
    defer { try? FileManager.default.removeItem(at: scratch) }
    try makeScratch("scratch", conversations: [
      "2026-11-22-100000+1100-notes", "2026-11-22-110000+1100-sums",
    ])
    let (model, _) = try await model()
    let shared = try #require(model.store.microspace(id("scratch")))
    #expect(shared.isScratch)
    #expect(shared.isSharedScratch)
    #expect(shared.title == "scratch", "not its newest agent's name")
    #expect(model.store.microspace(id("2026-11-14-tax-questions"))?.isSharedScratch == false)
    #expect(rows(model).last == "scratch*")
  }

  // MARK: Scratch notes (macs-6)

  /// The Notes row's rows: "Notes", then each note's title, in order.
  /// `items`, else the old tree's (`sidebarItems`).
  private func noteRows(_ model: AppModel, _ items: [AppModel.SidebarItem]? = nil) -> [String] {
    let items = items ?? model.sidebarItems
    guard let at = items.firstIndex(where: { if case .notes = $0.kind { true } else { false } })
    else { return [] }
    return items[at...].prefix { $0.depth >= 2 || $0.id == AnyHashable(AppModel.scratchNotesRowID) }
      .compactMap { item in
        switch item.kind {
        case .notes: "Notes"
        case .file(let file): file.title ?? file.name
        default: nil
        }
      }
  }

  /// The rows' `notes` folder rows: none, since it is the Notes row (macs-13: not from maha's
  /// levels either).
  private func notesFolders(_ items: [AppModel.SidebarItem]) -> Int {
    items.filter { item in
      if case .directory(let node) = item.kind { node.name == "notes" } else { false }
    }.count
  }

  @Test func theNotesRowListsTheNotesNewestFirstByTitleAndTheFolderIsNotAlsoShown() async throws {
    defer { try? FileManager.default.removeItem(at: scratch) }
    try makeScratch("scratch", conversations: [])
    let notes = url("scratch").appendingPathComponent("notes")
    try FileManager.default.createDirectory(at: notes, withIntermediateDirectories: true)
    try "## Shopping\nmilk\n".write(
      to: notes.appendingPathComponent("2026-11-27-104512+0800.md"), atomically: true, encoding: .utf8)
    try "".write(
      to: notes.appendingPathComponent("2026-11-27-110000+0800.md"), atomically: true, encoding: .utf8)
    let (model, _) = try await model()
    let newer = try #require(ScratchNotes.date(ofName: "2026-11-27-110000+0800.md"))
    let empty = ScratchNotes.timeTitle(newer)
    model.useDiskLevels()
    for tab in [AgentFilter.active, .all, .allFiles] {
      model.setAgentFilter(tab)
      #expect(noteRows(model) == ["Notes", empty, "Shopping"], "in \(tab)")
      #expect(notesFolders(model.sidebarItems) == 0, "in \(tab): no notes folder under the shared row")
    }
  }

  /// An agent maha places in the notes folder keeps the folder, and its row (review of
  /// 25dc9595): it is skipped only while nothing listed works there.
  @Test func anAgentInTheNotesFolderKeepsTheFolder() async throws {
    defer { try? FileManager.default.removeItem(at: scratch) }
    try makeScratch("scratch", conversations: [])
    let notes = url("scratch").appendingPathComponent("notes")
    try FileManager.default.createDirectory(at: notes, withIntermediateDirectories: true)
    try "".write(
      to: notes.appendingPathComponent("2026-11-27-110000+0800.md"), atomically: true, encoding: .utf8)
    let id = "2026-11-27-120000+0800-helper"
    let helper = Conversation(
      id: id, lastActive: .now, lock: .free, workdir: ".", home: ".",
      package: "notes/helper.agent")
    let (model, _) = try await model(
      conversations: [url("scratch").standardizedFileURL.path: [helper]])
    model.useDiskLevels()
    model.setAgentFilter(.all)
    #expect(notesFolders(model.sidebarItems) == 1, "the folder holds a listed agent")
    #expect(
      model.sidebarItems.contains { item in
        if case .session(let session) = item.kind {
          model.store.session(session)?.savedConversation == id
        } else {
          false
        }
      }, "the agent's row")
  }

  /// Selected (item 042437, review F2): a selected note shows under Notes, alone.
  @Test func selectedListsASelectedNoteUnderNotes() async throws {
    defer { try? FileManager.default.removeItem(at: scratch) }
    try makeScratch("scratch", conversations: [])
    let notes = url("scratch").appendingPathComponent("notes")
    try FileManager.default.createDirectory(at: notes, withIntermediateDirectories: true)
    try "## Shopping\nmilk\n".write(
      to: notes.appendingPathComponent("2026-11-27-104512+0800.md"), atomically: true, encoding: .utf8)
    try "".write(
      to: notes.appendingPathComponent("2026-11-27-110000+0800.md"), atomically: true, encoding: .utf8)
    let (model, _) = try await model()
    model.useDiskLevels()
    model.setAgentFilter(.allFiles)
    let shopping = try #require(
      model.listItems.first { item in
        if case .file(let file) = item.kind { file.title == "Shopping" } else { false }
      })
    model.selectTreeRow(try #require(shopping.id.base as? String))
    model.setAgentFilter(.selected)
    #expect(noteRows(model, model.listItems) == ["Notes", "Shopping"])
    #expect(notesFolders(model.listItems) == 0, "not the selected note's folder from the disk")
  }

  /// 084222 (macs-13 review): a note's agent is a child row under the note's row, and the
  /// note's chevron hides it, as a file's does.
  @Test func aNotesAgentIsAChildRowOfItsNote() async throws {
    defer { try? FileManager.default.removeItem(at: scratch) }
    try makeScratch("scratch", conversations: [])
    let notes = url("scratch").appendingPathComponent("notes")
    try FileManager.default.createDirectory(at: notes, withIntermediateDirectories: true)
    let name = "2026-11-27-104512+0800.md"
    try "## Shopping\nmilk\n".write(
      to: notes.appendingPathComponent(name), atomically: true, encoding: .utf8)
    let (model, _) = try await model()
    model.setAgentFilter(.allFiles)
    let shared = try #require(model.sharedScratchMicrospace)
    let stamp = "2026-11-27-104600+0800-shopping"
    model.fileConversations[shared.id] = [
      Conversation(id: stamp, lastActive: .now, lock: .free, about: .init(path: "notes/" + name))
    ]
    let items = model.sidebarItems
    let at = try #require(
      items.firstIndex { if case .file(let file) = $0.kind { file.name == name } else { false } })
    let note = items[at]
    #expect(note.agentFileKey == model.scratchNoteKey(name, in: shared.id))
    #expect(note.isExpanded, "open by default")
    #expect(at + 1 < items.count)
    guard at + 1 < items.count, case .fileAgent(let place) = items[at + 1].kind else {
      Issue.record("no agent row after the note's")
      return
    }
    #expect(items[at + 1].depth == note.depth + 1)
    #expect(place.conversation == stamp)
    model.setFileAgentExpanded(place.fileKey, false)
    #expect(
      !model.sidebarItems.contains { if case .fileAgent = $0.kind { true } else { false } },
      "the note's chevron closes its agent's row")
  }

  @Test func newScratchNoteOpensAFocusedEditorJoinedToTheMadeSession() async throws {
    defer { try? FileManager.default.removeItem(at: scratch) }
    try makeScratch("scratch", conversations: [])
    let notes = url("scratch").appendingPathComponent("notes")
    try FileManager.default.createDirectory(at: notes, withIntermediateDirectories: true)
    let file = notes.appendingPathComponent("2026-11-27-104512+0800.md")
    try "".write(to: file, atomically: true, encoding: .utf8)
    let (model, c) = try await model()
    #expect(model.canMakeScratch)
    model.newScratchNote()
    await settle()
    await settle()
    let asked = try #require(request(c, "scratch-note-new"))
    let location = ScratchSpace.standard(url("scratch"))
    c.feed(
      #"{"type":"scratch-note-made","req":"\#(asked["req"] as? String ?? "?")","path":"\#(location)/notes/2026-11-27-104512+0800.md","location":"\#(location)","id":"e7"}"#
    )
    await settle()
    let editor = try #require(model.viewers.first { $0.path == "notes/2026-11-27-104512+0800.md" })
    #expect(editor.kind == .editor)
    #expect(editor.microspaceID == id("scratch"))
    #expect(model.macroWindow.selectedViewerID == editor.id)
    #expect(editor.wantsTextFocus)
    // It joins the made editor session: no attach for the harness to refuse.
    #expect(!c.requests.contains { $0["type"] as? String == "attach" && $0["session"] as? String == "e7" })
    #expect(model.alert == nil)
    // Its own column, never the side panel (macs-30); its row's click reveals that
    // column rather than opening another.
    let item = Placed.editor(microspace: editor.microspaceID, path: editor.path)
    #expect(model.placements.places(of: item).count == 1)
    #expect(!model.viewers.contains { $0.path == editor.path && $0.kind == .viewer })
    model.clickViewerRow(editor.id)
    #expect(model.placements.places(of: item).count == 1)
  }

  /// 145555: the click that opens the scratch window makes the note before the window's
  /// list knows its microspace; the editor was dropped with no word. It opens once the list
  /// has it, and no agent row appears.
  @Test func aNoteMadeBeforeTheWindowListsItsMicrospaceStillOpensItsEditor() async throws {
    defer { try? FileManager.default.removeItem(at: scratch) }
    try makeScratch("scratch", conversations: [])
    let notes = url("scratch").appendingPathComponent("notes")
    try FileManager.default.createDirectory(at: notes, withIntermediateDirectories: true)
    let file = notes.appendingPathComponent("2026-11-27-104512+0800.md")
    try "".write(to: file, atomically: true, encoding: .utf8)
    let (model, c) = try await model()
    let real = model.walk
    let listed = Listed()
    model.walk = { folder in listed.value ? real(folder) : [] }
    model.refresh()
    #expect(model.sharedScratchMicrospace == nil)
    let saved = AppModel.scratchNoteRetry
    AppModel.scratchNoteRetry = (.milliseconds(20), 300)
    defer { AppModel.scratchNoteRetry = saved }
    model.newScratchNote()
    await settle()
    await settle()
    let asked = try #require(request(c, "scratch-note-new"))
    let location = ScratchSpace.standard(url("scratch"))
    c.feed(
      #"{"type":"scratch-note-made","req":"\#(asked["req"] as? String ?? "?")","path":"\#(location)/notes/2026-11-27-104512+0800.md","location":"\#(location)","id":"e7"}"#
    )
    await settle()
    #expect(model.viewers.isEmpty, "the list doesn't know the microspace yet")
    #expect(model.alert == nil)
    listed.value = true
    for _ in 0..<100 where model.viewers.isEmpty {
      try await Task.sleep(for: .milliseconds(20))
    }
    let editor = try #require(model.viewers.first { $0.path == "notes/2026-11-27-104512+0800.md" })
    #expect(editor.kind == .editor)
    #expect(model.macroWindow.selectedViewerID == editor.id)
    #expect(model.alert == nil)
    #expect(!model.store.microspaces.flatMap { model.store.sessions(in: $0.id) }.contains {
      $0.kind == .microAgent && $0.harnessRun?.session == "e7"
    })
  }

  /// 145555: the File item asks for a note, never for an agent.
  @Test func theNewScratchNoteActionSendsNoteNewNeverAgentNew() async throws {
    defer { try? FileManager.default.removeItem(at: scratch) }
    try makeScratch("scratch", conversations: [])
    let (model, c) = try await model()
    model.newScratchNote()
    await settle()
    await settle()
    #expect(request(c, "scratch-note-new") != nil)
    #expect(request(c, "scratch-new") == nil)
  }

  @Test func aRefusedScratchNoteAlertsWithTheHarnessWords() async throws {
    defer { try? FileManager.default.removeItem(at: scratch) }
    try makeScratch("scratch", conversations: [])
    let (model, c) = try await model()
    model.newScratchNote()
    await settle()
    await settle()
    let asked = try #require(request(c, "scratch-note-new"))
    c.feed(
      #"{"type":"scratch-refused","req":"\#(asked["req"] as? String ?? "?")","reason":"failed","message":"The notes folder can't be written"}"#
    )
    await settle()
    #expect(model.alert?.title == "Couldn't make a scratch note")
    #expect(model.alert?.message == "The notes folder can't be written")
    #expect(model.viewers.isEmpty)
  }

  @Test func withNoNotesThereIsNoNotesRow() async throws {
    defer { try? FileManager.default.removeItem(at: scratch) }
    try makeScratch("scratch", conversations: [])
    try FileManager.default.createDirectory(
      at: url("scratch").appendingPathComponent("notes"), withIntermediateDirectories: true)
    let (model, _) = try await model()
    #expect(noteRows(model).isEmpty, "an empty notes folder shows no Notes row")
  }

  @Test func aMadeAgentInTheSharedMicrospaceIsFoundByItsSessionNotAnotherLiveAgent() async throws {
    defer { try? FileManager.default.removeItem(at: scratch) }
    try makeScratch("scratch", conversations: [])
    let (model, c) = try await model()
    // An agent already running there: the made one must not be taken for it.
    let other = try #require(model.store.addSession(to: id("scratch"), kind: .microAgent, selecting: false))
    #expect(other.state.isLive)
    model.newScratchConversation(name: "sums")
    await settle()
    await settle()
    let asked = try #require(request(c, "scratch-new"))
    #expect(asked["name"] as? String == "sums")
    let location = ScratchSpace.standard(url("scratch"))
    c.feed(
      #"{"type":"scratch-made","req":"\#(asked["req"] as? String ?? "?")","location":"\#(location)","name":"scratch","session":"s9"}"#
    )
    await settle()
    let selected = try #require(model.store.selectedSession)
    #expect(selected.microspaceID == id("scratch"))
    #expect(selected.id != other.id, "a row of its own")
    #expect(model.store.sessions(in: id("scratch")).count == 2)
    let pane = try #require(model.pane(for: selected.id) as? FakeSessionPane)
    let channel = try #require(pane.agentChannel?() as? HarnessMicaChannel)
    #expect(channel.attachingTo == "s9")
  }

  @Test func aTakenNameIsRefusedWithTheHarnessMessage() async throws {
    defer { try? FileManager.default.removeItem(at: scratch) }
    let (model, c) = try await model()
    model.newScratchConversation(name: "sums")
    await settle()
    await settle()
    let asked = try #require(request(c, "scratch-new"))
    c.feed(
      #"{"type":"scratch-refused","req":"\#(asked["req"] as? String ?? "?")","reason":"exists","message":"a scratch agent is called sums already"}"#
    )
    await settle()
    #expect(model.alert?.message == "a scratch agent is called sums already")
  }

  // MARK: New Scratch Agent

  @Test func newScratchConversationSelectsTheMadeRow() async throws {
    defer { try? FileManager.default.removeItem(at: scratch) }
    let (model, c) = try await model()
    #expect(model.canMakeScratch)
    model.newScratchConversation()
    await settle()
    await settle()
    let asked = try #require(request(c, "scratch-new"))
    #expect(asked["name"] == nil)
    try makeScratch("2026-11-14-scratch-070000", conversations: [])
    let location = ScratchSpace.standard(url("2026-11-14-scratch-070000"))
    c.feed(
      #"{"type":"scratch-made","req":"\#(asked["req"] as? String ?? "?")","location":"\#(location)","name":"2026-11-14-scratch-070000","session":"s9"}"#
    )
    await settle()
    let selected = try #require(model.store.selectedSession)
    #expect(selected.microspaceID == id("2026-11-14-scratch-070000"))
    #expect(selected.kind == .microAgent)
    // Its pane joins the made agent rather than starting another.
    #expect(selected.harnessRun == nil, "taken by the pane")
    let pane = try #require(model.pane(for: selected.id) as? FakeSessionPane)
    let channel = try #require(pane.agentChannel?() as? HarnessMicaChannel)
    #expect(channel.attachingTo == "s9")
    #expect(model.alert == nil)
  }

  @Test func aMadeScratchConversationAnsweredByTheRelativeLocationSelectsTheMadeRow() async throws {
    defer { try? FileManager.default.removeItem(at: scratch) }
    let (model, c) = try await model()
    model.newScratchConversation()
    await settle()
    await settle()
    let asked = try #require(request(c, "scratch-new"))
    try makeScratch("2026-11-14-scratch-070000", conversations: [])
    // fx-macroharness 22baeac: a harness rooted at the scratch folder answers with the
    // folder's name, not the absolute path.
    c.feed(
      #"{"type":"scratch-made","req":"\#(asked["req"] as? String ?? "?")","location":"2026-11-14-scratch-070000","name":"2026-11-14-scratch-070000","session":"s9"}"#
    )
    await settle()
    let selected = try #require(model.store.selectedSession)
    #expect(selected.microspaceID == id("2026-11-14-scratch-070000"))
    #expect(selected.kind == .microAgent)
    let pane = try #require(model.pane(for: selected.id) as? FakeSessionPane)
    let channel = try #require(pane.agentChannel?() as? HarnessMicaChannel)
    #expect(channel.attachingTo == "s9")
    #expect(model.alert == nil)
  }

  @Test func aRelativeLocationNamesTheSameFolderAsTheAbsoluteOne() async throws {
    defer { try? FileManager.default.removeItem(at: scratch) }
    let (model, _) = try await model()
    let harness = try #require(model.windowHarness)
    let folder = url("2026-11-14-tax-questions")
    #expect(
      harness.directory(ofLocation: "2026-11-14-tax-questions").path
        == harness.directory(ofLocation: ScratchSpace.standard(folder)).path)
  }

  @Test func aRefusedScratchConversationAlerts() async throws {
    defer { try? FileManager.default.removeItem(at: scratch) }
    let (model, c) = try await model()
    model.newScratchConversation(name: "!!")
    await settle()
    await settle()
    let asked = try #require(request(c, "scratch-new"))
    #expect(asked["name"] as? String == "!!")
    c.feed(
      #"{"type":"scratch-refused","req":"\#(asked["req"] as? String ?? "?")","reason":"bad-name","message":"\"!!\" makes no folder name"}"#
    )
    await settle()
    #expect(model.alert?.title == "Couldn't start a scratch agent")
    #expect(model.alert?.message == "\"!!\" makes no folder name")
  }
}
