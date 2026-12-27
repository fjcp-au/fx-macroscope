import AppKit
import SwiftUI
import MacsTerminal

extension SessionPane {
  /// The pane's view in `window` was just embedded (`viewDidEmbed`): a folder agent's pane
  /// reads that window's panels (macs-17).
  func viewDidEmbed(in window: UUID?) {
    if let pane = self as? ProtocolPane {
      pane.viewDidEmbed(pane.view(in: window))
    } else {
      viewDidEmbed()
    }
  }
}

/// The detail column's main pane: the selected session pane and the few shown last live in
/// one AppKit container, with all but the selected one hidden; older ones are detached
/// (`PaneDeck.keptHidden`), keeping their views. A switch only
/// flips `isHidden` — no re-embedding, no SwiftUI rebuild of a transcript (the v1.21.2
/// regression rebuilt the whole transcript on every switch and pegged the main thread).
struct PaneDeckView: NSViewRepresentable {
  /// The window's panes.
  let panes: [SessionPane]
  /// The pane to show; nil hides them all.
  let selected: SessionPane?
  /// The window's panels, handed to each pane for its side tab.
  var windowPanels: WindowPanels?
  /// The window's id: a pane that draws in many windows gives each its own view
  /// (macs-17). Nil takes each pane's own `view`.
  var windowID: UUID?

  func makeNSView(context: Context) -> PaneDeck { PaneDeck() }

  func updateNSView(_ deck: PaneDeck, context: Context) {
    deck.show(selected, among: panes, windowPanels: windowPanels, windowID: windowID)
  }

  /// The deck is going (its window closing): what it showed is shown no more.
  static func dismantleNSView(_ deck: PaneDeck, coordinator: ()) { deck.letGo() }

  /// The deck takes what it is offered. Without this SwiftUI asked AppKit for the deck's
  /// layout traits (`measureMin:max:ideal:`), which solves one constraint system holding
  /// every attached pane of the window on each update of the root view; the deck keeps
  /// that to the shown pane and a few recent ones (`PaneDeck.keptHidden`).
  func sizeThatFits(_ proposal: ProposedViewSize, nsView: PaneDeck, context: Context) -> CGSize? {
    Self.size(for: proposal)
  }

  /// The proposal itself; nothing where it names nothing (the window's own minimum
  /// size, `FXMacroscopeApp`'s frame, is what keeps the deck from collapsing).
  static func size(for proposal: ProposedViewSize) -> CGSize {
    proposal.replacingUnspecifiedDimensions(by: .zero)
  }
}

@MainActor
final class PaneDeck: NSView {
  /// No size of its own: it fills its container (see `PaneDeckView.sizeThatFits`).
  override var intrinsicContentSize: NSSize {
    NSSize(width: NSView.noIntrinsicMetric, height: NSView.noIntrinsicMetric)
  }

  /// The pane last shown, so focus moves only on an actual switch.
  private weak var shown: SessionPane?
  /// The window the deck is in, as the last `show` named it: which of a pane's views it
  /// holds (`SessionPane.view(in:)`).
  private(set) var windowID: UUID?
  /// The view of each pane the last `show` held, by pane: one that leaves the deck, or
  /// whose view changes, is told it isn't shown here any more (macs-17).
  private var held: [ObjectIdentifier: Held] = [:]
  /// The panes shown, most recent first: the deck keeps the shown pane's view and the next
  /// `keptHidden` attached, and detaches the rest (094904).
  private(set) var recent: [ObjectIdentifier] = []
  /// The panes of the window, attached or not, for the memory log.
  private(set) var paneCount = 0

  /// The agent a pane shows, else its class, for the memory log.
  private static func name(of pane: SessionPane) -> String {
    (pane as? ProtocolPane)?.agentID.map { "agent \($0)" } ?? String(describing: type(of: pane))
  }
  /// How many hidden panes stay attached beside the shown one.
  nonisolated static let keptHidden = 5

  /// A class, not a struct: Swift 6.4's debug builds crash reading a struct holding a weak
  /// reference through an optional dictionary lookup (`ProtocolPane.Showing` has the note).
  private final class Held {
    weak var pane: (any SessionPane)?
    weak var view: NSView?

    init(pane: any SessionPane, view: NSView) {
      self.pane = pane
      self.view = view
    }
  }

  /// The round 7 mouse variants set at launch (`CPUVariants`); none, as shipped. The static
  /// transcript's flag turns both on.
  private let variants = CPUVariants.launch

  /// A pane's hosting view passes a mouse move it has dealt with up the responder chain,
  /// through here, to the window's hosting view, which then walks the transcript's rows
  /// for it a second time. Under `mouseNoForward` (or the static transcript) the move stops
  /// here.
  override func mouseMoved(with event: NSEvent) {
    if variants.swallowsMouseMoves { return }
    super.mouseMoved(with: event)
  }

  /// Under `mouseDeckHitTest` (or the static transcript), a mouse move's hit test ends at
  /// the deck: the window's
  /// hosting view asks where the pointer is, and need not be told which view of the pane
  /// (the pane's own hosting view finds that for itself). `point` is in the superview's
  /// coordinates, as `frame` is. Every other event's hit test is AppKit's.
  override func hitTest(_ point: NSPoint) -> NSView? {
    if variants.endsMouseHitTestAtDeck, NSApp.currentEvent?.type == .mouseMoved {
      return frame.contains(point) ? self : nil
    }
    return super.hitTest(point)
  }

