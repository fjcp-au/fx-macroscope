import AppKit
import Foundation
import MacroHarness
import MamaProtocol
import MacsSharedSwiftUI
import MacsSharedCore
import SwiftUI
import Testing

@testable import fx_macroscope
import MacsModel
import MacsTerminal
import MacsTestSupport

/// Stands in for a mover: records what MACS asked of it, and lets a test speak for it.
@MainActor
final class FakeMacromailProcess: MacromailProcess {
  let command: LaunchCommand
  let deliver: @Sendable (MacromailOutput) -> Void
  var failsToStart = false
  private(set) var started = false
  private(set) var sent: [MacromailRequest] = []
  private(set) var endCount = 0

  init(command: LaunchCommand, deliver: @escaping @Sendable (MacromailOutput) -> Void) {
    self.command = command
    self.deliver = deliver
  }

  struct NoSuchFile: Error {}

  func start() throws {
    if failsToStart { throw NoSuchFile() }
    started = true
  }

  func send(_ request: MacromailRequest) { sent.append(request) }
  func end() { endCount += 1 }
  var processID: pid_t? { started && endCount == 0 ? 4242 : nil }
}

/// Makes fake movers and keeps them, newest last.
@MainActor
final class FakeMacromailLauncher {
  private(set) var made: [FakeMacromailProcess] = []
  var nextFailsToStart = false

  func controller(respawnTimeout: TimeInterval = 10) -> MacromailController {
    MacromailController(respawnTimeout: respawnTimeout) { [self] command, deliver in
      let process = FakeMacromailProcess(command: command, deliver: deliver)
      process.failsToStart = nextFailsToStart
      made.append(process)
      return process
    }
  }

  var last: FakeMacromailProcess? { made.last }
}

@MainActor
struct MacromailControllerTests {
  let launcher = FakeMacromailLauncher()
  let controller: MacromailController
  let root = URL(fileURLWithPath: "/tmp/fx-agents")

  init() {
    controller = launcher.controller()
  }

  private func watching() {
    controller.receive(.message(.hello(version: "0.1.0", protocolVersion: 1, intervalSeconds: 1)))
    controller.receive(.message(.microboxes([Microbox(path: "/tmp/fx-agents/a", address: "a")])))
  }

  // MARK: The row

  /// The mailbox (tour finding 77; the cog from backlog 20261124114954 until then), outline
  /// or filled by its state; no status dot (the navigation states design).
  @Test func theRowWearsTheMailbox() {
    #expect(MacromailRow.symbol == "tray.2")
    #expect(MacromailRow.filledSymbol == "tray.2.fill")
    for name in [MacromailRow.symbol, MacromailRow.filledSymbol] {
      #expect(NSImage(systemSymbolName: name, accessibilityDescription: nil) != nil, "\(name)")
    }
  }

  @Test func watchingIsTheActiveGearshapesColour() {
    // The human, 8 Nov: the state word carries the colour, and Watching matches a working
    // session's gearshape exactly; the other tones keep theirs.
    #expect(MacromailPresentation(.watching).colour == StatusTone.working.color)
    #expect(MacromailPresentation(.starting).colour == .yellow)
    #expect(MacromailPresentation(.holding).colour == .orange)
    #expect(MacromailPresentation(.failedToStart("no")).colour == .red)
    #expect(MacromailPresentation(.off).colour == .secondary)
  }

  // MARK: Following the macrospace

  @Test func noMacrospaceMeansNoMover() {
    controller.rootChanged(to: nil)
    #expect(launcher.made.isEmpty)
    #expect(controller.monitor.phase == .off)
  }

  @Test func aMacrospaceStartsTheMoverOverItsFolder() throws {
    controller.rootChanged(to: root)
    let process = try #require(launcher.last)
    #expect(process.started)
    let expected = LaunchCommand.macromail(root: URL(fileURLWithPath: "/tmp/fx-agents"))
    #expect(process.command.arguments == expected.arguments)
    #expect(process.command.currentDirectory?.path == "/tmp/fx-agents")
    #expect(controller.root?.path == "/tmp/fx-agents")
    #expect(controller.monitor.phase == .starting)
    #expect(controller.isRunning)
    #expect(controller.processID == 4242)
    watching()
    #expect(controller.monitor.phase == .watching)
  }

