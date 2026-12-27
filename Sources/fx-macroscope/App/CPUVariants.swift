import Foundation

/// The CPU item's variants (21 Nov): each a `UserDefaults` flag, read once at launch, off
/// unless set, so the app with none set is the app as shipped. They exist to be sampled:
/// the manager sets a combination, relaunches, and measures the scroll or the pointer's
/// move. The row and list variants went with the SwiftUI transcript (macs-5, 23 Nov): the
/// static transcript is the only one, and these are what is left that acts on it.
///
/// Set one with `defaults write au.fjcp.fx-macroscope1 CPUMouseMoveLog -bool YES` (and
/// `defaults delete au.fjcp.fx-macroscope1 CPUMouseMoveLog` to clear it), or for one launch
/// as an argument: `-CPUMouseMoveLog YES`, `-CPURowCap 100`. `Key` lists them, each with
/// what it does.
struct CPUVariants: Equatable, Sendable {
  enum Key: String, CaseIterable, Sendable {
    /// An integer: the rows a shown pane keeps (`PaneRowCap.shown`), from `rowCapRange`;
    /// a hidden pane keeps no more than that either.
    case rowCap = "CPURowCap"
    /// `PaneDeck` swallows the `mouseMoved` a pane's hosting view forwards up the
    /// responder chain, so the window's hosting view does not walk the rows for it again.
    case mouseNoForward = "CPUMouseMoveNoForward"
    /// `PaneDeck` answers a mouse move's `hitTest` itself, without asking the pane.
    case mouseDeckHitTest = "CPUMouseMoveDeckHitTest"
    /// An integer, in hertz: mouse moves are delivered no faster, the last one held back
    /// always delivered; a move over a terminal is exempt. From `mouseRateRange`.
    case mouseRate = "CPUMouseMoveRate"
    /// While a transcript scrolls, no mouse move is delivered at all (a move over a terminal
    /// is exempt); when the scroll rests, one move is sent at the pointer's place
    /// (`PointerRest`), so what is under it takes the hover and the pointer.
    case mouseSkipWhileScrolling = "CPUMouseMoveSkipWhileScrolling"
    /// Logs the mouse moves a second that arrive and that are delivered.
    case mouseLog = "CPUMouseMoveLog"
    /// Logs the tracking areas under a pane each time the deck shows it (`TrackingAreaLog`).
    case trackingAreaLog = "CPUTrackingAreaLog"
    /// A mouse move is forwarded and hit-tested as `mouseNoForward` and `mouseDeckHitTest`
    /// say, rather than with both on as the static transcript has them: for the fixture,
    /// to show what the two cost there.
    case staticMouseAsSet = "CPUStaticMouseAsSet"
    /// No text selection in the transcript: a click does what it did before select and
    /// copy (v1.174.0). Read live at each click (`StaticSelectionSetting`), not only at
    /// launch; a hidden default since the View menu's Select Text in Transcript went
    /// (the tour's finding 40).
    case staticNoSelection = "StaticNoSelection"
  }

  static let rowCapRange = 20...300
  static let mouseRateRange = 5...120

  var rowCap: Int?
  var mouseNoForward = false
  var mouseDeckHitTest = false
  var mouseRate: Int?
  var mouseSkipWhileScrolling = false
  var mouseLog = false
  var trackingAreaLog = false
  var staticMouseAsSet = false
  var staticNoSelection = false

  /// `PaneDeck` swallows a forwarded mouse move: `mouseNoForward`, or the static transcript's
  /// own way (arch, 21 Nov: nothing in or above it hit-tests or tracks on a mouse move).
  var swallowsMouseMoves: Bool { mouseNoForward || staticTakesMouse }
  /// `PaneDeck` ends a mouse move's hit test: `mouseDeckHitTest`, or the static transcript's.
  var endsMouseHitTestAtDeck: Bool { mouseDeckHitTest || staticTakesMouse }
  private var staticTakesMouse: Bool { !staticMouseAsSet }

  /// What was set when the app started; nothing re-reads the defaults after it.
  static let launch = CPUVariants(defaults: .standard)

  /// None set: the app as shipped.
  init() {}

  init(defaults: UserDefaults) {
    func flag(_ key: Key) -> Bool { defaults.bool(forKey: key.rawValue) }
    func number(_ key: Key, in range: ClosedRange<Int>) -> Int? {
      guard defaults.object(forKey: key.rawValue) != nil else { return nil }
      let value = defaults.integer(forKey: key.rawValue)
      return range.contains(value) ? value : nil
    }
    rowCap = number(.rowCap, in: Self.rowCapRange)
    mouseNoForward = flag(.mouseNoForward)
    mouseDeckHitTest = flag(.mouseDeckHitTest)
    mouseRate = number(.mouseRate, in: Self.mouseRateRange)
    mouseSkipWhileScrolling = flag(.mouseSkipWhileScrolling)
    mouseLog = flag(.mouseLog)
    trackingAreaLog = flag(.trackingAreaLog)
    staticMouseAsSet = flag(.staticMouseAsSet)
    staticNoSelection = flag(.staticNoSelection)
  }

  /// The flags that are set, as `Key=value` words, for the launch log.
  var summary: [String] {
    var words: [String] = []
    func add(_ key: Key, _ isOn: Bool) { if isOn { words.append(key.rawValue) } }
    if let rowCap { words.append("\(Key.rowCap.rawValue)=\(rowCap)") }
    add(.mouseNoForward, mouseNoForward)
    add(.mouseDeckHitTest, mouseDeckHitTest)
    if let mouseRate { words.append("\(Key.mouseRate.rawValue)=\(mouseRate)") }
    add(.mouseSkipWhileScrolling, mouseSkipWhileScrolling)
    add(.mouseLog, mouseLog)
    add(.trackingAreaLog, trackingAreaLog)
    add(.staticMouseAsSet, staticMouseAsSet)
    add(.staticNoSelection, staticNoSelection)
    return words
  }
}
