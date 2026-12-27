import Foundation

/// Where a window's sharing through its harness stands (step 8 of fx-agents-arch's
/// `macro-harness-design.md`, fx-macroharness 0.6.0).
enum HarnessSharing: Equatable {
  /// Not shared.
  case off
  /// `share` sent; waiting for the port.
  case starting
  /// The harness listens on `port` for remote clients presenting `token`.
  case on(port: Int, token: String)
  /// The share was refused (a port in use), or sharing ended by itself (the harness
  /// died): the reason, for the popover.
  case failed(String)

  var isOn: Bool { if case .on = self { true } else { false } }
}

/// Sharing a window with the phone through its harness: the harness listens for remote
/// clients over HTTP and serves them the protocol MACS speaks to it, every session of the
/// window included.
extension AppModel {
  /// Whether this window can share: it has a harness.
  var sharesThroughHarness: Bool { windowHarness != nil }

  /// Shares the window: its harness listens on the port saved in the macrospace's
  /// `config.local.toml` (or one the system picks, saved once bound, so a phone's
  /// pairing lasts), for clients presenting `token`.
  func shareThroughHarness(token: String) {
    guard let harness = windowHarness, hasMacroSpace else {
      harnessSharing = .failed("This window has no harness to share.")
      return
    }
    let saved = savedSharePort
    harnessSharing = .starting
    Task { @MainActor [weak self] in
      do {
        let port = try await harness.share(
          port: saved, token: token, placeSource: LocationSource.shared.state.source?.id)
        guard let self, self.windowHarness === harness else { return }
        if port != saved { self.saveSharePort(port) }
        if !self.isRememberedShared { self.rememberShared(true) }
        self.harnessSharing = .on(port: port, token: token)
      } catch {
        guard let self, self.windowHarness === harness else { return }
        self.harnessSharing = .failed(error.localizedDescription)
      }
    }
  }

  /// The window was shared when it last ran (`shared` in `config.local.toml`): shares it
  /// again, on the saved port with the Mac's token, unless it is shared or on its way.
  /// Called whenever the window's harness starts (the app launching, the window opening,
  /// the harness restarting after it died) and as the macrospace opens. A failure shows
  /// in the popover with Try Again, and the flag stays.
  func resumeSharingIfRemembered() {
    guard sharesThroughHarness, isRememberedShared else { return }
    switch harnessSharing {
    case .on, .starting: return
    case .off, .failed: break
    }
    guard let token = sharingToken() else { return }
    shareThroughHarness(token: token)
  }

  /// Stops sharing: the harness drops every remote client; the window's own sessions
  /// carry on. The window no longer comes back shared.
  func unshareThroughHarness() {
    if isRememberedShared { rememberShared(false) }
    windowHarness?.unshare()
    harnessSharing = .off
    isSharePopoverShown = false
  }

  // MARK: Where the port and the flag are kept

  /// The port the window's harness shares on: the macrospace config's
  /// `[macroscope] share-port` when a file sets it, else the port saved from the
  /// window's last share, in this Mac's settings (config v2: nothing is written in the
  /// macrospace, nor in the "(no macrospace)" window's folders).
  var savedSharePort: Int? {
    if let macrospace {
      if let readSharePort { return readSharePort(macrospace) }
      return macrospace.config.sharePort ?? settings.sharePort(for: macrospace.settingsKey)
    }
    return anonymous != nil ? settings.anonymousSharePort : nil
  }

  func saveSharePort(_ port: Int) {
    if let macrospace {
      if let writeSharePort {
        writeSharePort(macrospace, port)
      } else {
        settings.setSharePort(port, for: macrospace.settingsKey)
      }
    } else if anonymous != nil {
      settings.anonymousSharePort = port
    }
  }

  /// Whether the window comes back shared, kept beside the port.
  var isRememberedShared: Bool {
    if let macrospace {
      return readShared?(macrospace) ?? settings.shared(for: macrospace.settingsKey)
    }
    return anonymous != nil && settings.anonymousShared
  }

  func rememberShared(_ shared: Bool) {
    if let macrospace {
      if let writeShared {
        writeShared(macrospace, shared)
      } else {
        settings.setShared(shared, for: macrospace.settingsKey)
      }
    } else if anonymous != nil {
      settings.anonymousShared = shared
    }
  }

  /// Sharing ended without an `unshare`: the harness died.
  func sharingEnded(_ why: String) {
    guard harnessSharing != .off else { return }
    harnessSharing = .failed("Sharing stopped. \(why)")
  }
}
