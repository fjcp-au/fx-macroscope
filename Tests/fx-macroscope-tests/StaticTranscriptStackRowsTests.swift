import CoreGraphics
import MacsSharedCore
import Testing

@testable import fx_macroscope

/// `StaticTranscriptStack.rows(_:from:to:)` (macs/tester, 21 Nov), written from the
/// engineer's brief and the doc comment: the rows that reach into a span (a viewport and
/// its margin), from the first whose bottom is past the span's top to the last whose top is
/// above the span's bottom; empty rows strictly inside the span are in it; empty when no
/// row reaches in. A row that only touches the span's edge (its bottom at the span's top, or
/// its top at the span's bottom) does not reach in.

private typealias Placement = StaticTranscriptStack.Placement

/// A repeatable generator (no system randomness: a failure must come back).
private struct Dice {
  var state: UInt64
  mutating func roll(_ sides: Int) -> Int {
    state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
    return Int((state >> 33) % UInt64(sides))
  }
}

/// The definition, by looking at every row: those reaching into the span, which must be
/// one run (tops and bottoms never decrease). Nil for none.
private func reaching(_ placements: [Placement], _ top: CGFloat, _ bottom: CGFloat) -> Range<Int>? {
  let hits = placements.indices.filter { placements[$0].bottom > top && placements[$0].top < bottom }
  guard let first = hits.first, let last = hits.last else { return nil }
  #expect(hits == Array(first...last), "the rows reaching in are one run: \(hits)")
  return first..<(last + 1)
}

/// Three rows with a gap of 4 and padding of 10: at 10..<40, 44..<64 and 68..<78.
private let three = StaticTranscriptStack.place(heights: [30, 20, 10], gap: 4, padding: 10).placements

struct StaticTranscriptStackRowsTests {
  // MARK: Nothing to find

  @Test func anEmptyStackHasNoRows() {
    #expect(StaticTranscriptStack.rows([], from: 0, to: 100).isEmpty)
    #expect(StaticTranscriptStack.rows([], from: -50, to: 50).isEmpty)
    #expect(StaticTranscriptStack.rows([], from: 0, to: 0).isEmpty)
  }

  @Test func theFixtureStackIsWhereTheseTestsSayItIs() {
    #expect(three == [.init(top: 10, height: 30), .init(top: 44, height: 20), .init(top: 68, height: 10)])
  }

  @Test func aSpanAboveEveryRowFindsNone() {
    #expect(StaticTranscriptStack.rows(three, from: -100, to: -1).isEmpty)
    #expect(StaticTranscriptStack.rows(three, from: 0, to: 5).isEmpty)
    #expect(StaticTranscriptStack.rows(three, from: 0, to: 9.5).isEmpty)
  }

  /// A span ending exactly at the first row's top does not reach in.
  @Test func aSpanEndingAtTheFirstRowsTopFindsNone() {
    #expect(StaticTranscriptStack.rows(three, from: 0, to: 10).isEmpty)
    #expect(StaticTranscriptStack.rows(three, from: -20, to: 10).isEmpty)
  }

  @Test func aSpanBelowEveryRowFindsNone() {
    #expect(StaticTranscriptStack.rows(three, from: 100, to: 200).isEmpty)
    #expect(StaticTranscriptStack.rows(three, from: 78.5, to: 90).isEmpty)
  }

  /// A span starting exactly at the last row's bottom does not reach in.
  @Test func aSpanStartingAtTheLastRowsBottomFindsNone() {
    #expect(StaticTranscriptStack.rows(three, from: 78, to: 200).isEmpty)
    #expect(StaticTranscriptStack.rows(three, from: 78, to: 78.5).isEmpty)
  }

  /// A span between two rows (in the gap) finds neither.
  @Test func aSpanInsideAGapFindsNone() {
    #expect(StaticTranscriptStack.rows(three, from: 40, to: 44).isEmpty)
    #expect(StaticTranscriptStack.rows(three, from: 41, to: 43).isEmpty)
    #expect(StaticTranscriptStack.rows(three, from: 64, to: 68).isEmpty)
  }

