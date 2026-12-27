import AppKit
import Foundation
import Testing

@testable import fx_macroscope
import MacsModel

/// FXNanovisor's answers, as a test double: records each request, answers by "METHOD path".
final class FakeNanovisor: NanovisorHTTP, @unchecked Sendable {
  private let lock = NSLock()
  private var seen: [URLRequest] = []
  private var answers: [String: (Int, String)]
  let down: Bool

  init(answers: [String: (Int, String)] = [:], down: Bool = false) {
    self.answers = [
      "GET /v1/status": (200, "{}"), "POST /v1/app/restart": (202, #"{"ok":true}"#),
    ].merging(answers) { $1 }
    self.down = down
  }

  var requests: [URLRequest] { lock.withLock { seen } }
  func posts() -> [URLRequest] { requests.filter { $0.httpMethod == "POST" } }

  func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
    lock.withLock { seen.append(request) }
    if down { throw URLError(.cannotConnectToHost) }
    let key = "\(request.httpMethod ?? "GET") \(request.url?.path ?? "")"
    let (status, body) = lock.withLock { answers[key] } ?? (404, "{}")
    let response = HTTPURLResponse(
      url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!
    return (Data(body.utf8), response)
  }
}

/// Restart FXMacroscope (item 021610): the menu item, the client, the question and the wait.
extension ResumeQuitTests {
  private static func client(_ nano: FakeNanovisor, token: String? = "tok") -> NanovisorClient {
    NanovisorClient(token: token, http: nano)
  }

  private final class Notices { var words: [String] = [] }

  // MARK: The menu

  @Test func restartSitsDirectlyAboveQuitAndOnlyTheReleaseBundleEnablesIt() throws {
    let manager = WindowManager(
      notifier: nil, factory: FakeSessionPaneFactory(), hosts: HostStore(fileURL: nil))
    let release = RestartMenuOwner(manager: manager, bundleID: "au.fjcp.fx-macroscope1")
    let menu = MainMenu.appMenu(restart: release.item)
    let titles = menu.items.map(\.title)
    let quit = try #require(titles.firstIndex { $0.hasPrefix("Quit ") })
    #expect(titles[quit - 1].hasPrefix("Restart "))
    #expect(release.item.keyEquivalent == "")
    #expect(release.validateMenuItem(release.item))
    let development = RestartMenuOwner(manager: manager, bundleID: nil)
    #expect(!development.validateMenuItem(development.item))
  }

  // MARK: The client

  @Test func theClientPostsRestartWithTheBearerToken() async throws {
    let nano = FakeNanovisor()
    try await Self.client(nano).restart()
    let post = try #require(nano.posts().first)
    #expect(post.url?.absoluteString == "http://127.0.0.1:8765/v1/app/restart")
    #expect(post.value(forHTTPHeaderField: "Authorization") == "Bearer tok")
    #expect(post.httpBody == Data("{}".utf8))
  }

