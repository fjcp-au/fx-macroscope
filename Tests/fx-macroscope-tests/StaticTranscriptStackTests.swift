import CoreGraphics
import MacsSharedCore
import Testing

@testable import fx_macroscope

/// The static transcript's pure layout (`StaticTranscriptStack`, macs/tester, 21 Nov),
/// written from the spec in `docs/designs/transcript.md` and the type's own contract: the
/// stack's space is today's (`entryGap` above the first row, between rows and below the
/// last); a row of height 0 draws nothing and gets no gap; offsets are the document's
/// flipped coordinates; `replace` is `place` from an index; `firstVisible` is the first
/// drawn row reaching below the viewport's top.

/// What the suites below share.
private enum StackSpec {
  typealias Placement = StaticTranscriptStack.Placement

  /// A repeatable generator (no system randomness: a failure must come back).
  struct Dice {
    var state: UInt64
    mutating func roll(_ sides: Int) -> Int {
      state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
      return Int((state >> 33) % UInt64(sides))
    }
  }

  /// A height as a row might have it: often 0, whole and fractional, and now and then
  /// negative (which reads as 0).
  static func height(_ dice: inout Dice) -> CGFloat {
    switch dice.roll(8) {
    case 0, 1: 0
    case 2: -CGFloat(1 + dice.roll(20))
    case 3: CGFloat(dice.roll(400)) / 4 + 0.25
    default: CGFloat(1 + dice.roll(120))
    }
  }

  static func heights(_ dice: inout Dice, count: Int) -> [CGFloat] {
    (0..<count).map { _ in height(&dice) }
  }

  /// Every list of up to `length` heights from `alphabet`.
  static func lists(of alphabet: [CGFloat], upTo length: Int) -> [[CGFloat]] {
    var all: [[CGFloat]] = [[]]
    var layer: [[CGFloat]] = [[]]
    for _ in 0..<length {
      layer = layer.flatMap { prefix in alphabet.map { prefix + [$0] } }
      all += layer
    }
    return all
  }
}

// MARK: place

struct StaticTranscriptStackPlaceTests {
  private let gap: CGFloat = 4
  private let pad: CGFloat = 10

  private func place(_ heights: [CGFloat]) -> (placements: [StaticTranscriptStack.Placement], height: CGFloat) {
    StaticTranscriptStack.place(heights: heights, gap: gap, padding: pad)
  }

  /// Nothing to stack: the two paddings.
  @Test func anEmptyStackIsTheTwoPaddings() {
    let stack = place([])
    #expect(stack.placements.isEmpty)
    #expect(stack.height == 2 * pad)
  }

  @Test func oneRowIsBetweenTheTwoPaddings() {
    let stack = place([30])
    #expect(stack.placements == [.init(top: pad, height: 30)])
    #expect(stack.height == pad + 30 + pad)
  }

