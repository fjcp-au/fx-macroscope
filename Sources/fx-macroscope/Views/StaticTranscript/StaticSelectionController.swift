import AppKit
import MacsSharedCore

/// What the selection reads of the transcript's rows: `StaticTranscriptController`.
@MainActor
protocol StaticSelectionSource: AnyObject {
  /// The rows in order, and their places in the document (the same count once laid out).
  var selectionOrder: [TranscriptRowID] { get }
  var selectionPlacements: [StaticTranscriptStack.Placement] { get }
  /// What a row offers a selection.
  func selectionUnit(_ id: TranscriptRowID) -> StaticSelectionUnit
  /// The row's frame in the document.
  func selectionFrame(_ id: TranscriptRowID) -> CGRect?
}

/// Selecting the static transcript's text with the mouse, and copying it (backlog
/// 20261121114157, macs/designer's design of 22 Nov).
///
/// - **The rows stay images and take no events:** the scroll view hands each mouse-down
///   here (`handleMouseDown`), which follows the drag itself (`nextEvent`) only while the
///   button is down; nothing tracks the pointer otherwise.
/// - **The text comes from the rows:** each says what it drew and where
///   (`StaticSelectableRow`), and TextKit lays out only the pieces a click or a highlight
///   touches (`StaticTextLayout`).
/// - **No row is drawn again for a selection:** one overlay, above the rows in the
///   selection colour at `overlayAlpha` (the human's bubble is opaque, so a highlight
///   beneath it would not show), covering the selected text of the mounted rows only.
/// - **A plain click is today's:** no selection, and the pane's composer takes the keyboard.
/// - **No drag, double- or triple-click selects** (020349): the mockup's entries are buttons, with
///   the pointing hand over them; ⌘A and the menu's Copy items stay.
/// - **Off (`StaticSelectionSetting`), a click is exactly today's;** the next click clears a
///   selection made while it was on.
@MainActor
final class StaticSelectionController {
  enum Granularity { case character, word, paragraph }

  /// The selection: where it started (a word or paragraph spans `anchorStart` to
  /// `anchorEnd`), where it reaches to, and by what it grows.
  struct Selection: Equatable {
    var anchorStart: StaticTextPosition
    var anchorEnd: StaticTextPosition
    var head: StaticTextPosition
    var granularity: Granularity
  }

  weak var source: StaticSelectionSource?
  let document: StaticTranscriptDocument
  /// Today's click: the pane's composer takes the keyboard.
  var onClick: (() -> Void)?
  /// A plain press's point: the container notes what is there (a link, a tool row's title
  /// line), as the rows may move before the release. Not called for a shift-press or the
  /// second press of a double-click.
  var onPress: ((CGPoint) -> Void)?
  /// A plain click's release point, after `onClick`: the container acts on what it noted at
  /// the press, if that is still under the pointer. Not called for a drag, a shift-click or
  /// a double-click's second press (its first press is a plain click, and acts).
  var onPlainClick: ((CGPoint) -> Void)?
  /// The human's own movement (an autoscroll during a drag): it holds the transcript.
  var onUserEvent: (() -> Void)?
  /// Whether selection is on; read at each click.
  var isEnabled: () -> Bool = { StaticSelectionSetting.isOn }

  private(set) var selection: Selection?
  /// The press of a plain click, until the drag moves far enough to select.
  private var pressPoint: CGPoint?
  /// Whether the press was plain (no shift), so its release may act.
  private var pressActs = false
  private let overlay = StaticSelectionOverlay()
  private var layouts: [ObjectIdentifier: StaticTextLayout] = [:]
  private var observers: [NSObjectProtocol] = []

  /// How far a press may move and still be a click.
  static let clickSlop: CGFloat = 3
  static let layoutCacheLimit = 64
  static let overlayAlpha: CGFloat = 0.4
  static let atomicRadius: CGFloat = 4

  init(document: StaticTranscriptDocument) {
    self.document = document
  }

  var hasSelection: Bool { selection != nil }
  /// The overlay, while there is a selection: for tests.
  var overlayView: NSView? { overlay.superview == nil ? nil : overlay }

