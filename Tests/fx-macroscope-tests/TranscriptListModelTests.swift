import Foundation
import MicroProtocol
import Testing

@testable import fx_macroscope

/// The pure pieces the static transcript keeps of the AppKit list
/// (`TranscriptListModel.swift`).
struct TranscriptListDiffTests {
  private func rows(_ ids: Int..., streaming: Bool = false, working: Bool = false)
    -> [TranscriptRowID]
  {
    TranscriptRowID.rows(entries: ids, streaming: streaming, working: working)
  }

  private func update(_ old: [TranscriptRowID], _ new: [TranscriptRowID])
    -> TranscriptListDiff.Update?
  {
    if case .update(let update) = TranscriptListDiff.classify(old: old, new: new) {
      return update
    }
    return nil
  }

  /// Applies an update as the table would: the removals by old index, then the insertions
  /// by new index.
  private func applying(
    _ update: TranscriptListDiff.Update, to old: [TranscriptRowID], from new: [TranscriptRowID]
  ) -> [TranscriptRowID] {
    var rows = old
    for index in update.removed.reversed() { rows.remove(at: index) }
    for index in update.inserted { rows.insert(new[index], at: index) }
    return rows
  }

  @Test func theTailRowsComeLastInOrder() {
    #expect(rows(1, 2, streaming: true, working: true) == [.entry(1), .entry(2), .streaming, .working])
    #expect(rows(working: true) == [.working])
  }

  @Test func theSameRowsAreUnchanged() {
    #expect(TranscriptListDiff.classify(old: rows(1, 2), new: rows(1, 2)) == .unchanged)
    #expect(TranscriptListDiff.classify(old: [], new: []) == .unchanged)
  }

  @Test func anAppendInsertsAtTheEnd() throws {
    let update = try #require(update(rows(1, 2), rows(1, 2, 3, 4)))
    #expect(update.removed.isEmpty)
    #expect(update.inserted == IndexSet([2, 3]))
    #expect(update.appended == 2)
    #expect(!update.movesFront)
  }

  @Test func aSettlingReplySwapsTheStreamingRowForItsAnswer() throws {
    let old = rows(1, 2, streaming: true, working: true)
    let new = rows(1, 2, 3)
    let update = try #require(update(old, new))
    #expect(update.removed == IndexSet([2, 3]))
    #expect(update.inserted == IndexSet([2]))
    #expect(update.removedAtEnd == 2)
    #expect(update.appended == 1)
    #expect(!update.movesFront)
    #expect(applying(update, to: old, from: new) == new)
  }

  @Test func aFrontTrimRemovesAtTheFront() throws {
    let update = try #require(update(rows(1, 2, 3, 4), rows(3, 4)))
    #expect(update.removed == IndexSet([0, 1]))
    #expect(update.inserted.isEmpty)
    #expect(update.removedAtFront == 2)
    #expect(update.movesFront)
  }

  /// Show Earlier's rows have HIGHER ids than the rows below them, and the omitted note
  /// leaves as they arrive: matched by value, it is still a front insert.
  @Test func showEarlierInsertsAtTheFrontWhateverTheIds() throws {
    let old = rows(7, 3, 4)  // 7 is the omitted note
    let new = rows(8, 9, 10, 3, 4)
    let update = try #require(update(old, new))
    #expect(update.removed == IndexSet([0]))
    #expect(update.inserted == IndexSet([0, 1, 2]))
    #expect(update.removedAtFront == 1)
    #expect(update.insertedAtFront == 3)
    #expect(update.appended == 0)
    #expect(applying(update, to: old, from: new) == new)
  }

  /// At the cap every append trims the front, and a burst can add a tail row too: one
  /// update, not a reload.
  @Test func aCappedAppendIsATrimAndAnAppendTogether() throws {
    let old = rows(1, 2, 3, 4, working: true)
    let new = rows(3, 4, 5, 6, streaming: true, working: true)
    let update = try #require(update(old, new))
    #expect(update.removed == IndexSet([0, 1]))
    #expect(update.inserted == IndexSet([2, 3, 4]))
    #expect(update.removedAtFront == 2)
    #expect(update.insertedAtFront == 0)
    #expect(update.appended == 0)  // `working` stayed, and is last
    #expect(update.movesFront)
    #expect(applying(update, to: old, from: new) == new)
  }

