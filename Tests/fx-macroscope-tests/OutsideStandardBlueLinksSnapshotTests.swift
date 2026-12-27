import AppKit
import MacsShared
import MacsSharedCore
import MacsTestSupport
import MicroProtocol
import Testing

@testable import fx_macroscope

/// A transcript's links in a real window (item 043612, `2026-12-02-standard-blue-design.md`):
/// a link in a list, a link in a table and one of the human's own messages, light and dark, saved
/// as `docs/screenshots/standard-blue-links/`. Each link's glyph cores are the standard blue,
/// and the list's and the table's are the same blue. The unit half of the check is
/// `StandardBlueLinkTests`.
@MainActor
@Suite(
  .serialized, .outsideWindows,
  .enabled(if: outsideTestsEnabled, "needs a real NSWindow; run via swift-test-outside"))
struct OutsideStandardBlueLinksSnapshotTests {
  static let directory = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    .appendingPathComponent("docs/screenshots/standard-blue-links")

  static let modes: [(name: String, appearance: NSAppearance.Name)] = [
    ("light", .aqua), ("dark", .darkAqua),
  ]

  /// How far apart, per sRGB component, a glyph's core may be from the blue: the cores of
  /// 13 pt text at 2x are solid, so this allows for rounding and the block fill under a table.
  /// The system link blue is about as far from the standard blue in light mode, so each core
  /// must also be nearer the standard blue than the link blue.
  static let tolerance: CGFloat = 0.12

  static let human = "Where are the release notes?"
  static let inList = "Two places:\n\n- the [release notes](https://example.com/notes)\n- the changelog"
  static let inTable =
    "| What | Where |\n| --- | --- |\n| notes | [release notes](https://example.com/notes) |"

  /// A transcript replaying the human's message and the two answers, at its prompt.
  private func fixture() -> OutsideStaticTranscriptTests.Fixture {
    let list = OutsideStaticTranscriptTests.Fixture()
    list.transcript.started()
    let at = OutsideStaticTranscriptTests.Fixture.at
    var messages: [MicaMessage] = [
      .hello(
        protocolVersion: 2, version: "1.70.0",
        features: [MicaFeature.replayRequests, MicaFeature.liveEntries]),
      .historyBegin(conversation: OutsideStaticTranscriptTests.stamp, reason: .start),
    ]
    messages += [
      MicaRecordEntry(seq: 1, at: at(1), body: .user(text: Self.human)),
      MicaRecordEntry(seq: 2, at: at(2), body: .assistant(text: Self.inList, calls: 0)),
      MicaRecordEntry(seq: 3, at: at(3), body: .assistant(text: Self.inTable, calls: 0)),
    ].map { MicaMessage.history($0) }
    messages += [
      .historyDone(omitted: 0),
      .title(activity: .idle),
      .prompt(percent: 1, provider: "p", conversation: "c"),
    ]
    for message in messages { list.transcript.apply(.message(message)) }
    return list
  }

  /// The row of the answer whose text is `text`.
  private func row(_ list: OutsideStaticTranscriptTests.Fixture, answer text: String) throws -> NSView {
    let entry = try #require(
      list.transcript.entries.first { entry in
        if case .answer(let words) = entry.content { return words == text }
        return false
      })
    let index = try #require(list.rowIndex(ofEntry: entry.id))
    return list.rowViews[index]
  }

  /// The scroll view drawn into a bitmap.
  private func draw(_ list: OutsideStaticTranscriptTests.Fixture) throws -> NSBitmapImageRep {
    let view = list.scrollView
    view.layoutSubtreeIfNeeded()
    let rep = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
    view.cacheDisplay(in: view.bounds, to: rep)
    return rep
  }

  /// The most colourful solid pixel inside `row` (a link's glyph core: the rest of an answer
  /// is grey text on a grey or clear fill), in sRGB. A glyph's edge on a clear fill is all
  /// but transparent, and its colour there is noise, so only near-opaque pixels count.
  private func core(
    of row: NSView, in list: OutsideStaticTranscriptTests.Fixture, rep: NSBitmapImageRep
  ) -> NSColor? {
    let view = list.scrollView
    let rect = row.convert(row.bounds, to: view).intersection(view.bounds)
    let scaleX = CGFloat(rep.pixelsWide) / view.bounds.width
    let scaleY = CGFloat(rep.pixelsHigh) / view.bounds.height
    let top = view.isFlipped ? rect.minY : view.bounds.height - rect.maxY
    var best: (color: NSColor, chroma: CGFloat)?
    for y in Int(top * scaleY)..<Int((top + rect.height) * scaleY) {
      for x in Int(rect.minX * scaleX)..<Int(rect.maxX * scaleX) {
        guard let color = rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB),
          color.alphaComponent > 0.9
        else { continue }
        let parts = [color.redComponent, color.greenComponent, color.blueComponent]
        let chroma = (parts.max() ?? 0) - (parts.min() ?? 0)
        if chroma > (best?.chroma ?? 0) { best = (color, chroma) }
      }
    }
    return best?.color
  }

  private func apart(_ one: NSColor, _ other: NSColor) -> CGFloat {
    max(
      abs(one.redComponent - other.redComponent), abs(one.greenComponent - other.greenComponent),
      abs(one.blueComponent - other.blueComponent))
  }

  @Test func aListLinkAndATableLinkAreTheSameStandardBlueInBothModes() async throws {
    try FileManager.default.createDirectory(at: Self.directory, withIntermediateDirectories: true)
    for mode in Self.modes {
      let list = fixture()
      list.window.appearance = NSAppearance(named: mode.appearance)
      list.show()
      defer { list.close() }
      try await list.settle()
      let rep = try draw(list)
      let png = try #require(rep.representation(using: .png, properties: [:]))
      try png.write(to: Self.directory.appendingPathComponent("\(mode.name).png"))

      let blue = try #require(try await DrawnColour.of(StandardBlue.nsColor, in: mode.appearance))
      let linkBlue = try #require(try await DrawnColour.of(.linkColor, in: mode.appearance))
      let inList = try #require(core(of: try row(list, answer: Self.inList), in: list, rep: rep))
      let inTable = try #require(core(of: try row(list, answer: Self.inTable), in: list, rep: rep))
      #expect(apart(inList, blue) < Self.tolerance, "\(mode.name): list link \(inList) vs \(blue)")
      #expect(apart(inTable, blue) < Self.tolerance, "\(mode.name): table link \(inTable) vs \(blue)")
      for (name, core) in [("list", inList), ("table", inTable)] {
        #expect(
          apart(core, blue) < apart(core, linkBlue),
          "\(mode.name): the \(name) link \(core) is nearer the link blue \(linkBlue) than \(blue)")
      }
      #expect(
        apart(inList, inTable) < Self.tolerance,
        "\(mode.name): list link \(inList) vs table link \(inTable)")
    }
  }
}
