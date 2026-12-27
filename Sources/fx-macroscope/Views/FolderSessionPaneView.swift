import SwiftUI

/// An agent session's pane where SwiftUI holds one (tests; the app's deck holds the AppKit
/// view directly, `PaneFactory`): the AppKit `FolderPaneView` (AppKit 3, item 113357),
/// which has the conversation, its header or Tabs bar, and the main column's shell.
struct FolderSessionPaneView: NSViewRepresentable {
  let pane: ProtocolPane

  func makeNSView(context: Context) -> FolderPaneView {
    FolderPaneView(pane: pane)
  }

  func updateNSView(_ view: FolderPaneView, context: Context) {}

  static func dismantleNSView(_ view: FolderPaneView, coordinator: ()) {
    view.tearDown()
  }
}