  @Test func theSameFolderChangesNothing() {
    controller.rootChanged(to: root)
    controller.rootChanged(to: URL(fileURLWithPath: "/tmp/fx-agents/"))
    #expect(launcher.made.count == 1)
    #expect(launcher.last?.endCount == 0)
  }

  @Test func anotherFolderMovesTheMover() throws {
    controller.rootChanged(to: root)
    let first = try #require(launcher.last)
    controller.rootChanged(to: URL(fileURLWithPath: "/tmp/elsewhere"))
    #expect(first.endCount == 1)
    #expect(launcher.made.count == 2)
    #expect(launcher.last?.command.arguments.last == "/tmp/elsewhere")
  }

  @Test func noFolderStopsIt() throws {
    controller.rootChanged(to: root)
    controller.rootChanged(to: nil)
    #expect(try #require(launcher.last).endCount == 1)
    #expect(controller.monitor.phase == .off)
    #expect(controller.root == nil)
  }

  // MARK: Requests

  /// Restart is a new process, so a newly installed fx-macromail takes effect; the old
  /// one is heard out first, so the two never move at once and nothing is lost.
  @Test func restartEndsTheMoverAndSpawnsAFreshOneOnceItHasExited() throws {
    controller.rootChanged(to: root)
    watching()
    let old = try #require(launcher.last)
    controller.restart()
    #expect(old.endCount == 1)
    #expect(old.sent.isEmpty, "no in-process restart")
    #expect(launcher.made.count == 1, "not before the old one has gone")
    controller.restart()
    #expect(old.endCount == 1 && launcher.made.count == 1, "a second press waits too")

    // Its last delivery and its exit still reach the log.
    let delivery = Delivery(id: "m.md", from: "a", to: "b", fromPath: "/f", toPath: "/t", at: "x")
    controller.receive(.message(.delivered(delivery)))
    controller.receive(.message(.bye))
    controller.receive(.exited(0))
    #expect(launcher.made.count == 2)
    let fresh = try #require(launcher.last)
    #expect(fresh.started)
    #expect(fresh.command.arguments == old.command.arguments)
    #expect(controller.monitor.phase == .starting)
    #expect(controller.isRunning)

    let log = controller.monitor.log.map(\.kind)
    #expect(log.contains(.delivered(delivery)))
    let notes = log.compactMap { if case .note(let n) = $0 { n } else { nil } }
    #expect(
      notes == [
        "starting fx-macromail run -r /tmp/fx-agents",
        "restart: stopping fx-macromail to start it afresh",
        "fx-macromail stopped",
        "starting fx-macromail run -r /tmp/fx-agents",
      ], "one continuous log across both movers")

