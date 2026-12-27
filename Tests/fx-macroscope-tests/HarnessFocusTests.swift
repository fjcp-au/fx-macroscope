import Foundation
import MacroHarness
import Testing

@testable import fx_macroscope
import MacsModel

/// The Mac's side of phone notifications (fx-macroharness 1.2.0, "Phone notifications"):
/// the window tells its harness which session it has on screen (`focus`), and its own
/// banners hold back for a session on screen anywhere (the summary's `on-screen`).
@MainActor
struct HarnessFocusTests {
  typealias FakeConnection = WindowHarnessTests.FakeConnection

  let root = URL(fileURLWithPath: "/tmp/macs-focus-root")
  private let made = Made()
  final class Made { var value: [FakeConnection] = [] }

  private func harness() -> WindowHarness {
    let made = self.made
    return WindowHarness(root: root) { _, deliver in
      let connection = FakeConnection(deliver: deliver)
      made.value.append(connection)
      return connection
    }
  }

  private func settle() async {
    await settleMainQueue()
  }

  private static let hello =
    #"{"type":"hello","protocol":1,"version":"1.2.0","kinds":["agent","mover","terminal"],"root":"/tmp/macs-focus-root","client":1}"#

  private func connected(_ h: WindowHarness) async throws -> FakeConnection {
    try h.start()
    let c = try #require(made.value.last)
    c.feed(Self.hello)
    await settle()
    return c
  }

  /// The `focus` requests written, as the session each named ("" for none).
  private func focuses(_ c: FakeConnection) async -> [String] {
    await settle()
    return c.requests.filter { $0["type"] as? String == "focus" }.map { $0["session"] as? String ?? "" }
  }

  /// A channel attached to the running session `session`.
  private func attached(
    _ h: WindowHarness, _ c: FakeConnection, to session: String
  ) async throws -> HarnessMicaChannel {
    let channel = h.channel(attachingTo: session)
    try channel.start { _ in }
    await settle()
    c.feed(
      #"{"type":"attached","req":"\#(c.lastReq(of: "attach") ?? "?")","session":"\#(session)","kind":"agent","location":"ms"}"#
    )
    await settle()
    return channel
  }

  // MARK: The harness's side

  @Test func focusGoesOnceItsSessionHasBegunAndOnlyOnAChange() async throws {
    let h = harness()
    let c = try await connected(h)
    let channel = h.channel(attachingTo: "s1")
    try channel.start { _ in }
    await settle()
    h.focus(on: channel)
    #expect(await focuses(c) == [], "no session yet: nothing to name")
    c.feed(
      #"{"type":"attached","req":"\#(c.lastReq(of: "attach") ?? "?")","session":"s1","kind":"agent","location":"ms"}"#
    )
    await settle()
    #expect(await focuses(c) == ["s1"], "sent as the session begins")
    h.focus(on: channel)
    #expect(await focuses(c) == ["s1"], "no change, nothing sent")
    h.focus(on: nil)
    #expect(await focuses(c) == ["s1", ""])
    await settle()
    #expect(c.written.last == #"{"req":"\#(c.lastReq(of: "focus")!)","type":"focus"}"#, "none: no session")
  }

