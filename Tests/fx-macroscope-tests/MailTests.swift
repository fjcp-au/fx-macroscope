import Foundation
import MacroHarness
import MamaProtocol
import MacsTestSupport
import Observation
import Testing

@testable import fx_macroscope
import MacsModel

/// Mail beside the harness's routing: the recipient the mover reports, the human's Receive
/// Microspace Mail (`fx-macromail recipient --set` and `--release`), and the notification's
/// wording. The harness's own routing and marks are `HarnessMailTests`.
@MainActor
struct MailAlertTests {
  let factory = FakeSessionPaneFactory()
  let notifier = FakeAttentionNotifier()
  let launcher = FakeMacromailLauncher()
  let model: AppModel
  let path = "/tmp/fx-agents/a"
  let older = "2026-11-01-090000+1100-older"
  let newer = "2026-11-05-090000+1100-newer"

  init() {
    model = AppModel(
      factory: factory, validate: { .success($0) }, notifier: notifier,
      macromail: launcher.controller())
  }

  private var microspaceID: MicroSpace.ID { MicroSpace(url: URL(fileURLWithPath: path)).id }

  /// The macrospace, with `conversations` on disk in the microspace (newest first).
  private func open(_ conversations: [String] = []) {
    model.openTestMacrospace(
      "/tmp/fx-agents", microspaces: [path],
      conversations: [
        path: conversations.enumerated().map { index, id in
          Conversation(id: id, lastActive: Date(timeIntervalSince1970: Double(1000 - index)), lock: .free)
        }
      ])
    model.syncMacromailMicrospaces()
  }

  private func row(_ conversation: String) throws -> Session {
    try #require(model.store.conversationRow(conversation, in: microspaceID))
  }

  private func pane(of id: Session.ID) throws -> FakeSessionPane {
    try #require(model.pane(for: id) as? FakeSessionPane)
  }

  /// The mover reports `messages` in the inbox (id, to-conversation).
  private func inbox(_ messages: [(String, String?)], recipient: String? = nil) {
    model.macromail.receive(
      .message(
        .microboxes([
          Microbox(
            path: path, inbox: messages.count, recipient: recipient,
            inboxMessages: messages.map { InboxMessage(id: $0.0, toConversation: $0.1) })
        ])))
  }

  // MARK: The recipient

  @Test func theRecipientIsKnownFromTheMoversReport() throws {
    open([newer, older])
    inbox([], recipient: "2026-11-01-090000+1100")
    #expect(model.isMailRecipient(try row(older)))
    #expect(!model.isMailRecipient(try row(newer)))
    #expect(model.hasMicrobox(microspaceID))
  }

  /// Idle CPU, 16 Nov: the monitor's `microboxes` is set at every report, and rows read the
  /// recipient and the microbox from AppModel's own copies, which a report that changes
  /// nothing leaves alone (nothing is drawn again).
  @Test func aReportThatChangesNothingRedrawsNothing() {
    open([newer, older])
    inbox([], recipient: older)
    final class Flag: @unchecked Sendable { var set = false }
    let drawn = Flag()
    withObservationTracking {
      _ = model.mailRecipient(in: microspaceID)
      _ = model.hasMicrobox(microspaceID)
    } onChange: {
      drawn.set = true
    }
    inbox([], recipient: older)
    #expect(!drawn.set)
    inbox([], recipient: newer)
    #expect(drawn.set)
    #expect(model.mailRecipient(in: microspaceID) == newer)
  }

