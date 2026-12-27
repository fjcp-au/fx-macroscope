import Foundation
import MacroHarness
import MacsSharedCore
import Testing

@testable import fx_macroscope
import MacsModel

/// Starting a stopped agent lifts its stop (macs-10; fx-agents-arch's
/// `docs/2026-12-04-agent-start-stop-restore-design.md`): Start, Restart and Wake on an
/// agent another agent stopped warn first, naming the stopper and the time; the human's own
/// stop asks nothing; a confirmed request carries `lift_stop`, and other starts don't.
@MainActor
struct StopLiftTests {
  typealias FakeConnection = WindowHarnessTests.FakeConnection

  let root = URL(fileURLWithPath: "/tmp/macs-stop-lift-root")
  let path = "/tmp/macs-stop-lift-root/ms"
  let engineer = "2026-11-29-120000+1100-engineer"
  let leadarch = "2026-11-29-080000+1100-leadarch"
  private let made = Made()
  final class Made { var value: [FakeConnection] = [] }
  let factory = FakeSessionPaneFactory()
  let notifier = FakeAttentionNotifier()

  private var microspaceID: MicroSpace.ID { MicroSpace(url: URL(fileURLWithPath: path)).id }

  /// Sydney in summer, fixed, so the times read the same anywhere.
  private var calendar: Calendar {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(secondsFromGMT: 11 * 3600)!
    return calendar
  }

  /// `day` December 2026 at `hour`:`minute`, in `calendar`.
  private func date(_ day: Int, _ hour: Int, _ minute: Int) -> Date {
    calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!
  }

  private static let hello =
    #"{"type":"hello","protocol":1,"version":"1.1.0","kinds":["agent","mover","terminal","viewer","editor"],"root":"/tmp/macs-stop-lift-root","client":1,"features":["agent-stop"]}"#

  private func model() async throws -> AppModel {
    let model = AppModel(factory: factory, validate: { .success($0) }, notifier: notifier)
    let made = self.made
    model.makeHarness = { root in
      WindowHarness(root: root) { _, deliver in
        let connection = FakeConnection(deliver: deliver)
        made.value.append(connection)
        return connection
      }
    }
    model.openTestMacrospace(root.path, microspaces: [path], conversations: [path: []])
    model.readMailAddress = { _ in "code" }
    try #require(model.windowHarness).start()
    try #require(made.value.last).feed(Self.hello)
    await settleMainQueue()
    return model
  }

