import Testing

@testable import fx_macroscope

/// `TranscriptFollow.newCount` counted by position (macs/tester, 21 Nov), written from the
/// engineer's brief and the code at `fb44bba`; `TranscriptFollowTests` has the first cases,
/// and nothing here repeats them. (The open-row store's cases beside them went with the
/// store, macs-5, 23 Nov.)

// MARK: The capsule's count

struct TranscriptFollowNewCountSpecTests {
  /// By position after the last seen entry, however the ids run.
  @Test func theLastSeenLastCountsNothingWhateverComesBefore() {
    #expect(TranscriptFollow.newCount([5], after: 5) == 0)
    #expect(TranscriptFollow.newCount([1, 2, 3, 4], after: 4) == 0)
    #expect(TranscriptFollow.newCount([40, 30, 20, 4], after: 4) == 0)
  }

  @Test func theLastSeenFirstCountsEverythingAfterIt() {
    #expect(TranscriptFollow.newCount([4, 5, 6, 7], after: 4) == 3)
    // Even ids below it: arrival is by position.
    #expect(TranscriptFollow.newCount([4, 1, 2], after: 4) == 2)
  }

  /// An id repeated (it should not be, but a replay glitch could): the last place counts.
  @Test func aRepeatedLastSeenCountsFromItsLastPlace() {
    #expect(TranscriptFollow.newCount([1, 2, 3, 2, 5], after: 2) == 1)
    #expect(TranscriptFollow.newCount([2, 2, 2], after: 2) == 0)
    #expect(TranscriptFollow.newCount([2, 7, 2, 7, 7], after: 2) == 2)
  }

  @Test func noEntriesCountNothing() {
    #expect(TranscriptFollow.newCount([], after: 3) == 0)
    #expect(TranscriptFollow.newCount([], after: nil) == 0)
  }

  @Test func noLastSeenCountsNothingWhatTheIds() {
    #expect(TranscriptFollow.newCount([1, 2, 3], after: nil) == 0)
    #expect(TranscriptFollow.newCount([9, 8], after: nil) == 0)
  }

  /// Show Earlier above it, entries appended below it: only the appended count.
  @Test func showEarlierAboveAndAppendsBelowCountOnlyTheAppends() {
    #expect(TranscriptFollow.newCount([20, 21, 22, 3, 4, 5], after: 3) == 2)
    #expect(TranscriptFollow.newCount([20, 21, 22, 3], after: 3) == 0)
  }

  /// Gone (a trim took it): the ids above it count, those below do not.
  @Test func aLastSeenThatWentCountsTheIdsAboveIt() {
    #expect(TranscriptFollow.newCount([7, 8, 9], after: 3) == 3)
    #expect(TranscriptFollow.newCount([1, 2, 9, 10], after: 5) == 2)
    #expect(TranscriptFollow.newCount([1, 2], after: 5) == 0)
    #expect(TranscriptFollow.newCount([6], after: 5) == 1)
  }

  /// The id itself is not above itself: with it gone, an equal id cannot be there, but
  /// the boundary is the first id above.
  @Test func theIdJustAboveAGoneLastSeenCounts() {
    #expect(TranscriptFollow.newCount([4, 6], after: 5) == 1)
    #expect(TranscriptFollow.newCount([4, 5 + 1, 5 + 2], after: 5) == 2)
  }

  @Test func zeroAndNegativeIdsAreIdsLikeAnyOther() {
    #expect(TranscriptFollow.newCount([0, 1, 2], after: 0) == 2)
    #expect(TranscriptFollow.newCount([-1, 0, 1], after: -1) == 2)
    #expect(TranscriptFollow.newCount([1, 2], after: 0) == 2, "gone: those above 0")
  }

  /// Whatever the ids, the count is the entries after the last seen, from 0 to all but one.
  @Test func theCountIsTheEntriesAfterItInAnyArrangementOfDistinctIds() {
    for ids in ListSpecFollow.arrangements(of: [1, 2, 3, 9]) where !ids.isEmpty {
      for seen in ids {
        let at = ids.firstIndex(of: seen)!
        #expect(
          TranscriptFollow.newCount(ids, after: seen) == ids.count - 1 - at,
          "\(ids) after \(seen)")
      }
    }
  }

  /// A seen entry that is gone, whatever the arrangement: the ids above it.
  @Test func aGoneLastSeenCountsTheIdsAboveItInAnyArrangement() {
    for ids in ListSpecFollow.arrangements(of: [1, 2, 3, 9]) {
      for seen in [0, 4, 5, 10] {
        let expected = ids.filter { $0 > seen }.count
        #expect(TranscriptFollow.newCount(ids, after: seen) == expected, "\(ids) after \(seen)")
      }
    }
  }
}

/// Every ordering of every subset of `ids`.
private enum ListSpecFollow {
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
}
