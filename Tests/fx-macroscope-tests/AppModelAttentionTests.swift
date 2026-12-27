import Foundation
import Testing

@testable import fx_macroscope
import MacsModel

/// Notifications and the Dock badge for sessions that start waiting off screen.
@MainActor
struct AppModelAttentionTests {
  let factory = FakeSessionPaneFactory()
  let notifier = FakeAttentionNotifier()
  let model: AppModel
  let wsA = URL(fileURLWithPath: "/tmp/ws-a")

  init() {
    model = AppModel(factory: factory, validate: { .success($0) }, notifier: notifier)
  }

  private var store: MicroSpaceStore { model.store }

  /// Two MICA sessions in ws-a (protocol transcripts now, always), both working; the
  /// second is selected.
  private func twoWorkingSessions() throws -> (background: Session.ID, selected: Session.ID) {
    let ws = store.openMicroSpace(at: wsA).id
    let first = try #require(model.newSession(in: ws))
    let second = try #require(model.newSession(in: ws))
    factory.made[0].emit(.activityChanged(.working))
    factory.made[1].emit(.activityChanged(.working))
    return (first, second)
  }

  @Test func backgroundSessionNeedingApprovalNotifiesAndBadges() throws {
    let (background, _) = try twoWorkingSessions()
    factory.made[0].emit(.notificationReceived(title: "", body: "approve? git push"))
    factory.made[0].emit(.activityChanged(.approval))
    #expect(notifier.notified.count == 1)
    #expect(notifier.notified.first?.id == background)
    #expect(notifier.notified.first?.title == "ws-a")
    #expect(notifier.notified.first?.body == "approve? git push")
    #expect(notifier.badge == 1)
  }

  @Test func questionSaysWaitingForYou() throws {
    _ = try twoWorkingSessions()
    factory.made[0].emit(.notificationReceived(title: "", body: "question: which tmp?"))
    factory.made[0].emit(.activityChanged(.question))
    #expect(notifier.notified.first?.body == "question: which tmp?")
  }

  @Test func theSelectedSessionInTheFrontmostAppDoesNotNotify() throws {
    _ = try twoWorkingSessions()
    factory.made[1].emit(.notificationReceived(title: "", body: "approve? git push"))
    factory.made[1].emit(.activityChanged(.approval))
    #expect(notifier.notified.isEmpty)
    #expect(notifier.badge == 0)
  }

  @Test func theSelectedSessionNotifiesWhileTheAppIsInTheBackground() throws {
    let (_, selected) = try twoWorkingSessions()
    notifier.isAppActive = false
    factory.made[1].emit(.notificationReceived(title: "", body: "question: which tmp?"))
    factory.made[1].emit(.activityChanged(.question))
    #expect(notifier.notified.map(\.id) == [selected])
    #expect(notifier.badge == 1)
    notifier.isAppActive = true
    model.appDidBecomeActive()
    #expect(notifier.badge == 0)
    #expect(notifier.withdrawn.contains(selected))
  }

  /// The human's rule (20 Oct): a banner is decided at the moment of the ask, never after the
  /// fact. An ask he saw arrive stays bannerless when he switches sessions or leaves the app.
  @Test func anAskSeenWhenItArrivedNeverBannersLater() throws {
    let (background, selected) = try twoWorkingSessions()
    factory.made[1].emit(.titleChanged("🛑 second"))
    #expect(notifier.notified.isEmpty, "he was looking")
    model.select(background)
    notifier.isAppActive = false
    model.appDidBecomeActive()
    #expect(notifier.notified.isEmpty, "switching away is not an ask")
    #expect(notifier.badge == 0)
    #expect(store.session(selected)?.needsAttention == false)
  }

  /// Every ask reaches the app once — the gate note (`notificationReceived`). The old
  /// pair (title + OSC 777) died with terminal MICA sessions (v1.23.0): a repeated
  /// note for the SAME ask is the duplicate the banner decision suppresses.
  @Test func aRepeatedNoteForTheSameAskPostsOnce() throws {
    _ = try twoWorkingSessions()
    factory.made[0].emit(.notificationReceived(title: "t", body: "May I push?"))
    factory.made[0].emit(.activityChanged(.approval))
    factory.made[0].emit(.notificationReceived(title: "", body: "May I push?"))
    #expect(notifier.notified.map(\.body) == ["May I push?"])
    #expect(store.sessions.first?.lastNotification == "May I push?", "the row shows MICA's words")
  }

  @Test func aProtocolAskPostsOnceWithMICAsOwnWords() throws {
    model.openMicroSpace(at: wsA)
    let id = try #require(model.newSessionInCurrentMicroSpace())
    model.newSessionInCurrentMicroSpace()
    let pane = factory.made[1]
    pane.emit(.activityChanged(.working))
    // ProtocolPane's order for an approval: the gate note, then the statement.
    pane.emit(.notificationReceived(title: "", body: "approve? git push"))
    pane.emit(.activityChanged(.approval))
    #expect(notifier.notified.map(\.body) == ["approve? git push"])
    #expect(notifier.notified.first?.id == id)
    #expect(notifier.badge == 1)
  }

  @Test func theNextAskAfterAnAnswerBannersAgain() throws {
    _ = try twoWorkingSessions()
    factory.made[0].emit(.notificationReceived(title: "", body: "approve? git push"))
    factory.made[0].emit(.activityChanged(.approval))
    factory.made[0].emit(.activityChanged(.working))
    factory.made[0].emit(.notificationReceived(title: "", body: "question: which tmp?"))
    factory.made[0].emit(.activityChanged(.question))
    #expect(notifier.notified.map(\.body) == ["approve? git push", "question: which tmp?"])
  }