  /// An inactive agent on `conversation`, with `stop` on it when given.
  private func agent(
    _ model: AppModel, _ conversation: String, stop: AgentStop? = nil
  ) throws -> Session.ID {
    let id = try #require(
      model.store.addSession(to: microspaceID, conversation: conversation, selecting: false)?.id)
    model.store.markInactive(id)
    if let stop { model.store.recordStop(id, stop) }
    return id
  }

  private func stoppedBy(_ by: String, at: Date? = nil) -> AgentStop {
    AgentStop(state: .stopped, by: by, at: at)
  }

  /// The channel the session's pane would start with: what its `start` would carry.
  private func channel(_ model: AppModel, _ id: Session.ID) -> HarnessMicaChannel? {
    (model.pane(for: id) as? FakeSessionPane)?.agentChannel?() as? HarnessMicaChannel
  }

  private let never: @MainActor (StopLiftQuestion) -> Bool = { question in
    Issue.record("asked: \(question.title)")
    return false
  }

  // MARK: The warning

  @Test func anAgentsStopWarnsAndHumansDoesNot() async throws {
    let model = try await model()
    let humans = try agent(model, engineer, stop: stoppedBy("felix"))
    let none = try agent(model, "2026-11-29-130000+1100")
    let agents = try agent(model, "2026-11-29-140000+1100", stop: stoppedBy("code/2026-11-29-080000+1100"))
    #expect(model.stopLiftQuestion(.start, on: [.session(humans)]) == nil)
    #expect(model.stopLiftQuestion(.start, on: [.session(none)]) == nil)
    #expect(model.stopLiftQuestion(.start, on: [.session(agents)]) != nil)
    for verb in [StopLiftVerb.start, .restart, .wake] {
      #expect(model.stopLiftQuestion(verb, on: [.session(agents)])?.verb == verb)
    }
  }

  @Test func theWarningNamesTheStopperAndTheTime() async throws {
    let model = try await model()
    _ = try agent(model, leadarch)
    let at = date(3, 8, 11)
    let id = try agent(model, engineer, stop: stoppedBy("code/2026-11-29-080000+1100", at: at))
    let today = try #require(
      model.stopLiftQuestion(.start, on: [.session(id)], now: date(3, 10, 0), calendar: calendar))
    #expect(today.title == "Start code/engineer?")
    #expect(today.message == "code/leadarch stopped it at 08:11. Starting it lifts that stop.")
    #expect(today.confirmButton == "Start Anyway")
    let later = try #require(
      model.stopLiftQuestion(.restart, on: [.session(id)], now: date(5, 9, 0), calendar: calendar))
    #expect(later.title == "Restart code/engineer?")
    #expect(later.message == "code/leadarch stopped it at Thu 08:11. Restarting it lifts that stop.")
    #expect(later.confirmButton == "Restart Anyway")
    #expect(
      model.stopLiftQuestion(.wake, on: [.session(id)], now: date(3, 10, 0), calendar: calendar)?
        .message == "code/leadarch stopped it at 08:11. Waking it lifts that stop.")
  }

  @Test func anUnlistedStopperIsNamedAsItCame() async throws {
    let model = try await model()
    let id = try agent(model, engineer, stop: stoppedBy("zed/2026-11-30-090000+1100"))
    let question = try #require(model.stopLiftQuestion(.start, on: [.session(id)]))
    #expect(question.message == "zed/2026-11-30-090000+1100 stopped it. Starting it lifts that stop.")
  }

  /// The stopper comes from MICA, so it is shown as untrusted text: no control characters.
  @Test func anUnlistedStopperIsShownWithoutControlCharacters() async throws {
    let model = try await model()
    let id = try agent(model, engineer, stop: stoppedBy("zed/x\u{1B}[2J\n"))
    let question = try #require(model.stopLiftQuestion(.start, on: [.session(id)]))
    #expect(question.message == "zed/x[2J stopped it. Starting it lifts that stop.")
  }

  // MARK: Start

  @Test func cancelStartsNothing() async throws {
    let model = try await model()
    let id = try agent(model, engineer, stop: stoppedBy("zed/2026-11-30-090000+1100"))
    var asked = 0
    model.perform(.start, on: .session(id)) { _ in
      asked += 1
      return false
    }
    #expect(asked == 1)
    #expect(model.store.session(id)?.state == .inactive)
    #expect(model.pane(for: id) == nil)
  }

  @Test func aConfirmedStartLiftsTheStop() async throws {
    let model = try await model()
    let id = try agent(model, engineer, stop: stoppedBy("zed/2026-11-30-090000+1100"))
    model.perform(.start, on: .session(id)) { _ in true }
    #expect(model.store.session(id)?.state != .inactive)
    #expect(channel(model, id)?.liftStop == true)
    #expect(model.liftStopOnStart.isEmpty, "taken once")
  }

  @Test func humansStopAsksNothingAndStillLifts() async throws {
    let model = try await model()
    let id = try agent(model, engineer, stop: stoppedBy("felix"))
    model.perform(.start, on: .session(id), confirmLift: never)
    #expect(channel(model, id)?.liftStop == true)
  }

  @Test func otherStartsLeaveItOut() async throws {
    let model = try await model()
    let none = try agent(model, engineer)
    model.perform(.start, on: .session(none), confirmLift: never)
    #expect(channel(model, none)?.liftStop == false)
    // A restored window (or a file opened) starts without the menu: no lift, the human's stop or not.
    let restored = try agent(model, leadarch, stop: stoppedBy("felix"))
    #expect(model.startConversation(restored))
    #expect(channel(model, restored)?.liftStop == false)
  }

  @Test func oneWarningCoversSeveralRows() async throws {
    let model = try await model()
    let a = try agent(model, engineer, stop: stoppedBy("zed/2026-11-30-090000+1100"))
    let b = try agent(model, leadarch, stop: stoppedBy("zed/2026-11-30-090000+1100"))
    let c = try agent(model, "2026-11-29-130000+1100", stop: stoppedBy("felix"))
    var asked: [StopLiftQuestion] = []
    model.performSelection(
      .start, on: [.session(a), .session(b), .session(c)], confirm: { _ in true },
      confirmLift: { question in
        asked.append(question)
        return false
      })
    #expect(asked.count == 1)
    #expect(asked.first?.lines.map(\.agent) == ["code/engineer", "code/leadarch"])
    #expect(asked.first?.title == "Start 2 stopped agents?")
    #expect(asked.first?.message.hasSuffix("Starting them lifts those stops.") == true)
    for id in [a, b, c] { #expect(model.store.session(id)?.state == .inactive, "Cancel starts none") }

    model.performSelection(
      .start, on: [.session(a), .session(b), .session(c)], confirm: { _ in true },
      confirmLift: { _ in true })
    for id in [a, b, c] { #expect(channel(model, id)?.liftStop == true) }
  }

  // MARK: Restart

  @Test func aConfirmedRestartLiftsTheStopAndAsksOnce() async throws {
    let model = try await model()
    let id = try agent(model, engineer)
    #expect(model.startConversation(id))
    model.store.recordStop(id, stoppedBy("zed/2026-11-30-090000+1100"))
    var asked = 0
    model.perform(.restart, on: .session(id)) { _ in
      asked += 1
      return true
    }
    #expect(asked == 1, "the warning stands in for the restart question")
    // A live session waits for its exit to start again; an ended one starts at once.
    let lifted = model.liftStopOnStart.contains(id) || channel(model, id)?.liftStop == true
    #expect(lifted)
  }
}
