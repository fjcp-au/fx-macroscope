import Foundation
import MacroHarness
import Testing

@testable import fx_macroscope
import MacsModel

/// The "(no macrospace)" window on an anonymous harness (fx-macroharness 0.14.0's
/// `--anonymous`; arch's open-without-macrospace, step 2): launched with its folders,
/// told of each that comes or goes, sessions and sharing through it, no mover.
@MainActor
struct AnonymousHarnessTests {
  typealias FakeConnection = WindowHarnessTests.FakeConnection

  let a = URL(fileURLWithPath: "/anon-harness-tests/a", isDirectory: true)
  let b = URL(fileURLWithPath: "/anon-harness-tests/b", isDirectory: true)
  private let made = Made()
  final class Made {
    var connections: [FakeConnection] = []
    var commands: [LaunchCommand] = []
  }
  let settings = MacroSpaceSettings(
    defaults: UserDefaults(suiteName: "anon-harness-tests-\(UUID())")!)

  private func harness(_ folders: [URL]) -> WindowHarness {
    let made = self.made
    return WindowHarness(anonymousFolders: folders) { command, deliver in
      let connection = FakeConnection(deliver: deliver)
      made.connections.append(connection)
      made.commands.append(command)
      return connection
    }
  }

  private func settle() async {
    await settleMainQueue()
  }

  /// Waits (up to two seconds) until the latest connection has written more than `seen`
  /// requests of `type`, and returns the last.
  private func request(_ type: String, seen: Int = 0) async throws -> [String: Any] {
    let deadline = Date.now.addingTimeInterval(2)
    while true {
      let found = made.connections.last?.requests.filter { $0["type"] as? String == type } ?? []
      if found.count > seen, let last = found.last { return last }
      guard Date.now < deadline else { throw TimedOut(type: type) }
      await settle()
    }
  }

  struct TimedOut: Error { let type: String }

  private func requests(_ type: String) -> [[String: Any]] {
    made.connections.last?.requests.filter { $0["type"] as? String == type } ?? []
  }

  // MARK: The harness

  @Test func itLaunchesAnonymousWithAFolderArgumentForEachFolder() throws {
    let command = LaunchCommand.anonymousMacroHarness(folders: [a, b], inheriting: [:])
    #expect(command.executable == "/bin/zsh")
    #expect(command.arguments.prefix(3) == ["-l", "-i", "-c"])
    #expect(command.arguments[3] == #"exec fx-macroharness --anonymous "$@""#)
    #expect(
      Array(command.arguments.dropFirst(4))
        == ["zsh", "--folder", a.path, "--folder", b.path], "the paths never in the script")