  // MARK: Inside one row

  @Test func aSpanInsideOneRowFindsThatRow() {
    #expect(StaticTranscriptStack.rows(three, from: 15, to: 20) == 0..<1)
    #expect(StaticTranscriptStack.rows(three, from: 46, to: 50) == 1..<2)
    #expect(StaticTranscriptStack.rows(three, from: 70, to: 72) == 2..<3)
  }

  @Test func aSpanFillingOneRowExactlyFindsThatRow() {
    #expect(StaticTranscriptStack.rows(three, from: 10, to: 40) == 0..<1)
    #expect(StaticTranscriptStack.rows(three, from: 44, to: 64) == 1..<2)
    #expect(StaticTranscriptStack.rows(three, from: 68, to: 78) == 2..<3)
  }

  @Test func aSpanLargerThanOneRowWithinItsGapsFindsThatRow() {
    // From the gap above the second row to the gap below it.
    #expect(StaticTranscriptStack.rows(three, from: 41, to: 66) == 1..<2)
  }

  // MARK: Edges at a row's top or bottom

  /// One point of overlap is enough.
  @Test func aSpanReachingOnePointIntoARowFindsIt() {
    #expect(StaticTranscriptStack.rows(three, from: 0, to: 11) == 0..<1)
    #expect(StaticTranscriptStack.rows(three, from: 39, to: 100) == 0..<3)
    #expect(StaticTranscriptStack.rows(three, from: 40, to: 45) == 1..<2)
    #expect(StaticTranscriptStack.rows(three, from: 63, to: 69) == 1..<3)
    #expect(StaticTranscriptStack.rows(three, from: 77, to: 100) == 2..<3)
  }

  /// A fraction of a point over the edge counts; the edge itself does not.
  @Test func theEdgeItselfDoesNotCountButAFractionBeyondIt() {
    #expect(StaticTranscriptStack.rows(three, from: 0, to: 10.001) == 0..<1)
    #expect(StaticTranscriptStack.rows(three, from: 39.999, to: 41) == 0..<1)
    #expect(StaticTranscriptStack.rows(three, from: 40, to: 41).isEmpty)
    #expect(StaticTranscriptStack.rows(three, from: 77.999, to: 80) == 2..<3)
    #expect(StaticTranscriptStack.rows(three, from: 78, to: 80).isEmpty)
  }

  @Test func aSpanEndingAtARowsTopLeavesThatRowOut() {
    // Rows 0 and 1; row 2's top is 68.
    #expect(StaticTranscriptStack.rows(three, from: 20, to: 68) == 0..<2)
    // Row 1's top is 44.
    #expect(StaticTranscriptStack.rows(three, from: 20, to: 44) == 0..<1)
  }

  @Test func aSpanStartingAtARowsBottomLeavesThatRowOut() {
    #expect(StaticTranscriptStack.rows(three, from: 40, to: 100) == 1..<3)
    #expect(StaticTranscriptStack.rows(three, from: 64, to: 100) == 2..<3)
  }

  @Test func aSpanOverEverythingFindsEveryRow() {
    #expect(StaticTranscriptStack.rows(three, from: 0, to: 1_000) == 0..<3)
    #expect(StaticTranscriptStack.rows(three, from: -1_000, to: 1_000) == 0..<3)
    #expect(StaticTranscriptStack.rows(three, from: 10, to: 78) == 0..<3)
  }

  @Test func aSpanAcrossTwoRowsFindsBothAndNotTheThird() {
    #expect(StaticTranscriptStack.rows(three, from: 30, to: 50) == 0..<2)
    #expect(StaticTranscriptStack.rows(three, from: 50, to: 70) == 1..<3)
  }

  // MARK: Rows of height 0

  private let withZero = StaticTranscriptStack.place(heights: [30, 0, 20], gap: 4, padding: 10).placements

