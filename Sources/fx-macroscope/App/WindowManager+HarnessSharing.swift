import Foundation
import MacsRemoteAPI
import MacsModel

// MARK: Sharing with the phone, through the window's harness

extension WindowManager {
  /// File › Share Macrospace… (the key window) or the footer's button (`model`, that
  /// button's own window).
  func shareMenuAction(for model: AppModel? = nil) {
    guard let model = model ?? lastKeyModel ?? entries.last?.model else { return }
    shareThroughHarness(model)
  }

  /// Shares the window through its harness, unless it already is or is on its way, and
  /// shows the sharing popover.
  func shareThroughHarness(_ model: AppModel) {
    switch model.harnessSharing {
    case .on, .starting: break
    case .off, .failed: model.shareThroughHarness(token: sharingToken().raw)
    }
    model.isSharePopoverShown = true
  }

  /// The Mac's one token: the Keychain's, else a new one, kept there.
  func sharingToken() -> SharingToken {
    if let token = tokenStore.load(for: Self.macTokenAccount) { return token }
    let token = SharingToken()
    keepToken(token, for: Self.macTokenAccount)
    return token
  }

  /// Saves the token to the Keychain; a failure doesn't stop sharing, but the popover
  /// says the pairing won't survive a relaunch.
  func keepToken(_ token: SharingToken, for account: String) {
    do {
      try tokenStore.save(token, for: account)
      tokenWarning = nil
    } catch let failure as SharingTokenStore.Failure {
      tokenWarning = failure.localizedDescription + " This link will change on the next launch."
    } catch {
      tokenWarning = error.localizedDescription
    }
  }

  /// The pairing link for a window shared through its harness
  /// (`http://<host>:<port>/?t=<token>`, `PairingLink`), the host labelled for the LAN or
  /// Tailscale. Nil while it isn't shared.
  func harnessPairingURL(_ model: AppModel) -> URL? {
    guard case .on(let port, let token) = model.harnessSharing, let port = UInt16(exactly: port)
    else { return nil }
    return PairingLink.url(
      host: LocalHost.pairingName(tailscale: isTailscaleOn), port: port, token: token)
  }

  /// The share popover's "On Tailscale" toggle: an indication only, it never starts or
  /// stops anything (the harness listens on every interface either way). It relabels the
  /// pairing link's host (bare `example-mac`, MagicDNS, when on; mDNS
  /// `example-mac.local` when off) and persists for the next launch.
  func setTailscaleIndicator(_ on: Bool) {
    isTailscaleOn = on
    UserDefaults.standard.set(on, forKey: Self.tailscaleDefaultsKey)
  }

  /// The Keychain account of the Mac's one token: every shared window uses it.
  static let macTokenAccount = "mac"

  /// The defaults key the Tailscale indicator is persisted under.
  nonisolated static let tailscaleDefaultsKey = "tailscale-indicator-on"
}
