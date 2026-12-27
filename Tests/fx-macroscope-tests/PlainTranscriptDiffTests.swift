import MicroProtocol
import Testing

@testable import fx_macroscope

/// `PlainTranscriptDiff`: what the text body must change between two passes.
@Suite("Plain transcript diff")
struct PlainTranscriptDiffTests {
  typealias Piece = PlainTranscriptPiece

  static func answers(_ ids: Range<Int>) -> [Piece] {
    ids.map { Piece(id: $0, content: .answer("answer \($0)")) }
  }

  @Test func identicalListsChangeNothing() {
    let pieces = Self.answers(0..<5)
    #expect(PlainTranscriptDiff.plan(old: pieces, new: pieces) == .none)
  }

  @Test func appendedPiecesAppend() {
    #expect(PlainTranscriptDiff.plan(old: Self.answers(0..<3), new: Self.answers(0..<5)) == .append(from: 3))
  }

  @Test func theLastPieceChangingReplacesTheTail() {
    var new = Self.answers(0..<5)
    new[4] = Piece(id: 4, content: .answer("answer 4, longer"))
    #expect(PlainTranscriptDiff.plan(old: Self.answers(0..<5), new: new) == .replaceTail(fromIndex: 4))
  }

  /// The main path: at the cap, each new row drops one from the front.
  @Test func atTheCapOneDroppedAndOneAppended() {
    var old = Self.answers(0..<300)
    for step in 0..<1000 {
      let new = Array(old.dropFirst()) + [Piece(id: 300 + step, content: .answer("new \(step)"))]
      #expect(PlainTranscriptDiff.plan(old: old, new: new) == .dropFront(count: 1, then: .append(from: 299)))
      old = new
    }
  }

  /// A tool row ten from the end gets its result after later rows landed: the full pass
  /// sees it.
  @Test func aRowFarUpChangingInPlace() {
    var old = Self.answers(0..<30)
    old[20] = Piece(
      id: 20, content: .tool(name: "read-file", args: "a", attention: .plain, log: []))
    var new = old
    new[20] = Piece(
      id: 20, content: .tool(name: "read-file", args: "a", attention: .plain, log: ["done"]))
    #expect(PlainTranscriptDiff.plan(old: old, new: new) == .replaceTail(fromIndex: 20))
  }

  @Test func aDroppedFrontAndAChangeInPlace() {
    let old = Self.answers(0..<10)
    var new = Array(old.dropFirst(2))
    new[5] = Piece(id: new[5].id, content: .answer("changed"))
    #expect(
      PlainTranscriptDiff.plan(old: old, new: new) == .dropFront(count: 2, then: .replaceTail(fromIndex: 5)))
  }

  @Test func aTrimAloneDropsTheFront() {
    let old = Self.answers(0..<10)
    #expect(
      PlainTranscriptDiff.plan(old: old, new: Array(old.dropFirst(4))) == .dropFront(count: 4, then: .none))
  }

  @Test func aPrependRebuilds() {
    #expect(PlainTranscriptDiff.plan(old: Self.answers(5..<10), new: Self.answers(0..<10)) == .rebuild)
  }

  @Test func emptyListsEitherWay() {
    #expect(PlainTranscriptDiff.plan(old: [], new: []) == .none)
    #expect(PlainTranscriptDiff.plan(old: [], new: Self.answers(0..<3)) == .append(from: 0))
    #expect(PlainTranscriptDiff.plan(old: Self.answers(0..<3), new: []) == .rebuild)
  }

  @Test func aShorterPrefixCutsTheTail() {
    #expect(
      PlainTranscriptDiff.plan(old: Self.answers(0..<5), new: Self.answers(0..<3)) == .replaceTail(fromIndex: 3))
  }
}
