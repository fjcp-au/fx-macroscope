import Foundation
import MicroProtocol
import Testing

@testable import fx_macroscope

/// More of the pure pieces the static transcript keeps of the AppKit list
/// (`TranscriptListModel.swift`), written from the design note (macs/tester, 21 Nov): the
/// composites the reviewer asked for, the edges, what must never happen, and properties over generated lists.
/// `TranscriptListModelTests` has the first case of each rule; nothing here repeats it.

/// What the suites below share.
private enum ListSpec {
  static func rows(_ ids: [Int], streaming: Bool = false, working: Bool = false)
    -> [TranscriptRowID]
  {
    TranscriptRowID.rows(entries: ids, streaming: streaming, working: working)
  }

  /// Applies an update as the table would: the removals by old index, then the insertions
  /// by new index.
  static func applying(
    _ update: TranscriptListDiff.Update, to old: [TranscriptRowID], from new: [TranscriptRowID]
  ) -> [TranscriptRowID] {
    var rows = old
    for index in update.removed.reversed() { rows.remove(at: index) }
    for index in update.inserted { rows.insert(new[index], at: index) }
    return rows
  }

  /// Every ordering of every subset of `ids` (the empty list among them).
  static func arrangements(of ids: [Int]) -> [[Int]] {
    var all: [[Int]] = [[]]
    func extend(_ prefix: [Int], _ rest: [Int]) {
      for (index, id) in rest.enumerated() {
        let next = prefix + [id]
        all.append(next)
        var remaining = rest
        remaining.remove(at: index)
        extend(next, remaining)
      }
    }
    extend([], ids)
    return all
  }

  /// A small repeatable generator (no `SystemRandomNumberGenerator`: a failure must come
  /// back on the next run).
  struct Dice {
    var state: UInt64
    mutating func roll(_ sides: Int) -> Int {
      state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
      return Int((state >> 33) % UInt64(sides))
    }
  }
}

struct TranscriptListDiffSpecTests {
  private func rows(_ ids: Int..., streaming: Bool = false, working: Bool = false)
    -> [TranscriptRowID]
  {
    ListSpec.rows(ids, streaming: streaming, working: working)
  }

  private func update(_ old: [TranscriptRowID], _ new: [TranscriptRowID])
    -> TranscriptListDiff.Update?
  {
    if case .update(let update) = TranscriptListDiff.classify(old: old, new: new) {
      return update
    }
    return nil
  }

  // MARK: The row list

  @Test func noEntriesAndNoTailIsNoRows() {
    #expect(rows().isEmpty)
    #expect(rows(streaming: true) == [.streaming])
    #expect(rows(streaming: true, working: true) == [.streaming, .working])
  }

  @Test func theEntriesKeepTheirOrderWhateverTheirIds() {
    #expect(rows(9, 8, 1, 2, working: true) == [.entry(9), .entry(8), .entry(1), .entry(2), .working])
  }

  /// An entry is never mistaken for a tail row, whatever its id.
  @Test func aTailRowIsNoEntry() {
    let ids: Set<TranscriptRowID> = [.entry(0), .entry(-1), .entry(Int.max), .streaming, .working]
    #expect(ids.count == 5)
  }

  // MARK: The composites the reviewer asked for

  /// Show Earlier (the note 7 leaves, 8 and 9 arrive above) and an append, in one turn.
  @Test func aPrependAndAnAppendAreOneUpdate() throws {
    let old = rows(7, 3, 4)
    let new = rows(8, 9, 3, 4, 5)
    let update = try #require(update(old, new))
    #expect(update.removed == IndexSet([0]))
    #expect(update.inserted == IndexSet([0, 1, 4]))
    #expect(update.removedAtFront == 1)
    #expect(update.insertedAtFront == 2)
    #expect(update.appended == 1)
    #expect(update.removedAtEnd == 0)
    #expect(update.movesFront)
    #expect(ListSpec.applying(update, to: old, from: new) == new)
  }