  // MARK: The mouse

  /// A mouse-down on the transcript: false (selection off) leaves it to the scroll view as
  /// before; true when it was handled here, the drag followed to the mouse-up.
  func handleMouseDown(_ event: NSEvent) -> Bool {
    guard isEnabled() else {
      clear()
      return false
    }
    guard let window = document.window else { return false }
    begin(
      at: document.convert(event.locationInWindow, from: nil), clickCount: event.clickCount,
      // ⇧⌘ follows a link as a plain press does (045514): ⇧ extends only without ⌘.
      shift: LinkClick.extendsSelection(event.modifierFlags))
    var last = event
    var periodic = false
    loop: while let next = window.nextEvent(matching: [.leftMouseDragged, .leftMouseUp, .periodic]) {
      switch next.type {
      case .leftMouseDragged:
        last = next
      case .periodic:
        break
      default:
        last = next
        break loop
      }
      let point = document.convert(last.locationInWindow, from: nil)
      if !document.visibleRect.contains(point) {
        onUserEvent?()
        document.autoscroll(with: last)
        if !periodic {
          NSEvent.startPeriodicEvents(afterDelay: 0.1, withPeriod: 0.05)
          periodic = true
        }
      }
      drag(to: document.convert(last.locationInWindow, from: nil))
    }
    if periodic { NSEvent.stopPeriodicEvents() }
    end(at: document.convert(last.locationInWindow, from: nil))
    return true
  }

  /// The press: a click (count 1) starts a selection there, or extends one with shift; a
  /// double-click selects the word, a triple-click the paragraph.
  func begin(at point: CGPoint, clickCount: Int, shift: Bool) {
    pressActs = clickCount <= 1 && !shift
    if pressActs { onPress?(point) }
    guard let position = position(at: point) else {
      pressPoint = point
      return
    }
    if clickCount <= 1 {
      if shift, var extended = selection {
        extended.head = position
        selection = extended
        pressPoint = nil
        updateOverlay()
      } else {
        pressPoint = point
      }
      return
    }
    // No text selection by the mouse (020349, the mockup): a double- or triple-click selects
    // nothing; its first press was a plain click, and acted.
    pressPoint = nil
  }

  /// The drag: a plain press that moves past `clickSlop` is no longer a click, and selects
  /// nothing (020349: every entry is a button; the menu's Copy items copy).
  func drag(to point: CGPoint) {
    guard let press = pressPoint, hypot(point.x - press.x, point.y - press.y) >= Self.clickSlop
    else { return }
    pressPoint = nil
    pressActs = false
  }

  /// The release, at `point` (the document's coordinates; nil, where it was pressed): a
  /// click clears the selection and gives the composer the keyboard, as today, and a plain
  /// one acts; a selection takes the keyboard itself, for ⌘C.
  func end(at point: CGPoint? = nil) {
    if let press = pressPoint {
      pressPoint = nil
      let acts = pressActs
      pressActs = false
      clear()
      onClick?()
      if acts { onPlainClick?(point ?? press) }
      return
    }
    pressActs = false
    guard selection != nil else { return }
    if document.window?.firstResponder !== document {
      document.window?.makeFirstResponder(document)
    }
    updateOverlay()
  }

  // MARK: The selection

  /// Everything, from the first row to the last (⌘A).
  func selectAll() {
    guard let source, let first = source.selectionOrder.first, let last = source.selectionOrder.last else { return }
    let start = StaticTextPosition(row: first, piece: 0, offset: 0)
    selection = Selection(
      anchorStart: start, anchorEnd: start, head: endPosition(of: last), granularity: .character)
    updateOverlay()
  }

  func clear() {
    guard selection != nil || overlay.superview != nil || !observers.isEmpty else { return }
    selection = nil
    pressPoint = nil
    layouts = [:]
    overlay.removeFromSuperview()
    for observer in observers { NotificationCenter.default.removeObserver(observer) }
    observers = []
  }

  /// A row is about to go (`order` still lists it): a selection that holds it is cleared.
  func rowRemoved(_ id: TranscriptRowID) {
    guard let span = orderedSpan(), let order = source?.selectionOrder,
      let index = order.firstIndex(of: id)
    else { return }
    if index >= span.start.row, index <= span.end.row { clear() }
  }

