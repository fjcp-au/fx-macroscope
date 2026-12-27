import AppKit
import MacsTerminal
import FXLog

private let log = FXLog.Logger(category: "cpu")

/// When a mouse move may be delivered under a rate cap: no sooner than `interval` after
/// the last one that was. The arithmetic of `MouseMoveCap`, apart from it for the tests.
struct MouseMoveGate: Equatable, Sendable {
  let interval: TimeInterval
  private(set) var lastDelivered: TimeInterval?

  init(hertz: Int) { interval = 1 / Double(max(1, hertz)) }

  /// How long a move arriving at `time` must wait; zero delivers it now.
  func wait(at time: TimeInterval) -> TimeInterval {
    guard let lastDelivered else { return 0 }
    return max(0, lastDelivered + interval - time)
  }

  mutating func delivered(at time: TimeInterval) { lastDelivered = time }
}

/// Which panes are scrolling, for the variant that delivers no mouse move meanwhile
/// (`CPUVariants.Key.mouseSkipWhileScrolling`). The arithmetic of `MouseMoveCap`'s part in
/// it, apart for the tests.
struct ScrollingPanes: Equatable, Sendable {
  private var scrolling: Set<ObjectIdentifier> = []

  var isAny: Bool { !scrolling.isEmpty }

  /// A pane's scroll phase changed. True when that was the last scroll coming to rest: the
  /// moment for the one pointer update.
  mutating func phase(isIdle: Bool, for pane: ObjectIdentifier) -> Bool {
    let was = isAny
    if isIdle { scrolling.remove(pane) } else { scrolling.insert(pane) }
    return was && !isAny
  }
}

/// The one hover and pointer update when a scroll comes to rest (the human, 21 Nov: a link
/// under a resting pointer highlights and shows the hand as soon as scrolling stops), for
/// the variants that keep the pointer from the rows while they scroll: a synthesised
/// `mouseMoved` at the pointer's place, sent straight to its window (so it passes no local
/// monitor), a moment after the views have their tracking areas back.
@MainActor
enum PointerRest {
  /// Where the pointer is in `window`'s coordinates, or nil when the window takes no
  /// moves (it is not key). A test puts the pointer where it wants it.
  static var locate: (NSWindow) -> NSPoint? = {
    $0.isKeyWindow ? $0.mouseLocationOutsideOfEventStream : nil
  }

  private static var isPending = false

  /// One update, soon: several askers in a turn make one. The wait is for the views to be
  /// ready for it: the rows are back in hit testing (`.allowsHitTesting(!isScrolling)`, set
  /// in the same turn the scroll rests) and the suspended tracking areas are back.
  static func refresh() {
    guard !isPending else { return }
    isPending = true
    Task { @MainActor in
      try? await Task.sleep(for: .milliseconds(50))
      isPending = false
      guard let window = NSApp.keyWindow else { return }
      move(in: window)
    }
  }

  /// Sends `window` one mouse move at the pointer's place. Returns the event sent, if any.
  @discardableResult static func move(in window: NSWindow) -> NSEvent? {
    guard let point = locate(window), window.contentView?.frame.contains(point) == true,
      let event = NSEvent.mouseEvent(
        with: .mouseMoved, location: point, modifierFlags: NSEvent.modifierFlags,
        timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
        context: nil, eventNumber: 0, clickCount: 0, pressure: 0)
    else { return nil }
    window.sendEvent(event)
    return event
  }
}

/// The round 7 mouse-move variants that sit on the event stream (`CPUVariants`): the rate
/// cap, no moves while a transcript scrolls, and the moves-a-second log. Installed at launch only when one is set, so the app as
/// shipped has no monitor here.
///
/// The cap: a move that comes sooner than the interval after the last delivered one is
/// swallowed and kept; the newest kept move is sent on when the interval is up, so the
/// pointer's last place always arrives. A move over a terminal is never held (its link
/// pointer and its mouse reporting want every one). A move sent on late goes straight to
/// its window, so it passes no local monitor a second time.
@MainActor
final class MouseMoveCap {
  static let shared = MouseMoveCap()

  private var monitor: Any?
  private var gate: MouseMoveGate?
  private var held: NSEvent?
  private var isWaiting = false
  private var logs = false
  private var skipsWhileScrolling = false
  private var scrolling = ScrollingPanes()
  private var arrived = 0
  private var delivered = 0
  private var second: TimeInterval = 0

