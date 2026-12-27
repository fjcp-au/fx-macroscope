import Foundation
import Testing

@testable import fx_macroscope
import MacsModel

@Suite struct ToolArgsFormatTests {
  // MARK: Headline

  @Test func headlineFirstLineForOrdinaryTools() {
    #expect(
      ToolArgsFormat.headline(tool: "read-file", args: "Support/Info.plist") == "Support/Info.plist")
    #expect(ToolArgsFormat.headline(tool: "RUN SHELL", args: "echo hi\nsecond line") == "echo hi")
    #expect(ToolArgsFormat.headline(tool: "git-commit", args: "") == "")
  }

  @Test func headlineForRunSafeScriptIsScriptNameOnly() {
    #expect(
      ToolArgsFormat.headline(tool: "run-safe-script", args: "git-commit {\"message\": \"x\"}")
        == "git-commit")
    #expect(
      ToolArgsFormat.headline(tool: "RUN SAFE SCRIPT", args: "list-processes {'match': 'Terminal'}")
        == "list-processes")
    #expect(ToolArgsFormat.headline(tool: "run-safe-script", args: "swift-test") == "swift-test")
    #expect(ToolArgsFormat.headline(tool: "run-safe-script", args: "") == "")
  }

  @Test func headlineOmitsArgsOnlyForRunSafeScript() {
    #expect(ToolArgsFormat.headlineOmitsArgs(tool: "run-safe-script"))
    #expect(ToolArgsFormat.headlineOmitsArgs(tool: "RUN SAFE SCRIPT"))
    #expect(!ToolArgsFormat.headlineOmitsArgs(tool: "run-shell"))
    #expect(!ToolArgsFormat.headlineOmitsArgs(tool: "edit-file"))
  }

  // MARK: Expanded body

  @Test func expandBodyEmptyForSingleLinePlainArgs() {
    #expect(ToolArgsFormat.expandBody(tool: "read-file", args: "Support/Info.plist").isEmpty)
    #expect(ToolArgsFormat.expandBody(tool: "run-shell", args: "echo hi").isEmpty)
  }

  @Test func expandBodyNeverEchoesRunShellCommands() {
    // run-shell's commands live in shellLines (grey, $-prefixed) — the white
    // rest-of-args echo duplicated the headline (the human: "date, uptime in white and
    // then in grey runs: date uptime").
    #expect(ToolArgsFormat.expandBody(tool: "run-shell", args: "date\nuptime").isEmpty)
  }

  // MARK: Shell lines (run-shell's grey expansion)

  @Test func shellLinesPrefixEveryCommandLine() {
    #expect(
      ToolArgsFormat.shellLines(tool: "run-shell", args: "date\nuptime")
        == ["$ date", "$ uptime"])
  }

  @Test func singleLineCommandHasNoShellLines() {
    #expect(ToolArgsFormat.shellLines(tool: "run-shell", args: "echo hi").isEmpty)
  }

  @Test func shellLinesAreRunShellOnly() {
    #expect(ToolArgsFormat.shellLines(tool: "read-file", args: "a\nb").isEmpty)
  }

  // MARK: Script lines (run-safe-script's grey expansion)

  @Test func scriptLinesAreTheParametersAsYAML() {
    #expect(
      ToolArgsFormat.scriptLines(tool: "run-safe-script", args: "list-processes {'match': 'Terminal'}")
        == ["match: Terminal"])
    #expect(ToolArgsFormat.scriptLines(tool: "run-safe-script", args: "git-commit").isEmpty)
  }

  @Test func scriptLinesAreRunSafeScriptOnly() {
    #expect(ToolArgsFormat.scriptLines(tool: "read-file", args: "x {'a': 1}").isEmpty)
  }

  // MARK: The collapsed ellipsis

  @Test func ellipsisOnMultiLineCommandsOnly() {
    // The 0 sentinel reads as "the ellipsis fires": a count would read as random —
    // it only ever fired on multi-line commands (the human, 21 Oct).
    #expect(ToolArgsFormat.hiddenCount(tool: "run-shell", args: "date\nuptime", expanded: false) == 0)
    #expect(
      ToolArgsFormat.hiddenCount(tool: "run-shell", args: "date\nuptime\nsw_vers", expanded: false)
        == 0)
  }

  @Test func shellRowCountsItsCommands() {
    #expect(ToolArgsFormat.commandCount(tool: "run-shell", args: "git status --short") == 1)
    #expect(ToolArgsFormat.commandCount(tool: "run-shell", args: "git status\nls\n\npwd\n") == 3)
    #expect(ToolArgsFormat.commandCount(tool: "RUN SHELL", args: "a\nb") == 2)
    #expect(ToolArgsFormat.commandCount(tool: "read-file", args: "a\nb") == nil)
  }

  @Test func shellRowShowsHowManyMoreCommandsFollow() {
    #expect(ToolArgsFormat.moreCommandsText(tool: "run-shell", args: "git status") == nil)
    #expect(ToolArgsFormat.moreCommandsText(tool: "run-shell", args: "git status\nls\npwd") == "+2")
    #expect(ToolArgsFormat.moreCommandsText(tool: "run-shell", args: "a\nb") == "+1")
    #expect(ToolArgsFormat.moreCommandsText(tool: "read-file", args: "a\nb") == nil)
  }

  @MainActor @Test func shellLabelWords() {
    #expect(ShellLabelView.words("2") == "Shell sandboxed-2")
    #expect(ShellLabelView.words("!") == "Shell unsandboxed")
    #expect(ShellLabelView.words("1") == "Shell sandboxed")
    #expect(ShellLabelView.closeWords("2") == "Close shell sandboxed-2")
    #expect(ShellLabelView.closeWords("!") == "Close shell unsandboxed")
    #expect(!ShellLabelView.words("!").contains("!"))
    #expect(!ShellLabelView.closeWords("!").contains("!"))
    #expect(ShellLabelView.isUnsandboxed("!"))
    #expect(!ShellLabelView.isUnsandboxed("1"))
    #expect(ShellLabelView.words("2", label: "build") == "Shell build")
    #expect(ShellLabelView.closeWords("2", label: "build") == "Close shell build")
  }

  /// A shell is shown as its label, else the name derived from its id (fx-agents-arch's
  /// shell names design, macs-1): the first of a kind plain, `sandboxed` and `unsandboxed`,
  /// then `sandboxed-N` from the second (item 141117); an old maha's agent-named label
  /// still shows, and so does a label in the old `sandboxed-1` form.
  @MainActor @Test func aShellIsItsLabelElseItsDerivedName() {
    #expect(ShellLabelView.shown("!", label: nil) == "unsandboxed")
    #expect(ShellLabelView.shown("!", label: "engineer") == "unsandboxed", "`!` is never labelled")
    #expect(ShellLabelView.shown("1", label: nil) == "sandboxed")
    #expect(ShellLabelView.shown("2", label: nil) == "sandboxed-2")
    #expect(ShellLabelView.shown("4", label: nil) == "sandboxed-4")
    #expect(ShellLabelView.shown("2", label: "sandboxed-1") == "sandboxed-1", "an old-form label shows as given")
    #expect(ShellLabelView.shown("2", label: "cargo-build") == "cargo-build")
    #expect(ShellLabelView.shown("1", label: "engineer") == "engineer", "an old maha's label")
    // Window and tab titles keep the agent's name first.
    #expect(
      ShellLabelView.title(agent: "The agent — reviewing", name: "!", label: nil)
        == "The agent — reviewing · unsandboxed")
    #expect(ShellLabelView.title(agent: "engineer", name: "1", label: nil) == "engineer · sandboxed")
    #expect(ShellLabelView.title(agent: "engineer", name: "2", label: nil) == "engineer · sandboxed-2")
    #expect(ShellLabelView.title(agent: "engineer", name: "2", label: "build") == "engineer · build")
  }

  /// A conversation's slug, never its row's title (reviewer-2's G1).
  @MainActor @Test func theConversationsSlugIsItsNamesSecondHalf() {
    var named = Session(id: UUID(), microspaceID: "/Users/x/proj", ordinal: 1, createdAt: Date())
    named.savedConversation = "2026-11-07-212940+1100-engineer"
    named.customTitle = "The agent — reviewing"
    #expect(named.conversationSlug == "engineer")
    var unnamed = Session(id: UUID(), microspaceID: "/Users/x/proj", ordinal: 3, createdAt: Date())
    unnamed.savedConversation = "2026-11-07-212940+1100"
    #expect(unnamed.conversationSlug == nil, "never named")
    let fresh = Session(id: UUID(), microspaceID: "/Users/x/proj", ordinal: 4, createdAt: Date())
    #expect(fresh.conversationSlug == nil)
  }

  /// macs-11 (N2): a package agent's id is its package's path, so its slug is the one listed
  /// beside it, never one cut from the path.
  @MainActor @Test func aPackageAgentsSlugIsTheListedOne() {
    var package = Session(id: UUID(), microspaceID: "/Users/x/proj", ordinal: 1, createdAt: Date())
    package.savedConversation = "comms.agent"
    package.listedSlug = "comms"
    #expect(package.conversationSlug == "comms")
    package.listedSlug = nil
    #expect(package.conversationSlug == nil, "none listed")
  }

  @Test func noEllipsisWhenExpandedOrSingleLine() {
    #expect(ToolArgsFormat.hiddenCount(tool: "run-shell", args: "date\nuptime", expanded: true) == nil)
    #expect(ToolArgsFormat.hiddenCount(tool: "run-shell", args: "echo hi", expanded: false) == nil)
    #expect(ToolArgsFormat.hiddenCount(tool: "read-file", args: "a\nb", expanded: false) == nil)
  }

  @Test func expandBodyParsesStructuredTrailingLinesAsYAML() {
    #expect(
      ToolArgsFormat.expandBody(
        tool: "edit-file",
        args: "Support/Info.plist\n{\"edits\": [{\"old\": \"a\", \"new\": \"b\"}, {\"old\": \"c\", \"new\": \"d\"}]}")
        == ["edits:", "  - old: a", "    new: b", "  - old: c", "    new: d"])
  }

  @Test func expandBodyParsesWholeSingleLineArgsWhenStructured() {
    #expect(
      ToolArgsFormat.expandBody(tool: "edit-file", args: "{\"path\": \"x.swift\", \"edits\": []}")
        == ["path: x.swift", "edits: []"])
  }

  @Test func expandBodyForRunSafeScriptIsEmpty() {
    // run-safe-script's parameters expand grey (scriptLines) — the white echo
    // duplicated what the expand shows (the human: "YAML in white, then run safe script
    // and all adjuston in grey").
    #expect(ToolArgsFormat.expandBody(tool: "run-safe-script", args: "list-processes {'match': 'Terminal'}").isEmpty)
    #expect(ToolArgsFormat.expandBody(tool: "run-safe-script", args: "git-commit").isEmpty)
  }

  @Test func expandBodyForRunSafeScriptKeepsUnstructuredParamsVerbatim() {
    // The old white-echo path was deleted; the verbatim rendering moved to scriptLines.
    #expect(
      ToolArgsFormat.scriptLines(tool: "run-safe-script", args: "git-commit --amend") == ["--amend"])
  }

  // MARK: JSON-ish parsing

  @Test func parsesJSON() {
    #expect(
      ToolArgsFormat.parseStructured("{\"a\": 1, \"b\": [true, null], \"c\": \"x\"}")
        == .object([
          ("a", .scalar("1")), ("b", .array([.scalar("true"), .scalar("null")])),
          ("c", .scalar("x")),
        ]))
  }

  @Test func parsesPythonRepr() {
    #expect(
      ToolArgsFormat.parseStructured("{'match': 'Terminal', 'n': 3, 'ok': True, 'x': None}")
        == .object([
          ("match", .scalar("Terminal")), ("n", .scalar("3")), ("ok", .scalar("True")),
          ("x", .scalar("None")),
        ]))
  }

  @Test func parsesNestedAndTrailingCommas() {
    #expect(
      ToolArgsFormat.parseStructured("{'a': [1, 2,], 'b': {'c': ['x',]}}")
        == .object([
          ("a", .array([.scalar("1"), .scalar("2")])),
          ("b", .object([("c", .array([.scalar("x")]))])),
        ]))
  }

  @Test func rejectsNonStructured() {
    #expect(ToolArgsFormat.parseStructured("Support/Info.plist") == nil)
    #expect(ToolArgsFormat.parseStructured("echo {hi") == nil)
    #expect(ToolArgsFormat.parseStructured("{unquoted: value}") == nil)
    #expect(ToolArgsFormat.parseStructured("{\"unterminated': 1}") == nil)
    #expect(ToolArgsFormat.parseStructured("") == nil)
  }

  @Test func bareScalars() {
    #expect(ToolArgsFormat.isBareScalar("42"))
    #expect(ToolArgsFormat.isBareScalar("-1.50"))
    #expect(ToolArgsFormat.isBareScalar("+2e3"))
    #expect(ToolArgsFormat.isBareScalar("None"))
    #expect(ToolArgsFormat.isBareScalar("true"))
    #expect(!ToolArgsFormat.isBareScalar("hello"))
    #expect(!ToolArgsFormat.isBareScalar(""))
  }

  // MARK: YAML rendering

  @Test func rendersScalarsAndNesting() {
    #expect(ToolArgsFormat.render(.scalar("x"), indent: "") == ["x"])
    #expect(
      ToolArgsFormat.render(
        .object([("a", .scalar("1")), ("b", .object([("c", .scalar("2"))]))]), indent: "")
        == ["a: 1", "b:", "  c: 2"])
    #expect(
      ToolArgsFormat.render(.array([.scalar("x"), .object([("k", .scalar("v"))])]), indent: "")
        == ["- x", "- k: v"])
  }

  @Test func rendersEmptyContainersInline() {
    #expect(ToolArgsFormat.render(.array([]), indent: "") == ["[]"])
    #expect(ToolArgsFormat.render(.object([]), indent: "") == ["{}"])
    #expect(ToolArgsFormat.render(.object([("list", .array([]))]), indent: "") == ["list: []"])
  }

  @Test func renderNestedArrayUnderKey() {
    #expect(
      ToolArgsFormat.render(
        .object([
          ("rows", .array([.object([("a", .scalar("1")), ("b", .scalar("2"))]), .scalar("tail")])),
        ]),
        indent: "")
      == ["rows:", "  - a: 1", "    b: 2", "  - tail"])
  }

  @Test func scalarsKeepSourceText() {
    #expect(
      ToolArgsFormat.render(ToolArgsFormat.parseStructured("{\"p\": 1.50}")!, indent: "") == ["p: 1.50"]
    )
  }

  // MARK: Expanded log

  @Test func expandedLogDropsNarrationEchoingHeadline() {
    #expect(
      ToolArgsFormat.expandedLog(tool: "run-shell", args: "echo hi", log: ["runs: echo hi", "exit 0"])
        == ["exit 0"])
    #expect(
      ToolArgsFormat.expandedLog(
        tool: "READ FILE", args: "Support/Info.plist", log: ["reads Support/Info.plist"]
      ).isEmpty)
    #expect(
      ToolArgsFormat.expandedLog(tool: "edit-file", args: "x.swift", log: ["edits x.swift", "2 edits applied"])
        == ["2 edits applied"])
  }

  @Test func expandedLogDropsRunSafeScriptLogWhole() {
    // run-safe-script's log is all narration — the JSON payload in it duplicates
    // the YAML the expand already shows grey (the human: "ditch the second chunk of
    // text, the JSON").
    #expect(
      ToolArgsFormat.expandedLog(
        tool: "run-safe-script", args: "git-commit {'message': 'x'}",
        log: ["runs safe script git-commit {'message': 'x'}"]
      ).isEmpty)
  }
  @Test func expandedLogDropsRunShellNarrationWhateverTheCommand() {
    // run-shell's narration joins a multi-line command with spaces ("runs: date
    // uptime"), so no exact match can catch it — the prefixes go whole.
    #expect(
      ToolArgsFormat.expandedLog(tool: "run-shell", args: "date\nuptime", log: ["runs: date uptime", "hi"])
        == ["hi"])
    #expect(ToolArgsFormat.expandedLog(tool: "run-shell", args: "date", log: ["ran: date"]).isEmpty)
  }

  @Test func expandedLogDropsTheUnsandboxedNarrationToo() {
    // The unsandboxed call narrates parenthesised — "runs (unsandboxed) ps …" — and
    // its expand reads like the normal run shell's: dollar-prefixed lines only
    // (the human). Output lines survive, as ever.
    #expect(
      ToolArgsFormat.expandedLog(
        tool: "RUN SHELL", args: "ps -ax", log: ["runs (unsandboxed) ps -ax", "PID TTY"])
        == ["PID TTY"])
    #expect(
      ToolArgsFormat.expandedLog(tool: "run-shell", args: "date", log: ["ran (unsandboxed) date"])
        .isEmpty)
  }

  @Test func expandedLogKeepsUnrelatedLines() {
    #expect(
      ToolArgsFormat.expandedLog(tool: "run-shell", args: "echo hi", log: ["hello"]) == ["hello"])
    #expect(ToolArgsFormat.expandedLog(tool: "run-shell", args: "echo hi", log: []).isEmpty)
  }

  @Test func expandedLogWithEmptyHeadlineKeepsEverything() {
    // The empty-headline case now only arises off run-shell (whose narration goes by
    // prefix, not by headline match).
    #expect(ToolArgsFormat.expandedLog(tool: "read-file", args: "", log: ["runs: "]) == ["runs: "])
  }

  // MARK: Empty expansions

  @Test func emptyExpandLinePromisesContentsForFileTools() {
    for tool in ["read-file", "READ FILE", "write-file", "read-binary"] {
      #expect(ToolArgsFormat.emptyExpandLine(tool: tool) == "to do: show contents")
    }
    // edit-file promises its edits, not its contents (the human — the placeholder
    // should name what the expansion would show).
    #expect(ToolArgsFormat.emptyExpandLine(tool: "edit-file") == "to do: show edits")
  }

  @Test func emptyExpandLineAdmitsNoOutputForTheRest() {
    #expect(ToolArgsFormat.emptyExpandLine(tool: "run-shell") == "(no output)")
    #expect(ToolArgsFormat.emptyExpandLine(tool: "web-search") == "(no output)")
  }

  // MARK: Display names

  @Test func unsandboxedShellIsNamedUnsandboxed() {
    // MICA banners both shells "RUN SHELL"; the .stop attention is the difference,
    // and the yellow row should carry the tool's real name (the human). The suffix joins
    // the wire name as sent — rows display names verbatim, caps and spaces.
    #expect(ToolArgsFormat.displayName(tool: "RUN SHELL", attention: .stop) == "RUN SHELL UNSANDBOXED")
    #expect(ToolArgsFormat.displayName(tool: "run-shell", attention: .stop) == "run-shell UNSANDBOXED")
    #expect(ToolArgsFormat.displayName(tool: "RUN SHELL", attention: .plain) == "RUN SHELL")
    #expect(ToolArgsFormat.displayName(tool: "RUN SHELL", attention: .warn) == "RUN SHELL")
    // Every other tool passes through — a banner that already says "unsandboxed"
    // (should MICA ever send one) is not doubled.
    #expect(
      ToolArgsFormat.displayName(tool: "RUN SHELL UNSANDBOXED", attention: .stop)
        == "RUN SHELL UNSANDBOXED")
    #expect(ToolArgsFormat.displayName(tool: "read-file", attention: .stop) == "read-file")
  }
}