  /// The omitted note can sit mid-list (a replay's note appended after rows already
  /// shown): Show Earlier is then a middle removal and a front insert, never a reload.
  @Test func theNoteLeavingTheMiddleAsRowsArriveAtTheFrontIsAnUpdate() throws {
    let old = rows(1, 2, 7, 3)
    let new = rows(8, 9, 1, 2, 3)
    let update = try #require(update(old, new))
    #expect(update.removed == IndexSet([2]))
    #expect(update.inserted == IndexSet([0, 1]))
    #expect(update.insertedAtFront == 2)
    #expect(update.removedAtFront == 0)
    #expect(update.appended == 0)
    #expect(update.removedAtEnd == 0)
    #expect(ListSpec.applying(update, to: old, from: new) == new)
  }

  /// A front trim in the turn the reply settles: both tail rows leave, the answer arrives.
  @Test func aTrimWithTheTailRowsLeavingIsOneUpdate() throws {
    let old = rows(1, 2, 3, 4, streaming: true, working: true)
    let new = rows(3, 4, 5)
    let update = try #require(update(old, new))
    #expect(update.removed == IndexSet([0, 1, 4, 5]))
    #expect(update.inserted == IndexSet([2]))
    #expect(update.removedAtFront == 2)
    #expect(update.insertedAtFront == 0)
    #expect(update.removedAtEnd == 2)
    #expect(update.appended == 1)
    #expect(update.movesFront)
    #expect(ListSpec.applying(update, to: old, from: new) == new)
  }

  /// A front trim in the turn a reply starts: the tail rows arrive.
  @Test func aTrimWithTheTailRowsArrivingIsOneUpdate() throws {
    let old = rows(1, 2, 3)
    let new = rows(2, 3, streaming: true, working: true)
    let update = try #require(update(old, new))
    #expect(update.removed == IndexSet([0]))
    #expect(update.inserted == IndexSet([2, 3]))
    #expect(update.removedAtFront == 1)
    #expect(update.appended == 2)
    #expect(update.removedAtEnd == 0)
    #expect(ListSpec.applying(update, to: old, from: new) == new)
  }

  /// A front trim as one tail row is swapped for the other.
  @Test func aTrimWithOneTailRowSwappedForTheOtherIsOneUpdate() throws {
    let old = rows(1, 2, 3, streaming: true)
    let new = rows(2, 3, working: true)
    let update = try #require(update(old, new))
    #expect(update.removed == IndexSet([0, 3]))
    #expect(update.inserted == IndexSet([2]))
    #expect(update.removedAtFront == 1)
    #expect(update.removedAtEnd == 1)
    #expect(update.appended == 1)
    #expect(ListSpec.applying(update, to: old, from: new) == new)
  }

  /// Everything at once: the note leaves, rows arrive above, the front is not trimmed,
  /// an entry is appended and the streaming row arrives.
  @Test func aPrependAnAppendAndATailRowAreOneUpdate() throws {
    let old = rows(7, 3, 4, working: true)
    let new = rows(20, 21, 3, 4, 5, streaming: true, working: true)
    let update = try #require(update(old, new))
    #expect(update.removed == IndexSet([0]))
    #expect(update.inserted == IndexSet([0, 1, 4, 5]))
    #expect(update.removedAtFront == 1)
    #expect(update.insertedAtFront == 2)
    #expect(update.appended == 0)  // `working` stayed, and is last
    #expect(ListSpec.applying(update, to: old, from: new) == new)
  }

  // MARK: Ids by value, never by position

  /// Rows at the top with ids above every row below them, in falling order too.
  @Test func higherIdsAtTheTopAreStillAFrontInsert() throws {
    let old = rows(3, 4)
    let new = rows(100, 99, 98, 3, 4)
    let update = try #require(update(old, new))
    #expect(update.removed.isEmpty)
    #expect(update.inserted == IndexSet([0, 1, 2]))
    #expect(update.insertedAtFront == 3)
    #expect(update.appended == 0)
    #expect(update.movesFront)
    #expect(ListSpec.applying(update, to: old, from: new) == new)
  }

  /// A trim takes the rows at the front, though theirs are the highest ids there are.
  @Test func aTrimOfHighIdsAtTheTopIsStillAFrontTrim() throws {
    let old = rows(100, 99, 3, 4)
    let new = rows(3, 4)
    let update = try #require(update(old, new))
    #expect(update.removed == IndexSet([0, 1]))
    #expect(update.inserted.isEmpty)
    #expect(update.removedAtFront == 2)
    #expect(update.removedAtEnd == 0)
  }