  @Test func theZeroHeightFixtureIsWhereTheseTestsSayItIs() {
    // The empty row takes no gap and sits at the first row's bottom.
    #expect(withZero[0] == .init(top: 10, height: 30))
    #expect(withZero[1] == .init(top: 40, height: 0))
    #expect(withZero[2] == .init(top: 44, height: 20))
  }

  /// An empty row strictly inside the span is in the range.
  @Test func anEmptyRowInsideTheSpanIsInTheRange() {
    #expect(StaticTranscriptStack.rows(withZero, from: 35, to: 50) == 0..<3)
    #expect(StaticTranscriptStack.rows(withZero, from: 30, to: 44) == 0..<2)
    #expect(StaticTranscriptStack.rows(withZero, from: 39, to: 41) == 0..<2)
    #expect(StaticTranscriptStack.rows(withZero, from: 0, to: 1_000) == 0..<3)
  }

  /// An empty row on the span's edge is not: its top is its bottom, so it does not reach in.
  @Test func anEmptyRowOnTheSpansEdgeIsLeftOut() {
    #expect(StaticTranscriptStack.rows(withZero, from: 20, to: 40) == 0..<1)
    #expect(StaticTranscriptStack.rows(withZero, from: 40, to: 60) == 2..<3)
    #expect(StaticTranscriptStack.rows(withZero, from: 40, to: 44).isEmpty)
  }

  @Test func aSpanPastAnEmptyRowStartsAfterIt() {
    #expect(StaticTranscriptStack.rows(withZero, from: 41, to: 50) == 2..<3)
  }

  @Test func rowsThatAreAllEmptyAreFoundOnlyStrictlyInside() {
    let all = StaticTranscriptStack.place(heights: [0, 0, 0], gap: 4, padding: 10).placements
    let at = all[0].top
    #expect(all.allSatisfy { $0.top == at && $0.height == 0 })
    #expect(StaticTranscriptStack.rows(all, from: at - 5, to: at + 5) == 0..<3)
    #expect(StaticTranscriptStack.rows(all, from: at, to: at + 5).isEmpty)
    #expect(StaticTranscriptStack.rows(all, from: at - 5, to: at).isEmpty)
    #expect(StaticTranscriptStack.rows(all, from: at + 1, to: at + 9).isEmpty)
  }

  /// Trailing empty rows sit at the last drawn row's bottom.
  @Test func trailingEmptyRowsAreFoundWhenTheSpanCrossesTheLastBottom() {
    let stack = StaticTranscriptStack.place(heights: [30, 0, 0], gap: 4, padding: 10).placements
    #expect(stack[1].top == 40 && stack[2].top == 40)
    #expect(StaticTranscriptStack.rows(stack, from: 35, to: 100) == 0..<3)
    #expect(StaticTranscriptStack.rows(stack, from: 20, to: 40) == 0..<1)
    #expect(StaticTranscriptStack.rows(stack, from: 40, to: 100).isEmpty)
  }

  // MARK: Against the definition

  /// Every stack of up to four rows from 0, 7 and 30, against every span between the edges
  /// of its rows (and a point either side of each, and beyond both ends).
  @Test func everySmallStackAndSpanAgreesWithLookingAtEveryRow() {
    var checked = 0
    var lists: [[CGFloat]] = [[]]
    var layer: [[CGFloat]] = [[]]
    for _ in 0..<4 {
      layer = layer.flatMap { prefix in [0, 7, 30].map { prefix + [CGFloat($0)] } }
      lists += layer
    }
    for heights in lists {
      let stack = StaticTranscriptStack.place(heights: heights, gap: 4, padding: 10)
      let placements = stack.placements
      var edges: Set<CGFloat> = [-5, stack.height + 5, 0]
      for place in placements {
        for edge in [place.top, place.bottom] { edges.formUnion([edge - 1, edge, edge + 1]) }
      }
      let sorted = edges.sorted()
      for top in sorted {
        for bottom in sorted where bottom > top {
          let found = StaticTranscriptStack.rows(placements, from: top, to: bottom)
          if let expected = reaching(placements, top, bottom) {
            #expect(found == expected, "\(heights) span \(top)..<\(bottom)")
          } else {
            #expect(found.isEmpty, "\(heights) span \(top)..<\(bottom): \(found)")
          }
          checked += 1
        }
      }
    }
    #expect(checked > 10_000, "\(checked) spans checked")
  }

