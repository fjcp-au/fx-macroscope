import AppKit
import SwiftUI
import MacsModel
import MacsTerminal

/// The app's panes: `ProtocolPane` for MICA sessions (always transcripts, v1.23.0), drawn by
/// a `FolderPaneView` (AppKit 3). In App because it joins Terminal's panes to the Views that
/// draw them.
@MainActor
struct PaneFactory: SessionPaneFactory {
  func makePane() -> SessionPane { Self.transcriptPane() }

  /// The deck's view is told when the deck hides it. It is a plain AppKit view with no
  /// size of its own (no hosting view over the transcript, item 113357), so it publishes
  /// none into the window's constraints.
  static func transcriptPane() -> ProtocolPane {
    ProtocolPane { pane in FolderPaneView(pane: pane) }
  }
}
