import AppKit
import Foundation
import MacsSharedCore
import MicroProtocol
import Testing

@testable import fx_macroscope

/// The panel's content as the mockup lays it out (item 020349, package F2): what each call
/// and message shows, and where each label, field and card goes (`svg:336-402`, `svg:489-580`,
/// `svg:639-671`). Content coordinates: x from the panel's left, y down from the band's bottom.
@MainActor
@Suite struct ToolCallsPanelLayoutTests {
  private typealias M = ToolCallsMetrics

  /// The panel's width in the mockup (`svg:332`: 652 to 1148) and its room under the band
  /// (56 to 872).
  private let width = CGFloat(496)
  private let room = CGFloat(816)
  private let sydney = TimeZone(secondsFromGMT: 39600)!

  /// No wrapping, so the frames don't hang on the font's widths.
  private let noWrap: @MainActor @Sendable (String, CGFloat) -> [String] = { line, _ in [line] }

  // MARK: - The output

  @Test func realOutputSplitsIntoItsStreams() {
    let output = ToolCallsOutput(
      "cwd: fx-agents-arch\nexit code: 0\n--- stdout ---\nConverted\nWrote\n--- stderr ---\nFontconfig error\n")
    #expect(output.cwd == "fx-agents-arch")
    #expect(output.exitCode == 0)
    #expect(
      output.streams == [
        .init(label: "Standard output", lines: ["Converted", "Wrote"]),
        .init(label: "Standard error", lines: ["Fontconfig error"]),
      ])
  }

  @Test func aMissingStreamStillShows() {
    let output = ToolCallsOutput("cwd: .\nexit code: 1\n--- stderr ---\nboom")
    #expect(output.streams.map(\.label) == ["Standard output", "Standard error"])
    #expect(output.streams.first?.lines == [])
  }

  @Test func plainOutputIsOneStream() {
    let output = ToolCallsOutput("cwd: .\n\nhello\nworld\n\nexit code: 0")
    #expect(output.exitCode == 0)
    #expect(output.streams == [.init(label: "Output", lines: ["hello", "world"])])
  }

  // MARK: - A call's parts

  private func shellCall(_ args: String, output: String, ok: Bool? = true) -> CallDetail {
    CallDetail(entryID: 1, name: "run-shell", args: args, running: false, ok: ok, output: output)
  }

  @Test func sectionTwosCallGivesTheMockupsParts() {
    let call = shellCall(
      "image-tools convert --scale 1.5",
      output: "cwd: fx-agents-arch\nexit code: 0\n--- stdout ---\nConverted\n--- stderr ---\n")
    let parts = ToolCallsParts.call(call, sandboxed: true)
    #expect(
      parts == [
        .field(label: "Command", lines: ["image-tools convert --scale 1.5"]),
        .value(label: "Where it ran", lines: ["In the sandbox, in fx-agents-arch"]),
        .stream(label: "Standard output", lines: ["Converted"]),
        .none(label: "Standard error"),
        .result(word: "Succeeded", mark: .markOK, exitCode: 0),
      ])
  }

  @Test func severalCommandsGiveACardEach() {
    let call = shellCall("ls\nmagick a.png b.png", output: "exit code: 0")
    let parts = ToolCallsParts.call(call, sandboxed: nil)
    let commands = ToolCallsLook.commands(in: call.args)
    #expect(commands.count == 2)
    #expect(parts.first == .cards(commands.map { [.field(label: "Command", lines: [$0])] }))
  }

  @Test func anApprovedCallSaysWhoAndWhen() {
    let at = Date(timeIntervalSince1970: 1_798_593_200)  // 2026-12-30 01:13:20Z
    let lines = ToolCallsParts.whereItRan(
      sandboxed: false, cwd: nil, decision: (label: "Approved", at: at), timeZone: sydney)
    #expect(lines == ["Outside the sandbox", "Approved by the human at 12:13:20"])
  }

  @Test func aDeniedCallShowsNoStreams() {
    let call = shellCall("rm -rf x", output: "", ok: false)
    let parts = ToolCallsParts.call(call, sandboxed: false, decision: (label: "Denied", at: nil))
    #expect(parts.last == .result(word: "Denied", mark: .markDenied, exitCode: nil))
    let streams = parts.filter {
      if case .stream = $0 { return true }
      if case .none = $0 { return true }
      return false
    }
    #expect(streams.isEmpty)
  }

  @Test func aFailedCallSaysSoWithItsExitCode() {
    let call = shellCall("false", output: "exit code: 1", ok: false)
    let parts = ToolCallsParts.call(call, sandboxed: true)
    #expect(parts.last == .result(word: "Failed", mark: .markFailed, exitCode: 1))
  }

  // MARK: - The message

  private func transcript(context: String?) throws -> MicaTranscript {
    let transcript = MicaTranscript()
    transcript.started()
    var entry: [String: Any] = [
      "kind": "user", "seq": 1, "at": "2026-12-22T11:36:40Z", "text": "Look at the mockup",
    ]
    if let context { entry["context"] = context }
    let data = try JSONSerialization.data(withJSONObject: ["type": "entry", "entry": entry])
    transcript.apply(.message(try #require(MicaMessage(line: String(decoding: data, as: UTF8.self)))))
    return transcript
  }

  private func messageParts(_ transcript: MicaTranscript) throws -> [ToolCallsPart] {
    let entry = try #require(
      transcript.entries.first {
        if case .submission = $0.content { return true }
        return false
      })
    return ToolCallsParts.message(
      entry, in: transcript, agent: "arch/tech-lead", role: "tech-lead",
      folder: "fx-agents-arch (the agent's home)", timeZone: sydney)
  }

  @Test func sectionFoursMessageGivesItsLabelsAndValues() throws {
    let context = "[place: time zone Australia/Sydney; from the iPhone at 22:30+11:00]\n[now: 2026-12-22 22:36:40+11:00 (Tue)]"
    let parts = try messageParts(try transcript(context: context))
    let labels = parts.compactMap { part -> String? in
      if case .value(let label, _) = part { return label }
      return nil
    }
    #expect(labels == ["Message", "Sent", "Where you were", "Working folder", "Agent"])
    #expect(parts.contains(.value(label: "Working folder", lines: ["fx-agents-arch (the agent's home)"])))
    #expect(parts.contains(.value(label: "Sent", lines: ["Tuesday 22 December 2026, 22:36:40+11:00"])))
    #expect(
      parts.contains(
        .value(label: "Where you were", lines: ["Time zone Australia/Sydney, shared from the iPhone at 22:30"])))
    #expect(parts.contains(.value(label: "Agent", lines: ["arch/tech-lead, tech-lead"])))
    let words = parts.map { "\($0)" }.joined()
    #expect(!words.contains("›"))
  }

  @Test func aMessageWithNoPlaceNoticeHasNoWhereYouWere() throws {
    let parts = try messageParts(try transcript(context: nil))
    let place = parts.contains { if case .value("Where you were", _) = $0 { return true } else { return false } }
    #expect(!place)
  }

  /// The working folder as the mockup words it (`svg:664-665`; 020349's test review, finding 2).
  @Test func theWorkingFolderSaysWhenItIsTheHome() {
    let folder = ToolCallsParts.workingFolder
    #expect(folder("fx-agents-arch", nil, nil) == "fx-agents-arch (the agent's home)")
    #expect(folder("fx-agents-arch", ".", nil) == "fx-agents-arch (the agent's home)")
    #expect(folder("fx-agents-arch", "docs", nil) == "fx-agents-arch/docs")
    #expect(folder("fx-agents-arch", "docs/designs", "docs/designs") == "fx-agents-arch/docs/designs (the agent's home)")
    #expect(folder("fx-agents-arch", nil, "docs") == "fx-agents-arch")
  }

  /// A field that follows the latest call opens at its last line, but at each line's start: a
  /// long command is never shown from its end (020349's test review, finding 1).
  @Test func aFollowingFieldOpensAtItsLastLinesStart() {
    let field = ToolCallsFieldView(frame: NSRect(x: 0, y: 0, width: 120, height: 40))
    let long = String(repeating: "image-tools convert --input docs/mockup.svg ", count: 4)
    // The long line last, as a one-line command is: the document's end is far to the right.
    field.show(((1...8).map { "line \($0)" } + [long]).joined(separator: "\n"), follow: true)
    field.layoutSubtreeIfNeeded()
    #expect(field.contentView.bounds.minX == 0, "the field shows each line's start")
    #expect(
      field.contentView.bounds.maxY >= field.textView.frame.height - 1, "the field shows the last line")
  }

  /// Follow after a picked call: the same field, shown from its top, takes the latest call's
  /// text and goes to its last line, its hidden cursor there too, so the text view's keeping
  /// its cursor in view can't take it back up (OutsideToolCallsPaneTests:132; the window half
  /// is that outside test).
  @Test func aPickedFieldThatFollowsAgainGoesToItsEnd() {
    let field = ToolCallsFieldView(frame: NSRect(x: 0, y: 0, width: 120, height: 40))
    field.show((1...20).map { "one line \($0)" }.joined(separator: "\n"))
    field.layoutSubtreeIfNeeded()
    #expect(field.contentView.bounds.minY <= 1, "a picked call shows from its top")
    let latest = (1...20).map { "two line \($0)" }.joined(separator: "\n")
    field.show(latest, follow: true)
    field.layoutSubtreeIfNeeded()
    #expect(field.contentView.bounds.minX == 0)
    #expect(field.contentView.bounds.maxY >= field.textView.frame.height - 1, "Follow shows the end")
    let lastLine = (latest as NSString).range(of: "two line 20").location
    #expect(field.textView.selectedRange() == NSRange(location: lastLine, length: 0), "the cursor at the last line's start")
  }

  @Test func theDatesReadAsTheMockups() {
    let at = Date(timeIntervalSince1970: 1_797_939_400)  // 2026-12-22 11:36:40Z
    #expect(ToolCallsParts.sent(at, timeZone: sydney) == "Tuesday 22 December 2026, 22:36:40+11:00")
    #expect(ToolCallsParts.clock(at, timeZone: sydney) == "22:36:40")
    #expect(ToolCallsParts.placeWords("[resumed: x]") == nil)
  }

  // MARK: - Where things go

  private func frames(_ items: [ToolCallsItem]) -> (labels: [CGFloat], fields: [CGRect], cards: [CGRect]) {
    var labels: [CGFloat] = []
    var fields: [CGRect] = []
    var cards: [CGRect] = []
    for item in items {
      switch item.kind {
      case .label: labels.append(item.frame.minY)
      case .field: fields.append(item.frame)
      case .card: cards.append(item.frame)
      default: break
      }
    }
    return (labels, fields, cards)
  }

  /// Section 2 (`svg:341-402`): the stderr field grows to fill the panel in whole lines,
  /// and the content ends 28 below the exit code.
  @Test func sectionTwosFieldsSitWhereTheMockupPutsThem() {
    let err = (0..<60).map { "line \($0)" }
    let parts: [ToolCallsPart] = [
      .field(label: "Command", lines: ["image-tools convert"]),
      .value(label: "Where it ran", lines: ["In the sandbox, in fx-agents-arch"]),
      .stream(label: "Standard output", lines: ["Converted", "Wrote"]),
      .stream(label: "Standard error", lines: err),
      .result(word: "Succeeded", mark: .markOK, exitCode: 0),
    ]
    let laid = ToolCallsLayout.lay(parts, width: width, room: room, wrap: noWrap)
    let found = frames(laid.items)
    #expect(found.labels == [CGFloat(30), CGFloat(106), CGFloat(158), CGFloat(252), CGFloat(760)])
    #expect(
      found.fields == [
        CGRect(x: 20, y: 40, width: 456, height: 34),
        CGRect(x: 20, y: 168, width: 456, height: 52),
        CGRect(x: 20, y: 262, width: 456, height: 466),
      ])
    #expect(laid.height <= room)
    #expect(laid.height == CGFloat(810))
  }

  /// With room to spare, every stream fits its lines.
  @Test func aShortStreamFitsItsLines() {
    let parts: [ToolCallsPart] = [.stream(label: "Output", lines: ["a", "b"])]
    let laid = ToolCallsLayout.lay(parts, width: width, room: room, wrap: noWrap)
    #expect(frames(laid.items).fields == [CGRect(x: 20, y: 40, width: 456, height: M.fieldHeight(lines: 2))])
  }

  /// Two overflowing streams share the room, never under three lines each.
  @Test func overflowingStreamsShareTheRoom() {
    let long = (0..<100).map { "\($0)" }
    let parts: [ToolCallsPart] = [.stream(label: "A", lines: long), .stream(label: "B", lines: long)]
    let laid = ToolCallsLayout.lay(parts, width: width, room: CGFloat(300), wrap: noWrap)
    let fields = frames(laid.items).fields
    #expect(fields.count == 2)
    #expect(fields.first?.height == fields.last?.height)
    #expect((fields.first?.height ?? 0) >= M.fieldHeight(lines: 3))
  }

  /// Section 3 (`svg:499-554`): cards 16 in and 16 below the band, the first label 30
  /// below the head, the field 12 in from the card.
  @Test func sectionThreesCardsSitWhereTheMockupPutsThem() {
    let parts: [ToolCallsPart] = [
      .cards([[.field(label: "Command", lines: ["ls"])], [.field(label: "Command", lines: ["magick"])]]),
      .value(label: "Where it ran", lines: ["In the sandbox"]),
    ]
    let laid = ToolCallsLayout.lay(parts, width: width, room: room, wrap: noWrap)
    let found = frames(laid.items)
    #expect(found.cards.first == CGRect(x: 16, y: 16, width: 464, height: 114))
    #expect(found.fields.first == CGRect(x: 28, y: 88, width: 440, height: 34))
    #expect(found.cards.last?.minY == CGFloat(146))
    #expect(found.labels.first == CGFloat(78))
    #expect(found.labels.last == CGFloat(260 + 30))
  }

  /// Section 4 (`svg:644-671`): values 20 below their labels, the next label 32 below.
  @Test func sectionFoursValuesStepAsTheMockups() {
    let parts: [ToolCallsPart] = [
      .value(label: "Message", lines: ["one", "two"]),
      .value(label: "Sent", lines: ["Tuesday"]),
    ]
    let laid = ToolCallsLayout.lay(parts, width: width, wrap: noWrap)
    let values = laid.items.compactMap { item -> CGFloat? in
      if case .value = item.kind { return item.frame.minY }
      return nil
    }
    #expect(frames(laid.items).labels == [CGFloat(30), CGFloat(100)])
    #expect(values == [CGFloat(50), CGFloat(68), CGFloat(120)])
    #expect(laid.height == CGFloat(148))
  }

  /// The result's mark sits 8 after the word, its top 11 above the baseline (`svg:401`).
  @Test func theMarkFollowsTheResultWord() {
    let parts: [ToolCallsPart] = [.result(word: "Succeeded", mark: .markOK, exitCode: 0)]
    let laid = ToolCallsLayout.lay(parts, width: width, wrap: noWrap)
    let mark = laid.items.first { if case .mark = $0.kind { return true } else { return false } }
    #expect(mark?.frame.minX == 20 + M.boldWidth("Succeeded") + 8)
    #expect(mark?.frame.minY == CGFloat(19))
  }
}