  @Test func theClientsFailuresEachHaveTheirOwnWords() async throws {
    await #expect(throws: NanovisorFailure.noToken) {
      try await Self.client(FakeNanovisor(), token: nil).checkRunning()
    }
    await #expect(throws: NanovisorFailure.notRunning) {
      try await Self.client(FakeNanovisor(down: true)).checkRunning()
    }
    await #expect(throws: NanovisorFailure.tokenRefused) {
      try await Self.client(FakeNanovisor(answers: ["GET /v1/status": (401, "{}")])).checkRunning()
    }
    let busy = FakeNanovisor(answers: [
      "POST /v1/app/restart": (409, #"{"error":"a restart is already under way"}"#)
    ])
    await #expect(throws: NanovisorFailure.refused("a restart is already under way")) {
      try await Self.client(busy).restart()
    }
    #expect(NanovisorFailure.notRunning.notice.contains("FXNanovisor isn't running"))
    #expect(NanovisorFailure.noToken.notice.contains("no token for this Mac"))
    #expect(NanovisorFailure.tokenRefused.notice.contains("turned down"))
    #expect(NanovisorFailure.refused("busy").notice.contains("busy"))
  }

  // MARK: The question and the wait

  @Test func restartAsksWithRestartWordsAndCancelSendsNothing() async throws {
    let manager = try await manager(agents: [
      Self.agent("s1", at: "microagent/alpha", state: "working")
    ])
    let nano = FakeNanovisor()
    var asked: [EndQuestion] = []
    await manager.restart(
      client: Self.client(nano), ask: { asked.append($0); return .cancel }, notify: { _ in })
    let question = try #require(asked.first)
    #expect(question.title == "Restart FXMacroscope?")
    #expect(question.buttons.map(\.title) == ["Restart Now", "Restart When Their Turns End", "Cancel"])
    #expect(nano.posts().isEmpty)
  }

  @Test func restartNowSendsOneRequest() async throws {
    let manager = try await manager(agents: [
      Self.agent("s1", at: "microagent/alpha", state: "working")
    ])
    let nano = FakeNanovisor()
    await manager.restart(client: Self.client(nano), ask: { _ in .now }, notify: { _ in })
    #expect(nano.posts().count == 1)
  }

  @Test func withNothingMidTurnRestartAsksNothingAndSends() async throws {
    let manager = try await manager(agents: [])
    let nano = FakeNanovisor()
    await manager.restart(
      client: Self.client(nano), ask: { _ in Issue.record("asked"); return .cancel },
      notify: { _ in })
    #expect(nano.posts().count == 1)
  }

  @Test func aSecondRestartDuringTheStatusCheckDoesNothing() async throws {
    let manager = try await manager(agents: [])
    let nano = FakeNanovisor()
    async let first: Void = manager.restart(client: Self.client(nano), notify: { _ in })
    async let second: Void = manager.restart(client: Self.client(nano), notify: { _ in })
    _ = await (first, second)
    #expect(nano.posts().count == 1)
    #expect(nano.requests.filter { $0.httpMethod == "GET" }.count == 1)
    #expect(!manager.restartInFlight)
  }

  @Test func whenTheirTurnsEndSendsOnlyWhenTheWaitEnds() async throws {
    let manager = try await manager(agents: [
      Self.agent("s1", at: "microagent/alpha", state: "working")
    ])
    let nano = FakeNanovisor()
    await manager.restart(
      client: Self.client(nano), ask: { _ in .whenTurnsEnd }, notify: { _ in })
    #expect(manager.quitWait?.then == .restart)
    #expect(nano.posts().isEmpty, "nothing until the wait ends")
    manager.quitWait?.endNow()
    for _ in 0..<50 where nano.posts().isEmpty { await settleMainQueue() }
    #expect(nano.posts().count == 1)
    #expect(manager.takeQuitAnswer() == nil, "a restart never answers the quit question")
  }

  @Test func aRefusedRestartLeavesTheNextQuitAsking() async throws {
    let manager = try await manager(agents: [
      Self.agent("s1", at: "microagent/alpha", state: "working")
    ])
    let nano = FakeNanovisor(answers: [
      "POST /v1/app/restart": (409, #"{"error":"a restart is already under way"}"#)
    ])
    let notices = Notices()
    await manager.restart(
      client: Self.client(nano), ask: { _ in .whenTurnsEnd }, notify: { notices.words.append($0) })
    manager.quitWait?.endNow()
    for _ in 0..<50 where notices.words.isEmpty { await settleMainQueue() }
    #expect(notices.words.first?.contains("a restart is already under way") == true)
    var asks = 0
    _ = manager.planQuit(source: .human) { _ in asks += 1; return .cancel }
    #expect(asks == 1, "the next ⌘Q still asks")
  }

  @Test func anotherAppsQuitDuringARestartWaitDropsItAndSendsNothing() async throws {
    let manager = try await manager(agents: [
      Self.agent("s1", at: "microagent/alpha", state: "working")
    ])
    let nano = FakeNanovisor()
    await manager.restart(
      client: Self.client(nano), ask: { _ in .whenTurnsEnd }, notify: { _ in })
    #expect(!manager.absorbQuit(source: .anotherApp), "the quit goes on")
    #expect(manager.quitWait == nil)
    await settleMainQueue()
    #expect(nano.posts().isEmpty)
    #expect(manager.planQuit(source: .anotherApp) == .goOn)
  }

  @Test func humansQuitDuringARestartWaitIsAbsorbed() async throws {
    let manager = try await manager(agents: [
      Self.agent("s1", at: "microagent/alpha", state: "working")
    ])
    await manager.restart(
      client: Self.client(FakeNanovisor()), ask: { _ in .whenTurnsEnd }, notify: { _ in })
    #expect(manager.absorbQuit(source: .human))
    #expect(manager.quitWait?.then == .restart, "the Restart stands")
    manager.quitWait?.cancel()
  }

  // MARK: FXNanovisor away, and each failure's notice

  @Test func withFXNanovisorAwayRestartShowsANoticeAsksNothingAndSendsNothing() async throws {
    let manager = try await manager(agents: [
      Self.agent("s1", at: "microagent/alpha", state: "working")
    ])
    let nano = FakeNanovisor(down: true)
    let notices = Notices()
    await manager.restart(
      client: Self.client(nano), ask: { _ in Issue.record("asked"); return .now },
      notify: { notices.words.append($0) })
    #expect(notices.words == [NanovisorFailure.notRunning.notice])
    #expect(nano.posts().isEmpty)
  }

  @Test func aMissingTokenAndARefusedTokenEachShowTheirOwnNotice() async throws {
    let manager = try await manager(agents: [])
    let notices = Notices()
    await manager.restart(
      client: Self.client(FakeNanovisor(), token: nil), ask: { _ in .now },
      notify: { notices.words.append($0) })
    await manager.restart(
      client: Self.client(FakeNanovisor(answers: ["GET /v1/status": (401, "{}")])),
      ask: { _ in .now }, notify: { notices.words.append($0) })
    #expect(notices.words == [NanovisorFailure.noToken.notice, NanovisorFailure.tokenRefused.notice])
  }

  // MARK: The wording

  @Test func aRestartWaitsMessageAndNowTitleSayRestart() {
    let wait = TurnsWait(.restart, names: ["maha", "nano"], look: { [] }, done: { _ in })
    let utc = TimeZone(identifier: "UTC")!
    #expect(
      wait.message(timeZone: utc)
        .hasPrefix("Restarting when maha and nano finish their turns. Restarts anyway at "))
    #expect(wait.nowTitle == "Restart Now")
  }
}