    controller.receive(
      .message(.hello(version: "0.5.0", protocolVersion: 1, intervalSeconds: 1)))
    #expect(controller.monitor.moverVersion == "0.5.0")
  }

  @Test func restartRelaunchesAStoppedMoverAtOnce() {
    controller.rootChanged(to: root)
    controller.receive(.exited(1))
    #expect(!controller.isRunning)
    controller.restart()
    #expect(launcher.made.count == 2)
    #expect(controller.monitor.phase == .starting)
  }

  @Test func restartWithoutARootDoesNothing() {
    controller.restart()
    controller.reload()
    #expect(launcher.made.isEmpty)
  }

  @Test func aMoverThatNeverExitsIsReplacedAfterTheTimeout() async throws {
    let controller = launcher.controller(respawnTimeout: 0.05)
    controller.rootChanged(to: root)
    controller.receive(.message(.hello(version: "0.1.0", protocolVersion: 1, intervalSeconds: 1)))
    let old = try #require(launcher.last)
    controller.restart()
    for _ in 0..<200 where launcher.made.count < 2 {
      try await Task.sleep(for: .milliseconds(10))
    }
    #expect(launcher.made.count == 2)
    #expect(old.endCount >= 1)
    #expect(controller.isRunning)
    let late = controller.monitor.log.contains {
      $0.kind == .note("fx-macromail didn't exit in time: starting a new one anyway")
    }
    #expect(late)
  }

  @Test func anExitBeforeTheTimeoutLeavesTheTimeoutNothingToDo() async throws {
    let controller = launcher.controller(respawnTimeout: 0.05)
    controller.rootChanged(to: root)
    controller.receive(.message(.hello(version: "0.1.0", protocolVersion: 1, intervalSeconds: 1)))
    controller.restart()
    controller.receive(.exited(0))
    #expect(launcher.made.count == 2)
    try await Task.sleep(for: .milliseconds(200))
    #expect(launcher.made.count == 2, "no third mover")
    #expect(launcher.last?.endCount == 0)
  }

  @Test func closingTheWindowMidRestartSpawnsNothing() throws {
    controller.rootChanged(to: root)
    watching()
    controller.restart()
    controller.shutDown()
    controller.receive(.exited(0))
    #expect(launcher.made.count == 1)
  }

  @Test func requestsWaitOutARestart() throws {
    controller.rootChanged(to: root)
    watching()
    controller.restart()
    controller.deliverNow()
    controller.microspacesChanged()
    controller.reload()
    #expect(try #require(launcher.last).sent.isEmpty)
  }

  /// A recipient set re-reads in place: a running mover redoes its startup.
  @Test func reloadAsksARunningMoverAndRelaunchesAStoppedOne() throws {
    controller.rootChanged(to: root)
    watching()
    controller.reload()
    #expect(try #require(launcher.last).sent == [.restart])
    #expect(launcher.last?.endCount == 0)
    controller.receive(.message(.bye))
    controller.receive(.exited(0))
    #expect(launcher.made.count == 1, "an exit with no restart pending spawns nothing")
    controller.reload()
    #expect(launcher.made.count == 2)
  }

  @Test func microspaceChangesRestartOnlyARunningMover() throws {
    controller.microspacesChanged()
    controller.rootChanged(to: root)
    watching()
    controller.microspacesChanged()
    #expect(try #require(launcher.last).sent == [.restart])
    controller.receive(.exited(1))
    controller.microspacesChanged()
    #expect(launcher.last?.sent == [.restart])
  }

  @Test func deliverNowAsksForAScan() throws {
    controller.deliverNow()
    controller.rootChanged(to: root)
    controller.deliverNow()
    #expect(try #require(launcher.last).sent == [.collectDeliver])
  }

  // MARK: Stopping

  @Test func shutDownEndsTheMoverAndReleasesWhatItHeld() throws {
    var effects: [MacromailMonitor.Effect] = []
    controller.onEffect = { effects.append($0) }
    controller.rootChanged(to: root)
    watching()
    controller.receive(.message(.held(Hold(id: "m.md", path: "/p", reason: .unknownAddress))))
    #expect(controller.shutDown() == 4242)
    #expect(try #require(launcher.last).endCount == 1)
    #expect(
      effects == [
        .inboxes(["/tmp/fx-agents/a": 0]),
        .notify(Hold(id: "m.md", path: "/p", reason: .unknownAddress)),
        .withdraw(id: "m.md"),
        .inboxes([:]),
      ])
    #expect(controller.monitor.heldCount == 0)
    #expect(controller.shutDown() == nil, "a second shutdown has nothing to end")
  }

  @Test func aMoverInAnotherProtocolIsStopped() throws {
    controller.rootChanged(to: root)
    controller.receive(.message(.hello(version: "9.0.0", protocolVersion: 2, intervalSeconds: 1)))
    #expect(try #require(launcher.last).endCount == 1)
    #expect(controller.monitor.phase == .incompatible(protocolVersion: 2))
  }

  @Test func aMoverThatCantLaunchSaysSo() {
    launcher.nextFailsToStart = true
    controller.rootChanged(to: root)
    guard case .failedToStart = controller.monitor.phase else {
      Issue.record("expected failedToStart, got \(controller.monitor.phase)")
      return
    }
    #expect(!controller.isRunning)
  }

  /// Outputs come in through the session's thread and hop to the main queue; an old
  /// launch's stragglers are dropped.
  @Test func outputsArriveOnTheMainQueueAndOldLaunchesAreIgnored() async throws {
    controller.rootChanged(to: root)
    let first = try #require(launcher.last)
    controller.rootChanged(to: URL(fileURLWithPath: "/tmp/elsewhere"))
    let second = try #require(launcher.last)
    first.deliver(.message(.microboxes([Microbox(path: "/old")])))
    second.deliver(.message(.microboxes([Microbox(path: "/new")])))
    for _ in 0..<100 where controller.monitor.microboxes.isEmpty {
      try await Task.sleep(for: .milliseconds(10))
    }
    #expect(controller.monitor.microboxes == [Microbox(path: "/new")])
  }

  // MARK: Coverage

  @Test func microspacesOutsideTheRootOrRemoteArentCovered() {
    controller.rootChanged(to: root)
    let inside = MicroSpace(url: URL(fileURLWithPath: "/tmp/fx-agents/microagent/fx-microharness"))
    let root = MicroSpace(url: URL(fileURLWithPath: "/tmp/fx-agents"))
    let outside = MicroSpace(url: URL(fileURLWithPath: "/tmp/fx-agents-other"))
    let remote = MicroSpace(
      host: SSHHost(name: "box", destination: "box.local"), path: "/tmp/fx-agents/x")
    #expect(controller.uncovered([inside, root, outside, remote]).map(\.id) == [outside.id, remote.id])
  }

  @Test func withoutARootNothingIsListedAsUncovered() {
    let outside = MicroSpace(url: URL(fileURLWithPath: "/elsewhere"))
    #expect(controller.uncovered([outside]).isEmpty)
  }
}

