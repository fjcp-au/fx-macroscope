import Foundation
import MamaProtocol
import MacsTestSupport
import Testing

@testable import fx_macroscope
import MacsModel

/// The human's case (arch, 11 Nov, after the fourth "no solid envelopes"): the app relaunched,
/// every conversation renamed, each microspace's `config.local.toml` naming its nominated
/// recipient by bare stamp, the mover reporting bare stamps, and only one session running.
/// Every nominated row, running or not, carries the solid envelope. The files are real
/// and read by `AppModel.nomination(in:)`, as the running app reads them.
@MainActor
struct MailRecipientRelaunchTests {
  let factory = FakeSessionPaneFactory()
  let model: AppModel

  /// Microspace name → its nominated conversation, renamed (slug ≠ anything stored).
  let nominated = [
    "arch": "2026-11-03-100834+1100-coord",
    "isos": "2026-11-07-212939+1100-isos",
    "macs": "2026-11-07-212940+1100-macs",
    "mama": "2026-11-07-212456+1100-mama",
  ]
  /// A second, unnominated conversation in each.
  let other = "2026-11-10-120000+1100-scratch"

  init() {
    model = AppModel(
      factory: factory, validate: { .success($0) },
      macromail: FakeMacromailLauncher().controller())
  }

  @Test func everyNominatedRowIsMarkedAfterARelaunch() throws {
    let scratch = try ScratchDir()
    var paths: [String: String] = [:]
    var conversations: [String: [Conversation]] = [:]
    for (name, conversation) in nominated {
      let url = try scratch.dir(name)
      try scratch.dir("\(name)/.microspace/mail")
      // As fx-macromail 2.0.0 writes it: the microspace's local config, its [mail]
      // section, the bare stamp, nominated.
      try Data(
        """
        format  = "fx-microspace-config"
        version = 2

        # Written by fx-macromail recipient: this checkout's mail recipient.
        [mail]
        recipient = "\(Conversation.stamp(of: conversation))"
        nominated = true

        """.utf8
      ).write(to: url.appending(path: ".microspace/config.local.toml"))
      paths[name] = url.path
      conversations[url.standardizedFileURL.path] = [
        Conversation(id: other, lastActive: Date(timeIntervalSince1970: 2000), lock: .free),
        Conversation(id: conversation, lastActive: Date(timeIntervalSince1970: 1000), lock: .free),
      ]
    }
    // A fresh window on the macrospace, as a relaunch opens it, in the human's view.
    model.openTestMacrospace(
      scratch.url.path, microspaces: Array(paths.values), conversations: conversations,
      filter: .allFiles)
    model.syncMacromailMicrospaces()

    // The mover's report: every microbox, recipients by bare stamp.
    model.macromail.receive(
      .message(
        .microboxes(
          nominated.map { name, conversation in
            Microbox(path: paths[name]!, recipient: Conversation.stamp(of: conversation))
          })))

    // One session running: isos's, announced as MICA announces it (short ID + stamp).
    let isosID = MicroSpace(url: URL(fileURLWithPath: paths["isos"]!)).id
    let isos = try #require(model.store.conversationRow(nominated["isos"]!, in: isosID))
    #expect(model.startConversation(isos.id))
    let pane = try #require(model.pane(for: isos.id) as? FakeSessionPane)
    pane.emit(.conversationChanged("isos", stamp: Conversation.stamp(of: nominated["isos"]!)))

    for (name, conversation) in nominated {
      let id = MicroSpace(url: URL(fileURLWithPath: paths[name]!)).id
      let row = try #require(model.store.conversationRow(conversation, in: id), "\(name)'s row")
      #expect(model.isMailRecipient(row), "\(name): recipient")
      #expect(model.isNominatedRecipient(row), "\(name): nominated")
      #expect(model.mailRecipientMark(row)?.symbol == "envelope.fill", "\(name): the solid envelope")
      let unnominated = try #require(model.store.conversationRow(other, in: id))
      #expect(!model.isMailRecipient(unnominated), "\(name): no mark on the other row")
    }
  }
}
