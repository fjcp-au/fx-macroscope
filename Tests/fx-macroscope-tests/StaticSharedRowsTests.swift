import AppKit
import MacsShared
import MacsSharedCore
import MicroProtocol
import Testing

@testable import fx_macroscope

/// The static transcript's drawing of scopekit's shared rows (UX wave 4's macs-5, backlog
/// 20261123215721), with no window: grouping by entry, the `label: detail` line at several
/// widths, an entry's stacked parts, the stack's line gaps, what a selection takes, the
/// notice link, the shell links, the unsandboxed mark, and the cost of the rows.
@MainActor
struct StaticSharedRowsTests {
  private typealias S = StaticTranscriptStyle

  private func line(_ id: String, entry: Int?, _ line: TranscriptLine) -> TranscriptRow {
    TranscriptRow(id: id, entry: entry, kind: .line(line))
  }

  private func divider(_ id: String, entry: Int?, _ words: String) -> TranscriptRow {
    TranscriptRow(id: id, entry: entry, kind: .divider(words))
  }

  // MARK: Grouping

  @Test func entryLessDividersGoWithTheNextEntryAndTheLastOnesWithTheLastEntry() {
    let rows = [
      divider("d0", entry: nil, "Wed 25 Nov"),
      line("1", entry: 1, TranscriptLine(label: "note", detail: "one")),
      divider("d1", entry: nil, "Thu 26 Nov"),
      line("2", entry: 2, TranscriptLine(label: "note", detail: "two")),
      line("2.network", entry: 2, TranscriptLine(label: "network", detail: "host")),
      divider("d2", entry: nil, "attached 07:52"),
    ]
    let grouped = StaticSharedRows.grouped(rows)
    #expect(grouped[1]?.map(\.id) == ["d0", "1"])
    #expect(grouped[2]?.map(\.id) == ["d1", "2", "2.network", "d2"], "the trailing divider draws now")
    #expect(StaticSharedRows.grouped([divider("d", entry: nil, "x")]).isEmpty, "no entry, nothing to draw in")
  }

  // MARK: The cell (020349, package B)

  /// The mockup's cell width (`svg:132`: 640 less 16 each side).
  private static let cellWidth: CGFloat = 608

  /// `painted` laid out at the mockup's cell width.
  private func laid(_ painted: StaticPaintedRow, width: CGFloat = cellWidth) -> StaticPaintedRow {
    _ = painted.layout(forWidth: width)
    return painted
  }

  /// The colour a drawn text starts with.
  private func ink(_ text: NSAttributedString) -> NSColor? {
    text.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor
  }

  /// A run-shell call's line, as scopekit builds it, and its cell's state as the row factory
  /// passes it.
  private func shell(_ detail: String = "git status", failure: String? = nil) -> TranscriptLine {
    TranscriptLine(label: "run-shell:", detail: detail, failure: failure)
  }

  private func shellState(_ result: StaticSharedRows.CallResult = .done) -> StaticSharedRows.ChipState {
    StaticSharedRows.ChipState(result: result, name: "run-shell", icon: .terminal)
  }

  /// Within half a point (text rects come from font metrics).
  private func near(_ a: CGFloat, _ b: CGFloat) -> Bool { abs(a - b) < 0.5 }

  @Test func aOneLineCallHasTheMockupsFramesAndColours() {
    let painted = StaticSharedRows.chip(shell(), state: shellState())
    #expect(painted.layout(forWidth: Self.cellWidth) == CGFloat(38))
    let fills = painted.drawnFills
    #expect(fills.count == 3, "the cell, the tag and the tag's square right edge: \(fills.map(\.frame))")
    #expect(fills[0].color == S.cellFill)
    #expect(fills[0].frame == CGRect(x: 0, y: 0, width: 608, height: 38))
    #expect(fills[1].color == S.tagFill)
    #expect(fills[1].frame == CGRect(x: 0, y: 0, width: 118, height: 38))
    #expect(fills[2].color == S.tagFill)
    #expect(fills[2].frame == CGRect(x: 108, y: 0, width: 10, height: 38), "the tag's right edge is square")
    #expect(painted.drawnStrokes.map(\.color) == [S.cellStroke])
    #expect(painted.drawnStrokes.first?.frame == CGRect(x: 0, y: 0, width: 608, height: 38))
    #expect(painted.drawnOutlineWidths == [CGFloat(1)])
    let glyphs = painted.drawnGlyphs
    #expect(glyphs.map(\.glyph) == [.terminal, .markOK])
    #expect(glyphs.first?.frame == CGRect(x: 10, y: 11, width: 14, height: 14), "1 pt above centre, as drawn")
    #expect(glyphs.first?.color == S.tagInk)
    #expect(glyphs.last?.frame == CGRect(x: 582, y: 12, width: 14, height: 14))
    let texts = painted.drawnTextFrames
    #expect(texts.map(\.text.string) == ["run-shell", "git status"], "the name has no colon")
    if texts.count == 2 {
      #expect(texts[0].frame.minX == CGFloat(30))
      #expect(texts[0].frame.maxX == CGFloat(110), "cut 8 before the tag's edge")
      #expect(near(texts[0].frame.minY + S.baseline(S.body), 23), "the name's baseline is the icon's y + 12")
      #expect(ink(texts[0].text) == S.tagInk)
      #expect(texts[1].frame.minX == CGFloat(130))
      #expect(texts[1].frame.maxX == CGFloat(574), "cut 8 before the mark")
      #expect(near(texts[1].frame.minY + S.baseline(S.body), 23))
      #expect(ink(texts[1].text) == S.secondaryInk)
    }
  }

  @Test func theToolNameIsRegular() throws {
    let painted = laid(StaticSharedRows.chip(shell(), state: shellState()))
    let name = try #require(painted.drawnTexts.first)
    let font = try #require(name.attribute(.font, at: 0, effectiveRange: nil) as? NSFont)
    #expect(font == S.body)
    #expect(!NSFontManager.shared.traits(of: font).contains(.boldFontMask))
  }