  func show(
    _ selected: SessionPane?, among panes: [SessionPane], windowPanels: WindowPanels? = nil,
    windowID: UUID? = nil
  ) {
    self.windowID = windowID
    // Each pane's view in this window shows this window's side tabs: its own, never the
    // pane's, so another window's deck showing the agent doesn't fight over them (002410).
    for pane in panes {
      (pane as? ProtocolPane)?.setWindowPanels(windowPanels, for: pane.view(in: windowID))
    }
    let wanted = Set(panes.map { ObjectIdentifier($0.view(in: windowID)) })
    // A pane that left (closed, moved to another window): only views still
    // parented here are removed — a moved view already belongs to its new parent.
    for subview in subviews where !wanted.contains(ObjectIdentifier(subview)) {
      MemoryLog.shared.remove(subview, why: "left")
    }
    paneCount = panes.count
    // The window's one layout solver holds every attached pane, and removing views from a
    // big system ran FXMacroscope's memory to 328 GB (094904): only the shown pane and a few
    // recent ones stay attached. A detached pane keeps its view, so a transcript isn't rebuilt.
    let ids = Set(panes.map { ObjectIdentifier($0) })
    recent.removeAll { !ids.contains($0) }
    if let selected {
      recent.removeAll { $0 == ObjectIdentifier(selected) }
      recent.insert(ObjectIdentifier(selected), at: 0)
    }
    let keep = Set(recent.prefix(1 + Self.keptHidden))
    var readded = false
    for pane in panes where keep.contains(ObjectIdentifier(pane)) && pane.view(in: windowID).superview !== self {
      MemoryLog.shared.note("attached \(Self.name(of: pane))")
      add(pane.view(in: windowID), hidden: pane !== selected)
      if pane === selected { readded = true }
    }
    for pane in panes where !keep.contains(ObjectIdentifier(pane)) {
      let view = pane.view(in: windowID)
      if view.superview === self {
        MemoryLog.shared.remove(view, why: "detached \(Self.name(of: pane))")
      }
    }
    for pane in panes {
      let view = pane.view(in: windowID)
      // A hidden pane gives up the keyboard, so keys never go to a composer out of sight
      // (the agent-window placeholder hides the selected pane, macs-4 part 3).
      if pane !== selected { AgentPanels.resignKeyboard(inside: view) }
      view.isHidden = pane !== selected
      pane.setShown(pane === selected, view: view, by: self)
    }
    hold(panes)
    guard selected !== shown || readded else { return }
    shown = selected
    didShow()
  }

  /// Remembers `panes` and their views as held; each pane held before whose view the deck
  /// no longer holds hears it isn't shown here.
  private func hold(_ panes: [SessionPane]) {
    var now: [ObjectIdentifier: Held] = [:]
    for pane in panes {
      // Asks again for the view `show` placed: `view(in:)` keeps one view per window, so
      // this is the same one. Were it ever to make a fresh view per call, this would hold
      // a view never shown, and the shown one would never hear it is let go.
      now[ObjectIdentifier(pane)] = Held(pane: pane, view: pane.view(in: windowID))
    }
    for (key, before) in held where now[key]?.view !== before.view {
      guard let pane = before.pane, let view = before.view else { continue }
      pane.setShown(false, view: view, by: self)
    }
    held = now
  }

  /// Lets every pane go: the deck is being dismantled.
  func letGo() { hold([]) }

  override func viewDidMoveToWindow() {
    super.viewDidMoveToWindow()
    if window != nil { didShow() }
  }

  /// The shown pane takes the keyboard (and a terminal its redraw) — deferred a turn,
  /// so layout has sized the freshly unhidden view first. Not while the explorer is active
  /// (the navigator's list is the first responder, the human 15 Nov; column 1's too, item
  /// 20261130033805): a selection change made there keeps the keyboard in the list.
  private func didShow() {
    guard let pane = shown else { return }
    DispatchQueue.main.async { [weak self, weak pane] in
      guard let self, let pane, self.shown === pane, !pane.view(in: self.windowID).isHidden else { return }
      // A new agent the human asked for takes it all the same (`focusOnFirstShow`).
      let asked = (pane as? ProtocolPane)?.takeFocusOnFirstShow() ?? false
      guard asked || !SidebarClickFocus.listHasFocus(in: self.window) else { return }
      pane.viewDidEmbed(in: self.windowID)
    }
    guard variants.trackingAreaLog else { return }
    // A second on, so the pane's rows and their tracking areas are built.
    Task { @MainActor [weak self, weak pane] in
      try? await Task.sleep(for: .seconds(1))
      guard let self, let pane, self.shown === pane else { return }
      TrackingAreaLog.write(under: pane.view(in: self.windowID), label: String(describing: type(of: pane)))
    }
  }

  private func add(_ view: NSView, hidden: Bool) {
    view.removeFromSuperview()
    view.isHidden = hidden
    view.translatesAutoresizingMaskIntoConstraints = false
    addSubview(view)
    NSLayoutConstraint.activate([
      view.leadingAnchor.constraint(equalTo: leadingAnchor),
      view.trailingAnchor.constraint(equalTo: trailingAnchor),
      view.topAnchor.constraint(equalTo: topAnchor),
      view.bottomAnchor.constraint(equalTo: bottomAnchor),
    ])
  }
}
