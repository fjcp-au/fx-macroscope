import Foundation
import MacroHarness
import MacsTestSupport
import Testing

@testable import fx_macroscope
import MacsModel

/// New Microspace… (fx-macroharness 1.6.0's `make-microspace`): which folders the sheet
/// takes, the request and its outcomes, and the sheet's flow, over a fake harness.
@MainActor
struct MakeMicrospaceTests {
  typealias FakeConnection = WindowHarnessTests.FakeConnection

  let scratch: ScratchDir
  private let made = Made()
  final class Made { var value: [FakeConnection] = [] }

  init() throws { scratch = try ScratchDir() }

  private func settle() async {
    await settleMainQueue()
  }

  private var root: URL { scratch.url.standardizedFileURL }

  /// A macrospace tree: `code/app` (a microspace), `code/app/sub`, `docs/notes` and
  /// `plain`, `node_modules/x` (excluded) and `linked` (a symlink to `plain`).
  private func tree() throws {
    try scratch.dir("code/app/.microspace")
    try scratch.dir("code/app/sub")
    try scratch.dir("docs/notes")
    try scratch.dir("plain")
    try scratch.dir("node_modules/x")
    try scratch.file("a-file")
    try FileManager.default.createSymbolicLink(
      at: root.appendingPathComponent("linked"), withDestinationURL: root.appendingPathComponent("plain"))
  }

  private func folder(_ path: String) -> URL { root.appendingPathComponent(path) }

  /// A window on the scratch tree over a fake harness; `walked` is its walk.
  private func model(walked: Walked) async throws -> (AppModel, FakeConnection) {
    try tree()
    let model = AppModel(factory: FakeSessionPaneFactory(), validate: { .success($0) })
    let made = self.made
    model.makeHarness = { root in
      WindowHarness(root: root) { _, deliver in
        let connection = FakeConnection(deliver: deliver)
        made.value.append(connection)
        return connection
      }
    }
    model.openTestMacrospace(root.path, microspaces: walked.paths)
    model.walk = { _ in walked.paths.map { URL(fileURLWithPath: $0) } }
    try #require(model.windowHarness).start()
    let c = try #require(made.value.last)
    c.feed(
      #"{"type":"hello","protocol":1,"version":"1.6.0","kinds":["agent","mover","terminal"],"root":"\#(root.path)","client":1}"#
    )
    await settle()
    return (model, c)
  }

  final class Walked { var paths: [String] = [] }

  @Test func theSheetIsPrefilledAndAMadeFolderIsWalkedAndSelected() async throws {
    let walked = Walked()
    walked.paths = [root.appendingPathComponent("code/app").path]
    let (model, c) = try await model(walked: walked)
    let plain = folder("Plain Docs")
    try FileManager.default.createDirectory(at: plain, withIntermediateDirectories: true)
    #expect(model.canMakeMicrospaces)
    model.beginMakingMicrospace(at: plain)
    #expect(model.microspaceMaking?.address == "plaindocs", "the harness's default")
    model.microspaceMaking?.address = "docs2"
    model.makeMicrospace()
    await settle()
    #expect(model.microspaceMaking?.isMaking == true)
    let request = try #require(c.requests.last)
    #expect(request["type"] as? String == "make-microspace")
    #expect(request["location"] as? String == "Plain Docs")
    #expect(request["address"] as? String == "docs2")

    walked.paths.append(plain.path)
    let req = try #require(c.lastReq(of: "make-microspace"))
    c.feed(#"{"type":"microspace-made","req":"\#(req)","location":"Plain Docs","address":"docs2"}"#)
    await settle()
    #expect(model.microspaceMaking == nil, "made: the sheet closes")
    let id = MicroSpace(url: plain).id
    #expect(model.store.microspace(id) != nil, "walked again")
    #expect(model.macroWindow.selectedTreeKey == "Plain Docs", "its row selected")
  }

  @Test func aRefusalIsShownAsItIsAndCanBeTriedAgain() async throws {
    let (model, c) = try await model(walked: Walked())
    model.beginMakingMicrospace(at: folder("plain"))
    model.makeMicrospace()
    await settle()
    let req = try #require(c.lastReq(of: "make-microspace"))
    #expect(c.requests.last?["address"] as? String == "plain")
    c.feed(
      #"{"type":"error","req":"\#(req)","message":"the address plain is taken: by code/app"}"#)
    await settle()
    #expect(model.microspaceMaking?.refusal == "the address plain is taken: by code/app")
    #expect(model.microspaceMaking?.isMaking == false, "it can be tried again")
    model.microspaceMaking?.address = ""
    model.makeMicrospace()
    await settle()
    #expect(c.requests.last?["address"] == nil, "none typed: the harness's default")
    model.cancelMakingMicrospace()
    #expect(model.microspaceMaking == nil)
  }

  /// The picker takes any folder within the macrospace, the root included (the
  /// harness refuses the ones that can't be); one outside gets an alert, no sheet.
  @Test func onlyAFolderWithinTheMacrospaceOpensTheSheet() async throws {
    let (model, _) = try await model(walked: Walked())
    for path in ["code", "code/app", "code/app/sub", "docs/notes", "linked"] {
      model.beginMakingMicrospace(at: folder(path))
      #expect(model.microspaceMaking?.folder.path.hasPrefix(root.path) == true, "\(path)")
      model.cancelMakingMicrospace()
    }
    model.beginMakingMicrospace(at: root)
    #expect(model.microspaceMaking?.folder.path == root.path, "the root: the harness decides")
    model.cancelMakingMicrospace()
    #expect(model.alert == nil)

    model.beginMakingMicrospace(at: URL(fileURLWithPath: "/elsewhere/x"))
    #expect(model.microspaceMaking == nil, "outside")
    #expect(model.alert?.title == "Not in this macrospace")
  }

  @Test func anotherClientsMakeIsWalked() async throws {
    let walked = Walked()
    let (model, c) = try await model(walked: walked)
    #expect(model.store.microspaces.isEmpty)
    walked.paths = [folder("plain").path]
    c.feed(#"{"type":"microspaces-changed","items":[{"location":"plain","name":"plain"}]}"#)
    await settle()
    #expect(model.store.microspace(MicroSpace(url: folder("plain")).id) != nil)
  }

  @Test func noHarnessNoMake() throws {
    try tree()
    let model = AppModel(factory: FakeSessionPaneFactory(), validate: { .success($0) })
    model.openTestMacrospace(root.path, microspaces: [])
    #expect(!model.canMakeMicrospaces, "tests and swift run run no harness")
    model.beginMakingMicrospace(at: folder("plain"))
    #expect(model.microspaceMaking == nil)
  }
}