  @Test func rowsAreAGapApart() {
    let stack = place([30, 20, 10])
    #expect(
      stack.placements == [
        .init(top: 10, height: 30), .init(top: 44, height: 20), .init(top: 68, height: 10),
      ])
    // Typed: inside `#expect` a long literal sum is not inferred as `CGFloat`.
    let height: CGFloat = 10 + 30 + 4 + 20 + 4 + 10 + 10
    #expect(stack.height == height)
  }

  /// A placement's bottom is its top and its height.
  @Test func aPlacementsBottomIsItsTopAndHeight() {
    #expect(StaticTranscriptStack.Placement(top: 12, height: 30).bottom == 42)
    #expect(StaticTranscriptStack.Placement(top: 12, height: 0).bottom == 12)
  }

  // MARK: Rows of no height

  /// First: nothing above the first drawn row but the padding, and no gap before it.
  @Test func aZeroHeightFirstRowGetsNoGap() {
    let stack = place([0, 30])
    #expect(stack.placements == [.init(top: 10, height: 0), .init(top: 10, height: 30)])
    #expect(stack.height == place([30]).height)
  }

  /// Middle: no gap for it, and the gap between its neighbours is one, not two.
  @Test func aZeroHeightMiddleRowGetsNoGapAndAddsNone() {
    let stack = place([30, 0, 20])
    #expect(
      stack.placements == [
        .init(top: 10, height: 30), .init(top: 40, height: 0), .init(top: 44, height: 20),
      ])
    #expect(stack.height == place([30, 20]).height)
  }

  /// Several in a row in the middle: still one gap.
  @Test func severalZeroHeightRowsInTheMiddleAddNoGap() {
    let stack = place([30, 0, 0, 0, 20])
    #expect(stack.height == place([30, 20]).height)
    #expect(stack.placements.last == .init(top: 44, height: 20))
    #expect(stack.placements[1...3].allSatisfy { $0.height == 0 && $0.top == 40 })
  }

  /// Last: it sits at the bottom of the last drawn row, with no gap below that.
  @Test func aZeroHeightLastRowGetsNoGapAndAddsNone() {
    let stack = place([30, 0])
    #expect(stack.placements == [.init(top: 10, height: 30), .init(top: 40, height: 0)])
    #expect(stack.height == place([30]).height)
  }

  @Test func allRowsOfZeroHeightAreTheTwoPaddings() {
    let stack = place([0, 0, 0])
    #expect(stack.placements.count == 3)
    #expect(stack.placements.allSatisfy { $0.top == pad && $0.height == 0 })
    #expect(stack.height == 2 * pad)
  }

  /// Negative heights read as 0: the same places and height as zeros, and a placement
  /// whose height is 0 (never negative).
  @Test func negativeHeightsReadAsZero() {
    #expect(place([-5, 30, -1, 20, -100]) == place([0, 30, 0, 20, 0]))
    let stack = place([-5, 30])
    #expect(stack.placements[0].height == 0)
    #expect(place([-1, -2]).height == 2 * pad)
    #expect(place([-.infinity, 30]) == place([0, 30]))
  }

  // MARK: The parameters

  /// The stack's space is the transcript's own (020349): `entryGap` between rows, lines
  /// included, and `columnPadding` above and below, by default.
  @Test func theDefaultsAreTheTranscriptsGapAndPadding() {
    let heights: [CGFloat] = [10, 0, 25, 7]
    let plain = StaticTranscriptStack.place(heights: heights)
    let gap = StaticTranscriptStyle.entryGap
    let pad = StaticTranscriptStyle.columnPadding
    #expect(plain == StaticTranscriptStack.place(heights: heights, gap: gap, lineGap: gap, padding: pad))
    #expect(plain.placements.first?.top == pad)
    #expect(plain.height == pad + 10 + gap + 25 + gap + 7 + pad)
    #expect(gap > 0)
    let line = StaticTranscriptStack.Edges(leadsWithLine: true, endsWithLine: true)
    let lines = StaticTranscriptStack.place(heights: [10, 10], edges: [line, line])
    #expect(lines.placements[1].top - lines.placements[0].bottom == gap, "two lines stand entryGap apart")
  }

  @Test func noGapAndNoPaddingPackTheRows() {
    let stack = StaticTranscriptStack.place(heights: [10, 0, 20], gap: 0, padding: 0)
    #expect(stack.placements == [.init(top: 0, height: 10), .init(top: 10, height: 0), .init(top: 10, height: 20)])
    #expect(stack.height == 30)
  }

  @Test func paddingAndGapAreIndependent() {
    let stack = StaticTranscriptStack.place(heights: [10, 10], gap: 1, padding: 100)
    #expect(stack.placements.map(\.top) == [100, 111])
    let height: CGFloat = 100 + 10 + 1 + 10 + 100
    #expect(stack.height == height)
  }

  // MARK: Properties

  /// Over every list of heights from a small alphabet: tops never decrease, a drawn row
  /// is a gap below the previous drawn row, the first drawn row is at the padding, and
  /// the height is padding, the heights, the gaps between drawn rows, padding.
  @Test func everyStackKeepsItsRules() {
    let alphabet: [CGFloat] = [0, -3, 7, 30.5]
    for heights in StackSpec.lists(of: alphabet, upTo: 5) {
      let stack = place(heights)
      #expect(stack.placements.count == heights.count, "\(heights)")
      let drawn = stack.placements.filter { $0.height > 0 }
      let expected = 2 * pad + drawn.map(\.height).reduce(0, +) + gap * CGFloat(max(0, drawn.count - 1))
      #expect(stack.height == expected, "\(heights)")
      #expect(drawn.first.map { $0.top == pad } ?? true, "\(heights)")
      for (before, after) in zip(drawn, drawn.dropFirst()) {
        #expect(after.top == before.bottom + gap, "\(heights)")
      }
      for (before, after) in zip(stack.placements, stack.placements.dropFirst()) {
        #expect(after.top >= before.top, "tops never decrease: \(heights)")
        #expect(after.top >= before.bottom, "no overlap: \(heights)")
      }
      for (placement, raw) in zip(stack.placements, heights) {
        #expect(placement.height == max(0, raw), "\(heights)")
        #expect(placement.top >= pad && placement.bottom <= stack.height - pad, "\(heights)")
      }
    }
  }

  /// Seeded random lists, at the real gap.
  @Test func randomStacksKeepTheirRulesAtTheRealGap() {
    var dice = StackSpec.Dice(state: 7)
    for _ in 0..<300 {
      let count = dice.roll(14)
      let heights = StackSpec.heights(&dice, count: count)
      let stack = StaticTranscriptStack.place(heights: heights)
      var previous: CGFloat = -.infinity
      for placement in stack.placements {
        #expect(placement.top >= previous, "\(heights)")
        previous = placement.top
      }
      #expect(stack.height >= 2 * StaticTranscriptStyle.columnPadding)
      if let last = stack.placements.last {
        #expect(stack.height >= last.bottom + StaticTranscriptStyle.columnPadding - 0.001, "\(heights)")
      }
    }
  }
}