private final class FakeBundleAnchor {}

/// The window's model: Macromail follows the macrospace, restarts on microspace changes,
/// notifies and badges held messages, and is part of the shutdown.
@MainActor
struct AppModelMacromailTests {
  let factory = FakeSessionPaneFactory()
  let notifier = FakeAttentionNotifier()
  let launcher = FakeMacromailLauncher()
  let model: AppModel

  init() {
    model = AppModel(
      factory: factory, validate: { .success($0) }, notifier: notifier,
      macromail: launcher.controller())
  }

  private func hold(_ id: String) -> Hold {
    Hold(id: id, path: "/tmp/fx-agents/a/.microspace/mail/outbox/\(id)", reason: .unknownAddress,
      detail: "no microbox has the address 'nobody'")
  }

  private func openSaved() {
    model.openTestMacrospace("/tmp/fx-agents", microspaces: ["/tmp/fx-agents/a"])
    model.syncMacromailMicrospaces()
    model.macromail.receive(.message(.microboxes([])))
  }

  @Test func openingAMacrospaceStartsTheMoverWithoutAnExtraRestart() throws {
    openSaved()
    let process = try #require(launcher.last)
    #expect(process.command.arguments.last == "/tmp/fx-agents")
    #expect(process.sent.isEmpty, "the walked microspaces are the mover's starting set")
  }

  @Test func addingOrRemovingAMicrospaceRestartsTheMover() throws {
    openSaved()
    let b = model.store.openMicroSpace(at: URL(fileURLWithPath: "/tmp/fx-agents/b")).id
    model.syncMacromailMicrospaces()
    #expect(try #require(launcher.last).sent == [.restart])
    model.syncMacromailMicrospaces()
    #expect(launcher.last?.sent == [.restart], "no change, no restart")
    model.closeMicroSpace(b, confirm: { _ in true })
    model.syncMacromailMicrospaces()
    #expect(launcher.last?.sent == [.restart, .restart])
  }

