import AppKit
import MacsModel
import SwiftUI

/// A column header's title as a drag source and a right-click menu (macs-27,
/// `AppModel+ColumnDrops.swift`; macs-8, `AppModel+CloseColumn.swift`), laid over the title.
///
/// - **A drag** carries the private type alone (`ListDragItem`, with the view's id), never a
///   file URL, so nothing moves on disk; it moves within the app and does nothing outside.
/// - **Its right-click menu** is Close Column, then Close Other Columns (the other strip
///   columns and the slots; greyed when there are none); Move to ▸ went in macs-8.
/// - **Its help** is the title, as the title's own `.help` would be (no caller gives
///   `ColumnHeaderTitle` another), so a cut-short title still shows its full name.
/// - **It takes every click on the title:** the title has no click of its own, and the
///   header's buttons sit beside it, not under it.
struct ColumnDragHandle: NSViewRepresentable {
  let showing: Showing
  let title: String
  let model: AppModel
  let window: MacroWindow?

  func makeNSView(context: Context) -> ColumnDragHandleView {
    let view = ColumnDragHandleView()
    update(view)
    return view
  }

  func updateNSView(_ view: ColumnDragHandleView, context: Context) {
    update(view)
  }

  private func update(_ view: ColumnDragHandleView) {
    view.showing = showing
    view.title = title
    view.model = model
    view.macroWindow = window
    view.toolTip = title
  }
}

/// The handle's view: a drag past a few points starts the drag; a right-click shows the
/// closing items.
final class ColumnDragHandleView: NSView, NSDraggingSource {
  var showing: Showing?
  var title = ""
  weak var model: AppModel?
  weak var macroWindow: MacroWindow?
  /// How far the pointer goes before a press becomes a drag.
  static let dragThreshold: CGFloat = 3
  private var pressedAt: NSPoint?

  override var mouseDownCanMoveWindow: Bool { false }

  /// Takes a strip column's chrome (044915), for an AppKit header that lays this view over
  /// its title: the column it drags and closes, the title it shows, and its help (`help`,
  /// else the title).
  func take(_ chrome: ColumnChrome, title: String, help: String? = nil) {
    showing = chrome.showing
    self.title = title
    model = chrome.model
    macroWindow = chrome.window
    toolTip = help ?? title
  }

  /// Lays a new handle over `label` in `header`, above everything there; hidden until it
  /// takes a chrome.
  static func over(_ label: NSView, in header: NSView) -> ColumnDragHandleView {
    let handle = ColumnDragHandleView()
    handle.isHidden = true
    handle.translatesAutoresizingMaskIntoConstraints = false
    header.addSubview(handle)
    NSLayoutConstraint.activate([
      handle.leadingAnchor.constraint(equalTo: label.leadingAnchor),
      handle.trailingAnchor.constraint(equalTo: label.trailingAnchor),
      handle.topAnchor.constraint(equalTo: label.topAnchor),
      handle.bottomAnchor.constraint(equalTo: label.bottomAnchor),
    ])
    return handle
  }

  /// Not passed on (no `super`): the title under it does nothing on a click, and passing it
  /// up could start a window drag in place of the column's.
  override func mouseDown(with event: NSEvent) {
    pressedAt = event.locationInWindow
  }

  override func mouseUp(with event: NSEvent) {
    pressedAt = nil
  }

  override func mouseDragged(with event: NSEvent) {
    guard let start = pressedAt else { return }
    let now = event.locationInWindow
    guard hypot(now.x - start.x, now.y - start.y) >= Self.dragThreshold else { return }
    pressedAt = nil
    guard let pasteboardItem = Self.pasteboardItem(of: showing, model: model) else { return }
    let item = NSDraggingItem(pasteboardWriter: pasteboardItem)
    let image = Self.image(of: title)
    let origin = convert(start, from: nil)
    item.setDraggingFrame(
      NSRect(x: origin.x - image.size.width / 2, y: origin.y - image.size.height / 2,
        width: image.size.width, height: image.size.height),
      contents: image)
    beginDraggingSession(with: [item], event: event, source: self)
  }

  /// What a header's drag writes: the private type alone, with the view's id and its item
  /// (nil for an editor, whose key is its view); nil in the empty window.
  @MainActor static func pasteboardItem(of showing: Showing?, model: AppModel?) -> NSPasteboardItem? {
    guard let showing, let macrospace = model?.dragMacrospace else { return nil }
    let key: ItemKey? = if case .item(let key) = showing.item { key } else { nil }
    guard let data = try? JSONEncoder().encode(ListDragItem(macrospace: macrospace, item: key, showing: showing.id))
    else { return nil }
    let written = NSPasteboardItem()
    written.setData(data, forType: ListDragItem.type)
    return written
  }

  /// The drag's image: the title, as the header draws it.
  static func image(of title: String) -> NSImage {
    let size = text(title).size()
    let padded = NSSize(width: ceil(size.width) + 8, height: ceil(size.height) + 4)
    // The handler may run later, off this call: it builds its own text from the title.
    return NSImage(size: padded, flipped: false) { rect in
      let text = ColumnDragHandleView.text(title)
      text.draw(at: NSPoint(x: 4, y: (rect.height - text.size().height) / 2))
      return true
    }
  }

  /// The title as the header draws it: bold, at the system size.
  nonisolated static func text(_ title: String) -> NSAttributedString {
    NSAttributedString(
      string: title,
      attributes: [
        .font: NSFont.boldSystemFont(ofSize: NSFont.systemFontSize),
        .foregroundColor: NSColor.labelColor,
      ])
  }

  func draggingSession(
    _ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext
  ) -> NSDragOperation {
    context == .withinApplication ? .move : []
  }

  // MARK: Closing

  override func menu(for event: NSEvent) -> NSMenu? { closingMenu() }

  /// The header's menu: Close Column, then Close Other Columns, enabled only when there is
  /// another strip column or a slot to close; nil before the view has its column.
  func closingMenu() -> NSMenu? {
    guard let model, let showing else { return nil }
    let menu = NSMenu()
    menu.autoenablesItems = false
    let close = NSMenuItem(title: AppModel.closeColumnTitle, action: #selector(closeColumn), keyEquivalent: "")
    close.target = self
    menu.addItem(close)
    let others = NSMenuItem(
      title: AppModel.closeOtherColumnsTitle, action: #selector(closeOtherColumns), keyEquivalent: "")
    others.target = self
    others.isEnabled = model.canCloseOtherColumns(than: .strip(showing), in: macroWindow ?? model.macroWindow)
    menu.addItem(others)
    return menu
  }

  @objc func closeColumn() {
    guard let model, let showing else { return }
    model.within(macroWindow ?? model.macroWindow) { model.closeColumn(showing) }
  }

  @objc func closeOtherColumns() {
    guard let model, let showing else { return }
    model.closeOtherColumns(than: .strip(showing), in: macroWindow ?? model.macroWindow)
  }
}