  /// An append whose id is LOWER than rows above it is an append, not a front insert.
  @Test func anAppendBelowHigherIdsIsStillAnAppend() throws {
    let old = rows(100, 99, 3)
    let new = rows(100, 99, 3, 4)
    let update = try #require(update(old, new))
    #expect(update.inserted == IndexSet([3]))
    #expect(update.appended == 1)
    #expect(update.insertedAtFront == 0)
    #expect(!update.movesFront)
  }

  /// A list in falling id order throughout is as good as any other.
  @Test func aListInFallingIdOrderIsUnchangedOrUpdatedNotReloaded() throws {
    #expect(TranscriptListDiff.classify(old: rows(5, 4, 3), new: rows(5, 4, 3)) == .unchanged)
    let update = try #require(update(rows(5, 4, 3), rows(4, 3, 2)))
    #expect(update.removed == IndexSet([0]))
    #expect(update.inserted == IndexSet([2]))
  }

  // MARK: The tail rows alone

  @Test func theTailRowsArrivingAndLeavingAreUpdatesAtTheEnd() throws {
    let started = try #require(update(rows(1, 2), rows(1, 2, working: true)))
    #expect(started.inserted == IndexSet([2]))
    #expect(started.appended == 1)
    #expect(!started.movesFront)

    // The streaming row arrives ABOVE the working row, which stays last.
    let streaming = try #require(
      update(rows(1, 2, working: true), rows(1, 2, streaming: true, working: true)))
    #expect(streaming.removed.isEmpty)
    #expect(streaming.inserted == IndexSet([2]))
    #expect(!streaming.movesFront)