  /// The rows' widths changed: the layouts go, and the overlay follows the relayout.
  func widthChanged() {
    guard selection != nil else { return }
    layouts = [:]
  }

  /// The selected text (what ⌘C copies); empty with no selection.
  var selectedText: String {
    guard let source, let span = orderedSpan() else { return "" }
    let order = source.selectionOrder
    let units = (span.start.row...span.end.row).map { source.selectionUnit(order[$0]) }
    return StaticSelectionText.assemble(
      rows: units,
      from: .init(row: 0, piece: span.start.piece, offset: span.start.offset),
      to: .init(row: span.end.row - span.start.row, piece: span.end.piece, offset: span.end.offset))
  }

  /// Puts the selected text on the general pasteboard, as plain text.
  func copy(to board: NSPasteboard = .general) {
    let text = selectedText
    guard !text.isEmpty else { return }
    board.clearContents()
    board.setString(text, forType: .string)
  }

  /// The selection's two ends in order, by row index.
  private func orderedSpan() -> (start: StaticSelectionText.Point, end: StaticSelectionText.Point)? {
    guard let selection, let order = source?.selectionOrder else { return nil }
    func point(_ position: StaticTextPosition) -> StaticSelectionText.Point? {
      order.firstIndex(of: position.row).map { .init(row: $0, piece: position.piece, offset: position.offset) }
    }
    guard let anchorStart = point(selection.anchorStart), let anchorEnd = point(selection.anchorEnd),
      let head = point(selection.head)
    else { return nil }
    if head < anchorStart {
      let start = expand(selection.head, by: selection.granularity).start
      return (point(start) ?? head, anchorEnd)
    }
    guard selection.granularity != .character else { return (anchorStart, max(head, anchorEnd)) }
    if head <= anchorEnd { return (anchorStart, anchorEnd) }
    // A head after the anchor ends the word or paragraph of the character before it, not
    // the space or line end after it.
    var before = selection.head
    before.offset = max(before.offset - 1, 0)
    let end = expand(before, by: selection.granularity).end
    return (anchorStart, max(point(end) ?? head, anchorEnd))
  }

  // MARK: Positions

  /// The text position at a point of the document: in a gap, the next row's start; above
  /// every row the first's start, below every row the last's end.
  func position(at point: CGPoint) -> StaticTextPosition? {
    guard let source else { return nil }
    let order = source.selectionOrder
    let placements = source.selectionPlacements
    guard !order.isEmpty, placements.count == order.count else { return nil }
    let hit = StaticTranscriptStack.rows(placements, from: point.y, to: point.y)
    if let index = hit.first(where: { placements[$0].height > 0 }) {
      return position(in: order[index], at: point)
    }
    if let next = placements.indices.first(where: { placements[$0].height > 0 && placements[$0].top >= point.y }) {
      return StaticTextPosition(row: order[next], piece: 0, offset: 0)
    }
    guard let last = placements.indices.last(where: { placements[$0].height > 0 }) else { return nil }
    return endPosition(of: order[last])
  }

  private func position(in id: TranscriptRowID, at point: CGPoint) -> StaticTextPosition {
    guard let frame = source?.selectionFrame(id) else { return StaticTextPosition(row: id, piece: 0, offset: 0) }
    let local = CGPoint(x: point.x - frame.minX, y: point.y - frame.minY)
    guard case .pieces(let pieces) = source?.selectionUnit(id), !pieces.isEmpty else {
      // Whole: its start in its first half (across a one-line row, down a taller one).
      let isOneLine = frame.height < 24
      let past = isOneLine ? local.x >= frame.width / 2 : local.y >= frame.height / 2
      return StaticTextPosition(row: id, piece: 0, offset: past ? 1 : 0)
    }
    let index: Int
    if let inside = pieces.firstIndex(where: { $0.rect.contains(local) }) {
      index = inside
    } else if let nearest = pieces.indices
      .filter({ pieces[$0].rect.minY <= local.y && local.y < pieces[$0].rect.maxY })
      .min(by: { distance(local.x, pieces[$0].rect) < distance(local.x, pieces[$1].rect) })
    {
      index = nearest
    } else if let above = pieces.indices.last(where: { pieces[$0].rect.minY <= local.y }) {
      return StaticTextPosition(row: id, piece: above, offset: pieces[above].length)
    } else {
      return StaticTextPosition(row: id, piece: 0, offset: 0)
    }
    let piece = pieces[index]
    let inPiece = CGPoint(
      x: min(max(local.x - piece.rect.minX, 0), piece.rect.width),
      y: min(max(local.y - piece.rect.minY, 0), max(piece.rect.height - 1, 0)))
    return StaticTextPosition(row: id, piece: index, offset: layout(piece).index(at: inPiece))
  }