  @Test func makingTheRecipientRunsFxMacromailInTheMicrospace() {
    let arguments = AppModel.recipientArguments(
      microbox: URL(fileURLWithPath: path), conversation: older)
    #expect(
      arguments == [
        "-l", "-c", #"exec fx-macromail recipient --microbox "$1" --set "$2""#,
        "zsh", path, older,
      ])
    let release = AppModel.recipientArguments(
      microbox: URL(fileURLWithPath: path), conversation: older, release: true)
    #expect(release[2] == #"exec fx-macromail recipient --microbox "$1" --release "$2""#)
  }

  @Test func makeMailRecipientNominates() async throws {
    open([newer, older])
    inbox([], recipient: older)
    let runner = recipientRunner()
    model.makeMailRecipient(try row(older).id)
    await model.recipientTask?.value
    #expect(runner.calls.count == 1)
    #expect(runner.calls.last?.last == older)
    #expect(runner.calls.last?.dropFirst(2).first?.contains("--set") == true)
  }

  /// The human, 30 Nov: Receive Microspace Mail is live on every agent. A followed recipient
  /// shows a dash, and choosing it nominates; a nominated one shows a tick, and choosing it
  /// releases; any other agent has no mark.
  @Test func receiveMailTicksANominationAndDashesAFollow() async throws {
    open([newer, older])
    var nominated: String? = nil
    model.readNomination = { _ in nominated }
    inbox([], recipient: older)
    let followed = AgentSubject.session(try row(older).id)
    let other = AgentSubject.session(try row(newer).id)
    #expect(model.isDashed(.receiveMail, for: followed))
    #expect(!model.isChosen(.receiveMail, for: followed))
    #expect(model.canDo(.receiveMail, on: followed))
    #expect(!model.isDashed(.receiveMail, for: other))
    #expect(!model.isChosen(.receiveMail, for: other))
    #expect(model.canDo(.receiveMail, on: other))
    let runner = recipientRunner()
    model.perform(.receiveMail, on: followed)
    await model.recipientTask?.value
    #expect(runner.calls.last?.dropFirst(2).first?.contains("--set") == true)

    nominated = older
    inbox([], recipient: older)
    #expect(model.isChosen(.receiveMail, for: followed))
    #expect(!model.isDashed(.receiveMail, for: followed))
    #expect(model.canDo(.receiveMail, on: followed), "no item is greyed for being on")
    #expect(model.tip(for: .receiveMail, on: followed) == nil)
    model.perform(.receiveMail, on: followed)
    await model.recipientTask?.value
    #expect(runner.calls.last?.dropFirst(2).first?.contains("--release") == true)
    #expect(runner.calls.last?.last == older)
  }

  /// fa-macs-2: a file's row asks by its conversation's stamp, not by a folder row; the
  /// mark matches as a folder row's does.
  @Test func theRecipientMarkMatchesAFileAgentsConversation() {
    open([newer, older])
    inbox([], recipient: "2026-11-01-090000+1100")
    #expect(model.mailRecipientMark(conversation: "2026-11-01-090000+1100", in: microspaceID) != nil)
    #expect(model.mailRecipientMark(conversation: "2026-11-05-090000+1100", in: microspaceID) == nil)
    #expect(model.mailRecipientMark(conversation: nil, in: microspaceID) == nil)
  }

  @Test func aNominatedRecipientIsToldFromAFollowedOne() throws {
    open([newer, older])
    var nominated: String? = nil
    model.readNomination = { _ in nominated }
    inbox([], recipient: older)
    #expect(model.isMailRecipient(try row(older)))
    #expect(!model.isNominatedRecipient(try row(older)), "followed")
    nominated = older
    inbox([], recipient: older)
    #expect(model.isNominatedRecipient(try row(older)))
    #expect(!model.isNominatedRecipient(try row(newer)))
  }

  /// fx-macromail 0.9.0 names a conversation by its stamp alone (arch backlog
  /// 20261110110825-rename-loses-mail-nomination); a full name, or one whose slug has
  /// since changed, still names the same conversation. The marker follows the stamp.
  @Test(arguments: [
    "2026-11-01-090000+1100", "2026-11-01-090000+1100-older", "2026-11-01-090000+1100-renamed-since",
  ])
  func theRecipientAndTheNominationMatchByStamp(_ named: String) throws {
    open([newer, older])
    model.readNomination = { _ in named }
    inbox([], recipient: named)
    #expect(model.isMailRecipient(try row(older)))
    #expect(model.isNominatedRecipient(try row(older)))
    #expect(!model.isMailRecipient(try row(newer)))
    #expect(!model.isNominatedRecipient(try row(newer)))
  }

  /// A conversation renamed by `mv` (its slug changed, its stamp not) keeps the marker.
  @Test func aRenamedConversationKeepsTheMarker() throws {
    open([newer, older])
    model.readNomination = { _ in "2026-11-01-090000+1100" }
    inbox([], recipient: "2026-11-01-090000+1100")
    let before = try row(older).id
    let renamed = "2026-11-01-090000+1100-renamed"
    model.store.reconcile(
      microspaceID,
      with: [newer, renamed].map { Conversation(id: $0, lastActive: nil, lock: .free) })
    let after = try row(renamed)
    #expect(after.id == before, "the same row")
    #expect(after.conversationID == renamed)
    #expect(model.isMailRecipient(after))
    #expect(model.isNominatedRecipient(after))
  }

  @Test func theNominationIsReadFromTheLocalConfigsMailSection() throws {
    let scratch = try ScratchDir()
    try scratch.dir(".microspace/mail")
    let file = scratch.url.appending(path: ".microspace/config.local.toml")
    let header = "format = \"fx-microspace-config\"\nversion = 2\n"
    #expect(AppModel.nomination(in: scratch.url) == nil, "no file")
    try Data("\(header)[mail]\nrecipient = \"\(older)\"\nnominated = false\n".utf8).write(to: file)
    #expect(AppModel.nomination(in: scratch.url) == nil, "followed")
    try Data("\(header)# by fx-macromail\n[mail]\nrecipient = \"\(older)\"\nnominated = true\n".utf8)
      .write(to: file)
    #expect(AppModel.nomination(in: scratch.url) == older)
    try Data("\(header)[mail]\nrecipient = \"\(older)\"\n".utf8).write(to: file)
    #expect(AppModel.nomination(in: scratch.url) == nil, "not nominated")
    try Data("\(header)recipient = \"\(older)\"\nnominated = true\n".utf8).write(to: file)
    #expect(AppModel.nomination(in: scratch.url) == nil, "only [mail] counts")
    try Data("\(header)[other]\nx = 1\n[mail]\nrecipient = \"2026-11-01-090000+1100\"\nnominated = true\n".utf8)
      .write(to: file)
    #expect(AppModel.nomination(in: scratch.url) == "2026-11-01-090000+1100", "the bare stamp")
  }

  @Test func aMailboxIsADirectoryInTheMicrospaceConfig() throws {
    let scratch = try ScratchDir()
    #expect(!AppModel.hasMailbox(scratch.url))
    try scratch.dir(".microbox")
    #expect(!AppModel.hasMailbox(scratch.url), "the old place no longer counts")
    try scratch.dir(".microspace")
    try Data("x".utf8).write(to: scratch.url.appending(path: ".microspace/mail"))
    #expect(!AppModel.hasMailbox(scratch.url), "a file isn't a mailbox")
    try FileManager.default.removeItem(at: scratch.url.appending(path: ".microspace/mail"))
    try scratch.dir(".microspace/mail")
    #expect(AppModel.hasMailbox(scratch.url))
  }

  private let ok = CommandResult(status: 0, stdout: "", stderr: "")

  /// A runner standing in for `fx-macromail`, with `count` successful replies.
  private func recipientRunner(_ count: Int = 4) -> CannedRunner {
    let runner = CannedRunner(Array(repeating: ok, count: count))
    model.commandRunner = runner
    return runner
  }

  // MARK: Pieces

  @Test func theNotificationSaysHowMuchAndWhy() {
    #expect(
      MailAlerts.notification(microspace: "x", conversation: nil, count: 3).body
        == "3 messages in its inbox")
    #expect(
      MailAlerts.notification(microspace: "x", conversation: "dev", count: 1).body
        == "1 message for dev, which is active in another app")
  }
}

