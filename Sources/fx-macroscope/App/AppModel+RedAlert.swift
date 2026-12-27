import Foundation
import MacroHarness
import MacsSharedCore

/// The Red Alert banner in a window (item 093439; arch's
/// `docs/designs/2026-12-22-090533-red-alert-stops-everything-design.md`, "scki, macs, isos"):
/// the hub's `red-alert` broadcast fills `redAlertBanner`, and the strip above the panes
/// (`DetailBanners`) draws scki's `RedAlertBannerView` while it is set. Let all go and End send
/// the hub's `red-alert` request; the buttons show a spinner until the hub answers.
extension AppModel {
  /// The broadcast: an alert turns the banner on or updates it (a pressed button keeps
  /// waiting); none turns it off, which also ends any wait.
  func keep(redAlert alert: RedAlert?) {
    guard let alert else {
      redAlertBanner = nil
      return
    }
    redAlertBanner = RedAlertBanner(alert: alert, waiting: redAlertBanner?.waiting)
  }

  /// A banner button was pressed: shows the wait at once, sends the request, and brings the
  /// buttons back when the hub answers (or refuses, or isn't there).
  func pressRedAlert(_ action: RedAlertAction) {
    guard var banner = redAlertBanner, banner.press(action) else { return }
    redAlertBanner = banner
    if let send = redAlertSend {
      send(action)
      return
    }
    guard let harness = windowHarness else {
      answerRedAlert(detail: "not connected to the harness")
      return
    }
    Task { @MainActor [weak self] in
      let result = await harness.redAlert(action)
      switch result {
      case .success: self?.answerRedAlert(detail: nil)
      case .failure(let failure): self?.answerRedAlert(detail: failure.message)
      }
    }
  }

  /// The hub answered: the buttons come back; a refusal is logged.
  func answerRedAlert(detail: String?) {
    redAlertBanner?.answered()
    if let detail { AppModel.log.error("red alert request failed: \(detail)") }
  }
}
