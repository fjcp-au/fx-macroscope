import AppKit
import MacsShared
import MicroProtocol

// What a click or a right-click does in the static transcript (backlog 20261121114153–56,
// UX wave 2's S1): the rows stay images and take no events; the container finds the row
// under the point and asks it what is there.
//
// - **A link is an attribute of the text it drew** (`StaticLink.key`): an answer's markdown
//   links, a notice's "Opened a viewer:" path, the status row's Show Earlier. The rows keep
//   their text pieces from layout (`StaticSelectableRow`); a click lays out only the piece
//   under it (`StaticTextLayout`) to find the character, as the selection does.
// - **Anywhere else on a line, its action** (`TranscriptLine.action`, scopekit's): a file
//   in a viewer, a command's shell at that command, a compaction's summary in a popover,
//   Show Earlier.
// - **A card of shown text's header** opens or closes it (`StaticShownRow`): the one thing
//   with a chevron; the container keeps which are closed, and builds the row again.
// - **No tracking areas, hover or cursor rects:** nothing happens until the button goes down.

/// Where a link leads: drawn into its text as the value of `StaticLink.key`.
final class StaticLink: NSObject, Sendable {
  enum Target: Equatable, Sendable {
    /// A markdown link's destination: a file of the microspace (`TranscriptFileLinks`) or a
    /// web page.
    case url(String)
    /// The status row's Show Earlier.
    case showEarlier
    /// A notice's "Opened a viewer:" or "Opened an editor:" path, relative to the
    /// session's microspace.
    case viewer(String)
    case editor(String)
    /// A file tool's path (resolved by `TranscriptFileLinks`), absolute: in a viewer, ⌥ an editor.
    case file(String)
  }

  static let key = NSAttributedString.Key("au.fjcp.fx-macroscope.staticLink")

  let target: Target

  init(_ target: Target) {
    self.target = target
  }

  /// The text with every character leading to `target`.
  static func mark(_ text: NSAttributedString, _ target: Target) -> NSAttributedString {
    let marked = NSMutableAttributedString(attributedString: text)
    marked.addAttribute(key, value: StaticLink(target), range: NSRange(location: 0, length: marked.length))
    return marked
  }

  /// Whether any of the text is a link: a piece without one is not laid out for a click.
  static func hasLink(_ text: NSAttributedString) -> Bool {
    var found = false
    text.enumerateAttribute(key, in: NSRange(location: 0, length: text.length)) { value, _, stop in
      if value != nil {
        found = true
        stop.pointee = true
      }
    }
    return found
  }

  /// The link drawn under `point` (the row's own coordinates), if any: on a character of
  /// it, not beside it.
  @MainActor
  static func at(_ point: CGPoint, in row: NSView) -> StaticLink? {
    guard let row = row as? any StaticSelectableRow else { return nil }
    for piece in row.selectionPieces where piece.rect.contains(point) && hasLink(piece.string) {
      let layout = StaticTextLayout(piece.string, width: piece.rect.width)
      let local = CGPoint(x: point.x - piece.rect.minX, y: point.y - piece.rect.minY)
      guard let index = layout.character(at: local) else { return nil }
      return piece.string.attribute(key, at: index, effectiveRange: nil) as? StaticLink
    }
    return nil
  }
}

/// What a plain click on the transcript does.
enum StaticClickTarget: Equatable {
  case link(StaticLink.Target)
  /// A call or `$` line run in the session's terminal: its command there.
  case reveal(ShellRun)
  /// A compaction line: its summary, by the entry's id.
  case compaction(Int)
  /// A tool line with no other action: its call in the agent's Tool Calls pane, by the
  /// tool row's entry id.
  case callDetails(Int)
  /// A card of shown text's header: it opens or closes, by the card's entry id.
  case toggleShown(Int)
  /// The working row: the model's thinking and reply so far, in the agent's detail panel.
  case modelOutput
}

/// A context-menu item's action: held by the item (`representedObject`), as the item holds
/// its target weakly.
final class StaticMenuAction: NSObject {
  private let run: @MainActor () -> Void

  init(_ run: @escaping @MainActor () -> Void) {
    self.run = run
  }

  /// The item's action. Not `perform(_:)`: inside an `NSObject` subclass, `#selector(perform(_:))`
  /// names NSObject's own `performSelector:`, so every item sent that and did nothing
  /// (backlog 20261123005900).
  @MainActor @objc(staticMenuFire:) func fire(_ sender: Any?) {
    run()
  }

  /// The selector every item sends: `fire(_:)`'s.
  static let selector = #selector(StaticMenuAction.fire(_:))

  /// A menu item that runs `run`.
  @MainActor
  static func item(_ title: String, _ run: @escaping @MainActor () -> Void) -> NSMenuItem {
    let action = StaticMenuAction(run)
    let item = NSMenuItem(title: title, action: selector, keyEquivalent: "")
    item.target = action
    item.representedObject = action
    return item
  }
}
