import Foundation
import MacsTestSupport
import Testing

@testable import fx_macroscope
import MacsModel

/// The open URL asks before it acts (205002; fx-agents-arch's
/// `2026-12-02-security-fixes-macs-url-and-links.md`, macs-1): any web page or app can send
/// `fx-macroscope://open`, so a folder in no window yet asks first and changes nothing
/// before Open, and a known one asks before the open makes an agent active.
@MainActor
struct URLOpenConfirmTests {
  let manager: WindowManager
  let factory = FakeSessionPaneFactory()
  let settings = MacroSpaceSettings(defaults: UserDefaults(suiteName: "url-open-\(UUID())")!)
  let scratch: ScratchDir
  let root: URL
  let asked = Asked()
  let onDisk = OnDisk()

  /// The questions asked, and the answer each gets.
  final class Asked {
    var questions: [URLOpenQuestion] = []
    var answer = false
  }

  /// The conversations each microspace has on disk, by its path.
  final class OnDisk {
    var conversations: [String: [Conversation]] = [:]
  }

  init() throws {
    scratch = try ScratchDir()
    try scratch.dir("ms/.macrospace")
    try Data("format = \"fx-macrospace-config\"\nversion = 2\n".utf8)
      .write(to: scratch.url.appendingPathComponent("ms/.macrospace/config.toml"))
    try scratch.dir("ms/a/.microspace")
    try scratch.dir("ms/b/.microspace")
    try scratch.dir("lone/.microspace")
    try scratch.dir("plain")
    root = scratch.url.appendingPathComponent("ms").standardizedFileURL.resolvingSymlinksInPath()
    let manager = WindowManager(notifier: nil, factory: factory, hosts: HostStore(fileURL: nil))
    manager.validate = { .success($0) }
    manager.settings = settings
    let onDisk = onDisk
    manager.spawn = { [weak manager] model, _ in
      model.navTreeSource = { FakeNavTree.tree(of: $0) }
      model.listConversations = {
        ConversationIndex.ordered(onDisk.conversations[$0.standardizedFileURL.path] ?? [])
      }
      manager?.register(model: model, window: nil)
    }
    // The human's real macrospace holds the scratch folder: only `ms` is one here.
    let ms = root
    manager.findMacroSpaceRoot = { path in
      let resolved = path.standardizedFileURL.resolvingSymlinksInPath().path
      return resolved == ms.path || resolved.hasPrefix(ms.path + "/") ? ms : nil
    }
    let asked = asked
    manager.confirmURLOpen = { question in
      asked.questions.append(question)
      return asked.answer
    }
    self.manager = manager
  }

