import AppKit
import MacsModel

/// A window's detail as a drop target (macs-27, `AppModel+ColumnDrops.swift`): the root of
/// its `DetailContainerController`, under the selected item's row.
///
/// - **Takes** one row or column header of this macrospace (the private type), or one file
///   URL from the Finder on a row; refuses the rest, with the no-drop cursor.
/// - **Where it lands** is worked out as the row view lays the row out (`AppModel.dropSpot`,
///   153923).
/// - **A view under the pointer** registered for the same type (a terminal taking a file
///   URL) takes the drop first, as AppKit picks the deepest one.
final class ColumnDropView: NSView {
  private weak var model: AppModel?
  private weak var macroWindow: MacroWindow?

  init(frame: NSRect, model: AppModel, window: MacroWindow) {
    self.model = model
    self.macroWindow = window
    super.init(frame: frame)
    registerForDraggedTypes([ListDragItem.type, .fileURL])
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

  override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
    operation(for: sender)
  }

  override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
    operation(for: sender)
  }

  override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
    guard let model, let macroWindow, let (drop, spot) = resolve(sender) else { return false }
    model.performDrop(drop, at: spot, in: macroWindow)
    return true
  }

  /// Move for the private type, copy for a file URL (nothing moves on disk), as the source
  /// allows; none for a refused drop.
  private func operation(for sender: NSDraggingInfo) -> NSDragOperation {
    guard resolve(sender) != nil else { return [] }
    let carriesItem = sender.draggingPasteboard.types?.contains(ListDragItem.type) ?? false
    let mask = sender.draggingSourceOperationMask
    for wanted: NSDragOperation in carriesItem ? [.move, .copy, .generic] : [.copy, .generic]
    where mask.contains(wanted) {
      return wanted
    }
    return []
  }

  /// The drop and where it lands; nil when refused (more than one item, or one this window
  /// can't take there).
  private func resolve(_ sender: NSDraggingInfo) -> (ColumnDrop, DropSpot)? {
    guard let model, let macroWindow,
      let items = sender.draggingPasteboard.pasteboardItems, items.count == 1
    else { return nil }
    // The detail's content starts `PanelDivider.grab` in (`DetailView`, item 043519).
    let width = bounds.width - PanelDivider.grab
    let local = convert(sender.draggingLocation, from: nil)
    let x = local.x - PanelDivider.grab
    // From the top: the tree's leaves are laid out downward.
    let point = CGPoint(x: x, y: isFlipped ? local.y : bounds.height - local.y)
    return model.within(macroWindow) {
      guard let spot = model.dropSpot(at: point, size: CGSize(width: width, height: bounds.height))
      else { return nil }
      return model.columnDrop(items[0], at: spot).map { ($0, spot) }
    }
  }
}
