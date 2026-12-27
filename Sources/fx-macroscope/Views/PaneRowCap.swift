import Foundation
import MicroProtocol

/// How many transcript rows a pane keeps, by whether the deck shows it.
///
/// The caps were for the SwiftUI transcript (deleted in macs-5), an eager stack of up to
/// `maxEntries` rows, each a view graph with Core Animation layers behind it: the 21 Nov
/// sample of a 2.7 GB process had ten thousand layer regions. Under a cap, a hidden pane
/// gets the smaller one, which the transcript applies at its next appended row, and a hidden
/// pane with no turn open is trimmed to it at once (`trimEarlier(to:)`, scopekit 6.17.0). A trim
/// drops the oldest rows, so what the human sees on coming back is the newest rows; Show Earlier
/// asks for the rest again only while the older rows are still contiguous, which a trim ends.
/// `trimEarlier` returns 0 while a Show Earlier request is in flight: there is no retry, the
/// next time the pane is hidden does it.
///
/// The rows Show Earlier prepended sit on top of the cap, in scopekit's transcript, and
/// can't be bounded from here.
///
/// The static transcript keeps the whole scrollback (the human, 21 Nov), so there is no cap:
/// both caps are `unbounded`, unless the round 7 flag `CPUVariants.Key.rowCap` set one at
/// launch, to be sampled (the static transcript is the only one since macs-5, 23 Nov).
enum PaneRowCap {
  /// The pane on screen: `unbounded`, or the round 7 flag's cap.
  static let shown = launchCaps.shown
  /// A pane the deck has hidden. Setting it equal to `shown` turns the bound off.
  static let hidden = launchCaps.hidden

  private static let launchCaps = caps(
    override: CPUVariants.launch.rowCap, unbounded: CPUVariants.launch.rowCap == nil)

  /// No cap, as a number: finite, because scopekit adds the rows Show Earlier prepended
  /// to it (`maxEntries + prependedRows`), which `Int.max` would overflow.
  static let unbounded = 1_000_000

  /// The two caps: the shipped ones, or under an override that many rows shown and no
  /// more than that hidden; or, unbounded, none at all.
  static func caps(override: Int?, unbounded: Bool = false) -> (shown: Int, hidden: Int) {
    if unbounded { return (Self.unbounded, Self.unbounded) }
    let shown = override ?? 300
    return (shown, min(150, shown))
  }

  static func maxEntries(visible: Bool) -> Int { visible ? shown : hidden }

  /// Sets the transcript's cap for the deck's showing or hiding the pane, and, for a hidden
  /// pane with no turn open (`idle`), trims what is already past the hidden cap. Returns
  /// how many rows the trim dropped. Under the round 7 override a shown pane at rest is
  /// trimmed too, so the cap being sampled holds from the moment the pane is shown and not
  /// from its next row.
  @discardableResult @MainActor
  static func apply(to transcript: MicaTranscript, visible: Bool, idle: Bool) -> Int {
    let cap = maxEntries(visible: visible)
    if transcript.maxEntries != cap { transcript.maxEntries = cap }
    guard idle, !visible || CPUVariants.launch.rowCap != nil else { return 0 }
    return transcript.trimEarlier(to: cap)
  }
}