  @Test func aHeldMessageNotifiesOnceAndBadgesUntilDelivered() throws {
    openSaved()
    model.macromail.receive(.message(.held(hold("m.md"))))
    model.macromail.receive(.message(.held(hold("m.md"))))
    #expect(notifier.notifiedHeld.map(\.id) == ["m.md"])
    #expect(notifier.notifiedHeld.first?.title == "Macromail held a message (fx-agents)")
    #expect(
      notifier.notifiedHeld.first?.body
        == "m.md: unknown address: no microbox has the address 'nobody'")
    #expect(notifier.badge == 1)
    model.macromail.receive(
      .message(
        .delivered(
          Delivery(id: "m.md", from: "a", to: "b", fromPath: "/f", toPath: "/t", at: "x"))))
    #expect(notifier.withdrawnHeld == ["m.md"])
    #expect(notifier.badge == 0)
  }

  @Test func aWithdrawnMessageClearsItsNotificationAndBadge() {
    openSaved()
    model.macromail.receive(.message(.held(hold("m.md"))))
    model.macromail.receive(.message(.withdrawn(id: "m.md", path: "/p")))
    #expect(notifier.withdrawnHeld == ["m.md"])
    #expect(notifier.badge == 0)
  }

  @Test func heldMessagesJoinTheSessionsInTheBadge() throws {
    openSaved()
    let ws = try #require(model.store.microspaces.first).id
    _ = try #require(model.newSession(in: ws))
    _ = try #require(model.newSession(in: ws))
    factory.made[0].emit(.activityChanged(.working))
    factory.made[0].emit(.notificationReceived(title: "", body: "approve? git push"))
    model.macromail.receive(.message(.held(hold("m.md"))))
    #expect(notifier.badge == 2)
    #expect(model.attentionCount == 2)
  }

  @Test func shutDownIncludesTheMoverAndClearsItsNotifications() throws {
    openSaved()
    model.macromail.receive(.message(.held(hold("m.md"))))
    #expect(model.shutDown(.windowClose).contains(4242))
    #expect(try #require(launcher.last).endCount == 1)
    #expect(notifier.withdrawnHeld == ["m.md"])
  }

  @Test func theMacromailPaneHidesTheSelectedSession() throws {
    openSaved()
    let ws = try #require(model.store.microspaces.first).id
    let selected = try #require(model.newSession(in: ws))
    model.select(selected)
    model.selectMacromail()
    #expect(model.macroWindow.isMacromailSelected)
    #expect(model.store.selectedSessionID == selected, "the session stays selected underneath")
    factory.made[0].emit(.activityChanged(.working))
    factory.made[0].emit(.notificationReceived(title: "", body: "approve? git push"))
    #expect(notifier.notified.map(\.id) == [selected], "it isn't on screen, so it banners")
    model.select(selected)
    #expect(!model.macroWindow.isMacromailSelected)
  }

}

@MainActor
struct MacromailWindowTests {
  @Test func aHeldNotificationsClickShowsTheMacromailOfTheWindowHoldingIt() {
    let notifier = FakeAttentionNotifier()
    let manager = WindowManager(
      notifier: notifier, factory: FakeSessionPaneFactory(), hosts: HostStore(fileURL: nil))
    let launcherA = FakeMacromailLauncher()
    let launcherB = FakeMacromailLauncher()
    let a = AppModel(factory: FakeSessionPaneFactory(), notifier: notifier, macromail: launcherA.controller())
    let b = AppModel(factory: FakeSessionPaneFactory(), notifier: notifier, macromail: launcherB.controller())
    manager.register(model: a, window: nil)
    manager.register(model: b, window: nil)
    a.openTestMacrospace("/tmp/a", microspaces: [])
    b.openTestMacrospace("/tmp/b", microspaces: [])
    a.macromail.receive(
      .message(.held(Hold(id: "m.md", path: "/tmp/a/x/.microspace/mail/outbox/m.md", reason: .collision))))
    #expect(notifier.badge == 1, "the badge counts every window's held messages")
    notifier.onActivateHeld?("m.md")
    #expect(a.macroWindow.isMacromailSelected)
    #expect(!b.macroWindow.isMacromailSelected)
    manager.unregister(model: a)
    manager.unregister(model: b)
  }
}