  private func url(_ path: URL, conversation: String? = nil) -> URL {
    var text = "fx-macroscope://open?path=\(path.path)"
    if let conversation { text += "&conversation=\(conversation)" }
    return URL(string: text.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed)!)!
  }

  private var b: URL { root.appendingPathComponent("b") }
  private var lone: URL { scratch.url.appendingPathComponent("lone").resolvingSymlinksInPath() }
  private var plain: URL { scratch.url.appendingPathComponent("plain").resolvingSymlinksInPath() }

  // MARK: The decision

  @Test func theDecisionByTargetAndWindowState() {
    let folder = URL(fileURLWithPath: "/x")
    let targets: [OpenRequest.Target] = [
      .macrospace(root: folder), .loneMicroSpace(folder), .plainFolder(folder),
    ]
    for target in targets {
      #expect(URLOpenDecision.decide(target, isKnown: false, startsAgent: false) == .askToOpen)
      #expect(URLOpenDecision.decide(target, isKnown: false, startsAgent: true) == .askToOpen)
      #expect(URLOpenDecision.decide(target, isKnown: true, startsAgent: false) == .open)
      #expect(URLOpenDecision.decide(target, isKnown: true, startsAgent: true) == .askToStart)
    }
    #expect(URLOpenDecision.decide(.missing(folder), isKnown: false, startsAgent: false) == .alert)
    #expect(URLOpenDecision.decide(.holdsHome(folder), isKnown: false, startsAgent: false) == .alert)
  }

  // MARK: A folder in no window yet

  @Test func aNewMacrospaceAsksFirstAndCancelChangesNothing() {
    manager.handleURL(url(b))
    #expect(asked.questions == [.open(root)])
    #expect(manager.entries.isEmpty, "no window")
    #expect(factory.made.isEmpty, "no agent")
    #expect(settings.openRoots.isEmpty, "nothing saved")
  }

  @Test func aNewMacrospaceOpensOnOpen() throws {
    asked.answer = true
    manager.handleURL(url(b))
    #expect(asked.questions.count == 1)
    let model = try #require(manager.entries.first?.model)
    #expect(model.macrospace?.root.path == root.path)
    #expect(factory.made.count == 1, "its agent starts, as before")
  }

  @Test func aNewLoneMicrospaceAsksFirstAndCancelSavesNothing() {
    manager.handleURL(url(lone))
    #expect(asked.questions.map(\.title) == ["Open “lone” in FXMacroscope?"])
    #expect(manager.entries.isEmpty)
    #expect(factory.made.isEmpty)
    #expect(settings.anonymous.folders.isEmpty, "not added to the (no macrospace) window")
  }

  @Test func aNewPlainFolderAsksFirstAndCancelSavesNothing() {
    manager.handleURL(url(plain))
    #expect(asked.questions == [.open(plain)])
    #expect(manager.entries.isEmpty)
    #expect(settings.anonymous.folders.isEmpty)
  }

  @Test func theQuestionNamesThePathAndWhoAsked() {
    let question = URLOpenQuestion.open(plain)
    #expect(question.title == "Open “plain” in FXMacroscope?")
    #expect(question.message.hasPrefix(plain.path + "\n"))
    #expect(question.message.contains("A web page or another app asked to open it."))
    #expect(question.proceed == "Open")
  }

  // MARK: A known folder

  @Test func aKnownTargetWithAnActiveAgentOpensWithNoQuestion() throws {
    manager.openMacroSpace(at: root, path: b)
    #expect(factory.made.count == 1)
    manager.handleURL(url(b))
    #expect(asked.questions.isEmpty)
    #expect(factory.made.count == 1, "no second agent")
    let model = try #require(manager.entries.first?.model)
    #expect(model.store.selectedSession?.microspaceID == model.microspace(containing: b)?.id)
  }

  @Test func aKnownRootOpensWithNoQuestion() {
    manager.openMacroSpace(at: root)
    manager.handleURL(url(root))
    #expect(asked.questions.isEmpty)
    #expect(factory.made.isEmpty)
  }

  @Test func aKnownTargetAsksBeforeStartingAnAgentAndCancelStartsNone() {
    manager.openMacroSpace(at: root)
    manager.handleURL(url(b))
    #expect(asked.questions.map(\.title) == ["Start an agent in “b”?"])
    #expect(asked.questions.first?.proceed == "Start")
    #expect(factory.made.isEmpty, "no agent")
    #expect(manager.entries.count == 1)
  }

  @Test func aKnownTargetStartsItsAgentOnStart() {
    manager.openMacroSpace(at: root)
    asked.answer = true
    manager.handleURL(url(b))
    #expect(asked.questions.count == 1)
    #expect(factory.made.count == 1)
  }

  @Test func aKnownLoneMicrospaceWithAnActiveAgentOpensWithNoQuestion() {
    manager.openLoneMicroSpace(lone)
    #expect(factory.made.count == 1)
    manager.handleURL(url(lone))
    #expect(asked.questions.isEmpty)
    #expect(factory.made.count == 1)
  }

  @Test func aKnownLoneMicrospaceAsksBeforeStartingAnAgent() {
    manager.openAnonymousMacroSpace().addLoneMicroSpace(lone)
    #expect(factory.made.isEmpty)
    manager.handleURL(url(lone))
    #expect(asked.questions == [.start(in: lone)])
    #expect(factory.made.isEmpty, "no agent on Cancel")
    #expect(settings.anonymous.folders.count == 1, "it was there before")
  }

  // MARK: A microspace inside a known folder (review of 205002, F1)

  @Test func aMicrospaceInsideAKnownPlainFolderAsksToOpenIt() throws {
    manager.openPlainFolder(plain)
    let made = factory.made.count
    let before = settings.anonymous.folders
    try scratch.dir("plain/evil/.microspace")
    manager.handleURL(url(plain.appendingPathComponent("evil")))
    #expect(asked.questions.map(\.title) == ["Open “evil” in FXMacroscope?"])
    #expect(settings.anonymous.folders == before, "not added on Cancel")
    #expect(factory.made.count == made, "no agent")
  }

  @Test func aMicrospaceInsideAKnownLoneMicrospaceAsksToOpenIt() throws {
    manager.openLoneMicroSpace(lone)
    let made = factory.made.count
    let before = settings.anonymous.folders
    try scratch.dir("lone/evil/.microspace")
    manager.handleURL(url(lone.appendingPathComponent("evil")))
    #expect(asked.questions.map(\.title) == ["Open “evil” in FXMacroscope?"])
    #expect(settings.anonymous.folders == before, "not added on Cancel")
    #expect(factory.made.count == made, "no agent")
  }

  // MARK: A named conversation (review of 205002, F2)

  private let older = "2026-11-01-090000+1100-older"
  private let newer = "2026-11-05-090000+1100-newer"

  /// `b` with two conversations on disk, its newest resumed: `older` is inactive.
  private func openBWithNewerLive() throws -> AppModel {
    onDisk.conversations[b.path] = [
      Conversation(id: older, lastActive: Date(timeIntervalSince1970: 1), lock: .free),
      Conversation(id: newer, lastActive: Date(timeIntervalSince1970: 2), lock: .free),
    ]
    manager.openMacroSpace(at: root, path: b)
    #expect(factory.made.count == 1)
    return try #require(manager.entries.first?.model)
  }

  @Test func anInactiveConversationOfAKnownMicrospaceAsksBeforeStarting() throws {
    let model = try openBWithNewerLive()
    let space = try #require(model.microspace(containing: b))
    let row = try #require(model.conversationRow(named: "older", in: space.id))
    #expect(row.state == .inactive)
    manager.handleURL(url(b, conversation: "older"))
    #expect(asked.questions.map(\.title) == ["Start an agent in “b”?"])
    #expect(factory.made.count == 1, "Cancel starts nothing")
    #expect(model.store.session(row.id)?.state == .inactive)
  }

  @Test func aLiveConversationIsSelectedWithNoQuestion() throws {
    let model = try openBWithNewerLive()
    let space = try #require(model.microspace(containing: b))
    let row = try #require(model.conversationRow(named: "newer", in: space.id))
    #expect(row.state.isLive)
    manager.handleURL(url(b, conversation: "newer"))
    #expect(asked.questions.isEmpty)
    #expect(factory.made.count == 1)
    #expect(model.store.selectedSession?.id == row.id)
  }

  // MARK: One question at a time

  @Test func aURLWhileAQuestionIsUpIsDropped() {
    let manager = manager
    let asked = asked
    let other = url(plain)
    manager.confirmURLOpen = { question in
      asked.questions.append(question)
      manager.handleURL(other)
      return false
    }
    manager.handleURL(url(b))
    #expect(asked.questions == [.open(root)], "the second URL asked nothing")
    #expect(manager.entries.isEmpty)
  }

  @Test func theNextURLAsksOnceTheQuestionIsAnswered() {
    manager.handleURL(url(b))
    manager.handleURL(url(plain))
    #expect(asked.questions == [.open(root), .open(plain)])
  }
}