  /// The gate note leaves the phone's note too, not just the banner.
  @Test func aGateAskRecordsTheNoteForThePhone() throws {
    let (background, _) = try twoWorkingSessions()
    notifier.isAppActive = false
    factory.made[0].emit(.notificationReceived(title: "", body: "approve? git push"))
    #expect(store.session(background)?.lastNotification == "approve? git push")
  }

  @Test func aFreshSessionStartingIdleDoesNotNotify() throws {
    model.openMicroSpace(at: wsA)
    model.newSessionInCurrentMicroSpace()
    factory.made[0].emit(.activityChanged(.idle))
    #expect(notifier.notified.isEmpty)
  }

  @Test func selectingTheSessionClearsBadgeAndWithdraws() throws {
    let (background, _) = try twoWorkingSessions()
    factory.made[0].emit(.notificationReceived(title: "", body: "approve? git push"))
    factory.made[0].emit(.activityChanged(.approval))
    model.select(background)
    #expect(notifier.badge == 0)
    #expect(notifier.withdrawn.contains(background))
  }

  @Test func theModelNeverClaimsNotificationClicks() throws {
    // Routing belongs to the WindowManager: a model that claimed the callback would let
    // the newest window steal clicks for sessions it doesn't have.
    _ = try twoWorkingSessions()
    #expect(notifier.onActivate == nil)
  }

  @Test func answeredElsewhereClearsTheBadge() throws {
    let (background, _) = try twoWorkingSessions()
    factory.made[0].emit(.notificationReceived(title: "", body: "approve? git push"))
    factory.made[0].emit(.activityChanged(.approval))
    factory.made[0].emit(.activityChanged(.working))
    #expect(notifier.badge == 0)
    #expect(notifier.withdrawn.contains(background))
  }

  @Test func closingOrExitingClearsTheBadge() throws {
    let (background, selected) = try twoWorkingSessions()
    notifier.isAppActive = false
    factory.made[0].emit(.notificationReceived(title: "", body: "approve? git push"))
    factory.made[0].emit(.activityChanged(.approval))
    factory.made[1].emit(.notificationReceived(title: "", body: "approve? git push"))
    factory.made[1].emit(.activityChanged(.approval))
    #expect(notifier.badge == 2)
    factory.made[0].emit(.exited(code: 0))
    #expect(notifier.badge == 1)
    model.stopSession(selected, confirm: { _ in true })
    #expect(notifier.badge == 0)
    #expect(notifier.withdrawn.isSuperset(of: [background, selected]))
  }

  @Test func closingAMicroSpaceWithdrawsItsNotifications() throws {
    let (background, _) = try twoWorkingSessions()
    factory.made[0].emit(.notificationReceived(title: "", body: "approve? git push"))
    factory.made[0].emit(.activityChanged(.approval))
    model.closeMicroSpace(MicroSpace(url: wsA).id, confirm: { _ in true })
    #expect(notifier.badge == 0)
    #expect(notifier.withdrawn.contains(background))
  }

  @Test func clickingAMicroSpaceHeaderSelectsAndClears() throws {
    let (background, _) = try twoWorkingSessions()
    factory.made[0].emit(.notificationReceived(title: "", body: "approve? git push"))
    factory.made[0].emit(.activityChanged(.approval))
    model.select(background)
    model.select(nil)
    model.selectMicroSpace(MicroSpace(url: wsA).id)
    #expect(store.selectedSessionID == background)
  }

  /// MICA coming back with a DIFFERENT ask while the old one is open is news: re-banner.
  @Test func aChangedAskReBanners() throws {
    _ = try twoWorkingSessions()
    notifier.isAppActive = false
    factory.made[1].emit(.notificationReceived(title: "", body: "approve? rm -rf tmp"))
    #expect(notifier.notified.count == 1)
    notifier.isAppActive = true
    model.appDidBecomeActive()
    notifier.isAppActive = false
    factory.made[1].emit(.notificationReceived(title: "", body: "question: which tmp?"))
    #expect(notifier.notified.count == 2, "a new ask is a new episode")
  }

  /// THE MISC BANNER (the human, 19 Oct): MICA finishing its turn and resting at its prompt
  /// is not an ask, even off screen. The idle statement settles any ask — it never
  /// opens one. (A NOTE under a resting session is a different beast: notes banner;
  /// only statements are trusted to mean "nothing asked".)
  @Test func anIdleSessionNeverBanners() throws {
    _ = try twoWorkingSessions()
    factory.made[0].emit(.activityChanged(.idle))
    #expect(notifier.notified.isEmpty)
    #expect(notifier.badge == 0)
  }

  /// A pause (the human's own act) closes the ask: flag, note and badge all clear.
  @Test func aPauseClosesTheAsk() throws {
    let (background, _) = try twoWorkingSessions()
    factory.made[0].emit(.notificationReceived(title: "", body: "approve? git push"))
    factory.made[0].emit(.activityChanged(.approval))
    #expect(notifier.notified.count == 1)
    factory.made[0].emit(.activityChanged(.away))
    #expect(store.session(background)?.needsAttention == false)
    #expect(store.session(background)?.lastNotification == nil)
    #expect(notifier.badge == 0)
    #expect(notifier.notified.count == 1)
  }
}
