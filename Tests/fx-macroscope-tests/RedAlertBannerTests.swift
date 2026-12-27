import Foundation
import MacsModel
import MacsSharedCore
import MacsTestSupport
import Testing

@testable import fx_macroscope

/// The Red Alert banner's state in a window (item 093439): the hub's broadcast turns it on and
/// off, and a pressed button waits until the hub answers.
@MainActor
struct RedAlertBannerTests {
  let model = AppModel(factory: FakeSessionPaneFactory(), validate: { .success($0) })
  let alert = RedAlert(
    topic: "red alert", started: "2026-12-22T20:40:00+11:00", held: ["macs/a", "macs/b"])

  @Test func noBannerBeforeAnAlert() {
    #expect(model.redAlertBanner == nil)
  }

  @Test func broadcastTurnsItOnAndOff() {
    model.keep(redAlert: alert)
    #expect(model.redAlertBanner?.alert == alert)
    model.keep(redAlert: nil)
    #expect(model.redAlertBanner == nil)
  }

  @Test func aChangeKeepsTheWait() {
    model.keep(redAlert: alert)
    _ = model.redAlertBanner?.press(.off)
    #expect(model.redAlertBanner?.waiting == .off)
    var retitled = alert
    retitled.topic = "builds"
    model.keep(redAlert: retitled)
    #expect(model.redAlertBanner?.alert.topic == "builds")
    #expect(model.redAlertBanner?.waiting == .off)
  }

  @Test func theAnswerBringsTheButtonsBack() {
    model.keep(redAlert: alert)
    _ = model.redAlertBanner?.press(.letAllGo)
    #expect(model.redAlertBanner?.buttonsEnabled == false)
    model.answerRedAlert(detail: nil)
    #expect(model.redAlertBanner?.buttonsEnabled == true)
  }

  /// The strip in the window's banners: hidden with no alert, shown first with one, and each
  /// button asks for its own action (Let all go and End are not swapped).
  @Test func theStripShowsAndWiresItsButtons() throws {
    let manager = WindowManager(
      notifier: nil, factory: FakeSessionPaneFactory(), hosts: HostStore(fileURL: nil))
    manager.settings = MacroSpaceSettings(
      defaults: UserDefaults(suiteName: "red-alert-banner-\(UUID())")!)
    let model = manager.makeModel()
    let banners = DetailBanners(model: model, manager: manager)
    #expect(banners.redAlert.isHidden)
    #expect(banners.arrangedSubviews.first === banners.redAlert)

    model.keep(redAlert: alert)
    banners.refresh()
    #expect(!banners.redAlert.isHidden)

    var sent: [RedAlertAction] = []
    model.redAlertSend = { sent.append($0) }
    let letAllGo = try #require(banners.redAlert.letAllGo)
    let end = try #require(banners.redAlert.end)
    letAllGo()
    model.answerRedAlert(detail: nil)
    end()
    #expect(sent == [.letAllGo, .off])

    model.keep(redAlert: nil)
    banners.refresh()
    #expect(banners.redAlert.isHidden)
  }

  @Test func noHarnessAnswersAtOnce() {
    model.keep(redAlert: alert)
    model.pressRedAlert(.off)
    #expect(model.redAlertBanner?.waiting == nil)
  }
}