    let h = harness([a])
    try h.start()
    #expect(made.commands.first?.arguments.suffix(2) == ["--folder", a.path])
  }

  @Test func aLocationIsAListedFoldersPathAndNothingElse() {
    let h = harness([a])
    #expect(h.isAnonymous)
    #expect(h.root == nil)
    #expect(h.location(of: a) == a.path)
    #expect(h.location(of: b) == nil, "not listed")
    #expect(h.location(of: a.appendingPathComponent("sub")) == nil, "a folder, not inside one")
    #expect(h.directory(ofLocation: a.path).path == a.path)
  }

  @Test func foldersThatComeAndGoAreAddedAndRemovedWithoutARestart() async throws {
    let h = harness([a])
    h.setFolders([a, b])
    #expect(made.connections.isEmpty, "not running: its launch will list them")
    try h.start()
    #expect(made.commands.last?.arguments.suffix(4) == ["--folder", a.path, "--folder", b.path])
    h.setFolders([b])
    let removed = try await request("remove-folder")
    #expect(removed["location"] as? String == a.path)
    h.setFolders([b, a])
    let added = try await request("add-folder")
    #expect(added["path"] as? String == a.path)
    #expect(made.connections.count == 1, "one harness throughout")
  }

  @Test func aRefusedRemovalGoesAgainWhenASessionEnds() async throws {
    let h = harness([a, b])
    try h.start()
    let c = try #require(made.connections.last)
    h.setFolders([b])
    let first = try await request("remove-folder")
    c.feed(
      #"{"type":"error","req":"\#(first["req"] as! String)","message":"sessions run there: s1"}"#)
    await settle()
    c.feed(#"{"type":"session-ended","session":"s1","reason":"last-watcher-left","code":0}"#)
    let again = try await request("remove-folder", seen: 1)
    #expect(again["location"] as? String == a.path)
    // Once the harness lists it no longer, nothing more goes.
    c.feed(#"{"type":"error","req":"\#(again["req"] as! String)","message":"still"}"#)
    await settle()
    c.feed(#"{"type":"microspaces-changed","items":[{"location":"\#(b.path)","name":"b"}]}"#)
    await settle()
    c.feed(#"{"type":"session-ended","session":"s2","reason":"exited","code":0}"#)
    await settle()
    #expect(requests("remove-folder").count == 2)
  }

  // MARK: The window

  private func model() -> AppModel {
    let model = AppModel(factory: FakeSessionPaneFactory(), validate: { .success($0) })
    model.settings = settings
    model.isAnonymousFolder = { _ in true }
    model.listConversations = { _ in [] }
    model.makeAnonymousHarness = { folders in self.harness(folders) }
    model.makeHarness = { _ in
      Issue.record("no macrospace harness")
      return nil
    }
    return model
  }

  @Test func theWindowRunsOneAnonymousHarnessForItsFolders() async throws {
    settings.anonymous = AnonymousMacroSpace(folders: [a])
    let model = model()
    model.openAnonymous()
    let harness = try #require(model.windowHarness)
    #expect(harness.isAnonymous)
    #expect(harness.folders == [a])
    try harness.start()
    model.addLoneMicroSpace(b)
    let added = try await request("add-folder")
    #expect(added["path"] as? String == b.path)
    #expect(model.windowHarness === harness, "kept, not restarted")
  }

  @Test func aSessionStartsThroughItAtTheFoldersLocation() throws {
    settings.anonymous = AnonymousMacroSpace(folders: [a])
    let model = model()
    model.openAnonymous()
    let ms = MicroSpace(url: a)
    let session = Session(
      id: UUID(), microspaceID: ms.id, kind: .microAgent, ordinal: 1, createdAt: Date())
    let make = model.harnessChannel(for: session, in: ms, resume: .init(conversation: "dev"))
    let channel = try #require(make?() as? HarnessMicaChannel)
    #expect(channel.location == a.path)
  }

  @Test func removeFromWindowStopsItsSessionsThenUnlistsIt() async throws {
    settings.anonymous = AnonymousMacroSpace(folders: [a, b])
    let model = model()
    model.openAnonymous()
    try model.windowHarness?.start()
    model.removeFromWindow(MicroSpace(url: a).id) { _ in true }
    let removed = try await request("remove-folder")
    #expect(removed["location"] as? String == a.path)
    #expect(model.windowHarness?.folders == [b])
  }

  @Test func sharingKeepsItsPortAndFlagInTheSettings() async throws {
    settings.anonymous = AnonymousMacroSpace(folders: [a])
    let model = model()
    model.openAnonymous()
    model.shareThroughHarness(token: "tok")
    await settle()
    let share = try await request("share")
    #expect(share["port"] == nil, "none saved yet: the system picks")
    made.connections.last?.feed(
      #"{"type":"shared","req":"\#(share["req"] as! String)","port":8765}"#)
    let deadline = Date.now.addingTimeInterval(2)
    while !model.harnessSharing.isOn, Date.now < deadline { await settle() }
    #expect(model.harnessSharing == .on(port: 8765, token: "tok"))
    #expect(settings.anonymousSharePort == 8765)
    #expect(settings.anonymousShared)
    model.unshareThroughHarness()
    await settle()
    #expect(!settings.anonymousShared)
    #expect(settings.anonymousSharePort == 8765, "the port stays, for the next pairing")
  }

  @Test func withTheSettingOffItTakesTheDirectPath() {
    settings.anonymous = AnonymousMacroSpace(folders: [a])
    let model = model()
    model.makeAnonymousHarness = { _ in nil }
    model.openAnonymous()
    #expect(model.windowHarness == nil)
  }
}
