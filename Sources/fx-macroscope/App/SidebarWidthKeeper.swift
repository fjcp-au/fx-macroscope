import AppKit
import MacsModel

/// Remembers a window's sidebar width for its macrospace (v1.95.1, the human: "it forgets
/// the sidebar's width, and I have to resize it every time"). This Mac's own, as the
/// window's frame is: kept in `MacroSpaceSettings` under the macrospace's key, never in
/// the macrospace. The keeper works on the window's `NSSplitView` (its split view
/// controller's, `MainSplitViewController`, since macs-3): it sets the divider when the
/// macrospace opens, and records each move of it after that (a collapsed or squeezed
/// sidebar isn't a width to keep). The width kept is the list's (column 1), the column
/// just before the detail, since macs-3's Favourites column came first (AppKit 4).
/// Favourites (column 0, when the split has one) is kept too (macs-7, tour finding 81):
/// its width as dragged, and whether it is hidden. Since macs-21 each window keeps its own
/// hidden or shown (`MacroWindow.favouritesHidden`); the macrospace's is the last choice made,
/// for a window with none of its own yet. Since macs-22 each window keeps its own widths
/// too (`MacroWindow.navigationWidth`, `favouritesWidth`, saved in its record); the
/// settings are read for a window with none, and written only without a layout file
/// (`writesSettings`).
@MainActor
final class SidebarWidthKeeper: NSObject {
  let key: String
  let settings: MacroSpaceSettings
  /// Whether the widths and Favourites' hiding go to the settings too: only while the
  /// macrospace has no layout file (the tests).
  let writesSettings: Bool
  private(set) weak var splitView: NSSplitView?
  /// Set while the keeper moves the divider itself, so the move isn't recorded.
  private var restoring = false

  /// Narrower than this is no sidebar to keep (a collapse, a squeeze while hiding).
  static let minimumWidth: CGFloat = 150
  /// The detail a restored sidebar leaves at least (M1): a width saved in a wider
  /// window is narrowed to leave this much. The split's own narrowest detail, so a width
  /// that can be dragged to comes back as it was (macs/reviewer, macs-4).
  static var detailMinimum: CGFloat { MainSplitViewController.detailMinimum }

  init(key: String, settings: MacroSpaceSettings, writesSettings: Bool = true) {
    self.key = key
    self.settings = settings
    self.writesSettings = writesSettings
  }

  /// The window's part, through its split view controller; nil for a bare split.
  private var macroWindow: MacroWindow? {
    (splitView?.delegate as? MainSplitViewController)?.macroWindow
  }

  /// Finds the window's split view (laying the window out first, so SwiftUI has built
  /// it), puts the saved width back, then follows the divider. A window not built yet is
  /// tried again on the next turn of the run loop.
  func attach(to window: NSWindow, retries: Int = 3) {
    window.contentView?.layoutSubtreeIfNeeded()
    guard let content = window.contentView, let split = Self.splitView(in: content) else {
      guard retries > 0 else { return }
      DispatchQueue.main.async { [weak self, weak window] in
        guard let self, let window else { return }
        self.attach(to: window, retries: retries - 1)
      }
      return
    }
    splitView = split
    // A restored window's navigation list may be hidden (macs-22); its controller was
    // built before the record was put back.
    if let controller = split.delegate as? MainSplitViewController,
      let item = controller.navigationItem, item.isCollapsed != controller.macroWindow.navigationHidden
    {
      item.isCollapsed = controller.macroWindow.navigationHidden
    }
    restoreFavourites(in: split)
    (split.delegate as? MainSplitViewController)?.favouritesSettled = { [weak self] in
      self?.recordFavourites()
    }
    if let saved = macroWindow?.navigationWidth.map({ CGFloat($0) }) ?? settings.sidebarWidth(for: key),
      let width = WindowPlacement.sidebarWidth(
        saved: saved,
        windowWidth: split.bounds.width - Self.listStart(in: split) - split.dividerThickness,
        minimum: Self.minimumWidth,
        detailMinimum: Self.detailMinimum)
    {
      // Moving the divider shows a hidden list: a window opened on an item, or a restored
      // one, would start with its navigation shown (082901). Its width is set while it
      // shows, for when it is shown again, then it is hidden again, before the keeper
      // follows the divider.
      if let item = (split.delegate as? MainSplitViewController)?.navigationItem, item.isCollapsed {
        item.isCollapsed = false
        restore(width)
        item.isCollapsed = true
      } else {
        restore(width)
      }
    }
    // A selector observer: the center drops it when the keeper goes.
    NotificationCenter.default.removeObserver(self)
    NotificationCenter.default.addObserver(
      self, selector: #selector(splitViewResized(_:)),
      name: NSSplitView.didResizeSubviewsNotification, object: split)
  }

  @objc private func splitViewResized(_ note: Notification) {
    record()
    recordFavourites()
    // A drag can hide a column too, as the menu does.
    (splitView?.delegate as? MainSplitViewController)?.keepHidden()
  }