    let stopped = try #require(update(rows(1, 2, working: true), rows(1, 2)))
    #expect(stopped.removed == IndexSet([2]))
    #expect(stopped.inserted.isEmpty)
    #expect(stopped.removedAtEnd == 1)
    #expect(!stopped.movesFront)
  }

  /// An entry appended while the working row shows goes in above it; nothing moves at
  /// the front.
  @Test func anEntryAppendedAboveTheWorkingRowMovesNothingAtTheFront() throws {
    let old = rows(1, 2, working: true)
    let new = rows(1, 2, 3, working: true)
    let update = try #require(update(old, new))
    #expect(update.removed.isEmpty)
    #expect(update.inserted == IndexSet([2]))
    #expect(update.removedAtFront == 0)
    #expect(update.insertedAtFront == 0)
    #expect(!update.movesFront)
    #expect(ListSpec.applying(update, to: old, from: new) == new)
  }

  /// The same tail, the same entries: nothing for the table to do (a streaming delta, an
  /// in-place change of content).
  @Test func theSameRowsWithTheSameTailAreUnchanged() {
    let same = rows(1, 2, streaming: true, working: true)
    #expect(TranscriptListDiff.classify(old: same, new: same) == .unchanged)
    #expect(
      TranscriptListDiff.classify(old: rows(working: true), new: rows(working: true))
        == .unchanged)
  }

  // MARK: Reload only when it must

  /// Nothing stays, though a tail row was there before and one is there after.
  @Test func nothingStayingReloadsWhateverTheTail() {
    #expect(
      TranscriptListDiff.classify(old: rows(1, 2, streaming: true), new: rows(3, working: true))
        == .reload)
    #expect(TranscriptListDiff.classify(old: rows(streaming: true), new: rows(1)) == .reload)
    #expect(TranscriptListDiff.classify(old: rows(1), new: rows(working: true)) == .reload)
  }

  /// The rows that stay changed their order: a reload, whatever else arrived or left.
  @Test func aReorderReloadsEvenAmongInsertsAndRemovals() {
    #expect(TranscriptListDiff.classify(old: rows(1, 2, 3), new: rows(3, 1, 2)) == .reload)
    #expect(TranscriptListDiff.classify(old: rows(1, 2, 3), new: rows(9, 2, 1, 4)) == .reload)
    #expect(
      TranscriptListDiff.classify(old: rows(1, 2, working: true), new: rows(2, 1, working: true))
        == .reload)
  }

  /// A repeated id on either side cannot be told apart by value: a reload.
  @Test func aRepeatOnEitherSideReloads() {
    #expect(TranscriptListDiff.classify(old: rows(1, 1, 2), new: rows(1, 2)) == .reload)
    #expect(TranscriptListDiff.classify(old: rows(1, 2), new: rows(1, 2, 2)) == .reload)
    #expect(TranscriptListDiff.classify(old: rows(1, 2, 1), new: rows(1, 2, 3)) == .reload)
  }

  /// What must not happen: a capped append (the note's reason for the composite), a
  /// prepend, a trim or a tail change classified as a reload, which would throw away a
  /// held place.
  @Test func theTranscriptsOwnChangesNeverReload() {
    let cases: [([TranscriptRowID], [TranscriptRowID])] = [
      (rows(1, 2, 3), rows(2, 3, 4)),  // the cap: one in, one out
      (rows(1, 2, 3), rows(3, 4, 5, 6)),  // a burst at the cap
      (rows(7, 3, 4), rows(8, 9, 3, 4)),  // Show Earlier
      (rows(1, 2, 3), rows(3)),  // trimmed to one row
      (rows(1, 2, streaming: true, working: true), rows(1, 2, 3)),  // the reply settles
      (rows(1, 2, 3, working: true), rows(2, 3, 4, streaming: true, working: true)),
    ]
    for (old, new) in cases {
      #expect(
        TranscriptListDiff.classify(old: old, new: new) != .reload, "\(old) -> \(new)")
      #expect(
        TranscriptListDiff.classify(old: old, new: new) != .unchanged, "\(old) -> \(new)")
    }
  }

  // MARK: Properties

  /// Every pair of lists drawn from a few ids, in every order, with every tail: the
  /// verdict is the one the rule gives, and an update, applied, rebuilds `new`.
  @Test func everyVerdictOverSmallListsIsTheRulesAndEveryUpdateRebuildsNew() {
    let entries = ListSpec.arrangements(of: [1, 2, 3, 9])
    let tails = [(false, false), (true, false), (false, true), (true, true)]
    // Every tail on each side would be sixteen times the pairs; old and new take the
    // tails in step and one apart, which covers a tail staying, arriving and leaving.
    for (tailIndex, oldTail) in tails.enumerated() {
      for shift in 0..<2 {
        let newTail = tails[(tailIndex + shift * 3) % tails.count]
        for oldIDs in entries {
          let old = ListSpec.rows(oldIDs, streaming: oldTail.0, working: oldTail.1)
          for newIDs in entries {
            let new = ListSpec.rows(newIDs, streaming: newTail.0, working: newTail.1)
            check(old: old, new: new)
          }
        }
      }
    }
  }

  /// A transcript's life, many times over: appends, the cap's trim, Show Earlier with
  /// fresh higher ids and its note, the tail rows coming and going, several of them in a
  /// turn. Never a reload while a row stays, and every update rebuilds `new`.
  @Test func aGeneratedTranscriptsLifeNeverReloadsWhileARowStays() {
    for seed in 1...40 {
      var dice = ListSpec.Dice(state: UInt64(seed))
      var nextID = 0
      var entries: [Int] = []
      var note: Int?
      var streaming = false
      var working = false
      func fresh() -> Int {
        nextID += 1
        return nextID
      }
      for _ in 0..<6 { entries.append(fresh()) }
      var shown = ListSpec.rows(entries, streaming: streaming, working: working)
      for step in 0..<60 {
        // One turn of the run loop: one to three changes, then one classification.
        for _ in 0...dice.roll(3) {
          switch dice.roll(6) {
          case 0, 1:
            entries.append(fresh())
            if entries.count > 12 {
              let gone = entries.removeFirst()
              if gone == note { note = nil }
            }
          case 2:
            // `trimEarlier`: rows go from the front, and a note says so at the top.
            if entries.count > 4 {
              entries.removeFirst(2)
              if let old = note, let index = entries.firstIndex(of: old) {
                entries.remove(at: index)
              }
              let id = fresh()
              entries.insert(id, at: 0)
              note = id
            }
          case 3:
            // Show Earlier: the note leaves (wherever it is), fresh higher ids on top.
            if let old = note, let index = entries.firstIndex(of: old) {
              entries.remove(at: index)
              note = nil
              entries.insert(contentsOf: [fresh(), fresh(), fresh()], at: 0)
            }
          case 4:
            working.toggle()
            if !working { streaming = false }
          default:
            if working { streaming.toggle() }
          }
        }
        let new = ListSpec.rows(entries, streaming: streaming, working: working)
        let stays = !Set(shown).isDisjoint(with: new)
        let verdict = TranscriptListDiff.classify(old: shown, new: new)
        if stays {
          #expect(verdict != .reload, "seed \(seed), step \(step): \(shown) -> \(new)")
        }
        check(old: shown, new: new)
        shown = new
      }
    }
  }

  /// The rule, written the long way round, for lists with no repeats.
  private func check(old: [TranscriptRowID], new: [TranscriptRowID]) {
    let verdict = TranscriptListDiff.classify(old: old, new: new)
    let oldSet = Set(old)
    let newSet = Set(new)
    let stayedOld = old.filter { newSet.contains($0) }
    let stayedNew = new.filter { oldSet.contains($0) }
    // Built only when an expectation fails (a comment is an autoclosure).
    var label: String { "\(old) -> \(new)" }
    switch verdict {
    case .unchanged:
      #expect(old == new, "unchanged only for the same rows: \(label)")
    case .reload:
      #expect(old != new, "the same rows never reload: \(label)")
      let mustReload = stayedOld.isEmpty || stayedOld != stayedNew
      #expect(mustReload, "a reload only when nothing stays or the order changed: \(label)")
    case .update(let update):
      #expect(old != new, "\(label)")
      #expect(!stayedOld.isEmpty, "an update needs a row that stays: \(label)")
      #expect(stayedOld == stayedNew, "an update keeps the order of what stays: \(label)")
      // Removed in old indexes, inserted in new indexes: exactly the rows that left and
      // the rows that arrived.
      let left = IndexSet(old.indices.filter { !newSet.contains(old[$0]) })
      let arrived = IndexSet(new.indices.filter { !oldSet.contains(new[$0]) })
      #expect(update.removed == left, "\(label)")
      #expect(update.inserted == arrived, "\(label)")
      #expect(!left.isEmpty || !arrived.isEmpty, "\(label)")
      #expect(old.count - update.removed.count + update.inserted.count == new.count, "\(label)")
      let rebuilt = ListSpec.applying(update, to: old, from: new)
      #expect(rebuilt == new, "\(label)")
      // The four counts: the runs of leaving and arriving rows outside the rows that stay.
      let leftAtFront = old.prefix(while: { !newSet.contains($0) }).count
      let arrivedAtFront = new.prefix(while: { !oldSet.contains($0) }).count
      let leftAtEnd = old.reversed().prefix(while: { !newSet.contains($0) }).count
      let arrivedAtEnd = new.reversed().prefix(while: { !oldSet.contains($0) }).count
      #expect(update.removedAtFront == leftAtFront, "\(label)")
      #expect(update.insertedAtFront == arrivedAtFront, "\(label)")
      #expect(update.removedAtEnd == leftAtEnd, "\(label)")
      #expect(update.appended == arrivedAtEnd, "\(label)")
      let frontMoved = leftAtFront > 0 || arrivedAtFront > 0
      #expect(update.movesFront == frontMoved, "\(label)")
    }
  }
}