struct MacromailPresentationTests {
  @Test func anUrgentDeliveryGetsTheBadgeAndNothingElseDoes() {
    func delivery(urgent: Bool?) -> MacromailMonitor.Entry.Kind {
      .delivered(
        Delivery(
          id: "m.md", from: "a", to: "b", fromPath: "/f", toPath: "/t", at: "x", urgent: urgent))
    }
    #expect(MacromailPresentation.isUrgent(delivery(urgent: true)))
    #expect(!MacromailPresentation.isUrgent(delivery(urgent: false)))
    #expect(!MacromailPresentation.isUrgent(delivery(urgent: nil)))
    #expect(!MacromailPresentation.isUrgent(.note("started")))
    #expect(MacromailPresentation.urgentWord == "Urgent")
    #expect(MacromailPresentation.urgentSymbol == "exclamationmark.circle.fill")
  }

  @Test func phasesReadAsTheRowSaysThem() {
    #expect(MacromailPresentation(.watching).label == "Watching")
    #expect(MacromailPresentation(.holding).tone == .holding)
    #expect(MacromailPresentation(.exited(1)).label == "Exited (1)")
    #expect(MacromailPresentation(.exited(nil)).label == "Exited (signal)")
    #expect(MacromailPresentation(.exited(1)).tone == .failed)
    #expect(MacromailPresentation(.incompatible(protocolVersion: 2)).label == "Protocol 2 unsupported")
  }

  @Test func theRowCountsTheInboxesWhileTheMoverRuns() {
    let boxes = [Microbox(path: "/a", inbox: 2), Microbox(path: "/b"), Microbox(path: "/c", inbox: 3)]
    #expect(MacromailPresentation.rowLabel(.watching, boxes: boxes) == "5 messages")
    #expect(MacromailPresentation.rowLabel(.holding, boxes: [Microbox(path: "/a", inbox: 1)]) == "1 message")
    #expect(MacromailPresentation.rowLabel(.watching, boxes: []) == "0 messages")
    #expect(MacromailPresentation.rowLabel(.starting, boxes: boxes) == "Starting")
    #expect(MacromailPresentation.rowLabel(.off, boxes: boxes) == "Off")
    // The row's time slot: the bare total while it runs, nothing otherwise.
    #expect(MacromailPresentation.inboxTotal(.watching, boxes: boxes) == 5)
    #expect(MacromailPresentation.inboxTotal(.holding, boxes: []) == 0)
    #expect(MacromailPresentation.inboxTotal(.starting, boxes: boxes) == nil)
    #expect(MacromailPresentation.inboxTotal(.off, boxes: boxes) == nil)
  }

  @Test func eachMicroboxIsFollowedByItsAgentsReceiverFirst() {
    let box = Microbox(
      path: "/m/arch", address: "arch", inbox: 3, recipient: "2026-11-20-072555+1100",
      inboxMessages: [
        InboxMessage(id: "a"), InboxMessage(id: "b"),
        InboxMessage(id: "c", toConversation: "2026-11-21-084633+1100"),
      ])
    let other = Microbox(path: "/m/macs", address: "macs")
    let conversations = [
      HarnessConversation(
        location: "/m/arch", id: "2026-11-21-084633+1100-reviewer",
        stamp: "2026-11-21-084633+1100", short: "reviewer"),
      HarnessConversation(
        location: "/m/arch", id: "2026-11-20-072555+1100-comms", stamp: "2026-11-20-072555+1100",
        short: "comms", session: "s1"),
      HarnessConversation(
        location: "/m/arch", id: "2026-11-19-000000+1100-old", stamp: "2026-11-19-000000+1100",
        short: "old"),
    ]
    let rows = MacromailPresentation.tableRows([box, other], conversations: conversations)
    // The receiver wears the navigation column's envelope, not a star (20261124083335).
    #expect(rows.map(\.agentText) == [nil, "arch/comms", "arch/reviewer", nil])
    #expect(rows.map(\.isReceiver) == [false, true, false, false])
    #expect(MacromailPresentation.receiverSymbol == MailRecipientMark.followed.symbol)
    #expect(rows.map { $0.agent?.unread } == [nil, 2, 1, nil])
    // An inactive agent shows only for its waiting mail, greyed; the box keeps its total.
    #expect(rows[2].agent?.live == false)
    #expect(rows[0].box.inbox == 3)
    #expect(Set(rows.map(\.id)).count == rows.count)
  }