  private func distance(_ x: CGFloat, _ rect: CGRect) -> CGFloat {
    x < rect.minX ? rect.minX - x : (x > rect.maxX ? x - rect.maxX : 0)
  }

  /// A row's end: its last piece's end, or a whole row's far edge.
  private func endPosition(of id: TranscriptRowID) -> StaticTextPosition {
    if case .pieces(let pieces) = source?.selectionUnit(id), let last = pieces.last {
      return StaticTextPosition(row: id, piece: pieces.count - 1, offset: last.length)
    }
    return StaticTextPosition(row: id, piece: 0, offset: 1)
  }

  /// The word or paragraph round a position (a whole row: all of it).
  private func expand(
    _ position: StaticTextPosition, by granularity: Granularity
  ) -> (start: StaticTextPosition, end: StaticTextPosition) {
    guard granularity != .character else { return (position, position) }
    guard case .pieces(let pieces) = source?.selectionUnit(position.row), !pieces.isEmpty else {
      return (
        StaticTextPosition(row: position.row, piece: 0, offset: 0),
        StaticTextPosition(row: position.row, piece: 0, offset: 1)
      )
    }
    let index = min(max(position.piece, 0), pieces.count - 1)
    let layout = layout(pieces[index])
    let range = granularity == .word ? layout.word(at: position.offset) : layout.paragraph(at: position.offset)
    return (
      StaticTextPosition(row: position.row, piece: index, offset: range.location),
      StaticTextPosition(row: position.row, piece: index, offset: range.location + range.length)
    )
  }

  private func layout(_ piece: StaticTextPiece) -> StaticTextLayout {
    let key = ObjectIdentifier(piece.string)
    if let known = layouts[key], known.string === piece.string, known.width == piece.rect.width {
      return known
    }
    if layouts.count >= Self.layoutCacheLimit { layouts.removeAll(keepingCapacity: true) }
    let layout = StaticTextLayout(piece.string, width: piece.rect.width)
    layouts[key] = layout
    return layout
  }

  // MARK: The overlay

  /// Draws the selection over the mounted rows it covers (the rows in view and a viewport
  /// each side): nothing to do with no selection.
  func updateOverlay() {
    guard selection != nil else { return }
    guard let source, let span = orderedSpan() else {
      clear()
      return
    }
    let order = source.selectionOrder
    let placements = source.selectionPlacements
    var rects: [(CGRect, CGFloat)] = []
    if placements.count == order.count, let clip = document.superview {
      let view = clip.bounds
      let near = StaticTranscriptStack.rows(placements, from: view.minY - view.height, to: view.maxY + view.height)
      let lower = max(span.start.row, near.lowerBound)
      let upper = min(span.end.row, near.upperBound - 1)
      if lower <= upper {
        for index in lower...upper {
          rects += highlight(order[index], index: index, span: span)
        }
      }
    }
    if overlay.superview !== document || document.subviews.last !== overlay {
      document.addSubview(overlay, positioned: .above, relativeTo: nil)
      watchKeyWindow()
    }
    overlay.show(rects, color: selectionColor)
  }

