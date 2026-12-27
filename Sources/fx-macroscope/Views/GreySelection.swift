import AppKit
import SwiftUI

/// Keeps a SwiftUI sidebar list's selection neutral grey, never the accent colour (macs-3,
/// item 005451): Favourites' icons are blue, and a blue highlight hid them.
///
/// - **What AppKit does:** while the list has the keyboard in the key window, its row views
///   are emphasized, and the selected one is filled in the accent colour, its words white.
///   Unemphasized, the selection is the grey Finder's sidebar shows while it hasn't the
///   keyboard, and the words and icons keep their colours.
/// - **What this does:** sets every row view of the list unemphasized whenever AppKit may
///   have emphasized it: the keyboard moving, the window becoming or stopping being key, the
///   selection changing, the rows changing or scrolling, and each SwiftUI update.
/// - **Neither `.tint` nor the accent colour reaches it:** the list's fill is AppKit's
///   (tested, macs-3).
/// - **Use:** `.background(GreySelection())` on the `List`; the list is the nearest table
///   around it.
struct GreySelection: NSViewRepresentable {
  func makeNSView(context: Context) -> Watcher { Watcher() }

  func updateNSView(_ view: Watcher, context: Context) { view.calmSoon() }

  /// Finds the list's table, and calms its rows on every change that may emphasize them.
  @MainActor final class Watcher: NSView {
    private weak var table: NSTableView?
    private var responderWatch: NSKeyValueObservation?
    private var observers: [NSObjectProtocol] = []

    override func viewDidMoveToWindow() {
      super.viewDidMoveToWindow()
      watch()
    }

    /// Unemphasizes every row view the list has now.
    func calm() {
      guard let table = table ?? find() else { return }
      table.enumerateAvailableRowViews { view, _ in
        if view.isEmphasized { view.isEmphasized = false }
      }
    }

    /// Calms now and again on the main queue's next turn, after AppKit's own update.
    func calmSoon() {
      calm()
      DispatchQueue.main.async { [weak self] in self?.calm() }
    }

    private func watch() {
      stop()
      guard let window else { return }
      responderWatch = window.observe(\.firstResponder) { [weak self] _, _ in
        MainActor.assumeIsolated { self?.calmSoon() }
      }
      for name in [NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification] {
        listen(name, object: window)
      }
      calmSoon()
    }

    /// The nearest table around this view: the list's.
    private func find() -> NSTableView? {
      var ancestor = superview
      while let view = ancestor {
        if let found = Self.table(in: view) {
          table = found
          listen(NSTableView.selectionDidChangeNotification, object: found)
          listen(NSView.frameDidChangeNotification, object: found)
          // A row scrolled back into view gets a new row view, emphasized.
          if let clip = found.enclosingScrollView?.contentView {
            clip.postsBoundsChangedNotifications = true
            listen(NSView.boundsDidChangeNotification, object: clip)
          }
          return found
        }
        ancestor = view.superview
      }
      return nil
    }

    private static func table(in view: NSView) -> NSTableView? {
      if let table = view as? NSTableView { return table }
      return view.subviews.lazy.compactMap(table(in:)).first
    }

    private func listen(_ name: Notification.Name, object: AnyObject) {
      observers.append(
        NotificationCenter.default.addObserver(forName: name, object: object, queue: .main) {
          [weak self] _ in
          MainActor.assumeIsolated { self?.calmSoon() }
        })
    }

    private func stop() {
      responderWatch = nil
      for observer in observers { NotificationCenter.default.removeObserver(observer) }
      observers = []
      table = nil
    }
  }
}
