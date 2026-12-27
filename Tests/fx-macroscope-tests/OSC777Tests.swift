import Foundation
import Testing

@testable import fx_macroscope
import MacsModel
import MacsTerminal

/// What MICA's desktop notifications (OSC 777) do for MACS: the store keeps the text for the row, the model notifies and badges only when nobody
/// is looking — with MICA's own words — and the note dies with the session. The payload
/// format is MICA's `console.notify`: `777;notify;<title>;<body>`, the title stripped
/// semicolons, the body everything after the second `;`.
@MainActor
struct OSC777Tests {
  let factory = FakeSessionPaneFactory()
  let notifier = FakeAttentionNotifier()
  let model: AppModel
  let wsA = URL(fileURLWithPath: "/tmp/ws-a")

  init() {
    model = AppModel(factory: factory, validate: { .success($0) }, notifier: notifier)
  }

  private var store: MicroSpaceStore { model.store }

  /// A live MICA session in ws-a, working, conversation in the title.
  private func liveSession() throws -> (id: Session.ID, pane: FakeSessionPane) {
    model.openMicroSpace(at: wsA)
    let id = try #require(store.selectedSessionID)
    let pane = try #require(factory.made.first)
    pane.emit(.titleChanged("⏳ [fxma] ws-a | dev-docs"))
    return (id, pane)
  }

  // MARK: Recording

  @Test func a777NoteIsKeptForTheRowUntilTheSessionEnds() throws {
    let (id, pane) = try liveSession()
    pane.emit(
      .notificationReceived(title: "[MICA] ws-a (dev-docs)", body: "Fix the test, then commit?"))
    #expect(store.session(id)?.lastNotification == "Fix the test, then commit?")
    // A blank body clears, an unknown session is harmless:
    pane.emit(.notificationReceived(title: "t", body: "   "))
    #expect(store.session(id)?.lastNotification == nil)
    store.recordNotification(UUID(), body: "nobody")
    // And the note dies with the session, like the attention flag:
    pane.emit(.notificationReceived(title: "t", body: "still here?"))
    pane.emit(.exited(code: 0))
    #expect(store.session(id)?.lastNotification == nil)
  }

  // MARK: Attention

  @Test func a777FromTheBackgroundNotifiesWithMICAsOwnWords() throws {
    let (background, pane) = try liveSession()
    _ = try #require(model.newSessionInCurrentMicroSpace(), "the second row is selected")
    pane.emit(
      .notificationReceived(title: "[MICA] ws-a (dev-docs)", body: "May I push to main?"))
    #expect(notifier.notified.count == 1)
    #expect(notifier.notified.first?.id == background)
    #expect(notifier.notified.first?.title == "ws-a")
    #expect(notifier.notified.first?.body == "May I push to main?", "MICA's text, verbatim")
    #expect(notifier.badge == 1)
    #expect(store.session(background)?.needsAttention == true)
  }

  @Test func a777OnTheSelectedOnScreenSessionOnlyRecordsIt() throws {
    let (id, pane) = try liveSession()
    pane.emit(.notificationReceived(title: "[MICA] ws-a (dev-docs)", body: "ready when you are"))
    #expect(notifier.notified.isEmpty)
    #expect(notifier.badge == 0)
    #expect(store.session(id)?.lastNotification == "ready when you are", "still kept for the row")
  }

}
