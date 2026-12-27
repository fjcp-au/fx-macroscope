import AppKit
import SwiftUI

/// The explorer's two focus modes (the human, 15 Nov).
///
/// - **Transcript active** (the normal state: the message box blue, the selection grey): a click
///   on a row that isn't selected yet selects it without the list taking focus, so the selection
///   is grey from the start (no blue flash) and the new session's pane takes the keyboard
///   (`PaneDeck`), its message box blue at once.
/// - **Explorer active** (the list is the window's first responder, its selection blue): a click
///   on the already-selected row makes it so; from then on a click on another row, or an arrow
///   key, moves the selection and the list keeps the focus (`PaneDeck` leaves the keyboard
///   alone). Only a click elsewhere (the transcript, the message box) ends it.
///
/// And, as in Finder (item 20261125012942), only a click selects (and so opens) a row:
///
/// - **The triangle** (`SidebarChevronHitArea`) opens or closes the row; the list never sees
///   the click, so the selection stays.
/// - **A right-click** shows the clicked row's own menu (a ring round it, the List's); the
///   selection stays.
/// - **A drag** of a row doesn't select it: a plain click's selection waits for the release
///   (`SidebarClickGate`), and a drag drops it.
struct SidebarClickFocus: NSViewRepresentable {
  let gate: SidebarClickGate

  func makeNSView(context: Context) -> NSView { context.coordinator.anchor }
  func updateNSView(_ view: NSView, context: Context) {}
  func makeCoordinator() -> Coordinator { Coordinator(gate: gate) }

  /// Whether a click at `point` (in `table`'s own coordinates) should select without
  /// focusing: it lands on a row that isn't selected, and the list isn't already the first
  /// responder (explorer-active mode, where the click keeps the focus).
  @MainActor static func shouldRefuseFocus(
    _ table: NSTableView, at point: NSPoint, listFocused: Bool
  ) -> Bool {
    guard !listFocused else { return false }
    let row = table.row(at: point)
    return row >= 0 && !table.isRowSelected(row)
  }

  /// Whether the explorer is active in `window`: its first responder is in the navigator's list.
  /// - The sidebar's list is a source list (`sidebarTable`).
  /// - Column 1's list is a plain `ListOutlineView`, which that check never passed: each
  ///   selection move there gave the shown pane the keyboard (item 20261130033805).
  @MainActor static func listHasFocus(in window: NSWindow?) -> Bool {
    guard let view = window?.firstResponder as? NSView else { return false }
    return sidebarTable(containing: view) != nil || listOutline(containing: view) != nil
  }

  /// Whether `table` itself holds `window`'s keyboard: the question a click in a list asks
  /// (here and in `ListClickFocus`), so the keyboard never follows a click from one column's
  /// list into another's (item 20261130033805).
  @MainActor static func hasFocus(_ table: NSView, in window: NSWindow?) -> Bool {
    (window?.firstResponder as? NSView)?.isDescendant(of: table) ?? false
  }

  /// Column 1's outline, if `view` is in it.
  @MainActor static func listOutline(containing view: NSView?) -> ListOutlineView? {
    var current = view
    while let next = current {
      if let outline = next as? ListOutlineView { return outline }
      current = next.superview
    }
    return nil
  }

  /// The sidebar list's table in the view `hit` (a hit-test result), if `hit` is in one: the
  /// source-list style marks it (the editor's and the terminals' views never are).
  @MainActor static func sidebarTable(containing hit: NSView?) -> NSTableView? {
    var view = hit
    while let current = view {
      if let table = current as? NSTableView {
        return table.style == .sourceList ? table : nil
      }
      view = current.superview
    }
    return nil
  }

  /// The triangle's hit area `hit` is in, if any.
  @MainActor static func chevron(containing hit: NSView?) -> SidebarChevronHitView? {
    var view = hit
    while let current = view {
      if let chevron = current as? SidebarChevronHitView { return chevron }
      if current is NSTableView { return nil }
      view = current.superview
    }
    return nil
  }

  /// How far the pointer moves, pressed, before it is a drag and not a click (AppKit's own
  /// drag threshold is about this).
  static let dragDistance: CGFloat = 3

  /// What a held click is now, from where it was pressed, where the pointer is (both in
  /// screen coordinates) and whether the button is still down.
  enum PressState: Equatable { case waiting, click, drag }

  static func pressState(from pressed: NSPoint, to now: NSPoint, buttonDown: Bool) -> PressState {
    let dx = now.x - pressed.x
    let dy = now.y - pressed.y
    if (dx * dx + dy * dy).squareRoot() > dragDistance { return .drag }
    return buttonDown ? .waiting : .click
  }

  @MainActor final class Coordinator {
    let anchor = NSView()
    let gate: SidebarClickGate
    nonisolated(unsafe) private var monitor: Any?
    /// While a plain click's selection waits, a key settles it as a drag.
    nonisolated(unsafe) private var keyMonitor: Any?
    /// While a plain click's selection waits, the button and pointer are polled: the list's
    /// own tracking loop eats the mouse-up and drag events a monitor would see, but the
    /// timer runs in its mode too.
    nonisolated(unsafe) private var pressTimer: Timer?
    /// Where the press was, in screen coordinates.
    private var pressedAt: NSPoint = .zero

    init(gate: SidebarClickGate) {
      self.gate = gate
      monitor = NSEvent.addLocalMonitorForEvents(
        matching: [.leftMouseDown, .rightMouseDown]
      ) { [weak self] event in
        guard let self else { return event }
        return self.mouseDown(event) ? nil : event
      }
    }