  /// One row's highlighted rects, in the document, with their corner radius.
  private func highlight(
    _ id: TranscriptRowID, index: Int,
    span: (start: StaticSelectionText.Point, end: StaticSelectionText.Point)
  ) -> [(CGRect, CGFloat)] {
    guard let source, let frame = source.selectionFrame(id), frame.height > 0 else { return [] }
    let isFirst = index == span.start.row
    let isLast = index == span.end.row
    switch source.selectionUnit(id) {
    case .skipped:
      return []
    case .atomic:
      if isFirst, span.start.offset > 0 { return [] }
      if isLast, span.end.offset <= 0 { return [] }
      return [(frame, Self.atomicRadius)]
    case .pieces(let pieces):
      guard !pieces.isEmpty else { return [] }
      let first = isFirst ? min(max(span.start.piece, 0), pieces.count - 1) : 0
      let last = isLast ? min(max(span.end.piece, 0), pieces.count - 1) : pieces.count - 1
      guard first <= last else { return [] }
      var rects: [(CGRect, CGFloat)] = []
      for index in first...last {
        let piece = pieces[index]
        let lower = isFirst && index == first ? min(max(span.start.offset, 0), piece.length) : 0
        let upper = isLast && index == last ? min(max(span.end.offset, 0), piece.length) : piece.length
        guard lower < upper else { continue }
        for rect in layout(piece).rects(for: NSRange(location: lower, length: upper - lower)) {
          rects.append((rect.offsetBy(dx: frame.minX + piece.rect.minX, dy: frame.minY + piece.rect.minY), 0))
        }
      }
      return rects
    }
  }

  /// The selection colour: emphasized while the transcript has the keyboard in the key window.
  private var selectionColor: NSColor {
    let active = document.window?.isKeyWindow == true && document.window?.firstResponder === document
    return active ? .selectedTextBackgroundColor : .unemphasizedSelectedTextBackgroundColor
  }

  /// The transcript took or gave up the keyboard, or its window did: the colour follows.
  func responderChanged() {
    guard selection != nil else { return }
    overlay.recolor(selectionColor)
  }

  private func watchKeyWindow() {
    guard observers.isEmpty, let window = document.window else { return }
    for name in [NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification] {
      observers.append(
        NotificationCenter.default.addObserver(forName: name, object: window, queue: .main) { [weak self] _ in
          MainActor.assumeIsolated { self?.responderChanged() }
        })
    }
  }
}

/// The selection's highlight: one shape layer over the selected rects, taking no events.
@MainActor
final class StaticSelectionOverlay: NSView {
  private let shape = CAShapeLayer()

  override init(frame: NSRect) {
    super.init(frame: frame)
    wantsLayer = true
    layerContentsRedrawPolicy = .never
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("not from a nib") }

  override func makeBackingLayer() -> CALayer { shape }

  nonisolated override var isFlipped: Bool { true }
  nonisolated override func hitTest(_ point: NSPoint) -> NSView? { nil }

  private var color: NSColor = .selectedTextBackgroundColor

  /// Covers just the rects (in its superview's coordinates).
  func show(_ rects: [(CGRect, CGFloat)], color: NSColor) {
    let union = rects.reduce(CGRect.null) { $0.union($1.0) }
    guard !union.isNull, !union.isEmpty else {
      isHidden = true
      return
    }
    isHidden = false
    let bounds = union.integral
    if frame != bounds { frame = bounds }
    let path = CGMutablePath()
    for (rect, radius) in rects {
      let local = rect.offsetBy(dx: -bounds.minX, dy: -bounds.minY)
      if radius > 0 {
        path.addRoundedRect(in: local, cornerWidth: radius, cornerHeight: radius)
      } else {
        path.addRect(local)
      }
    }
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    shape.path = path
    CATransaction.commit()
    recolor(color)
  }

  func recolor(_ color: NSColor) {
    self.color = color
    var resolved: CGColor = color.cgColor
    effectiveAppearance.performAsCurrentDrawingAppearance {
      resolved = color.withAlphaComponent(StaticSelectionController.overlayAlpha).cgColor
    }
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    shape.fillColor = resolved
    CATransaction.commit()
  }

  override func viewDidChangeEffectiveAppearance() {
    super.viewDidChangeEffectiveAppearance()
    recolor(color)
  }
}
