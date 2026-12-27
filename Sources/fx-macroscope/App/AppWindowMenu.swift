import AppKit

/// The Window menu's Scratch Macrospace item (19 Nov): it brings the scratch macrospace's
/// window to the front, opening it when it's closed (`WindowManager.openScratchMacroSpace`).
/// Since the tour's finding 47 it heads AppKit's list of open windows, with the `scribble`
/// icon and a tick while the scratch window is main; the scratch window itself is left out
/// of AppKit's list (`WindowManager.excludeScratchFromWindowsMenu`), so it is listed once.
/// App-lifetime, like the other menus' owners: the menu bar is built once, and the item's
/// target is this object. It is the Window menu's delegate, to place the item; the rest of
/// the menu stays AppKit's.
@MainActor
final class WindowMenuOwner: NSObject, NSMenuItemValidation, NSMenuDelegate {
  static let scratchTitle = "Scratch Macrospace"
  /// The item's icon, an SF Symbol: a scrawled line.
  static let scratchSymbol = "scribble"

  private weak var manager: WindowManager?
  /// The main window, read as the item validates; tests give their own (`NSApp.mainWindow`
  /// is nil in a test run).
  var mainWindow: () -> NSWindow? = { NSApp?.mainWindow }
  /// The item `MainMenu.build(scratch:)` puts in the Window menu.
  let scratchItem = NSMenuItem(title: WindowMenuOwner.scratchTitle, action: nil, keyEquivalent: "")
  /// The separator above the item while AppKit lists no window (with windows listed,
  /// AppKit's own separator is above them, and so above the item).
  private let separator = NSMenuItem.separator()

  init(manager: WindowManager) {
    self.manager = manager
    super.init()
    scratchItem.action = #selector(showScratchMacroSpace)
    scratchItem.image = NSImage(
      systemSymbolName: Self.scratchSymbol, accessibilityDescription: Self.scratchTitle)
    // An explicit target: validation and the action come here, never via the responder
    // chain.
    scratchItem.target = self
  }

  func validateMenuItem(_ item: NSMenuItem) -> Bool {
    switch item.action {
    case #selector(showScratchMacroSpace):
      // A minimised scratch window isn't main, so it shows no mark.
      item.state = manager?.isScratchMain(mainWindow()) == true ? .on : .off
      return manager?.canMakeScratch == true
    default: return item.isEnabled
    }
  }

  /// Puts the item at the head of AppKit's window list: just before its first window item
  /// (action `makeKeyAndOrderFront:`), or, with none listed, last, after a separator of its
  /// own. AppKit adds and removes its window items outside `menuNeedsUpdate`, so the item
  /// and that separator come out first, each time: one separator above the item, always.
  func place(in menu: NSMenu) {
    // An item can be in one menu only: out of whichever holds it.
    for item in [scratchItem, separator] { item.menu?.removeItem(item) }
    let windowItem = #selector(NSWindow.makeKeyAndOrderFront(_:))
    if let index = menu.items.firstIndex(where: { $0.action == windowItem }) {
      menu.insertItem(scratchItem, at: index)
    } else {
      menu.addItem(separator)
      menu.addItem(scratchItem)
    }
  }

  func menuNeedsUpdate(_ menu: NSMenu) { place(in: menu) }

  @objc private func showScratchMacroSpace() { manager?.openScratchMacroSpace() }
}