  @Test func aThreeCommandCallIsThirtyEightARowWithRulesBetween() {
    var state = shellState()
    state.moreCommands = ["make", "make test"]
    let painted = StaticSharedRows.chip(shell(), state: state)
    #expect(painted.layout(forWidth: Self.cellWidth) == CGFloat(114))
    let rules = painted.drawnFills.filter { $0.color == S.rule }.map(\.frame)
    #expect(
      rules == [
        CGRect(x: 118, y: 37.5, width: 490, height: 1), CGRect(x: 118, y: 75.5, width: 490, height: 1),
      ], "a rule at each row boundary, from the tag's edge")
    let tag = painted.drawnFills.first { $0.color == S.tagFill }
    #expect(tag?.frame == CGRect(x: 0, y: 0, width: 118, height: 114), "one tag, full height")
    let glyphs = painted.drawnGlyphs
    #expect(glyphs.first?.frame == CGRect(x: 10, y: 50, width: 14, height: 14), "the icon centred")
    #expect(glyphs.map(\.glyph) == [.terminal, .markOK], "one mark, on the first row")
    let texts = painted.drawnTextFrames
    #expect(texts.map(\.text.string) == ["run-shell", "git status", "make", "make test"])
    if texts.count == 4 {
      #expect(near(texts[0].frame.minY + S.baseline(S.body), 62), "the name on the icon's y + 12")
      for (index, baseline) in [23, 61, 99].enumerated() {
        #expect(texts[index + 1].frame.minX == CGFloat(130))
        #expect(near(texts[index + 1].frame.minY + S.baseline(S.body), CGFloat(baseline)), "row \(index)")
        #expect(ink(texts[index + 1].text) == S.secondaryInk)
      }
    }
  }

  @Test func eachStateHasTheMockupsLook() {
    var hovered = shellState()
    hovered.hovered = true
    var clicked = shellState()
    clicked.selected = true
    let waiting = shellState(.waiting)
    var waitingClicked = waiting
    waitingClicked.selected = true
    typealias Look = StaticSharedRows.CellLook
    let plain = Look(fill: S.cellFill, tag: S.tagFill, ink: S.tagInk, outline: S.cellStroke, outlineWidth: 1)
    #expect(StaticSharedRows.cellLook(shellState()) == plain)
    #expect(
      StaticSharedRows.cellLook(hovered)
        == Look(fill: S.hoverFill, tag: S.tagHoverFill, ink: S.tagInk, outline: S.hoverStroke, outlineWidth: 1))
    let clickedLook = Look(
      fill: S.clickedFill, tag: S.accent, ink: S.clickedInk, outline: S.accent, outlineWidth: 1.5)
    #expect(StaticSharedRows.cellLook(clicked) == clickedLook)
    #expect(
      StaticSharedRows.cellLook(waiting)
        == Look(fill: S.cellFill, tag: S.tagFill, ink: S.tagInk, outline: S.waitingStroke, outlineWidth: 1))
    #expect(StaticSharedRows.cellLook(waitingClicked) == clickedLook, "clicked wins")
    #expect(StaticSharedRows.cellLook(shellState(.failed)) == plain, "a failed call is a plain cell")
    #expect(StaticSharedRows.cellLook(shellState(.denied)) == plain, "a denied call is a plain cell")
  }

  @Test func aHoveredCallIsDrawnInItsLook() {
    var state = shellState()
    state.hovered = true
    let painted = laid(StaticSharedRows.chip(shell(), state: state))
    #expect(painted.drawnFills.map(\.color) == [S.hoverFill, S.tagHoverFill, S.tagHoverFill])
    #expect(painted.drawnStrokes.map(\.color) == [S.hoverStroke])
  }

  @Test func aClickedCallIsDrawnInItsLookAndItsDetailsStaySecondary() {
    var state = shellState()
    state.selected = true
    let painted = laid(StaticSharedRows.chip(shell(), state: state))
    #expect(painted.drawnFills.map(\.color) == [S.clickedFill, S.accent, S.accent])
    #expect(painted.drawnStrokes.map(\.color) == [S.accent])
    #expect(painted.drawnOutlineWidths == [CGFloat(1.5)])
    #expect(painted.drawnGlyphs.first?.color == S.clickedInk, "the icon")
    let inks = painted.drawnTexts.map { ink($0) }
    #expect(inks.first == S.clickedInk, "the name")
    #expect(inks.dropFirst().first == S.secondaryInk, "the details")
  }

  @Test func aWaitingCallAsksOnEveryCommandRow() {
    var state = shellState(.waiting)
    state.moreCommands = ["second command", "third command"]
    let painted = laid(StaticSharedRows.chip(shell(), state: state))
    #expect(painted.drawnFills.first?.color == S.cellFill)
    #expect(painted.drawnStrokes.map(\.color) == [S.waitingStroke])
    let asks = painted.drawnGlyphs.filter { $0.glyph == .markWaiting }
    #expect(asks.map(\.frame.minY) == [CGFloat(12), 50, 88], "one question mark on each of the three rows")
    #expect(asks.allSatisfy { $0.frame.minX == CGFloat(582) })
    state.selected = true
    let clicked = laid(StaticSharedRows.chip(shell(), state: state))
    #expect(clicked.drawnGlyphs.filter { $0.glyph == .markWaiting }.count == 3, "the marks stay when clicked")
  }

  @Test func aFailedCallIsAPlainCellWithTheCrossAndNoFailureWords() {
    let painted = laid(StaticSharedRows.chip(shell("make", failure: "failed (exit 2)"), state: shellState(.failed)))
    #expect(painted.drawnFills.map(\.color) == [S.cellFill, S.tagFill, S.tagFill], "no tint")
    #expect(painted.drawnStrokes.map(\.color) == [S.cellStroke])
    #expect(painted.drawnGlyphs.last?.glyph == .markFailed)
    #expect(!painted.drawnStrings.joined().contains("failed"), "\(painted.drawnStrings)")
    // scopekit's failure alone, with no result yet, still ends with the cross.
    let byWords = laid(StaticSharedRows.chip(shell("make", failure: "failed (exit 2)"), state: shellState()))
    #expect(byWords.drawnGlyphs.last?.glyph == .markFailed)
  }

  @Test func aDeniedCallWithFailureWordsIsAPlainCellWithTheDeniedMark() {
    let line = shell("rm a", failure: "denied: the human declined the call")
    let painted = laid(StaticSharedRows.chip(line, state: shellState(.denied)))
    #expect(painted.drawnFills.first?.color == S.cellFill)
    #expect(painted.drawnFills.map(\.color) == [S.cellFill, S.tagFill, S.tagFill])
    #expect(painted.drawnGlyphs.last?.glyph == .markDenied)
  }

  @Test func aRunningCallTurnsItsSpinner() throws {
    let painted = laid(StaticSharedRows.chip(shell(), state: shellState(.running)))
    // The Mac's own Reduce Motion would stop the step: the GitHub runner has it on (224501).
    painted.reducesMotion = { false }
    painted.updateSpinner()
    #expect(painted.drawsSpinner)
    #expect(painted.drawnGlyphs.last?.glyph == .spinner(step: 0))
    #expect(painted.spinnerTurns, "it turns on a layer of its own, never by drawing the row")
    let frame = try #require(painted.spinnerLayerFrame)
    #expect(frame == painted.drawnGlyphs.last?.frame)
    let angles = painted.spinnerAngles
    #expect(angles.count == 8)
    #expect(zip(angles, angles.dropFirst()).allSatisfy { $0 < $1 }, "clockwise in the flipped row: the angles rise")
    // Turning leaves the row's bitmap and its drawing alone (the old timer invalidated it and
    // asked for a draw on every step).
    painted.needsDisplay = false
    let contents = painted.layer?.contents as AnyObject?
    painted.updateSpinner()
    #expect(!painted.needsDisplay, "turning asks for no redraw")
    #expect(painted.layer?.contents as AnyObject? === contents, "the row's bitmap is untouched")
    let other = laid(StaticSharedRows.chip(shell(), state: shellState()))
    #expect(!other.drawsSpinner)
    #expect(!other.spinnerTurns)
    #expect(other.spinnerLayerFrame == nil)
  }

  /// The human's word (2026-12-29): the spinner still turns while the Mac's Reduce Motion is
  /// on, but slowly (020349).
  @Test func aSpinnerTurnsSlowlyUnderReduceMotion() {
    let painted = laid(StaticSharedRows.chip(shell(), state: shellState(.running)))
    painted.reducesMotion = { true }
    painted.updateSpinner()
    #expect(painted.spinnerTurns, "it still turns under Reduce Motion")
    #expect(painted.spinnerTurnSeconds == StaticPaintedRow.spinnerSlowTurnDuration)
    #expect(painted.spinnerAngles.count == 8, "in the same eighth-turn steps")
    painted.reducesMotion = { false }
    painted.updateSpinner()
    #expect(painted.spinnerTurnSeconds == StaticPaintedRow.spinnerTurnDuration, "at its own pace once Reduce Motion is off")
    painted.reducesMotion = { true }
    painted.updateSpinner()
    #expect(painted.spinnerTurnSeconds == StaticPaintedRow.spinnerSlowTurnDuration, "and slow again")
    #expect(StaticPaintedRow.spinnerSlowTurnDuration > StaticPaintedRow.spinnerTurnDuration)
  }

  @Test func anUnsandboxedCallWearsTheBadgeOnItsIcon() {
    var line = shell()
    line.unsandboxed = true
    let painted = laid(StaticSharedRows.chip(line, state: shellState()))
    let glyphs = painted.drawnGlyphs
    #expect(glyphs.map(\.glyph) == [.terminal, .badgeUnsandboxed, .markOK])
    #expect(glyphs.dropFirst().first?.frame == CGRect(x: 17, y: 17, width: 14, height: 14), "the icon's (x + 7, y + 6)")
    #expect(painted.drawnStrings.first == "run-shell")
  }

  @Test func aNoteIsACellWithTheInfoIconAndNoMark() {
    let painted = StaticSharedRows.line(TranscriptLine(label: "Note:", detail: "one\ntwo"))
    #expect(painted.layout(forWidth: Self.cellWidth) == CGFloat(38))
    #expect(painted.drawnGlyphs.map(\.glyph) == [.info])
    #expect(painted.drawnFills.map(\.color) == [S.cellFill, S.tagFill, S.tagFill])
    let texts = painted.drawnTextFrames
    #expect(texts.map(\.text.string) == ["Note", "one two"], "no colon; a newline reads as a space")
    #expect(texts.last?.frame.maxX == CGFloat(596), "12 before the edge, with no mark")
  }

  @Test func detailsFitTheirRoomAndCutAPathInItsMiddle() {
    let path = "Sources/fx-macroscope/Views/StaticTranscript/Deeply/Nested/Folder/StaticSharedRows.swift"
    for width in [320, 480, 608, 960] as [CGFloat] {
      let painted = StaticSharedRows.chip(TranscriptLine(label: "read-file:", detail: path, cut: .middle), state: shellState())
      #expect(painted.layout(forWidth: width) == CGFloat(38), "one row at \(width)")
      let detail = painted.drawnTextFrames.dropFirst().first
      let text = detail?.text.string ?? ""
      #expect(!text.contains("\n"))
      #expect((detail.map { S.idealWidth($0.text) } ?? 0) <= (detail?.frame.width ?? 0) + 0.5, "\(text) fits at \(width)")
      if width < 960 { #expect(text.contains("…"), "\(text)") }
      if width >= 480, width < 960 { #expect(text.hasSuffix("StaticSharedRows.swift"), "\(text)") }
    }
  }

  // MARK: The details (S1.12)

  @Test func aKeyValueHeadlineShowsTheValueAlone() {
    let detail = StaticSharedRows.cellDetail(
      "message: Mockup: a friendlier transcript", tool: "git-commit",
      arguments: ["message": .string("Mockup: a friendlier transcript")])
    #expect(detail == "Mockup: a friendlier transcript")
    #expect(
      StaticSharedRows.cellDetail("note: not an argument", tool: "git-commit", arguments: ["message": .string("x")])
        == "note: not an argument")
    #expect(StaticSharedRows.cellDetail("message: x", tool: "git-commit", arguments: nil) == "message: x", "an older MICA")
  }

  @Test func aMailShowsItsAddressAndItsCopies() {
    let detail = StaticSharedRows.cellDetail(
      "address: arch/tech-lead", tool: "mail-send",
      arguments: ["address": .string("arch/tech-lead"), "cc": .array([.string("wow/flow-lead")])])
    #expect(detail == "arch/tech-lead, copy to wow/flow-lead")
    let two = StaticSharedRows.cellDetail(
      "address: a/b", tool: "mail-reply", arguments: ["address": .string("a/b"), "cc": .string("c/d, e/f")])
    #expect(two == "a/b, copy to c/d, e/f")
    #expect(
      StaticSharedRows.cellDetail("address: a/b", tool: "mail-send", arguments: ["address": .string("a/b")]) == "a/b")
  }

  @Test func theTagNamesTheToolWithNoColonAndNoUnsandboxedSuffix() {
    #expect(StaticSharedRows.toolName("RUN SHELL") == "run-shell")
    #expect(StaticSharedRows.toolName("run-shell-unsandboxed") == "run-shell")
    #expect(StaticSharedRows.toolName("RUN SHELL UNSANDBOXED") == "run-shell")
    #expect(StaticSharedRows.tagName("run-shell-unsandboxed:") == "run-shell-unsandboxed")
    #expect(StaticSharedRows.tagName("Note:") == "Note")
  }

  // MARK: Rows through the factory

  /// A pane whose transcript has had `messages` (wire lines) after a live start.
  private func pane(_ lines: [String]) throws -> ProtocolPane {
    let pane = ProtocolPane(activityInterval: 3600)
    pane.transcript.started()
    let start = [
      #"{"type":"hello","protocol":2,"version":"3.109.2","features":["replay-requests","live-entries"]}"#,
      #"{"type":"history-begin","conversation":"2026-12-23-100000+1100","reason":"start"}"#,
      #"{"type":"history-done","omitted":0}"#,
    ]
    for line in start + lines {
      let message = try #require(MicaMessage(line: line), "a wire line: \(line)")
      pane.transcript.apply(.message(message))
    }
    return pane
  }

  /// The drawn parts of `entry`'s rows, as the transcript builds them (folded).
  private func parts(of entry: MicaTranscript.Entry, in pane: ProtocolPane) -> [any StaticTranscriptRow] {
    let grouped = StaticSharedRows.folded(
      StaticSharedRows.grouped(TranscriptRows.rows(of: pane.transcript)), entries: pane.transcript.entries)
    let inputs = StaticRowFactory.inputs(for: entry, in: pane)
    return (grouped[entry.id] ?? []).map { StaticRowFactory.part(for: $0, entry: entry, inputs: inputs, in: pane) }
  }

  @Test func anUnsandboxedRunShellIsNamedRunShell() throws {
    // A live call comes as its banner: a live `entry` line draws no tool row.
    let pane = try pane([])
    pane.transcript.apply(
      .message(
        .toolBanner(
          name: "RUN SHELL", args: "system_profiler SPDisplaysDataType", attention: .plain,
          tool: "run-shell",
          arguments: ["command": .string("system_profiler SPDisplaysDataType"), "unsandboxed": .bool(true)],
          call: "c1", sandboxed: false)))
    let call = try #require(pane.transcript.entries.first { if case .tool = $0.content { true } else { false } })
    let painted = try #require(parts(of: call, in: pane).first as? StaticPaintedRow)
    _ = painted.layout(forWidth: Self.cellWidth)
    #expect(painted.drawnStrings.first == "run-shell", "\(painted.drawnStrings)")
    #expect(painted.drawnGlyphs.first?.glyph == .terminal)
  }

  @Test func aGitCommitAndAMailWithACopyShowTheirValues() throws {
    // Live calls come as their banners: a live `entry` line draws no tool row.
    let pane = try pane([])
    for message: MicaMessage in [
      .toolBanner(
        name: "GIT COMMIT", args: "Mockup: a friendlier transcript", attention: .plain, tool: "git-commit",
        arguments: ["message": .string("Mockup: a friendlier transcript")], call: "c1", sandboxed: false),
      .toolBanner(
        name: "MAIL SEND", args: "arch/tech-lead", attention: .plain, tool: "mail-send",
        arguments: [
          "address": .string("arch/tech-lead"), "cc": .array([.string("wow/flow-lead")]),
          "body": .string("hi"),
        ], call: "c2", sandboxed: true),
    ] {
      pane.transcript.apply(.message(message))
    }
    let calls = pane.transcript.entries.filter { if case .tool = $0.content { true } else { false } }
    try #require(calls.count == 2)
    let commit = try #require(parts(of: calls[0], in: pane).first as? StaticPaintedRow)
    let mail = try #require(parts(of: calls[1], in: pane).first as? StaticPaintedRow)
    _ = commit.layout(forWidth: 960)
    _ = mail.layout(forWidth: 960)
    #expect(commit.drawnStrings == ["git-commit", "Mockup: a friendlier transcript"])
    #expect(commit.drawnGlyphs.first?.glyph == .commit)
    #expect(mail.drawnStrings == ["mail-send", "arch/tech-lead, copy to wow/flow-lead"])
    #expect(mail.drawnGlyphs.first?.glyph == .mail)
  }

  @Test func aPlaceNoticeAfterHumansMessageMakesNoRow() throws {
    let pane = try pane([
      #"{"type":"entry","entry":{"kind":"user","seq":1,"at":"2026-12-23T10:00:01+11:00","text":"Hello","context":"[place: time zone Australia/Sydney; from the iPhone at 10:00+11:00]\n[now: 2026-12-23 10:00:01+11:00 (Wed)]\n[cwd: $/]"}}"#
    ])
    let entries = pane.transcript.entries
    let place = try #require(
      entries.first { if case .notice(let text, _, _) = $0.content { text.hasPrefix(TurnContext.placeNotePrefix) } else { false } },
      "\(entries.map(\.content))")
    #expect(StaticSharedRows.isPlaceUnderMessage(place, in: entries))
    // Told its place, it searches for none (140642); a wrong place falls back to the search.
    let at = try #require(entries.firstIndex { $0.id == place.id })
    WorkCounts.reset()
    #expect(StaticSharedRows.isPlaceUnderMessage(place, at: at, in: entries))
    #expect(WorkCounts.placeSearches == 0)
    #expect(StaticSharedRows.isPlaceUnderMessage(place, at: 0, in: entries))
    #expect(WorkCounts.placeSearches == 1)
    let othersUnder = entries.filter { $0.id != place.id && StaticSharedRows.isPlaceUnderMessage($0, in: entries) }
    #expect(othersUnder.isEmpty, "only the place notice")
    #expect(StaticRowFactory.inputs(for: place, in: pane).drawsNothing)
    let heights = parts(of: place, in: pane).map { $0.layout(forWidth: Self.cellWidth) }
    #expect(heights.allSatisfy { $0 == 0 }, "\(heights)")
  }

  @Test func aBubbleWithEditorContextIsOneLineTall() throws {
    let pane = try pane([
      #"{"type":"entry","entry":{"kind":"user","seq":1,"at":"2026-12-23T10:00:01+11:00","text":"look","context":"[editor: $/1-metaconfig.md, cursor at 3:1]\n[now: 2026-12-23 10:00:01+11:00 (Wed)]\n[cwd: $/]"}}"#
    ])
    let message = try #require(
      pane.transcript.entries.first { if case .submission = $0.content { true } else { false } },
      "\(pane.transcript.entries.map(\.content))")
    let painted = try #require(parts(of: message, in: pane).first as? StaticPaintedRow)
    #expect(painted.layout(forWidth: Self.cellWidth) == CGFloat(38))
    #expect(painted.drawnStrings == ["look"], "his words alone")
  }

  @Test func anApprovalRowMakesNoRowAndTheCallStillReadsDenied() throws {
    let pane = try pane([])
    for message: MicaMessage in [
      .toolBanner(
        name: "RUN SHELL", args: "rm a", attention: .stop, tool: "run-shell",
        arguments: ["command": .string("rm a")], call: "toolu_1", sandboxed: false),
      .approve(command: "rm a", detail: "", ask: nil),
    ] {
      pane.transcript.apply(.message(message))
    }
    _ = pane.transcript.decide("n")
    let call = try #require(pane.transcript.entries.first { if case .tool = $0.content { true } else { false } })
    let grouped = StaticSharedRows.folded(
      StaticSharedRows.grouped(TranscriptRows.rows(of: pane.transcript)), entries: pane.transcript.entries)
    let rows = grouped[call.id] ?? []
    let approvals = rows.filter { StaticSharedRows.isFoldedApproval($0, entry: call.id) }
    try #require(!approvals.isEmpty, "\(rows.map(\.id))")
    #expect(StaticSharedRows.callResult(nil, rows: rows) == .denied)
    for row in approvals {
      let part = StaticRowFactory.part(for: row, entry: call, inputs: .init(), in: pane)
      #expect(part.layout(forWidth: Self.cellWidth) == 0, "the panel shows the approval")
    }
  }

  // MARK: the human's bubble

  @Test func theBubbleHasTheMockupsFramesAndColours() throws {
    let painted = StaticSharedRows.human("Hi")
    #expect(painted.layout(forWidth: Self.cellWidth) == CGFloat(38), "20 + 18 a line")
    #expect(painted.drawnFills.map(\.color) == [S.humanFill])
    #expect(painted.drawnFills.first?.frame == CGRect(x: 0, y: 0, width: 608, height: 38))
    #expect(painted.drawnStrokes.isEmpty, "no outline")
    let text = try #require(painted.drawnTextFrames.first)
    #expect(text.frame.minX == CGFloat(12))
    #expect(text.frame.maxX == CGFloat(596), "12 from the right edge")
    #expect(ink(text.text) == S.primaryInk)
    let style = text.text.attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle
    #expect(style?.alignment == .right)
    let clicked = laid(StaticSharedRows.human("Hi", selected: true))
    #expect(clicked.drawnFills.map(\.color) == [S.humanFill], "it keeps its blue")
    #expect(clicked.drawnStrokes.map(\.color) == [S.accent])
    #expect(clicked.drawnOutlineWidths == [CGFloat(1.5)])
  }

  @Test func aLongBubbleGrowsEighteenALine() {
    let words = String(repeating: "Hi can you actually use this conversation as the example ", count: 6)
    let painted = StaticSharedRows.human(words)
    let height = painted.layout(forWidth: Self.cellWidth)
    let lines = (height - 20) / 18
    #expect(lines >= 2 && lines == lines.rounded(), "\(height)")
  }

  /// Item 112602: a line never filed says "Not sent" under its words.
  @Test func anUnsentLineSaysSoUnderItsWords() {
    let sent = StaticSharedRows.human("hello")
    let unsent = StaticSharedRows.human("hello", notSent: true)
    let sentHeight = sent.layout(forWidth: 400)
    #expect(unsent.layout(forWidth: 400) == sentHeight + 18)
    #expect(unsent.drawnStrings.joined().contains(StaticSharedRows.notSentWords), "\(unsent.drawnStrings)")
    #expect(!sent.drawnStrings.joined().contains(StaticSharedRows.notSentWords))
  }

  // MARK: The gaps (S1.14)

  @Test func aNoteAndACallStandEightApart() {
    let line = StaticTranscriptStack.Edges(leadsWithLine: true, endsWithLine: true)
    let placed = StaticTranscriptStack.place(
      heights: [38, 38, 38], edges: [line, line, .plain], gap: S.entryGap, lineGap: S.entryGap,
      padding: S.columnPadding)
    #expect(placed.placements[0].top == CGFloat(16), "the column's padding")
    #expect(placed.placements[1].top - placed.placements[0].bottom == CGFloat(8), "a note and a call")
    #expect(placed.placements[2].top - placed.placements[1].bottom == CGFloat(8), "a call and anything else")
    #expect(StaticSharedRows.lineGap == CGFloat(8), "inside one entry too")
  }

  // MARK: An entry's parts

  private func entryRow() -> StaticEntryRow {
    let rows = [
      line("7", entry: 7, TranscriptLine(label: "fetch-url", detail: "example.com")),
      line("7.network", entry: 7, TranscriptLine(label: "network", detail: "example.com:443")),
      TranscriptRow(id: "8", entry: 8, kind: .answer("A reply, long enough to wrap at a narrow width or two.")),
    ]
    let parts: [any StaticTranscriptRow] = [
      StaticSharedRows.line(TranscriptLine(label: "fetch-url", detail: "example.com")),
      StaticSharedRows.line(TranscriptLine(label: "network", detail: "example.com:443")),
      StaticMarkdownRows.answer("A reply, long enough to wrap at a narrow width or two."),
    ]
    return StaticEntryRow(rows: rows, parts: parts)
  }

  @Test func anEntrysPartsStackLinesLineGapApartAndOthersEntryGap() {
    for width in [120, 320, 800] as [CGFloat] {
      let row = entryRow()
      let height = row.layout(forWidth: width)
      let frames = row.parts.map(\.frame)
      #expect(frames[0].minY == 0)
      #expect(abs(frames[1].minY - frames[0].maxY - StaticSharedRows.lineGap) <= 0.01, "at \(width)")
      #expect(abs(frames[2].minY - frames[1].maxY - S.entryGap) <= 0.01, "at \(width)")
      #expect(abs(height - frames[2].maxY) <= 0.01)
      #expect(frames.allSatisfy { $0.width == width })
      #expect(row.leadsWithLine && !row.endsWithLine)
    }
  }

  @Test func thePartUnderAPointIsNoneInAGap() {
    let row = entryRow()
    _ = row.layout(forWidth: 400)
    let frames = row.parts.map(\.frame)
    #expect(row.part(at: CGPoint(x: 10, y: 0)) == 0, "the top edge")
    #expect(row.part(at: CGPoint(x: 10, y: frames[1].midY)) == 1)
    #expect(row.part(at: CGPoint(x: 10, y: frames[0].maxY + StaticSharedRows.lineGap / 2)) == nil, "the gap")
    #expect(row.part(at: CGPoint(x: 10, y: frames[2].maxY - 0.5)) == 2, "the bottom edge")
    #expect(row.part(at: CGPoint(x: 10, y: frames[2].maxY + 1)) == nil, "below")
    #expect(row.answer(at: CGPoint(x: 10, y: frames[1].midY)) == nil, "a line is no answer")
    let found = row.answer(at: CGPoint(x: 12, y: frames[2].minY + 3))
    #expect(found?.row === row.parts[2])
    #expect(found?.local == CGPoint(x: 12, y: 3))
  }

  // MARK: The stack's line gaps

  /// A small fixed generator, so a failure repeats.
  private struct Seeded: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
      state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
      return state
    }
  }

  @Test func replacingFromAnyRowGivesWhatPlacingAllDoes() {
    var random = Seeded(state: 42)
    for _ in 0..<200 {
      let count = Int.random(in: 1...12, using: &random)
      func height() -> CGFloat { Bool.random(using: &random) && Bool.random(using: &random) ? 0 : CGFloat(Int.random(in: 1...60, using: &random)) }
      let old = (0..<count).map { _ in height() }
      let edges = (0..<count).map { _ in
        StaticTranscriptStack.Edges(
          leadsWithLine: Bool.random(using: &random), endsWithLine: Bool.random(using: &random))
      }
      let from = Int.random(in: 0..<count, using: &random)
      let new = Array(old.prefix(from)) + (from..<count).map { _ in height() }
      let before = StaticTranscriptStack.place(heights: old, edges: edges)
      let all = StaticTranscriptStack.place(heights: new, edges: edges)
      let replaced = StaticTranscriptStack.replace(before.placements, heights: new, from: from, edges: edges)
      #expect(replaced.placements == all.placements, "\(new) \(edges) from \(from)")
      #expect(replaced.height == all.height)
    }
  }

  @Test func aRowOfHeightZeroBetweenTwoLinesKeepsThemLineGapApart() {
    let line = StaticTranscriptStack.Edges(leadsWithLine: true, endsWithLine: true)
    let placed = StaticTranscriptStack.place(
      heights: [10, 0, 10], edges: [line, .plain, line], gap: 8, lineGap: 3, padding: 16)
    #expect(abs(placed.placements[2].top - placed.placements[0].bottom - 3) < 0.001)
  }

  // MARK: Selection

  @Test func aSelectionSkipsDividersTakesLinesWholeAndLeavesTheRestToTheRow() {
    let divided = [divider("d", entry: 1, "attached 07:52")]
    guard case .skipped? = StaticSelectionText.unit(for: divided) else {
      Issue.record("dividers alone are skipped")
      return
    }
    guard case .skipped? = StaticSelectionText.unit(for: []) else {
      Issue.record("no rows, nothing")
      return
    }
    let lines = [
      divider("d", entry: 2, "Thu 26 Nov"),
      line("2", entry: 2, TranscriptLine(label: "run-shell", detail: "make", failure: "failed (exit 2)")),
      line("2.network", entry: 2, TranscriptLine(label: "network", detail: "host:443")),
    ]
    guard case .atomic(let text)? = StaticSelectionText.unit(for: lines) else {
      Issue.record("lines are whole")
      return
    }
    #expect(text == "run-shell: make  failed (exit 2)\nnetwork: host:443", "each line's full text, no divider")
    let mixed = [
      line("3", entry: 3, TranscriptLine(label: "note", detail: "x")),
      TranscriptRow(id: "3.a", entry: 3, kind: .answer("text")),
    ]
    #expect(StaticSelectionText.unit(for: mixed) == nil)
    #expect(StaticSelectionText.unit(for: [TranscriptRow(id: "4", entry: 4, kind: .human("hi", context: nil))]) == nil)
  }

  // MARK: The notice link

  @Test func onlyTheEntrysOwnLineCarriesItsNoticeLink() {
    let notice = MicaTranscript.viewerNotice(path: "docs/notes.md")
    let inputs = StaticRowFactory.Inputs(linksOffered: true)
    let own = line("5", entry: 5, TranscriptLine(label: "viewer", detail: "docs/notes.md"))
    let extra = line("5.network", entry: 5, TranscriptLine(label: "network", detail: "host"))
    #expect(StaticRowFactory.noticeLink(entryID: 5, content: notice, row: own, inputs: inputs) == .viewer("docs/notes.md"))
    #expect(StaticRowFactory.noticeLink(entryID: 5, content: notice, row: extra, inputs: inputs) == nil)
    #expect(StaticRowFactory.noticeLink(entryID: 5, content: notice, row: own, inputs: .init()) == nil, "not offered")
    let earlier = StaticRowFactory.Inputs(showEarlier: true)
    #expect(StaticRowFactory.noticeLink(entryID: 5, content: notice, row: own, inputs: earlier) == .showEarlier)
    #expect(StaticRowFactory.noticeLink(entryID: 5, content: notice, row: extra, inputs: earlier) == nil)
  }

  // MARK: Cost

  /// scopekit's rows are worked out again on every apply that isn't a streaming delta: over
  /// a long, mixed transcript that must stay cheap. Well past the live cap (`maxEntries`),
  /// as Show Earlier can take it. About 55 ms for 5,000 alone in a debug build
  /// (24 Dec; rows(of:) 49 ms, grouped 12 ms; 23 ms on 26 Nov before scopekit's call details,
  /// links and shown cards), so 85 ms (best of 3 plus 50%) is the debug budget (030137); the
  /// live cap's 300 take about 1.5 ms.
  @Test func theRowsOfALongTranscriptAreCheap() {
    let transcript = MicaTranscript()
    transcript.maxEntries = 5000
    transcript.started()
    for message: MicaMessage in [
      .hello(protocolVersion: 2, version: "1.70.0", features: [MicaFeature.replayRequests, MicaFeature.liveEntries]),
      .historyBegin(conversation: "2026-11-26-075341+1100", reason: .start),
      .historyDone(omitted: 0),
      .title(activity: .idle),
      .prompt(percent: 1, provider: "p", conversation: "c"),
    ] {
      transcript.apply(.message(message))
    }
    for index in 0..<1700 {
      transcript.note("note \(index)")
      transcript.apply(
        .message(
          .toolBanner(
            name: "READ FILE", args: "docs/notes-\(index).md", attention: .plain, tool: "read-file",
            arguments: ["path": .string("docs/notes-\(index).md")], call: "toolu_\(index)")))
      transcript.apply(.message(.toolResult(tool: "read-file", ok: index % 7 != 0, summary: "ok", call: "toolu_\(index)")))
      transcript.apply(.message(.answer(text: "Answer \(index), with **some** markdown.")))
    }
    #expect(transcript.entries.count >= 5000, "\(transcript.entries.count) entries")
    let clock = ContinuousClock()
    let took = (0..<3).map { _ in clock.measure { _ = StaticSharedRows.grouped(TranscriptRows.rows(of: transcript)) } }.min()!
    // 030137: time the two halves apart too, so a failure says which half holds the cost.
    let rowsOnly = (0..<3).map { _ in clock.measure { _ = TranscriptRows.rows(of: transcript) } }.min()!
    let source = TranscriptRows.rows(of: transcript)
    let groupedOnly = (0..<3).map { _ in clock.measure { _ = StaticSharedRows.grouped(source) } }.min()!
    #expect(
      took < .milliseconds(85),
      "\(took) for \(transcript.entries.count) entries (rows(of:) \(rowsOnly), grouped \(groupedOnly))")
  }

  // MARK: Folding decisions under their calls

  private func foldRows(_ ids: [Int]) -> [Int: [TranscriptRow]] {
    Dictionary(uniqueKeysWithValues: ids.map { ($0, [line("\($0)", entry: $0, TranscriptLine(label: "note", detail: "r\($0)"))]) })
  }

  @Test func aDecisionMovesUnderTheOldestAskingCall() {
    let folded = StaticSharedRows.folded(
      foldRows([1, 2, 3]), steps: [.call(1, asks: true), .call(2, asks: false), .decision(3)])
    #expect(folded[3]?.isEmpty == true)
    #expect(folded[1]?.map(\.entry) == [1, 1])
    #expect(folded[1]?.last?.id == "1.approval0")
    #expect(folded[2]?.count == 1)
  }

  @Test func twoCallsAndTwoDecisionsPairInOrder() {
    let folded = StaticSharedRows.folded(
      foldRows([1, 2, 3, 4]),
      steps: [.call(1, asks: true), .call(2, asks: true), .decision(3), .decision(4)])
    #expect(folded[1]?.last?.id == "1.approval0")
    #expect(folded[1]?.last?.entry == 1)
    #expect(folded[2]?.last?.id == "2.approval0")
    #expect(folded[3]?.isEmpty == true)
    #expect(folded[4]?.isEmpty == true)
  }

  @Test func aDecisionWithNoAskingCallStaysWhereItIs() {
    let grouped = foldRows([1, 2])
    let folded = StaticSharedRows.folded(grouped, steps: [.call(1, asks: false), .decision(2)])
    #expect(folded[2]?.map(\.id) == ["2"])
    #expect(folded[1]?.map(\.id) == ["1"])
  }

  /// Both halves on one real transcript: the entries-to-steps copy of scopekit's matching, and
  /// the rows scopekit built. A Denied decision lands on the first asking call, an Approved on
  /// the second, and the sandboxed call between them takes none.
  @Test func theFoldAgreesWithScopekitsPairingOnARealTranscript() throws {
    let transcript = MicaTranscript()
    transcript.started()
    for message: MicaMessage in [
      .hello(protocolVersion: 2, version: "1.70.0", features: [MicaFeature.replayRequests, MicaFeature.liveEntries]),
      .historyBegin(conversation: "2026-12-01-160000+1100", reason: .start),
      .historyDone(omitted: 0),
      .toolBanner(
        name: "RUN SHELL", args: "rm a", attention: .stop, tool: "run-shell",
        arguments: ["command": .string("rm a")], call: "toolu_1", sandboxed: false),
      .approve(command: "rm a", detail: "", ask: nil),
    ] {
      transcript.apply(.message(message))
    }
    _ = transcript.decide("n")
    for message: MicaMessage in [
      .toolBanner(
        name: "READ FILE", args: "a.md", attention: .plain, tool: "read-file",
        arguments: ["path": .string("a.md")], call: "toolu_2", sandboxed: true),
      .toolResult(tool: "read-file", ok: true, summary: "ok", call: "toolu_2"),
      .toolBanner(
        name: "RUN SHELL", args: "rm b", attention: .stop, tool: "run-shell",
        arguments: ["command": .string("rm b")], call: "toolu_3", sandboxed: false),
      .approve(command: "rm b", detail: "", ask: nil),
    ] {
      transcript.apply(.message(message))
    }
    _ = transcript.decide("y")
    let calls = transcript.entries.compactMap { entry -> Int? in
      if case .tool = entry.content { entry.id } else { nil }
    }
    let decisions = transcript.entries.compactMap { entry -> Int? in
      if case .decision = entry.content { entry.id } else { nil }
    }
    try #require(calls.count == 3 && decisions.count == 2)
    let grouped = StaticSharedRows.grouped(TranscriptRows.rows(of: transcript))
    for decision in decisions { #expect(grouped[decision]?.isEmpty == false, "scopekit drew the decision") }
    let folded = StaticSharedRows.folded(grouped, entries: transcript.entries)
    for decision in decisions { #expect(folded[decision]?.isEmpty ?? true, "macs moved it") }
    #expect(folded[calls[0]]?.count == (grouped[calls[0]]?.count ?? 0) + (grouped[decisions[0]]?.count ?? 0))
    #expect(folded[calls[1]]?.count == grouped[calls[1]]?.count, "the sandboxed call takes none")
    #expect(folded[calls[2]]?.count == (grouped[calls[2]]?.count ?? 0) + (grouped[decisions[1]]?.count ?? 0))
    #expect(StaticSharedRows.callResult(nil, rows: folded[calls[0]] ?? []) == .denied)
    #expect(StaticSharedRows.callResult(nil, rows: folded[calls[2]] ?? []) != .denied)
  }

  @Test func aCallsResultMarkComesFromItsDetailAndAFoldedDenial() {
    func detail(running: Bool, ok: Bool?) -> CallDetail {
      CallDetail(entryID: 1, name: "RUN SHELL", args: "ls", running: running, ok: ok)
    }
    let denial = TranscriptRow(
      id: "1.approval0", entry: 1, kind: .line(TranscriptLine(label: "Approval", detail: "Denied: no")))
    #expect(StaticSharedRows.callResult(detail(running: true, ok: nil), rows: []) == .running)
    #expect(StaticSharedRows.callResult(detail(running: false, ok: false), rows: []) == .failed)
    #expect(StaticSharedRows.callResult(detail(running: false, ok: true), rows: []) == .done)
    #expect(StaticSharedRows.callResult(nil, rows: []) == .done)
    #expect(StaticSharedRows.callResult(detail(running: false, ok: true), rows: [denial]) == .denied)
  }

  @Test func aCallsResultMarkComesFromItsStateAloneToo() {
    let denial = TranscriptRow(
      id: "1.approval0", entry: 1, kind: .line(TranscriptLine(label: "Approval", detail: "Denied: no")))
    #expect(StaticSharedRows.callResult(running: true, ok: nil, rows: []) == .running)
    #expect(StaticSharedRows.callResult(running: false, ok: false, rows: []) == .failed)
    #expect(StaticSharedRows.callResult(running: false, ok: true, rows: []) == .done)
    #expect(StaticSharedRows.callResult(running: false, ok: nil, rows: []) == .done)
    #expect(StaticSharedRows.callResult(running: true, ok: nil, rows: [denial]) == .denied)
  }

  @Test func aCallTakesOnlyOneDecision() {
    let folded = StaticSharedRows.folded(
      foldRows([1, 2, 3]), steps: [.call(1, asks: true), .decision(2), .decision(3)])
    #expect(folded[1]?.count == 2)
    #expect(folded[3]?.map(\.id) == ["3"])
  }
}