// MARK: replace

struct StaticTranscriptStackReplaceTests {
  private let gap: CGFloat = 4
  private let pad: CGFloat = 10

  private func place(_ heights: [CGFloat]) -> (placements: [StaticTranscriptStack.Placement], height: CGFloat) {
    StaticTranscriptStack.place(heights: heights, gap: gap, padding: pad)
  }

  private func replace(
    _ old: [CGFloat], with new: [CGFloat], from index: Int
  ) -> (placements: [StaticTranscriptStack.Placement], height: CGFloat) {
    StaticTranscriptStack.replace(
      place(old).placements, heights: new, from: index, gap: gap, padding: pad)
  }

  /// Rows appended: from the old count.
  @Test func appendedRowsArePlacedBelow() {
    let old: [CGFloat] = [30, 20]
    let new = old + [10, 5]
    #expect(replace(old, with: new, from: old.count) == place(new))
  }

  /// A row changed in height: it and the rows below move, the rows above do not.
  @Test func aChangedHeightMovesTheRowsBelowItOnly() {
    let old: [CGFloat] = [30, 20, 10, 40]
    let new: [CGFloat] = [30, 50, 10, 40]
    let result = replace(old, with: new, from: 1)
    #expect(result == place(new))
    #expect(result.placements[0] == place(old).placements[0])
    #expect(result.placements[2].top == place(old).placements[2].top + 30)
  }

  /// Rows removed from the end: from the new count.
  @Test func rowsRemovedAtTheEndLeaveTheOthersAndShortenTheDocument() {
    let old: [CGFloat] = [30, 20, 10, 40]
    let new = Array(old.prefix(2))
    #expect(replace(old, with: new, from: 2) == place(new))
  }

  /// Rows removed from the middle: from where they were.
  @Test func rowsRemovedFromTheMiddle() {
    let old: [CGFloat] = [30, 20, 10, 40]
    let new: [CGFloat] = [30, 40]
    #expect(replace(old, with: new, from: 1) == place(new))
  }