/// Subjects and threads in the Macromail log (fx-macromail 0.1.2).
@MainActor
struct MacromailThreadTests {
  private func delivery(
    _ id: String, subject: String? = nil, inReplyTo: String? = nil,
    fromConversation: String? = nil, toConversation: String? = nil,
    fromAgent: String? = nil, toAgent: String? = nil
  ) -> Delivery {
    Delivery(
      id: id, from: "mica", to: "macs", fromPath: "/f/\(id)", toPath: "/t/\(id)", at: "x",
      subject: subject, inReplyTo: inReplyTo, fromConversation: fromConversation,
      toConversation: toConversation, fromAgent: fromAgent, toAgent: toAgent)
  }

  @Test func aDeliveryLineCarriesItsSubject() {
    #expect(
      MacromailPresentation.deliveryText(delivery("m", subject: "Test"))
        == "mica → macs/(recipient): Test")
    #expect(MacromailPresentation.deliveryText(delivery("m")) == "mica → macs/(recipient)")
  }

  @Test func aDeliveryLineNamesTheAgentsAtTheirCurrentNames() {
    let conversations = [
      HarnessConversation(
        location: "/m/macs", id: "2026-11-20-090000+1100-comms",
        stamp: "2026-11-20-090000+1100", short: "comms"),
      HarnessConversation(
        location: "/m/mica", id: "2026-11-19-100000+1100-coder",
        stamp: "2026-11-19-100000+1100", short: "coder"),
    ]
    // A stamp from before a rename still reads at the conversation's name now.
    let line = MacromailPresentation.deliveryText(
      delivery(
        "m", subject: "Hi", fromConversation: "2026-11-19-100000+1100",
        toConversation: "2026-11-20-090000+1100-old-slug"),
      conversations: conversations)
    #expect(line == "mica/coder → macs/comms: Hi")
  }

  @Test func anUnknownRecipientConversationShowsItsStamp() {
    let line = MacromailPresentation.deliveryText(
      delivery("m", toConversation: "2026-01-01-000000+1100"), conversations: [])
    #expect(line == "mica → macs/2026-01-01-000000+1100", "old mail, with no headers")
  }

  /// Backlog 025747: an end the app can't find reads at its `from-agent` or `to-agent`
  /// header, never its stamp.
  @Test func anUnknownEndReadsAtItsAgentHeader() {
    let line = MacromailPresentation.deliveryText(
      delivery(
        "m", fromConversation: "2026-01-01-000000+1100", toConversation: "2026-01-02-000000+1100",
        fromAgent: "mica/coder", toAgent: "macs/comms"),
      conversations: [])
    #expect(line == "mica/coder → macs/comms")
  }

  @Test func theConversationsCurrentNameBeatsItsHeader() {
    let conversations = [
      HarnessConversation(
        location: "/m/macs", id: "2026-11-20-090000+1100-comms",
        stamp: "2026-11-20-090000+1100", short: "comms")
    ]
    let line = MacromailPresentation.deliveryText(
      delivery("m", toConversation: "2026-11-20-090000+1100", toAgent: "macs/old-name"),
      conversations: conversations)
    #expect(line == "mica → macs/comms")
  }

  @Test func aHeaderForAnotherMicrospaceIsIgnored() {
    let line = MacromailPresentation.deliveryText(
      delivery("m", toConversation: "2026-01-01-000000+1100", toAgent: "arch/comms"),
      conversations: [])
    #expect(line == "mica → macs/2026-01-01-000000+1100")
  }

  @Test func aHoldLineLeadsWithItsSubject() {
    let hold = Hold(id: "m", path: "/p", reason: .unknownAddress, detail: "nobody", subject: "Hi")
    #expect(MacromailPresentation.holdText(hold) == "Hi (unknown address: nobody)")
    #expect(
      MacromailPresentation.holdText(Hold(id: "m", path: "/p", reason: .collision))
        == "collision")
  }

  @Test func aReplyLinksToWhereItsOriginalWasLastSeen() {
    let entries = [
      MacromailMonitor.Entry(id: 0, time: .now, kind: .delivered(delivery("q"))),
      MacromailMonitor.Entry(
        id: 1, time: .now,
        kind: .held(Hold(id: "h", path: "/out/h", reason: .collision))),
      MacromailMonitor.Entry(id: 2, time: .now, kind: .delivered(delivery("r", inReplyTo: "q"))),
    ]
    let paths = MacromailPresentation.messagePaths(entries)
    #expect(paths == ["q": "/t/q", "h": "/out/h", "r": "/t/r"])
    #expect(MacromailPresentation.replyText("q") == "↳ re q")
  }
}