  @Test func pathsShowRelativeToTheRoot() {
    let root = URL(fileURLWithPath: "/Users/me/Development/fx-agents")
    #expect(MacromailPresentation.displayPath("/Users/me/Development/fx-agents/microagent/fx-microharness", root: root) == "microagent/fx-microharness")
    #expect(MacromailPresentation.displayPath("/Users/me/Development/fx-agents", root: root) == ".")
    #expect(MacromailPresentation.displayPath("/tmp/broken", root: root) == "/tmp/broken")
    #expect(MacromailPresentation.displayPath("/Users/me/Development/fx-agents-x", root: root) == "/Users/me/Development/fx-agents-x")
  }

  @Test func stateTextCarriesTheDetail() {
    #expect(MacromailPresentation.stateText(Microbox(path: "/a")) == "ok")
    #expect(
      MacromailPresentation.stateText(Microbox(path: "/a", state: .badConfig, detail: "no address"))
        == "bad-config: no address")
  }

  @Test func aMessageThatMovedOnOpensFromTheArchive() {
    let inbox = "/r/b/.microspace/mail/inbox/m.md"
    let archived = "/r/b/.microspace/mail/archive/m.md"
    #expect(MacromailPresentation.openableFile(inbox, exists: { $0 == inbox })?.path == inbox)
    #expect(MacromailPresentation.openableFile(inbox, exists: { $0 == archived })?.path == archived)
    let outbox = "/r/a/.microspace/mail/outbox/m.md"
    #expect(
      MacromailPresentation.openableFile(outbox, exists: { $0 == "/r/a/.microspace/mail/archive/m.md" })?
        .path == "/r/a/.microspace/mail/archive/m.md")
    #expect(MacromailPresentation.openableFile(inbox, exists: { _ in false }) == nil)
  }

  /// A message's file goes through the link policy (205003): a `.md` opens, a `.command`
  /// is shown in Finder, never opened, and a missing file beeps.
  @MainActor @Test func aMessagesFileOpensOnlyAsTheLinkPolicySays() throws {
    let scratch = try ScratchDir()
    let message = try scratch.file("m.md")
    let command = try scratch.file("m.command")
    var opened: [String] = []
    var revealed: [String] = []
    var refused = 0
    let opener = LinkOpener(
      open: { opened.append($0.path) }, reveal: { revealed.append($0.path) }, refuse: { refused += 1 })
    LinkPolicy.withTestTypes {
      MacromailPresentation.open(message.path, opener: opener)
      MacromailPresentation.open(command.path, opener: opener)
      MacromailPresentation.open(scratch.url.appendingPathComponent("gone.md").path, opener: opener)
    }
    #expect(opened == [message.path])
    #expect(revealed == [command.path])
    #expect(refused == 1)
  }

  @Test func theLaunchFindsTheMoverOnTheLoginShellsPath() {
    let command = LaunchCommand.macromail(
      root: URL(fileURLWithPath: "/Users/me/Development/fx-agents"),
      inheriting: ["PATH": "/usr/bin", "HOME": "/Users/me"])
    #expect(command.executable == "/bin/zsh")
    #expect(
      command.arguments == [
        "-l", "-i", "-c", #"exec fx-macromail run -r "$1""#, "zsh",
        "/Users/me/Development/fx-agents",
      ])
    #expect(command.currentDirectory?.path == "/Users/me/Development/fx-agents")
    #expect(command.environment["HOME"] == "/Users/me")
  }
}
