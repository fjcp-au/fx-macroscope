import CoreGraphics

/// Whether a transcript follows its live end or holds where the human put it (the human, 8 and
/// 9 Nov):
///
/// - **Following:** at the bottom, and kept there as entries arrive; no capsule shows.
/// - **Held:** The human scrolled up by hand, and the view stays exactly where he put it while
///   entries arrive below, with the one capsule (`N new`, or Jump to Latest) to go back.
/// - **Reaching the bottom by any means follows, at once:** his own scroll or fling there
///   (or past it, into the bounce), the capsule, his send.
///
/// The static transcript decides held and following (`TranscriptListGeometry`, applied by
/// `StaticTranscriptController`) with the probe below; what else is left here is the
/// capsule's words. The SwiftUI list's scroll-phase and held-state helpers went with that
/// list (macs-5, 23 Nov).
enum TranscriptFollow {
  /// One geometry of the transcript's scroll view.
  struct Probe: Equatable {
    var offset: CGFloat
    var contentHeight: CGFloat
    var containerHeight: CGFloat
    /// The bottom inset (the composer's bar): a change of it is layout, not a scroll.
    var bottomInset: CGFloat = 0
    /// The top inset (the window's toolbar), likewise.
    var topInset: CGFloat = 0
    /// The viewport's bottom edge is at the content's (within `slack`).
    var atBottom: Bool
  }

  /// How close to the content's bottom still counts as at it: about a line.
  static let slack: CGFloat = 20

  /// The probe for one geometry: the viewport is at the end when its offset, the top inset
  /// and the container reach the content's height, within `slack`. (Until v1.30.15 the top
  /// inset was left out: under the window's toolbar a transcript at its very bottom read
  /// 52 pt short of it, never at the bottom: the human, 9 Nov.)
  static func probe(
    offset: CGFloat, containerHeight: CGFloat, contentHeight: CGFloat, bottomInset: CGFloat = 0,
    topInset: CGFloat = 0
  ) -> Probe {
    Probe(
      offset: offset, contentHeight: contentHeight, containerHeight: containerHeight,
      bottomInset: bottomInset, topInset: topInset,
      atBottom: offset + topInset + containerHeight >= contentHeight - slack)
  }

  /// The entries that arrived after `lastSeen` (the last entry's id when the view was
  /// held), for the capsule's count: those after it by position, since Show Earlier's
  /// replay comes in above it with ids above it; if it has gone (a trim), those above it.
  static func newCount(_ ids: [Int], after lastSeen: Int?) -> Int {
    guard let lastSeen else { return 0 }
    if let seen = ids.lastIndex(of: lastSeen) { return ids.count - 1 - seen }
    return ids.reduce(0) { $0 + ($1 > lastSeen ? 1 : 0) }
  }

  /// The one capsule's words while held: how many entries arrived since, or Jump to Latest
  /// when none have. The same control either way, gone once the view is at the bottom.
  static func capsuleTitle(new: Int) -> String { new > 0 ? "\(new) new" : "Jump to Latest" }
}
