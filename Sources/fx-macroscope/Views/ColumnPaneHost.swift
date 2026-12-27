import AppKit
import MacsModel
import MacsTerminal
import SwiftUI

/// A running agent's pane in a column: the column takes the pane's view from the deck,
/// which gives it up while the agent is placed in a column (`AppModel.deckHolds`).
struct ColumnPaneHost: NSViewRepresentable {
  let pane: SessionPane
  /// Drawn: a column, or the tab in front.
  let shown: Bool
  /// The column's window: which of the pane's views it holds (macs-17).
  let windowID: UUID
  /// The column's close and title drag, for the pane's header (044915); nil in a tab.
  var chrome: ColumnChrome?

  func makeNSView(context: Context) -> ColumnPaneContainer { ColumnPaneContainer() }

  func updateNSView(_ container: ColumnPaneContainer, context: Context) {
    container.adopt(pane, shown: shown, windowID: windowID, chrome: chrome)
  }

  static func dismantleNSView(_ container: ColumnPaneContainer, coordinator: ()) { container.release() }
}

/// Holds one pane's view, pinned to its edges.
final class ColumnPaneContainer: NSView {
  private weak var pane: (any SessionPane)?
  /// The view of the pane it holds, to say it's shown no more when it lets it go.
  private weak var heldView: NSView?
  /// The window the column is in: which of the pane's views it holds
  /// (`SessionPane.view(in:)`).
  private var windowID: UUID?
  /// The column's chrome it handed the pane's view (044915), to take back on release.
  private var chrome: ColumnChrome?

  /// Takes the pane's view, unless it holds it already, and shows or hides it.
  ///
  /// - **Hidden** (a tab behind the front one): AppKit moves the keyboard off a hidden
  ///   view, so typing never goes to an agent out of sight.
  /// - **Shown** (first adopted, or come to the front): the pane takes the keyboard.
  ///
  /// - **The chrome** (044915) goes to an agent's view, whose header is the column's.
  func adopt(
    _ pane: SessionPane, shown: Bool, windowID: UUID? = nil, chrome: ColumnChrome? = nil
  ) {
    if let held = self.pane, held !== pane || self.windowID != windowID { release() }
    self.pane = pane
    self.windowID = windowID
    let view = pane.view(in: windowID)
    (pane as? ProtocolPane)?.setWindowPanels(nil, for: view)
    heldView = view
    self.chrome = chrome
    if let folder = view as? FolderPaneView, folder.columnChrome?.showing != chrome?.showing {
      folder.columnChrome = chrome
    }
    let embedding = view.superview !== self
    if embedding {
      view.removeFromSuperview()
      view.isHidden = false
      view.translatesAutoresizingMaskIntoConstraints = false
      addSubview(view)
      NSLayoutConstraint.activate([
        view.leadingAnchor.constraint(equalTo: leadingAnchor),
        view.trailingAnchor.constraint(equalTo: trailingAnchor),
        view.topAnchor.constraint(equalTo: topAnchor),
        view.bottomAnchor.constraint(equalTo: bottomAnchor),
      ])
    }
    let showing = shown && (embedding || isHidden)
    if embedding || isHidden == shown {
      isHidden = !shown
      pane.setShown(shown, view: view, by: self)
    }
    guard showing else { return }
    // As the deck does: a turn later, sized; not while the list has the keyboard.
    DispatchQueue.main.async { [weak self, weak pane] in
      guard let self, let pane, pane.view(in: self.windowID).superview === self, !self.isHidden,
        !SidebarClickFocus.listHasFocus(in: self.window)
      else { return }
      pane.viewDidEmbed(in: self.windowID)
    }
  }

  /// Gives the view up, if it is still here: the deck may have taken it back already.
  /// Either way the column shows it no more (macs-17).
  func release() {
    if let pane, let view = heldView {
      pane.setShown(false, view: view, by: self)
      if view.superview === self { view.removeFromSuperview() }
      // Another column may have handed it its own chrome since.
      if let folder = view as? FolderPaneView, let chrome,
        folder.columnChrome?.showing == chrome.showing
      {
        folder.columnChrome = nil
      }
    }
    pane = nil
    heldView = nil
    chrome = nil
  }
}
