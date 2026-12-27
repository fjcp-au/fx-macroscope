import Foundation
import MicroProtocol

/// The pure pieces of the transcript's rows (round 8's AppKit list, kept for the static
/// transcript when the list was deleted, macs-5): what a row is called, how one state of
/// the rows becomes the next, and where the viewport goes. No views here, so every rule is a
/// unit test (`TranscriptListModelTests`); `StaticTranscriptController` applies them.

/// One row of the list: an entry, or one of the two rows of the live tail.
///
/// An entry's id is unique and never reused, but ids do NOT follow position: Show Earlier
/// gives the rows it puts at the top fresh, higher ids. So everything here matches ids by
/// value (a set or a dictionary), and nothing compares them or searches by order.
enum TranscriptRowID: Hashable, Sendable {
  case entry(Int)
  /// The reply as it streams in (`MicaTranscript.streamingText`).
  case streaming
  /// The working row (`MicaTranscript.isWorking`), last of all.
  case working

  /// The list's rows: the entries in order, then whichever tail rows are present.
  static func rows(entries: [Int], streaming: Bool, working: Bool) -> [TranscriptRowID] {
    var rows = entries.map(TranscriptRowID.entry)
    if streaming { rows.append(.streaming) }
    if working { rows.append(.working) }
    return rows
  }
}

/// How the rows on screen become the rows the transcript has now.
enum TranscriptListDiff: Equatable {
  /// The same rows in the same order (their content may differ: that is the mounted
  /// cells' business, not the table's).
  case unchanged
  /// Rows left and arrived around rows that stayed, in their order.
  case update(Update)
  /// Anything else: the rows that stayed changed their order, a row appears twice, or
  /// none stayed. All are rebuilt; the controller still restores the anchor when held.
  case reload

  /// One update, to apply inside a single `beginUpdates`/`endUpdates`: remove `removed`
  /// (indexes into the old rows), then insert `inserted` (indexes into the new rows).
  ///
  /// The parts compose, they are not alternatives: at the row cap every append also trims
  /// the front, Show Earlier removes the omitted note as it prepends, and a burst applied
  /// once a run-loop turn can be a front trim and an append together.
  struct Update: Equatable {
    var removed: IndexSet
    var inserted: IndexSet
    /// The old rows before the first row that stayed: a front trim, or the omitted note.
    var removedAtFront: Int
    /// The new rows before the first row that stayed: Show Earlier.
    var insertedAtFront: Int
    /// The new rows after the last row that stayed: a tail row arriving, entries appended
    /// once no tail row stays. Entries appended while the working row stays last are
    /// inserted before it, not after: this reads 0 for them, so the rows appended are
    /// `inserted` past `insertedAtFront`.
    var appended: Int
    /// The old rows after the last row that stayed: a tail row leaving.
    var removedAtEnd: Int

    /// Content above the rows that stayed moved, so a held viewport needs the anchor rule.
    var movesFront: Bool { removedAtFront > 0 || insertedAtFront > 0 }
  }

  static func classify(old: [TranscriptRowID], new: [TranscriptRowID]) -> TranscriptListDiff {
    if old == new { return .unchanged }
    let oldSet = Set(old)
    let newSet = Set(new)
    guard oldSet.count == old.count, newSet.count == new.count else { return .reload }
    let stayedInOld = old.filter(newSet.contains)
    guard !stayedInOld.isEmpty else { return .reload }
    let stayedInNew = new.filter(oldSet.contains)
    guard stayedInOld == stayedInNew else { return .reload }

    var removed = IndexSet()
    var firstStayedOld: Int?
    var lastStayedOld = 0
    for (index, id) in old.enumerated() {
      if newSet.contains(id) {
        if firstStayedOld == nil { firstStayedOld = index }
        lastStayedOld = index
      } else {
        removed.insert(index)
      }
    }
    var inserted = IndexSet()
    var firstStayedNew: Int?
    var lastStayedNew = 0
    for (index, id) in new.enumerated() {
      if oldSet.contains(id) {
        if firstStayedNew == nil { firstStayedNew = index }
        lastStayedNew = index
      } else {
        inserted.insert(index)
      }
    }
    return .update(
      Update(
        removed: removed, inserted: inserted,
        removedAtFront: firstStayedOld ?? 0,
        insertedAtFront: firstStayedNew ?? 0,
        appended: new.count - 1 - lastStayedNew,
        removedAtEnd: old.count - 1 - lastStayedOld))
  }
}

/// Where the viewport goes: the pin to the end, the anchor that keeps a held viewport
/// still, and whose movement a scroll was. Offsets are the clip view's origin in the
/// document's flipped coordinates: 0 is the top.
enum TranscriptListGeometry {
  /// The largest offset there is: the viewport's bottom at the content's.
  static func endOffset(contentHeight: CGFloat, viewportHeight: CGFloat) -> CGFloat {
    max(0, contentHeight - viewportHeight)
  }

  /// An offset kept inside the content.
  static func clamped(_ offset: CGFloat, contentHeight: CGFloat, viewportHeight: CGFloat)
    -> CGFloat
  {
    min(max(0, offset), endOffset(contentHeight: contentHeight, viewportHeight: viewportHeight))
  }

  /// A place in the list that survives rows arriving, leaving and changing height above
  /// it, and a change of width: a row, and how far the viewport's top is below that row's
  /// top. A row, never a distance from the content's top.
  struct Anchor: Equatable {
    var row: TranscriptRowID
    var offset: CGFloat
  }

  /// The anchor for a viewport at `viewportTop` whose first visible row starts at `rowTop`.
  static func anchor(row: TranscriptRowID, rowTop: CGFloat, viewportTop: CGFloat) -> Anchor {
    Anchor(row: row, offset: viewportTop - rowTop)
  }

  /// The offset that puts the anchor's row back where it was, now that the row starts at
  /// `rowTop`; nil for a row that has gone (trimmed while the pane was hidden) lands at the
  /// top of what remains.
  static func offset(
    restoring anchor: Anchor, rowTop: CGFloat?, contentHeight: CGFloat, viewportHeight: CGFloat
  ) -> CGFloat {
    guard let rowTop else { return 0 }
    return clamped(
      rowTop + anchor.offset, contentHeight: contentHeight, viewportHeight: viewportHeight)
  }

  /// How long after a wheel or key event a bounds change still counts as the human's (the
  /// momentum and the scroller's animation arrive after the event itself).
  static let userWindow: TimeInterval = 0.35

  /// Whether a bounds change is the human's own movement: during a live scroll, or within
  /// `userWindow` of his last wheel or scroll-key event; never while the list itself is
  /// moving the viewport (`ownMoves`, a depth counter around the pin and the anchor).
  static func isUserMovement(
    liveScrolling: Bool, lastUserEvent: TimeInterval?, now: TimeInterval, ownMoves: Int
  ) -> Bool {
    if ownMoves > 0 { return false }
    if liveScrolling { return true }
    guard let lastUserEvent else { return false }
    return now - lastUserEvent <= userWindow
  }

  /// Following after a bounds change, from `following` before it. Only the human's movement
  /// changes it: to the end (within `TranscriptFollow.slack`) follows, away from it holds.
  static func isFollowing(
    _ following: Bool, userMoved: Bool, offset: CGFloat, contentHeight: CGFloat,
    viewportHeight: CGFloat
  ) -> Bool {
    guard userMoved else { return following }
    return TranscriptFollow.probe(
      offset: offset, containerHeight: viewportHeight, contentHeight: contentHeight
    ).atBottom
  }
}