  /// Zero-height rows around the index: the gap rules reach across it.
  @Test func zeroHeightRowsAroundTheIndex() {
    // Zeros just above the index, after a drawn row.
    #expect(replace([30, 0, 0], with: [30, 0, 0, 20], from: 3) == place([30, 0, 0, 20]))
    // Only zeros above: the first drawn row is still the first (no gap above it).
    #expect(replace([0, 0], with: [0, 0, 20], from: 2) == place([0, 0, 20]))
    #expect(replace([0, 0, 0], with: [0, 0, 0, 0], from: 3) == place([0, 0, 0, 0]))
    // A zero at the index, becoming drawn, and a drawn one becoming zero.
    #expect(replace([30, 0, 20], with: [30, 15, 20], from: 1) == place([30, 15, 20]))
    #expect(replace([30, 15, 20], with: [30, 0, 20], from: 1) == place([30, 0, 20]))
    #expect(replace([30, 15], with: [30, 0], from: 1) == place([30, 0]))
    // Zeros below the index.
    #expect(replace([30, 20], with: [30, 20, 0, 0, 5], from: 2) == place([30, 20, 0, 0, 5]))
    // The row above the index is a zero and the last drawn row is further up.
    #expect(replace([30, 20, 0], with: [30, 20, 0, 7], from: 3) == place([30, 20, 0, 7]))
  }

  /// Index 0, or past what was placed, or past the new heights: `place` itself.
  @Test func anIndexOutsideWhatWasPlacedFallsBackToPlace() {
    let old: [CGFloat] = [30, 20]
    #expect(replace(old, with: [5, 6, 7], from: 0) == place([5, 6, 7]))
    #expect(replace(old, with: [30, 20, 7], from: 3) == place([30, 20, 7]), "past the old placements")
    #expect(replace(old, with: [30, 20, 7], from: 99) == place([30, 20, 7]))
    #expect(replace(old, with: [9], from: 2) == place([9]), "past the new heights")
    #expect(replace(old, with: [], from: 1) == place([]))
    #expect(replace(old, with: [30, 20], from: -1) == place([30, 20]), "a negative index")
    #expect(replace([], with: [4, 5], from: 0) == place([4, 5]))
    #expect(replace([], with: [], from: 0) == place([]))
  }

  /// Nothing changed: from the end, the same answer.
  @Test func replacingNothingGivesTheSameStack() {
    let heights: [CGFloat] = [30, 0, 20, 0]
    for index in 0...heights.count {
      #expect(replace(heights, with: heights, from: index) == place(heights), "from \(index)")
    }
  }

  /// The old placements are only read: the rows above the index come back unchanged.
  @Test func theRowsAboveTheIndexKeepTheirPlaces() {
    let old: [CGFloat] = [30, 20, 10, 40, 5]
    let oldPlaces = place(old).placements
    for index in 1..<old.count {
      var new = old
      new[index] += 11
      new.append(3)
      let result = replace(old, with: new, from: index)
      #expect(Array(result.placements.prefix(index)) == Array(oldPlaces.prefix(index)), "from \(index)")
    }
  }

  // MARK: Properties

  /// For every pair of lists over a small alphabet that share a prefix, from any index
  /// within the prefix: `replace` is `place` over the new heights.
  @Test func replaceIsPlaceForEveryIndexWithinTheSharedPrefix() {
    let lists = StackSpec.lists(of: [0, 7, 30], upTo: 4)
    var checked = 0
    for old in lists {
      let oldPlaces = place(old).placements
      for new in lists {
        let shared = zip(old, new).prefix { $0 == $1 }.count
        for index in 0...shared {
          let result = StaticTranscriptStack.replace(
            oldPlaces, heights: new, from: index, gap: gap, padding: pad)
          let expected = place(new)
          #expect(result.placements == expected.placements, "\(old) -> \(new) from \(index)")
          #expect(result.height == expected.height, "\(old) -> \(new) from \(index)")
          checked += 1
        }
      }
    }
    #expect(checked > 10_000)
  }