  @Test func aRowLeavingTheMiddleIsStillAnUpdate() throws {
    let old = rows(1, 2, 3)
    let new = rows(1, 3)
    let update = try #require(update(old, new))
    #expect(update.removed == IndexSet([1]))
    #expect(update.removedAtFront == 0)
    #expect(update.removedAtEnd == 0)
    #expect(applying(update, to: old, from: new) == new)
  }

  @Test func aResetOrAReorderReloads() {
    #expect(TranscriptListDiff.classify(old: rows(1, 2), new: []) == .reload)
    #expect(TranscriptListDiff.classify(old: [], new: rows(1, 2)) == .reload)
    #expect(TranscriptListDiff.classify(old: rows(1, 2), new: rows(3, 4)) == .reload)
    #expect(TranscriptListDiff.classify(old: rows(1, 2, 3), new: rows(2, 1, 3)) == .reload)
    #expect(TranscriptListDiff.classify(old: rows(1, 2), new: rows(1, 1, 2)) == .reload)
  }
}

struct TranscriptListGeometryTests {
  @Test func theEndIsTheContentLessTheViewportAndNeverNegative() {
    #expect(TranscriptListGeometry.endOffset(contentHeight: 1000, viewportHeight: 400) == 600)
    #expect(TranscriptListGeometry.endOffset(contentHeight: 300, viewportHeight: 400) == 0)
    #expect(TranscriptListGeometry.clamped(-5, contentHeight: 1000, viewportHeight: 400) == 0)
    #expect(TranscriptListGeometry.clamped(900, contentHeight: 1000, viewportHeight: 400) == 600)
  }

  /// Rows arriving above (Show Earlier) or growing above move the anchor's row down; the
  /// viewport goes with it, so what the human reads stays still.
  @Test func theAnchorPutsTheRowBackWhereItWas() {
    let anchor = TranscriptListGeometry.anchor(row: .entry(4), rowTop: 500, viewportTop: 530)
    #expect(anchor == .init(row: .entry(4), offset: 30))
    #expect(
      TranscriptListGeometry.offset(
        restoring: anchor, rowTop: 800, contentHeight: 2000, viewportHeight: 400) == 830)
    // A front trim moves it up.
    #expect(
      TranscriptListGeometry.offset(
        restoring: anchor, rowTop: 100, contentHeight: 2000, viewportHeight: 400) == 130)
  }

  @Test func anAnchorStaysInsideTheContentAndAGoneRowLandsAtTheTop() {
    let anchor = TranscriptListGeometry.Anchor(row: .entry(4), offset: 30)
    #expect(
      TranscriptListGeometry.offset(
        restoring: anchor, rowTop: 700, contentHeight: 1000, viewportHeight: 400) == 600)
    #expect(
      TranscriptListGeometry.offset(
        restoring: anchor, rowTop: nil, contentHeight: 1000, viewportHeight: 400) == 0)
  }

  @Test func onlyHisOwnMovementCounts() {
    typealias G = TranscriptListGeometry
    #expect(G.isUserMovement(liveScrolling: true, lastUserEvent: nil, now: 10, ownMoves: 0))
    #expect(G.isUserMovement(liveScrolling: false, lastUserEvent: 9.8, now: 10, ownMoves: 0))
    #expect(!G.isUserMovement(liveScrolling: false, lastUserEvent: 9.0, now: 10, ownMoves: 0))
    #expect(!G.isUserMovement(liveScrolling: false, lastUserEvent: nil, now: 10, ownMoves: 0))
    // The list's own pin or anchor, even mid-scroll.
    #expect(!G.isUserMovement(liveScrolling: true, lastUserEvent: 9.9, now: 10, ownMoves: 1))
  }

  @Test func followingChangesOnlyOnHisMovement() {
    typealias G = TranscriptListGeometry
    // Content growing under a following list leaves it short of the end: still following.
    #expect(
      G.isFollowing(true, userMoved: false, offset: 100, contentHeight: 1000, viewportHeight: 400))
    #expect(
      !G.isFollowing(false, userMoved: false, offset: 600, contentHeight: 1000, viewportHeight: 400))
    // His movement away holds; within the slack of the end, or back to it, follows.
    #expect(
      !G.isFollowing(true, userMoved: true, offset: 500, contentHeight: 1000, viewportHeight: 400))
    #expect(
      G.isFollowing(true, userMoved: true, offset: 585, contentHeight: 1000, viewportHeight: 400))
    #expect(
      G.isFollowing(false, userMoved: true, offset: 600, contentHeight: 1000, viewportHeight: 400))
  }
}
