import AppKit
import MacsModel

/// Carries out a `LinkAction` (205003): the system's open, Finder's reveal and a beep, or
/// a test's recorders in their place. A viewer is the caller's to open: here it is shown
/// in Finder, never opened.
@MainActor
package struct LinkOpener {
  /// Opens a web address or a document with its default app.
  package var open: (URL) -> Void
  /// The same, leaving the app behind FXMacroscope (a ⌘-click, 045514).
  package var openBehind: (URL) -> Void
  /// Shows a file or folder in Finder, selected.
  package var reveal: (URL) -> Void
  /// A refused link.
  package var refuse: () -> Void

  /// `openBehind` is `open` when not given.
  package init(
    open: @escaping (URL) -> Void, openBehind: ((URL) -> Void)? = nil,
    reveal: @escaping (URL) -> Void, refuse: @escaping () -> Void
  ) {
    self.open = open
    self.openBehind = openBehind ?? open
    self.reveal = reveal
    self.refuse = refuse
  }

  /// The system's: `NSWorkspace` opens and reveals, `NSSound` beeps.
  package static var system: LinkOpener {
    LinkOpener(
      open: { NSWorkspace.shared.open($0) },
      openBehind: { url in
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = false
        NSWorkspace.shared.open(url, configuration: configuration)
      },
      reveal: { NSWorkspace.shared.activateFileViewerSelecting([$0]) },
      refuse: { NSSound.beep() })
  }

  /// Does what `action` says; `activates` false opens behind FXMacroscope. A reveal or a
  /// refusal is the same either way.
  package func perform(_ action: LinkAction, activates: Bool = true) {
    switch action {
    case .web(let url), .defaultApp(let url):
      if activates { open(url) } else { openBehind(url) }
    case .viewer(let url), .reveal(let url): reveal(url)
    case .refuse: refuse()
    }
  }
}