struct TranscriptListGeometrySpecTests {
  typealias Geometry = TranscriptListGeometry

  // MARK: The end, and staying inside the content

  @Test func theEndOffsetAtTheEdges() {
    #expect(Geometry.endOffset(contentHeight: 400, viewportHeight: 400) == 0)
    #expect(Geometry.endOffset(contentHeight: 401, viewportHeight: 400) == 1)
    #expect(Geometry.endOffset(contentHeight: 0, viewportHeight: 400) == 0)
    #expect(Geometry.endOffset(contentHeight: 0, viewportHeight: 0) == 0)
    #expect(Geometry.endOffset(contentHeight: 1000, viewportHeight: 0) == 1000)
  }

  /// At the end offset the viewport's bottom is the content's: the pin's whole point.
  @Test func atTheEndOffsetTheViewportsBottomIsTheContents() {
    for (content, viewport) in [(1000, 400), (401, 400), (5000, 37.5)] as [(CGFloat, CGFloat)] {
      let end = Geometry.endOffset(contentHeight: content, viewportHeight: viewport)
      #expect(end + viewport == content)
    }
  }

  @Test func anOffsetInsideTheContentIsLeftAlone() {
    for offset in [0, 0.5, 300, 599.5, 600] as [CGFloat] {
      #expect(Geometry.clamped(offset, contentHeight: 1000, viewportHeight: 400) == offset)
    }
  }

