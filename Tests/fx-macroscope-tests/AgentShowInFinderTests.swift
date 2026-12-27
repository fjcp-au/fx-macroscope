import Foundation
import MacsSharedCore
import MacsTestSupport
import MicroProtocol
import Testing

@testable import fx_macroscope
import MacsModel

/// Show in Finder on an agent's row (macs-40, 105507): its package folder, `<slug>.agent`,
/// selected in its parent, as for a file or folder; an old-store agent's home folder. A file
/// agent has no `.session` row (`AppModel.apply` keeps file conversations apart), so it isn't
/// here. The row's menu and File › Show in Finder both reach
/// `performSelection(.openInFinder, …)`, so these drive that. The sandbox can't make a
/// `*.agent` folder, so which folders exist is a stand-in (`directoryExists`); the
/// microspace's own folder is real, for the fallback.
@MainActor
struct AgentShowInFinderTests {
  let stamp = "2026-11-22-120000+1100"
  let factory = FakeSessionPaneFactory()
  let notifier = FakeAttentionNotifier()
  /// Removed when the test ends.
  let scratch: ScratchDir
  let root: URL
  let ms: URL

  init() throws {
    scratch = try ScratchDir()
    root = scratch.url
    ms = try scratch.dir("ms")
  }

  /// A model with one agent, `conversation`, in the microspace `ms`; `existing` are the
  /// folders under `ms` taken to be on disk; `shown` collects what Show in Finder selects.
  private func model(_ conversation: Conversation, existing: [String]) -> (AppModel, Shown) {
    let model = AppModel(factory: factory, validate: { .success($0) }, notifier: notifier)
    model.openTestMacrospace(root.path, microspaces: [ms.path], conversations: [ms.path: [conversation]])
    model.refreshConversations()
    let folders = Set(existing.map { ms.appendingPathComponent($0, isDirectory: true).standardizedFileURL.path })
    model.directoryExists = { folders.contains($0.standardizedFileURL.path) }
    let shown = Shown()
    model.showInFinder = { shown.urls.append($0) }
    return (model, shown)
  }

  final class Shown { var urls: [URL] = [] }

  private func showAgent(in model: AppModel) throws {
    let id = MicroSpace(url: ms).id
    let row = try #require(model.store.sessions(in: id).first { $0.conversationID != nil })
    #expect(model.canPerform(.openInFinder, on: .session(row.id)))
    _ = model.performSelection(.openInFinder, on: [.session(row.id)])
  }

  private func path(_ relative: String) -> String {
    ms.appendingPathComponent(relative, isDirectory: true).standardizedFileURL.path
  }

  @Test func anAgentShowsItsPackageNotTheMicrospace() throws {
    let (model, shown) = model(
      Conversation(id: "\(stamp)-helper", lastActive: .now, lock: .free, package: "helper.agent"),
      existing: ["helper.agent"])
    try showAgent(in: model)
    #expect(shown.urls.map(\.path) == [path("helper.agent")], "the package, selected in its folder")
  }

  @Test func anAgentInASubfolderShowsItsPackageThere() throws {
    let (model, shown) = model(
      Conversation(
        id: "\(stamp)-helper", lastActive: .now, lock: .free, home: "docs", package: "docs/helper.agent"),
      existing: ["docs", "docs/helper.agent"])
    try showAgent(in: model)
    #expect(shown.urls.map(\.path) == [path("docs/helper.agent")])
  }

  /// The harness may list a package by its absolute path (`AgentPackageOpen` takes both).
  @Test func anAbsolutePackagePathIsTakenAsItIs() throws {
    let (model, shown) = model(
      Conversation(id: "\(stamp)-helper", lastActive: .now, lock: .free, package: path("docs/helper.agent")),
      existing: ["docs/helper.agent"])
    try showAgent(in: model)
    #expect(shown.urls.map(\.path) == [path("docs/helper.agent")], "not <root>/<absolute path>")
  }

  @Test func anOldStoreAgentShowsItsHome() throws {
    let (model, shown) = model(
      Conversation(id: "\(stamp)-old", lastActive: .now, lock: .free, home: "sub"),
      existing: ["sub"])
    try showAgent(in: model)
    #expect(shown.urls.map(\.path) == [path("sub")])
  }

  @Test func aPackageNotOnDiskFallsBackToTheMicrospace() throws {
    let (model, shown) = model(
      Conversation(id: "\(stamp)-gone", lastActive: .now, lock: .free, package: "gone.agent"),
      existing: [])
    try showAgent(in: model)
    #expect(shown.urls.map(\.standardizedFileURL.path) == [ms.standardizedFileURL.path])
  }
}
