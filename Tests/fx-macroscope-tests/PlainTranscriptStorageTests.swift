import AppKit
import MicroProtocol
import Testing

@testable import fx_macroscope

/// `PlainTranscriptStorage` on an `NSTextStorage` alone: after any sequence of updates, the
/// body is the pieces' text joined by "\n", then the streaming tail, then the gate's line,
/// each after a "\n" only when something comes before it.
@MainActor
@Suite("Plain transcript storage")
struct PlainTranscriptStorageTests {
  typealias Piece = PlainTranscriptPiece

  let transcript = MicaTranscript()

  func makeStorage() -> PlainTranscriptStorage {
    PlainTranscriptStorage { [transcript] piece in
      PlainTranscriptStyle.attributed(piece.content, text: transcript.text(piece.content))
    }
  }

  /// What the body must read.
  func expected(_ pieces: [Piece], streaming: String? = nil, gate: String? = nil) -> String {
    let parts =
      pieces.map { PlainTranscriptStyle.shown($0.content, text: transcript.text($0.content)) }
      + [streaming, gate].compactMap { $0?.isEmpty == false ? $0 : nil }
    return parts.joined(separator: "\n")
  }

  /// Updates and checks the invariant, and every piece's range.
  @discardableResult
  func update(
    _ store: PlainTranscriptStorage, _ pieces: [Piece], streaming: String? = nil, gate: String? = nil,
    sourceLocation: SourceLocation = #_sourceLocation
  ) -> PlainTranscriptStorage.Edit {
    let edit = store.update(pieces: pieces, streaming: streaming, gate: gate)
    #expect(store.storage.string == expected(pieces, streaming: streaming, gate: gate), sourceLocation: sourceLocation)
    #expect(store.pieces == pieces, sourceLocation: sourceLocation)
    let string = store.storage.string as NSString
    for (index, piece) in pieces.enumerated() {
      let text = PlainTranscriptStyle.shown(piece.content, text: transcript.text(piece.content))
      #expect(string.substring(with: store.range(ofPiece: index)) == text, sourceLocation: sourceLocation)
    }
    return edit
  }

  static func answers(_ ids: Range<Int>) -> [Piece] {
    ids.map { Piece(id: $0, content: .answer("answer \($0)\nits second line")) }
  }

  @Test func appendsReplacesAndRebuilds() {
    let store = makeStorage()
    update(store, [])
    update(store, Self.answers(0..<3))
    update(store, Self.answers(0..<6))
    var changed = Self.answers(0..<6)
    changed[2] = Piece(id: 2, content: .tool(name: "read-file", args: "x", attention: .plain, log: []))
    update(store, changed)
    update(store, Array(changed.prefix(4)))
    update(store, [])
    update(store, Self.answers(3..<5))
  }

  @Test func theStreamGrowsThenLandsAsAnAnswer() {
    let store = makeStorage()
    let pieces = Self.answers(0..<2)
    update(store, pieces)
    update(store, pieces, streaming: "")
    update(store, pieces, streaming: "Par")
    update(store, pieces, streaming: "Partial reply")
    update(store, pieces, streaming: "Partial reply\nwith a second line")
    // The answer lands: the stream's range goes, the entry takes its place.
    let landed = pieces + [Piece(id: 2, content: .answer("Partial reply\nwith a second line"))]
    update(store, landed, streaming: nil)
    #expect(store.tailLength == 0)
  }

  @Test func aStreamOnAnEmptyBodyHasNoSeparator() {
    let store = makeStorage()
    update(store, [], streaming: "first words")
    #expect(store.storage.string == "first words")
    update(store, [], streaming: "first words", gate: "The agent asks: which?")
    update(store, [], gate: "The agent asks: which?")
    #expect(store.storage.string == "The agent asks: which?")
    update(store, [])
    #expect(store.storage.length == 0)
  }

  @Test func theGateComesAndGoes() {
    let store = makeStorage()
    let pieces = Self.answers(0..<3)
    update(store, pieces, gate: "Approve? rm x [y/N/5]")
    update(store, pieces)
    update(store, pieces, streaming: "thinking", gate: "Approve? rm x [y/N/5]")
    update(store, pieces + Self.answers(3..<4), streaming: "thinking", gate: "Approve? rm x [y/N/5]")
    update(store, pieces + Self.answers(3..<4), streaming: "thinking")
  }

  @Test func aDroppedFrontWithAStreamAndAGate() {
    let store = makeStorage()
    update(store, Self.answers(0..<10), streaming: "stream", gate: "gate")
    let edit = update(store, Self.answers(2..<11), streaming: "stream, more", gate: "gate")
    #expect(edit.plan == .dropFront(count: 2, then: .append(from: 8)))
    #expect(edit.deletedFront == 2 * (("answer 0\nits second line" as NSString).length + 1))
    #expect(edit.insertedFront == 0)
  }

  /// The cap's main path, many times over: the lengths, not ranges, keep every start right.
  @Test func manyDropsFromTheFrontKeepTheRangesRight() {
    let store = makeStorage()
    var pieces = Self.answers(0..<50)
    update(store, pieces)
    for step in 0..<300 {
      pieces = Array(pieces.dropFirst()) + [Piece(id: 50 + step, content: .answer("new \(step)"))]
      let edit = store.update(pieces: pieces, streaming: step % 3 == 0 ? "s\(step)" : nil, gate: nil)
      #expect(edit.plan == .dropFront(count: 1, then: .append(from: 49)))
    }
    update(store, pieces)
  }

  @Test func aPrependRebuildsAndSaysWhatCameInFront() {
    let store = makeStorage()
    update(store, Self.answers(5..<10))
    let edit = update(store, Self.answers(0..<10))
    #expect(edit.plan == .rebuild)
    #expect(edit.insertedFront == store.range(ofPiece: 5).location)
    #expect(edit.deletedFront == 0)
  }

  @Test func nothingChangedIsNoEdit() {
    let store = makeStorage()
    update(store, Self.answers(0..<3), streaming: "s", gate: "g")
    let edit = update(store, Self.answers(0..<3), streaming: "s", gate: "g")
    #expect(!edit.changed)
  }

  @Test func theAnchorMaths() {
    #expect(PlainTranscriptStorage.shifted(anchor: 100, deleted: 30, inserted: 0) == 70)
    #expect(PlainTranscriptStorage.shifted(anchor: 10, deleted: 30, inserted: 0) == 0)
    #expect(PlainTranscriptStorage.shifted(anchor: 10, deleted: 0, inserted: 500) == 510)
    #expect(PlainTranscriptStorage.shifted(anchor: 0, deleted: 0, inserted: 0) == 0)
  }

  @Test func theDividerAndAnEmptyPieceKeepTheirPlaces() {
    let store = makeStorage()
    let pieces = [
      Piece(id: 0, content: .answer("")),
      Piece(id: 1, content: .conversationDivider(id: "093512", fresh: false)),
      Piece(id: 2, content: .shell(command: "ls", shared: false, output: "a\n", code: 1)),
    ]
    update(store, pieces, streaming: "s")
    update(store, Array(pieces.dropFirst()), streaming: "s")
  }
}