  @Test func anOffsetOutsideTheContentComesBackToItsNearestEdge() {
    #expect(Geometry.clamped(-0.5, contentHeight: 1000, viewportHeight: 400) == 0)
    #expect(Geometry.clamped(-10_000, contentHeight: 1000, viewportHeight: 400) == 0)
    #expect(Geometry.clamped(600.5, contentHeight: 1000, viewportHeight: 400) == 600)
    #expect(Geometry.clamped(10_000, contentHeight: 1000, viewportHeight: 400) == 600)
  }

  /// A short transcript has one place to be: the top.
  @Test func contentShorterThanTheViewportHasOnlyTheTop() {
    for offset in [-50, 0, 50, 5_000] as [CGFloat] {
      #expect(Geometry.clamped(offset, contentHeight: 300, viewportHeight: 400) == 0)
      #expect(Geometry.clamped(offset, contentHeight: 0, viewportHeight: 400) == 0)
    }
  }

  /// The clamp's answer is always a place the viewport can be.
  @Test func aClampedOffsetIsAlwaysBetweenTheTopAndTheEnd() {
    for content in [0, 100, 400, 401, 3_000] as [CGFloat] {
      for viewport in [0, 250, 400, 900] as [CGFloat] {
        let end = Geometry.endOffset(contentHeight: content, viewportHeight: viewport)
        #expect(end >= 0)
        for offset in stride(from: CGFloat(-500), through: 3_500, by: 250) {
          let clamped = Geometry.clamped(offset, contentHeight: content, viewportHeight: viewport)
          #expect(clamped >= 0)
          #expect(clamped <= end)
          // Clamping what is already clamped changes nothing.
          #expect(
            Geometry.clamped(clamped, contentHeight: content, viewportHeight: viewport) == clamped)
        }
      }
    }
  }

  // MARK: The anchor

  /// The anchor is the row and how far the viewport's top is below the row's top:
  /// nothing of where the row is in the content.
  @Test func theAnchorIsARowAndAnOffsetWithinIt() {
    #expect(
      Geometry.anchor(row: .entry(4), rowTop: 500, viewportTop: 500)
        == .init(row: .entry(4), offset: 0))
    #expect(
      Geometry.anchor(row: .streaming, rowTop: 500, viewportTop: 512.5)
        == .init(row: .streaming, offset: 12.5))
    // The same place within the row, wherever the row is, is the same anchor.
    #expect(
      Geometry.anchor(row: .entry(4), rowTop: 500, viewportTop: 530)
        == Geometry.anchor(row: .entry(4), rowTop: 9_000, viewportTop: 9_030))
    #expect(
      Geometry.anchor(row: .entry(4), rowTop: 500, viewportTop: 530)
        != Geometry.anchor(row: .entry(5), rowTop: 500, viewportTop: 530))
  }

  /// Nothing moved: taking the anchor and restoring it gives the offset it was taken at.
  @Test func restoringWithNothingMovedGivesTheSameOffset() {
    let content: CGFloat = 5_000
    let viewport: CGFloat = 400
    for rowTop in [0, 120, 2_000, 4_400] as [CGFloat] {
      for into in [0, 0.5, 17, 180] as [CGFloat] {
        let viewportTop = rowTop + into
        let anchor = Geometry.anchor(row: .entry(7), rowTop: rowTop, viewportTop: viewportTop)
        #expect(
          Geometry.offset(
            restoring: anchor, rowTop: rowTop, contentHeight: content, viewportHeight: viewport)
            == viewportTop, "row at \(rowTop), \(into) into it")
      }
    }
  }

  /// Rows arriving above, or growing above (Show Earlier, a re-measure, a narrower
  /// width): the offset moves by exactly what was added, so what is on screen stays.
  @Test func restoringAfterContentIsAddedAboveShiftsByExactlyThat() {
    let viewport: CGFloat = 400
    let anchor = Geometry.anchor(row: .entry(7), rowTop: 800, viewportTop: 845)
    for added in [1, 18, 250.5, 3_000] as [CGFloat] {
      let offset = Geometry.offset(
        restoring: anchor, rowTop: 800 + added, contentHeight: 6_000 + added,
        viewportHeight: viewport)
      #expect(offset == 845 + added, "\(added) added above")
      // The row is as far below the viewport's top as it was: 45 above it.
      #expect(offset - (800 + added) == anchor.offset)
    }
  }

  /// Rows leaving above (a front trim), or shrinking: the offset moves back by exactly
  /// what went.
  @Test func restoringAfterContentIsTakenAboveShiftsBackByExactlyThat() {
    let anchor = Geometry.anchor(row: .entry(7), rowTop: 800, viewportTop: 845)
    for taken in [1, 18, 250.5, 800] as [CGFloat] {
      let offset = Geometry.offset(
        restoring: anchor, rowTop: 800 - taken, contentHeight: 6_000 - taken,
        viewportHeight: 400)
      #expect(offset == 845 - taken, "\(taken) taken above")
    }
  }

  /// Rows arriving below change nothing: the row's top is where it was.
  @Test func contentAddedBelowMovesNothing() {
    let anchor = Geometry.anchor(row: .entry(7), rowTop: 800, viewportTop: 845)
    for content in [2_000, 2_500, 90_000] as [CGFloat] {
      #expect(
        Geometry.offset(
          restoring: anchor, rowTop: 800, contentHeight: content, viewportHeight: 400) == 845)
    }
  }

  /// The anchor never asks for a place outside the content: when the content below it
  /// shrank (rows below got shorter at a wider width), it stops at the end.
  @Test func aRestoredOffsetStopsAtTheEnd() {
    let anchor = Geometry.Anchor(row: .entry(7), offset: 45)
    #expect(
      Geometry.offset(restoring: anchor, rowTop: 800, contentHeight: 1_000, viewportHeight: 400)
        == 600)
    // Content that now fits the viewport: the top.
    #expect(
      Geometry.offset(restoring: anchor, rowTop: 100, contentHeight: 300, viewportHeight: 400)
        == 0)
  }

  /// A row that has gone (trimmed while the pane was hidden): the top of what remains,
  /// wherever the anchor was and whatever the content.
  @Test func aMissingRowLandsAtTheTopWhateverElse() {
    for offset in [0, 45, 5_000] as [CGFloat] {
      let anchor = Geometry.Anchor(row: .entry(7), offset: offset)
      for content in [0, 300, 9_000] as [CGFloat] {
        #expect(
          Geometry.offset(
            restoring: anchor, rowTop: nil, contentHeight: content, viewportHeight: 400) == 0)
      }
    }
  }

  /// The anchor works for a tail row as for an entry.
  @Test func aTailRowAnchorsLikeAnyOther() {
    let anchor = Geometry.anchor(row: .streaming, rowTop: 1_000, viewportTop: 1_200)
    #expect(
      Geometry.offset(
        restoring: anchor, rowTop: 1_300, contentHeight: 9_000, viewportHeight: 400) == 1_500)
  }

  // MARK: Whose movement

  private func moved(
    live: Bool = false, last: TimeInterval? = nil, now: TimeInterval = 100, own: Int = 0
  ) -> Bool {
    Geometry.isUserMovement(liveScrolling: live, lastUserEvent: last, now: now, ownMoves: own)
  }

  /// A live scroll (the trackpad, the scroller's knob) is his, with or without a wheel
  /// event on record.
  @Test func aLiveScrollIsHisWhateverTheLastEvent() {
    #expect(moved(live: true))
    #expect(moved(live: true, last: 1))
    #expect(moved(live: true, last: 100))
  }

  /// A wheel notch fires no live scroll: the window after the event is what catches it,
  /// to its last instant and no longer.
  @Test func aWheelEventCountsForTheWindowAndNoLonger() {
    let window = Geometry.userWindow
    #expect(window > 0)
    #expect(moved(last: 100, now: 100))
    #expect(moved(last: 100, now: 100 + window / 2))
    #expect(moved(last: 0, now: window), "the window's last instant")
    #expect(!moved(last: 0, now: window + 0.001))
    #expect(!moved(last: 100, now: 100 + window * 2))
    #expect(!moved(last: 100, now: 160))
  }

  /// With no input at all (a resize, the content growing, a pane shown), no bounds
  /// change is his.
  @Test func withNoInputNothingIsHis() {
    #expect(!moved())
    #expect(!moved(now: 0))
  }

  /// What must not happen: the list's own pin or anchor read as his movement, in the
  /// middle of his scroll or just after his wheel event, at any depth.
  @Test func theListsOwnMovesAreNeverHis() {
    for own in [1, 2, 5] {
      #expect(!moved(live: true, own: own))
      #expect(!moved(last: 100, now: 100, own: own))
      #expect(!moved(live: true, last: 99.9, now: 100, own: own))
    }
    // Once the list's move is over, his scroll counts again.
    #expect(moved(live: true, own: 0))
    #expect(moved(last: 99.9, now: 100, own: 0))
  }

  // MARK: Following

  private func following(
    _ before: Bool, userMoved: Bool, offset: CGFloat, content: CGFloat = 1_000,
    viewport: CGFloat = 400
  ) -> Bool {
    Geometry.isFollowing(
      before, userMoved: userMoved, offset: offset, contentHeight: content,
      viewportHeight: viewport)
  }

  /// What must not happen: a bounds change that is not his (a pin, a height note, a
  /// resize, the content growing) changing the state, wherever it leaves the viewport.
  @Test func nothingButHisMovementChangesFollowing() {
    for offset in [-50, 0, 300, 579, 580, 600, 650] as [CGFloat] {
      for content in [0, 300, 1_000, 50_000] as [CGFloat] {
        #expect(following(true, userMoved: false, offset: offset, content: content))
        #expect(!following(false, userMoved: false, offset: offset, content: content))
      }
    }
  }

  /// His movement decides by where it ends, whatever the state was: at the end (within
  /// `TranscriptFollow.slack`) follows, away from it holds.
  @Test func hisMovementDecidesByWhereItEnds() {
    let end: CGFloat = 600  // 1000 of content in a 400 viewport
    let slack = TranscriptFollow.slack
    for before in [true, false] {
      #expect(following(before, userMoved: true, offset: end))
      #expect(following(before, userMoved: true, offset: end - slack), "at the slack's edge")
      #expect(following(before, userMoved: true, offset: end - slack / 2))
      #expect(!following(before, userMoved: true, offset: end - slack - 1))
      #expect(!following(before, userMoved: true, offset: 0))
      // Past the end, into the bounce.
      #expect(following(before, userMoved: true, offset: end + 40))
    }
  }

  /// A transcript shorter than its viewport is always at its end: his movement there
  /// can only follow.
  @Test func aShortTranscriptCanOnlyFollow() {
    for before in [true, false] {
      #expect(following(before, userMoved: true, offset: 0, content: 300))
      #expect(following(before, userMoved: true, offset: 0, content: 0))
      #expect(following(before, userMoved: true, offset: 0, content: 400 + TranscriptFollow.slack))
      #expect(!following(before, userMoved: true, offset: 0, content: 400 + TranscriptFollow.slack + 1))
    }
  }

  /// The two together, as the controller uses them: the same bounds change holds when
  /// it is his and is ignored when it is the list's own (a pin landing mid-scroll).
  @Test func theSameBoundsChangeHoldsOnlyWhenItIsHis() {
    let his = Geometry.isUserMovement(
      liveScrolling: true, lastUserEvent: nil, now: 10, ownMoves: 0)
    let own = Geometry.isUserMovement(
      liveScrolling: true, lastUserEvent: nil, now: 10, ownMoves: 1)
    #expect(!following(true, userMoved: his, offset: 200))
    #expect(following(true, userMoved: own, offset: 200))
    // Rows appended below a held viewport, with no input: still held, though the end
    // moved further away.
    let grown = Geometry.isUserMovement(
      liveScrolling: false, lastUserEvent: nil, now: 10, ownMoves: 0)
    #expect(!following(false, userMoved: grown, offset: 200, content: 4_000))
    // His wheel back to the end, within the window: following again.
    let wheel = Geometry.isUserMovement(
      liveScrolling: false, lastUserEvent: 9.9, now: 10, ownMoves: 0)
    #expect(following(false, userMoved: wheel, offset: 600))
  }
}