  /// Seeded stacks of real heights at the real gap, against random viewports and margins.
  @Test func seededStacksAgreeWithLookingAtEveryRow() {
    var dice = Dice(state: 0x5747_1C4)
    for trial in 0..<300 {
      let count = dice.roll(150)
      var heights: [CGFloat] = []
      for _ in 0..<count {
        // Often empty, now and then negative (which reads as 0).
        let kind = dice.roll(8)
        let whole = CGFloat(1 + dice.roll(120))
        heights.append(kind < 2 ? 0 : (kind == 2 ? -whole : whole))
      }
      let stack = StaticTranscriptStack.place(heights: heights)
      let placements = stack.placements
      for _ in 0..<20 {
        let top = CGFloat(dice.roll(Int(max(1, stack.height)) + 200)) - 100
        let length = CGFloat(1 + dice.roll(900))
        let found = StaticTranscriptStack.rows(placements, from: top, to: top + length)
        if let expected = reaching(placements, top, top + length) {
          #expect(found == expected, "trial \(trial): \(top)..<\(top + length)")
        } else {
          #expect(found.isEmpty, "trial \(trial): \(top)..<\(top + length): \(found)")
        }
      }
    }
  }

  /// The visible row is in the range of a span that starts at the viewport's top, and a
  /// wider span finds at least what a narrower one inside it does.
  @Test func theFirstVisibleRowIsInItsSpansRangeAndWiderSpansFindMore() {
    var dice = Dice(state: 0xC0FFEE)
    for trial in 0..<200 {
      var heights: [CGFloat] = []
      for _ in 0..<(1 + dice.roll(100)) { heights.append(CGFloat(dice.roll(4) == 0 ? 0 : 1 + dice.roll(100))) }
      let stack = StaticTranscriptStack.place(heights: heights)
      let placements = stack.placements
      let top = CGFloat(dice.roll(Int(max(1, stack.height))))
      let bottom = top + CGFloat(1 + dice.roll(600))
      let found = StaticTranscriptStack.rows(placements, from: top, to: bottom)
      if let first = StaticTranscriptStack.firstVisible(placements, viewportTop: top),
        placements[first].top < bottom
      {
        #expect(found.contains(first), "trial \(trial): row \(first) not in \(found)")
      }
      let wider = StaticTranscriptStack.rows(placements, from: top - 50, to: bottom + 50)
      if !found.isEmpty {
        #expect(wider.lowerBound <= found.lowerBound && wider.upperBound >= found.upperBound)
      }
    }
  }

  /// A long stack, found by search: a span in the middle of a thousand rows finds just the
  /// rows there.
  @Test func aSpanInTheMiddleOfAThousandRowsFindsJustThoseRows() {
    let stack = StaticTranscriptStack.place(heights: Array(repeating: 16, count: 1_000), gap: 4, padding: 10)
    let placements = stack.placements
    // Row i is at 10 + 20 i ..< 26 + 20 i.
    let found = StaticTranscriptStack.rows(placements, from: 10_000, to: 10_400)
    #expect(found == 499..<520, "\(found)")
    #expect(found == reaching(placements, 10_000, 10_400))
    #expect(StaticTranscriptStack.rows(placements, from: 0, to: 1_000_000) == 0..<1_000)
    #expect(StaticTranscriptStack.rows(placements, from: stack.height, to: stack.height + 100).isEmpty)
  }
}