  /// Seeded random lists with fractional and negative heights: a random edit (change,
  /// append, remove) from the first index it touches.
  @Test func replaceIsPlaceOverRandomEdits() {
    var dice = StackSpec.Dice(state: 99)
    for round in 0..<400 {
      let oldCount = dice.roll(12)
      let old = StackSpec.heights(&dice, count: oldCount)
      let keep = dice.roll(old.count + 1)
      let extra = dice.roll(6)
      let new = Array(old.prefix(keep)) + StackSpec.heights(&dice, count: extra)
      let result = StaticTranscriptStack.replace(
        place(old).placements, heights: new, from: keep, gap: gap, padding: pad)
      let expected = place(new)
      #expect(result.placements == expected.placements, "round \(round): \(old) -> \(new) from \(keep)")
      #expect(result.height == expected.height, "round \(round)")
    }
  }

  /// At the real gap and padding, with the defaults of both.
  @Test func replaceUsesTheSameDefaultsAsPlace() {
    let old: [CGFloat] = [30, 20, 10]
    let new: [CGFloat] = [30, 20, 10, 8]
    let result = StaticTranscriptStack.replace(
      StaticTranscriptStack.place(heights: old).placements, heights: new, from: 3)
    #expect(result == StaticTranscriptStack.place(heights: new))
  }
}

// MARK: firstVisible

struct StaticTranscriptStackFirstVisibleTests {
  private func stack(_ heights: [CGFloat]) -> [StaticTranscriptStack.Placement] {
    StaticTranscriptStack.place(heights: heights, gap: 4, padding: 10).placements
  }

  private func first(_ heights: [CGFloat], at top: CGFloat) -> Int? {
    StaticTranscriptStack.firstVisible(stack(heights), viewportTop: top)
  }

  @Test func anEmptyStackHasNoVisibleRow() {
    #expect(StaticTranscriptStack.firstVisible([], viewportTop: 0) == nil)
    #expect(StaticTranscriptStack.firstVisible([], viewportTop: -50) == nil)
  }

  /// Rows at 10..<40, 44..<64, 68..<78.
  @Test func theFirstRowReachingBelowTheViewportsTop() {
    let heights: [CGFloat] = [30, 20, 10]
    #expect(first(heights, at: 0) == 0)
    #expect(first(heights, at: 10) == 0)
    #expect(first(heights, at: 39.5) == 0)
    #expect(first(heights, at: 42) == 1, "in the gap: the row below it")
    #expect(first(heights, at: 50) == 1)
    #expect(first(heights, at: 66) == 2)
    #expect(first(heights, at: 77.5) == 2)
  }

  /// Exactly at a row's bottom, that row is no longer visible: the next one is.
  @Test func aViewportExactlyAtARowsBottomGivesTheNextRow() {
    let heights: [CGFloat] = [30, 20, 10]
    #expect(first(heights, at: 40) == 1)
    #expect(first(heights, at: 64) == 2)
  }

  @Test func aViewportAboveEveryRowGivesTheFirst() {
    #expect(first([30, 20], at: -100) == 0)
    #expect(first([30, 20], at: -0.001) == 0)
  }

  /// Nothing below the viewport's top: nil, at the last bottom exactly and past it.
  @Test func aViewportBelowEveryRowGivesNothing() {
    let heights: [CGFloat] = [30, 20, 10]
    #expect(first(heights, at: 78) == nil, "at the last row's bottom")
    #expect(first(heights, at: 78.5) == nil)
    #expect(first(heights, at: 10_000) == nil)
  }

  /// Rows that draw nothing are never the answer.
  @Test func zeroHeightRowsAreSkipped() {
    // Zero first: 10, then a row at 10..<40.
    #expect(first([0, 30], at: 0) == 1)
    #expect(first([0, 0, 30], at: 5) == 2)
    // Zero between: the viewport at the bottom of the row before it.
    #expect(first([30, 0, 20], at: 40) == 2)
    #expect(first([30, 0, 20], at: 39) == 0)
    // Zero last: nothing after the last drawn row.
    #expect(first([30, 0], at: 40) == nil)
    #expect(first([30, 0], at: 39) == 0)
    // Several in a row.
    #expect(first([30, 0, 0, 0, 20], at: 40) == 4)
  }