  // MARK: Favourites (column 0)

  /// Favourites' split item, when the split is a split view controller's with a column
  /// before the list; nil for a split with none.
  static func favouritesItem(in split: NSSplitView) -> NSSplitViewItem? {
    guard let index = keptIndex(in: split), index > 0 else { return nil }
    return (split.delegate as? NSSplitViewController)?.splitViewItems.first
  }

  /// Favourites' width now, or nil while it's hidden (or collapsing).
  var favouritesWidth: CGFloat? {
    guard let split = splitView, let item = Self.favouritesItem(in: split), !item.isCollapsed
    else { return nil }
    let column = split.arrangedSubviews[0]
    guard !split.isSubviewCollapsed(column), !column.isHidden else { return nil }
    return column.frame.width
  }

  /// Puts Favourites back as it was: hidden (by the window's own choice, else the
  /// macrospace's), or at its saved width within its limits.
  private func restoreFavourites(in split: NSSplitView) {
    guard let item = Self.favouritesItem(in: split) else { return }
    let controller = split.delegate as? MainSplitViewController
    restoring = true
    defer {
      restoring = false
      controller?.keepHidden()
    }
    if controller?.macroWindow.favouritesHidden ?? settings.favouritesHidden(for: key) {
      item.isCollapsed = true
    } else if let saved = controller?.macroWindow.favouritesWidth.map({ CGFloat($0) })
      ?? settings.favouritesWidth(for: key)
    {
      let width = MainSplitViewController.clamp(
        saved, from: item.minimumThickness, to: item.maximumThickness)
      split.setPosition(width, ofDividerAt: 0)
    }
    split.layoutSubtreeIfNeeded()
  }

  /// Saves whether Favourites is hidden and, while it shows, its width. Nothing is
  /// recorded while View › Hide Favourites slides it: the controller calls back when done.
  func recordFavourites() {
    guard !restoring, let split = splitView, let item = Self.favouritesItem(in: split) else {
      return
    }
    if (split.delegate as? MainSplitViewController)?.favouritesAnimating == true { return }
    if writesSettings, settings.favouritesHidden(for: key) != item.isCollapsed {
      settings.setFavouritesHidden(item.isCollapsed, for: key)
    }
    guard let width = favouritesWidth, width >= item.minimumThickness else { return }
    if let window = macroWindow, window.favouritesWidth.map({ abs($0 - Double(width)) >= 0.5 }) ?? true {
      window.favouritesWidth = Double(width.rounded())
    }
    guard writesSettings,
      settings.favouritesWidth(for: key).map({ abs($0 - width) >= 0.5 }) ?? true
    else { return }
    settings.setFavouritesWidth(width.rounded(), for: key)
  }

  /// The kept column: the one just before the detail (the list), or nil with no detail.
  static func keptIndex(in split: NSSplitView) -> Int? {
    let count = split.arrangedSubviews.count
    return count > 1 ? count - 2 : nil
  }

  /// Where the kept column starts: after any column before it (Favourites, when showing).
  static func listStart(in split: NSSplitView) -> CGFloat {
    guard let index = keptIndex(in: split), index > 0 else { return 0 }
    return split.arrangedSubviews[index].frame.minX
  }

  /// The column's width now, or nil while it's hidden.
  var width: CGFloat? {
    guard let split = splitView, let index = Self.keptIndex(in: split) else { return nil }
    let column = split.arrangedSubviews[index]
    guard !split.isSubviewCollapsed(column), !column.isHidden else { return nil }
    return column.frame.width
  }

  /// Moves the column's trailing divider so it is `width` wide.
  func restore(_ width: CGFloat) {
    guard let split = splitView, let index = Self.keptIndex(in: split) else { return }
    restoring = true
    split.setPosition(Self.listStart(in: split) + width, ofDividerAt: index)
    split.layoutSubtreeIfNeeded()
    restoring = false
  }

  /// Saves the sidebar's width, when it's showing and wide enough to be one.
  func record() {
    guard !restoring, let width, width >= Self.minimumWidth else { return }
    if (splitView?.delegate as? MainSplitViewController)?.navigationAnimating == true { return }
    if let window = macroWindow, window.navigationWidth.map({ abs($0 - Double(width)) >= 0.5 }) ?? true {
      window.navigationWidth = Double(width.rounded())
    }
    guard writesSettings,
      settings.sidebarWidth(for: key).map({ abs($0 - width) >= 0.5 }) ?? true
    else { return }
    settings.setSidebarWidth(width.rounded(), for: key)
  }

  /// The first split view under `view`, breadth first: the window's own, not one inside
  /// a pane.
  static func splitView(in view: NSView) -> NSSplitView? {
    var queue = [view]
    while !queue.isEmpty {
      let next = queue.removeFirst()
      if let split = next as? NSSplitView, split.isVertical { return split }
      queue.append(contentsOf: next.subviews)
    }
    return nil
  }
}
