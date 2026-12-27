import EditorCore
import MacroHarness
import MacsSharedSwiftUI
import MacsSharedCore
import MicroProtocol
import SwiftUI
import MacsModel
import MacsTerminal

/// The Finder pair every row's menu has, one behaviour and one name everywhere (the human,
/// 22 Nov, backlog `20261121002522`): Open With ▸ (where the row has one; the menus
/// redesign's macs-6), then Show in Finder, which selects the item in its folder (macOS's
/// own wording and act); both hidden when there's nothing on this Mac to show (a
/// right-click menu hides, the agent-menus design's decision 2). The name lives here alone.
struct RevealItems: View {
  nonisolated static let showInFinderTitle = "Show in Finder"

  /// What Show in Finder selects; nil hides the pair.
  let url: URL?
  /// Open With ▸'s groups (`AppModel.openWithGroups`); none, or empty, leaves that item
  /// out. A closure, so the Mac is asked only as the menu is drawn, never at each redraw
  /// of the view the menu belongs to.
  var openWith: (() -> [[RowMenuEntry]])?
  /// Runs one of Open With ▸'s entries.
  var perform: (RowMenuEntry) -> Void = { _ in }

  var body: some View {
    if let url {
      let openWith = self.openWith?() ?? []
      if !openWith.isEmpty {
        Menu {
          ForEach(Array(openWith.enumerated()), id: \.offset) { index, group in
            if index > 0 { Divider() }
            ForEach(Array(group.enumerated()), id: \.offset) { _, entry in
              Button(entry.title) { perform(entry) }
            }
          }
        } label: {
          Self.label(AppModel.openWithTitle, .openWith)
        }
      }
      Button { AppModel.revealInFinder(url) } label: {
        Self.label(Self.showInFinderTitle, .showInFinder)
      }
    }
  }

  /// The item's title with its command's symbol (062014), as a row's menu draws it.
  @ViewBuilder private static func label(_ title: String, _ command: RowCommand) -> some View {
    if let symbol = command.symbol {
      Label(title, systemImage: symbol)
    } else {
      Text(title)
    }
  }
}