  @Test func aStackOfRowsThatDrawNothingHasNoVisibleRow() {
    #expect(first([0, 0, 0], at: 0) == nil)
    #expect(first([0, 0, 0], at: -10) == nil)
    #expect(first([-4, 0], at: 0) == nil)
  }

  @Test func oneRow() {
    #expect(first([30], at: 0) == 0)
    #expect(first([30], at: 39.9) == 0)
    #expect(first([30], at: 40) == nil)
  }

  /// A long stack is a binary search: the answer is a linear scan's, for every viewport.
  @Test func theAnswerIsTheLinearScansForAnyStackAndViewport() {
    var dice = StackSpec.Dice(state: 31)
    for _ in 0..<200 {
      let count = dice.roll(40)
      let heights = StackSpec.heights(&dice, count: count)
      let placements = StaticTranscriptStack.place(heights: heights).placements
      let end = StaticTranscriptStack.place(heights: heights).height
      var tops: [CGFloat] = [-20, 0, end, end + 5]
      for _ in 0..<25 { tops.append(CGFloat(dice.roll(Int(max(1, end) * 4))) / 4) }
      for placement in placements { tops += [placement.top, placement.bottom, placement.bottom - 0.25] }
      for top in tops {
        let linear = placements.firstIndex { $0.height > 0 && $0.bottom > top }
        #expect(
          StaticTranscriptStack.firstVisible(placements, viewportTop: top) == linear,
          "\(heights) at \(top)")
      }
    }
  }

  /// A long stack, as the transcript has: every top lands on the right row.
  @Test func aLongStackAnswersEveryRowAtItsTop() {
    let heights = [CGFloat](repeating: 18, count: 5_000)
    let placements = StaticTranscriptStack.place(heights: heights).placements
    for index in stride(from: 0, to: heights.count, by: 97) {
      #expect(
        StaticTranscriptStack.firstVisible(placements, viewportTop: placements[index].top) == index)
      #expect(
        StaticTranscriptStack.firstVisible(placements, viewportTop: placements[index].bottom)
          == (index + 1 < heights.count ? index + 1 : nil))
    }
  }
}

// MARK: rowWidth

struct StaticTranscriptStackRowWidthTests {
  @Test func thePaneLessAnIndentEachSide() {
    #expect(StaticTranscriptStack.rowWidth(paneWidth: 500, indent: 10) == 480)
    #expect(StaticTranscriptStack.rowWidth(paneWidth: 21, indent: 10) == 1)
    #expect(StaticTranscriptStack.rowWidth(paneWidth: 500, indent: 0) == 500)
  }

  @Test func neverBelowZero() {
    #expect(StaticTranscriptStack.rowWidth(paneWidth: 20, indent: 10) == 0)
    #expect(StaticTranscriptStack.rowWidth(paneWidth: 19, indent: 10) == 0)
    #expect(StaticTranscriptStack.rowWidth(paneWidth: 0, indent: 10) == 0)
    #expect(StaticTranscriptStack.rowWidth(paneWidth: -50, indent: 10) == 0)
    #expect(StaticTranscriptStack.rowWidth(paneWidth: 0) == 0)
  }

  @Test func theDefaultIndentIsTheColumnsPadding() {
    let indent = StaticTranscriptStyle.columnPadding
    #expect(StaticTranscriptStack.rowWidth(paneWidth: 600) == 600 - 2 * indent)
    #expect(StaticTranscriptStack.rowWidth(paneWidth: 2 * indent) == 0)
    #expect(StaticTranscriptStack.rowWidth(paneWidth: 2 * indent - 1) == 0)
  }

  /// Wider panes give wider rows, never narrower.
  @Test func aWiderPaneNeverGivesANarrowerRow() {
    var last: CGFloat = 0
    for width in stride(from: CGFloat(-10), through: 800, by: 3.5) {
      let row = StaticTranscriptStack.rowWidth(paneWidth: width)
      #expect(row >= last, "width \(width)")
      #expect(row >= 0)
      last = row
    }
  }
}