  @Test func aSessionInFocusThatEndsLeavesNone() async throws {
    let h = harness()
    let c = try await connected(h)
    let channel = try await attached(h, c, to: "s1")
    h.focus(on: channel)
    c.feed(#"{"type":"session-ended","session":"s1","reason":"exited","code":0}"#)
    await settle()
    #expect(await focuses(c) == ["s1", ""])
    #expect(h.sentFocus == nil)
  }

  @Test func aHarnessStartedAfreshIsToldAgain() async throws {
    let h = harness()
    let c = try await connected(h)
    let channel = try await attached(h, c, to: "s1")
    h.focus(on: channel)
    #expect(await focuses(c) == ["s1"])
    c.deliver(.exited(1))
    await settle()
    #expect(h.sentFocus == "s1", "nothing sent to a harness that's gone")
    let again = try await connected(h)
    #expect(await focuses(again) == [], "the old session went with the old harness")
    let fresh = try await attached(h, again, to: "s2")
    h.focus(on: fresh)
    #expect(await focuses(again) == ["s2"])
  }

  @Test func aHandleKeepsItsSessionsLastSummary() async throws {
    let h = harness()
    let c = try await connected(h)
    let channel = try await attached(h, c, to: "s1")
    #expect(channel.summary?.onScreen != true)
    c.feed(#"{"type":"session-updated","session":"s1","summary":{"state":"approval","on-screen":true}}"#)
    await settle()
    #expect(channel.summary?.onScreen == true)
    c.feed(#"{"type":"session-updated","session":"s1","summary":{"state":"approval"}}"#)
    await settle()
    #expect(channel.summary?.onScreen == false)
  }

  // MARK: The window's side

  let notifier = FakeAttentionNotifier()
  let factory = FakeSessionPaneFactory()
  let path = "/tmp/macs-focus-root/ms"
  private var microspaceID: MicroSpace.ID { MicroSpace(url: URL(fileURLWithPath: path)).id }

  /// A window over a fake harness, `ms` holding two inactive conversations, with a
  /// session started for each (fake panes standing for channels attached to `s1`, `s2`).
  private func window() async throws -> (AppModel, FakeConnection, [Session.ID]) {
    let model = AppModel(factory: factory, validate: { .success($0) }, notifier: notifier)
    let made = self.made
    model.makeHarness = { root in
      WindowHarness(root: root) { _, deliver in
        let connection = FakeConnection(deliver: deliver)
        made.value.append(connection)
        return connection
      }
    }
    let conversations = ["2026-11-11-090000+1100-one", "2026-11-11-100000+1100-two"]
    model.openTestMacrospace(
      root.path, microspaces: [path],
      conversations: [
        path: conversations.map { Conversation(id: $0, lastActive: Date(), lock: .free) }
      ])
    let h = try #require(model.windowHarness)
    let c = try await connected(h)
    var ids: [Session.ID] = []
    for (index, conversation) in conversations.enumerated() {
      let row = try #require(model.store.conversationRow(conversation, in: microspaceID))
      #expect(model.startConversation(row.id, selecting: false))
      let pane = try #require(model.pane(for: row.id) as? FakeSessionPane)
      pane.fakeHarnessHandle = try await attached(h, c, to: "s\(index + 1)")
      ids.append(row.id)
    }
    return (model, c, ids)
  }

  @Test func theWindowInFrontNamesTheSessionItShows() async throws {
    let (model, c, ids) = try await window()
    var front: FrontView? = .window
    model.frontView = { front }
    model.select(ids[0])
    #expect(await focuses(c).last == "s1")
    model.select(ids[1])
    #expect(await focuses(c).last == "s2")
    front = nil
    model.syncFocus()
    #expect(await focuses(c).last == "", "the app in the background: none")
    let sent = await focuses(c).count
    model.syncFocus()
    #expect(await focuses(c).count == sent, "only a change is sent")
    front = .window
    model.selectMacromail()
    #expect(await focuses(c).last == "", "the mover hasn't begun: nothing to name yet")
    let start = try #require(
      c.requests.last { $0["type"] as? String == "start" && $0["kind"] as? String == "mover" })
    c.feed(
      #"{"type":"started","req":"\#(start["req"] as? String ?? "?")","session":"m1","kind":"mover","location":"."}"#
    )
    await settle()
    #expect(await focuses(c).last == "m1", "the Macromail pane names the mover's session")
    #expect(model.isMoverOnScreen, "its held-message banner waits")
    front = nil
    #expect(!model.isMoverOnScreen)
    c.feed(#"{"type":"session-updated","session":"m1","summary":{"held":1,"on-screen":true}}"#)
    await settle()
    #expect(!model.isMoverOnScreen, "the phone's claim doesn't silence the Mac (110830)")
  }

  /// 135114 (bug 134008): while the human is away from the Mac, the window in front names no
  /// session, so an ask there alerts the phone; once he is back it names it again. Only the
  /// harness's focus changes: the window is still in front, so its editors aren't saved.
  @Test func aWindowWhileHumanIsAwayNamesNoSession() async throws {
    let (model, c, ids) = try await window()
    var away = false
    model.frontView = { .window }
    model.isAway = { away }
    model.select(ids[0])
    #expect(await focuses(c).last == "s1")
    away = true
    model.syncFocus()
    #expect(await focuses(c).last == "", "away: nothing on screen")
    #expect(model.wasInFront, "still in front: the window's own state is unchanged")
    away = false
    model.syncFocus()
    #expect(await focuses(c).last == "s1", "back: named again")
  }

  // MARK: 110830: where a Mac banner goes (the human, 2026-12-09 19:20)
  //
  // The Mac banners unless the asking agent shows in the frontmost, active window. What the
  // phone shows never matters.

  /// The agent `ids[0]` asks; returns whether the Mac posted a banner for it.
  private func asks(
    _ model: AppModel, _ c: FakeConnection, _ ids: [Session.ID], phoneShows: Bool
  ) async throws -> Bool {
    c.feed(
      #"{"type":"session-updated","session":"s1","summary":{"state":"approval","on-screen":\#(phoneShows)}}"#
    )
    await settle()
    try #require(model.pane(for: ids[0]) as? FakeSessionPane).emit(
      .notificationReceived(title: "", body: "needs approval"))
    return notifier.notified.map(\.id) == [ids[0]]
  }

  @Test func thePhoneShowingTheAgentDoesntSilenceTheMac() async throws {
    let (model, c, ids) = try await window()
    model.select(ids[1])
    model.isKey = { true }
    #expect(try await asks(model, c, ids, phoneShows: true), "banner despite the phone's claim")
    #expect(model.store.session(ids[0])?.needsAttention == true, "the row marks the ask")
  }

  @Test func theAgentInTheFrontActiveWindowGetsNoMacBanner() async throws {
    let (model, c, ids) = try await window()
    model.select(ids[0])
    model.isKey = { true }
    notifier.isAppActive = true
    #expect(try await asks(model, c, ids, phoneShows: false) == false)
    #expect(try await asks(model, c, ids, phoneShows: true) == false, "nor with the phone showing it")
  }

  @Test func anAgentInAWindowThatIsntKeyGetsABanner() async throws {
    let (model, c, ids) = try await window()
    model.select(ids[0])
    model.isKey = { false }
    #expect(try await asks(model, c, ids, phoneShows: false))
  }

  @Test func anAgentInAKeyWindowOfAnInactiveAppGetsABanner() async throws {
    let (model, c, ids) = try await window()
    model.select(ids[0])
    model.isKey = { true }
    notifier.isAppActive = false
    #expect(try await asks(model, c, ids, phoneShows: false))
  }

  @Test func anAgentWhileAnotherIsShownGetsABanner() async throws {
    let (model, c, ids) = try await window()
    model.select(ids[1])
    model.isKey = { true }
    notifier.isAppActive = true
    #expect(try await asks(model, c, ids, phoneShows: false))
  }

  @Test func anAgentWhileAMailerPaneIsShownGetsABanner() async throws {
    let (model, c, ids) = try await window()
    model.select(ids[0])
    model.selectMacromail()
    model.isKey = { true }
    notifier.isAppActive = true
    #expect(try await asks(model, c, ids, phoneShows: false), "not showing the agent")
  }
}