  func install(_ variants: CPUVariants) {
    let set = variants.summary
    if !set.isEmpty {
      log.info("round 7 variants: \(set.joined(separator: " "))")
    }
    guard monitor == nil,
      variants.mouseRate != nil || variants.mouseLog || variants.mouseSkipWhileScrolling
    else { return }
    gate = variants.mouseRate.map(MouseMoveGate.init(hertz:))
    logs = variants.mouseLog
    skipsWhileScrolling = variants.mouseSkipWhileScrolling
    monitor = NSEvent.addLocalMonitorForEvents(matching: .mouseMoved) { [weak self] event in
      guard let self else { return event }
      return self.take(event)
    }
  }

  /// A transcript's scroll phase changed (the transcript, for every pane; nothing unless
  /// the variant is on). When the last scroll rests, the one pointer update.
  func scrollPhase(isIdle: Bool, for pane: AnyObject) {
    guard skipsWhileScrolling else { return }
    if scrolling.phase(isIdle: isIdle, for: ObjectIdentifier(pane)) {
      held = nil
      PointerRest.refresh()
    }
  }

  /// The event to deliver now, or nil to swallow it (it is held, and sent on later; or,
  /// while a transcript scrolls, dropped: the update at rest stands for it).
  private func take(_ event: NSEvent) -> NSEvent? {
    count(arrived: true, at: event.timestamp)
    if scrolling.isAny, !TerminalLinkPointer.isOverTerminal(event) {
      held = nil
      return nil
    }
    guard var gate, !TerminalLinkPointer.isOverTerminal(event) else {
      // Delivered at once: a move still held is older than this one, and never sent.
      held = nil
      count(arrived: false, at: event.timestamp)
      return event
    }
    let wait = gate.wait(at: event.timestamp)
    if wait == 0 {
      held = nil
      gate.delivered(at: event.timestamp)
      self.gate = gate
      count(arrived: false, at: event.timestamp)
      return event
    }
    held = event
    if !isWaiting {
      isWaiting = true
      DispatchQueue.main.asyncAfter(deadline: .now() + wait) { [weak self] in
        MainActor.assumeIsolated { self?.release() }
      }
    }
    return nil
  }

  /// The interval is up: the newest held move goes to its window.
  private func release() {
    isWaiting = false
    guard let event = held else { return }
    held = nil
    let now = ProcessInfo.processInfo.systemUptime
    gate?.delivered(at: now)
    count(arrived: false, at: now)
    event.window?.sendEvent(event)
  }

  /// The moves-a-second log: one line for each second that had any.
  private func count(arrived isArrival: Bool, at time: TimeInterval) {
    guard logs else { return }
    if time.rounded(.down) != second {
      if arrived > 0 {
        log.info("mouse moves in a second: \(self.arrived) arrived, \(self.delivered) delivered")
      }
      second = time.rounded(.down)
      arrived = 0
      delivered = 0
    }
    if isArrival { arrived += 1 } else { delivered += 1 }
  }
}

/// The tracking areas under a view, logged (`CPUVariants.Key.trackingAreaLog`): each area's
/// owner, its options and the view it is on. Run with and without `CPUNoPointerStyle` to
/// see which areas the pointer styles are.
@MainActor
enum TrackingAreaLog {
  /// One line for each area under `view`, and a count; `label` names the pane.
  static func write(under view: NSView, label: String) {
    let lines = self.lines(under: view)
    log.info("tracking areas under \(label): \(lines.count)")
    for line in lines { log.info("  \(line)") }
  }

  /// What `write` logs, a line an area.
  static func lines(under view: NSView) -> [String] {
    var lines: [String] = []
    func visit(_ view: NSView) {
      for area in view.trackingAreas {
        let owner = area.owner.map { String(describing: type(of: $0)) } ?? "nil"
        lines.append(
          "\(String(describing: type(of: view))) owner \(owner) options \(words(area.options))")
      }
      view.subviews.forEach(visit)
    }
    visit(view)
    return lines
  }

  /// An area's options, by name.
  nonisolated static func words(_ options: NSTrackingArea.Options) -> String {
    let names: [(NSTrackingArea.Options, String)] = [
      (.mouseEnteredAndExited, "enteredAndExited"), (.mouseMoved, "moved"),
      (.cursorUpdate, "cursorUpdate"), (.activeWhenFirstResponder, "activeWhenFirstResponder"),
      (.activeInKeyWindow, "activeInKeyWindow"), (.activeInActiveApp, "activeInActiveApp"),
      (.activeAlways, "activeAlways"), (.assumeInside, "assumeInside"),
      (.inVisibleRect, "inVisibleRect"), (.enabledDuringMouseDrag, "enabledDuringMouseDrag"),
    ]
    return names.filter { options.contains($0.0) }.map(\.1).joined(separator: "+")
  }
}