    deinit {
      if let monitor { NSEvent.removeMonitor(monitor) }
      if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
      pressTimer?.invalidate()
    }

    /// True when the click was the triangle's, handled here: the event goes no further.
    private func mouseDown(_ event: NSEvent) -> Bool {
      // A press still held (the poll hasn't settled it): settled by where the pointer went.
      if gate.isDeferring { poll() }
      if gate.isDeferring { endPress(dragged: true) }
      guard let window = anchor.window, event.window === window,
        let hit = window.contentView?.superview?.hitTest(event.locationInWindow),
        let table = SidebarClickFocus.sidebarTable(containing: hit)
      else { return false }
      // A right-click, or a ⌃-click: the row's own menu, the List's ring round it; nothing
      // is selected (it used to select the row first).
      if event.type == .rightMouseDown || event.modifierFlags.contains(.control) { return false }
      if let chevron = SidebarClickFocus.chevron(containing: hit) {
        chevron.toggle()
        return true
      }
      let point = table.convert(event.locationInWindow, from: nil)
      // A plain click on a row: its selection waits for the release (⌘ and ⇧ extend the
      // selection at once, as before).
      if table.row(at: point) >= 0,
        event.modifierFlags.isDisjoint(with: [.command, .shift, .option])
      {
        beginPress(event, table: table)
      }
      // This table, not any list: column 1 holding the keyboard keeps it.
      let focused = SidebarClickFocus.hasFocus(table, in: window)
      guard SidebarClickFocus.shouldRefuseFocus(table, at: point, listFocused: focused)
      else { return false }
      table.refusesFirstResponder = true
      // The click's focus step runs as the event is dispatched, straight after this monitor;
      // let it pass, then give the list its focus back for the next click.
      DispatchQueue.main.async { table.refusesFirstResponder = false }
      return false
    }

    private func beginPress(_ event: NSEvent, table: NSTableView) {
      let before = table.selectedRowIndexes
      gate.press { [weak table] in
        table?.selectRowIndexes(before, byExtendingSelection: false)
      }
      pressedAt = event.window?.convertPoint(toScreen: event.locationInWindow) ?? NSEvent.mouseLocation
      keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
        self?.endPress(dragged: true)
        return event
      }
      let timer = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] _ in
        MainActor.assumeIsolated { self?.poll() }
      }
      RunLoop.main.add(timer, forMode: .common)
      pressTimer = timer
    }

    private func poll() {
      switch SidebarClickFocus.pressState(
        from: pressedAt, to: NSEvent.mouseLocation,
        buttonDown: NSEvent.pressedMouseButtons & 1 != 0)
      {
      case .waiting: break
      case .click: endPress(dragged: false)
      case .drag: endPress(dragged: true)
      }
    }

    private func endPress(dragged: Bool) {
      if let keyMonitor {
        NSEvent.removeMonitor(keyMonitor)
        self.keyMonitor = nil
      }
      pressTimer?.invalidate()
      pressTimer = nil
      if dragged { gate.drag() } else { gate.release() }
    }
  }
}

/// A plain click's selection, held from the press to the release (item 20261125012942): a
/// drag of a row doesn't select it, as in Finder. Selection that comes any other way (a
/// key, ⌘ or ⇧, the model) passes straight through.
@MainActor final class SidebarClickGate {
  /// A press is waiting for its release.
  private(set) var isDeferring = false
  private var pending: (ids: Set<AnyHashable>, apply: (Set<AnyHashable>) -> Void)?
  /// Puts the list's own selection back after a drag.
  private var restore: (() -> Void)?

  /// The list's selection changed to `ids`: applied now, or held while a press waits.
  func offer(_ ids: Set<AnyHashable>, apply: @escaping (Set<AnyHashable>) -> Void) {
    if isDeferring { pending = (ids, apply) } else { apply(ids) }
  }

  /// A plain click pressed on a row; `restore` puts the list's selection back if it drags.
  func press(restore: @escaping () -> Void) {
    isDeferring = true
    pending = nil
    self.restore = restore
  }

  /// Released without dragging: the click's selection, if it made one, is applied.
  func release() {
    guard isDeferring else { return }
    isDeferring = false
    restore = nil
    if let pending {
      self.pending = nil
      pending.apply(pending.ids)
    }
  }

  /// Dragged: the click's selection is dropped and the list's put back.
  func drag() {
    guard isDeferring else { return }
    let restore = self.restore
    self.restore = nil
    restore?()
    pending = nil
    isDeferring = false
  }
}

/// The triangle's area for the mouse (item 20261125012942): an AppKit view over it that
/// `SidebarClickFocus` finds under a click and toggles, so the list never sees the click
/// and its selection stays. The SwiftUI button under it stays for VoiceOver.
struct SidebarChevronHitArea: NSViewRepresentable {
  let toggle: () -> Void

  func makeNSView(context: Context) -> SidebarChevronHitView {
    let view = SidebarChevronHitView()
    view.toggle = toggle
    return view
  }

  func updateNSView(_ view: SidebarChevronHitView, context: Context) { view.toggle = toggle }
}

final class SidebarChevronHitView: NSView {
  var toggle: () -> Void = {}
  override func mouseDown(with event: NSEvent) { toggle() }
  override func isAccessibilityElement() -> Bool { false }
}
