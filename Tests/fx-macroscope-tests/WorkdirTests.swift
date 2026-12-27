import Foundation
import MicroProtocol
import MacsTestSupport
import Testing

@testable import fx_macroscope
import MacsModel
@testable import MacsTerminal

/// A conversation's working directory in MACS (fx-microprotocol 1.62.0 and 1.65.0, arch's
/// step 4): read from `meta.json` for an inactive row, followed through `cwd-changed` for a
/// running one, shown on the row, and shared by the human's `$` lines, which run in it and
/// report where they finished.
@MainActor
struct WorkdirTests {
  let directory = URL(fileURLWithPath: "/tmp/ws-a")
  let host = SSHHost(name: "laptop", destination: "user@laptop.local", port: 2222)

  // MARK: meta.json and the row

  @Test func metaJSONsCwdIsReadLeniently() throws {
    let scratch = try ScratchDir()
    let convos = try scratch.dir("space/.microspace/convos")
    func conversation(_ id: String, _ meta: String) throws {
      let dir = convos.appendingPathComponent(id)
      try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
      try meta.write(to: dir.appendingPathComponent("meta.json"), atomically: true, encoding: .utf8)
    }
    let head = #"{"format":"mica-conversation-meta","version":2,"last-active":"2026-11-0"#
    try conversation("2026-11-01-090000+1100", head + #"1T09:00:00+11:00","cwd":"docs/fixtures"}"#)
    try conversation("2026-11-02-090000+1100", head + #"2T09:00:00+11:00","cwd":"../outside"}"#)
    try conversation("2026-11-03-090000+1100", head + #"3T09:00:00+11:00"}"#)
    let listed = ConversationIndex.list(in: convos.deletingLastPathComponent().deletingLastPathComponent())
    #expect(listed.map(\.workdir) == [nil, ".", "docs/fixtures"], "absent; not in the form; below")
  }

  @Test func anInactiveRowShowsItsMetaCwdAndALiveOneFollowsTheEvent() {
    let store = MicroSpaceStore()
    let space = MicroSpace(url: URL(fileURLWithPath: "/tmp/macrospace/space"))
    store.openMicroSpace(space)
    let id = "2026-11-06-100000+1100"
    store.reconcile(
      space.id, with: [Conversation(id: id, lastActive: nil, lock: .free, workdir: "docs")])
    var row = store.sessions(in: space.id)[0]
    #expect(row.workdir == "docs")
    #expect(SessionRowPresentation(row).directory == "$/docs/")
    #expect(
      SessionRowPresentation(row).titleHelp == "\(row.title)\n$/docs/",
      "the row doesn't draw the directory; its tooltip names it")
    store.markStarting(row.id)
    store.recordWorkdir(row.id, cwd: "crates/core")
    store.reconcile(
      space.id, with: [Conversation(id: id, lastActive: nil, lock: .free, workdir: "docs")])
    row = store.sessions(in: space.id)[0]
    #expect(row.workdir == "crates/core", "a running session's own word beats the file")
    store.markInactive(row.id)
    store.reconcile(
      space.id, with: [Conversation(id: id, lastActive: nil, lock: .free, workdir: "crates")])
    #expect(store.sessions(in: space.id)[0].workdir == "crates", "inactive again: the file")
  }

  @Test func aMICARowShowsTheRootUntilToldOtherwise() {
    var session = Session(
      id: UUID(), microspaceID: MicroSpace(url: directory).id, kind: .microAgent, ordinal: 1,
      createdAt: Date())
    #expect(SessionRowPresentation.directoryLabel(session) == "$/")
    session.workdir = "."
    #expect(SessionRowPresentation.directoryLabel(session) == "$/")
    session.workdir = "docs"
    #expect(SessionRowPresentation.directoryLabel(session) == "$/docs/")
  }

  @Test func cwdChangedReachesTheRowThroughThePane() {
    let pane = ProtocolPane(activityInterval: 3600)
    var events: [SessionEvent] = []
    pane.onEvent = { events.append($0) }
    pane.transcript.started()
    pane.receive(.message(.cwdChanged(cwd: "docs")))
    #expect(events.contains(.workdirChanged("docs")))
    #expect(pane.transcript.workingDirectory == "docs")
  }

  // MARK: Agent home

  @Test func metaJSONsHomeIsReadLeniently() throws {
    let scratch = try ScratchDir()
    let convos = try scratch.dir("space/.microspace/convos")
    func conversation(_ id: String, _ meta: String) throws {
      let dir = convos.appendingPathComponent(id)
      try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
      try meta.write(to: dir.appendingPathComponent("meta.json"), atomically: true, encoding: .utf8)
    }
    let head = #"{"format":"mica-conversation-meta","version":2,"last-active":"2026-11-0"#
    try conversation("2026-11-01-090000+1100", head + #"1T09:00:00+11:00","home":"tools/x"}"#)
    try conversation("2026-11-02-090000+1100", head + #"2T09:00:00+11:00","home":"/elsewhere"}"#)
    try conversation("2026-11-03-090000+1100", head + #"3T09:00:00+11:00"}"#)
    let listed = ConversationIndex.list(in: convos.deletingLastPathComponent().deletingLastPathComponent())
    #expect(listed.map(\.home) == [nil, nil, "tools/x"], "absent; not in the form; below")
  }

  @Test func anInactiveRowTakesItsHomeFromTheFileAndALiveOneFromTheEvent() {
    let store = MicroSpaceStore()
    let space = MicroSpace(url: URL(fileURLWithPath: "/tmp/macrospace/space"))
    store.openMicroSpace(space)
    let id = "2026-11-06-100000+1100"
    store.reconcile(
      space.id, with: [Conversation(id: id, lastActive: nil, lock: .free, workdir: "docs", home: "tools")])
    var row = store.sessions(in: space.id)[0]
    #expect(row.home == "tools")
    store.markStarting(row.id)
    store.recordHome(row.id, home: "src")
    store.reconcile(
      space.id, with: [Conversation(id: id, lastActive: nil, lock: .free, workdir: "docs", home: "tools")])
    row = store.sessions(in: space.id)[0]
    #expect(row.home == "src", "a running session's own word beats the file")
    store.markInactive(row.id)
    store.reconcile(
      space.id, with: [Conversation(id: id, lastActive: nil, lock: .free, workdir: "docs", home: "tools")])
    #expect(store.sessions(in: space.id)[0].home == "tools", "inactive again: the file")
  }

  @Test func cwdChangedsHomeReachesTheRowBeforeTheDirectory() {
    let pane = ProtocolPane(activityInterval: 3600)
    var events: [SessionEvent] = []
    pane.onEvent = { events.append($0) }
    pane.transcript.started()
    pane.receive(.message(.cwdChanged(cwd: "x/docs", home: "x")))
    let home = events.firstIndex(of: .homeChanged("x"))
    let workdir = events.firstIndex(of: .workdirChanged("x/docs"))
    #expect(home != nil && workdir != nil && home! < workdir!, "the home first, so the row is placed once")
  }

  @Test func theTooltipAndHeaderNameAHomeAwayFromTheRoot() {
    var session = Session(
      id: UUID(), microspaceID: MicroSpace(url: directory).id, kind: .microAgent, ordinal: 1,
      createdAt: Date())
    #expect(SessionRowPresentation.homeLabel(session) == nil, "no home known")
    session.home = "."
    #expect(SessionRowPresentation.homeLabel(session) == nil, "the root is the default")
    #expect(SessionRowPresentation(session).homeLine == nil)
    session.home = "tools/x"
    session.workdir = "docs"
    #expect(SessionRowPresentation.homeLabel(session) == "$/tools/x/")
    let presentation = SessionRowPresentation(session)
    #expect(presentation.homeLine == "Home: $/tools/x/")
    #expect(presentation.titleHelp.contains("Home: $/tools/x/\nDirectory: $/docs/"))
  }

  // MARK: `$` lines

  @Test func aLineRunsInTheGatesDirectoryAndReportsWhereItFinished() throws {
    let launch = LaunchCommand.microAgent(in: directory, inheriting: ["PATH": "/usr/bin:/bin"])
    let run = launch.shellEscape("cd x", in: "docs", marker: "MK", isDirectory: { _ in true })
    #expect(run.command.executable == "/bin/zsh")
    #expect(
      run.command.arguments
        == ["+m", "-ic", LaunchCommand.reportingScript(marker: "MK"), "zsh", "cd x", "/tmp/ws-a"])
    #expect(run.command.currentDirectory == URL(fileURLWithPath: "/tmp/ws-a/docs"))
    #expect(run.reportMarker == "MK")
    let gone = launch.shellEscape("ls", in: "docs", marker: "MK", isDirectory: { _ in false })
    #expect(gone.command.currentDirectory == directory, "a vanished directory: the root")
  }

  @Test func aRemoteLineGoesIntoTheDirectoryThere() throws {
    let launch = LaunchCommand.remote(.microAgent, on: host, in: "/srv/ms", inheriting: [:])
    let run = launch.shellEscape("ls", in: "docs", marker: "MK")
    let script = try #require(run.command.arguments.last)
    #expect(
      script
        == "cd '/srv/ms' && exec /bin/sh -c "
        + ShellQuote.quote(LaunchCommand.remoteShellEscapeInDirectoryScript)
        + " sh 'ls' 'docs' " + ShellQuote.quote(LaunchCommand.reportingScript(marker: "MK")))
    #expect(run.reportMarker == "MK")
    #expect(run.input == .held)
  }

  @Test func theReportIsJudgedAgainstTheCanonicalRoot() {
    #expect(LaunchCommand.finalDirectory(report: "/w/ms/docs\0/w/ms") == ("docs", nil))
    #expect(LaunchCommand.finalDirectory(report: "/w/ms\0/w/ms") == (".", nil))
    #expect(LaunchCommand.finalDirectory(report: "/private/tmp\0/w/ms") == (nil, "/private/tmp"))
    #expect(LaunchCommand.finalDirectory(report: nil) == (nil, nil))
    #expect(LaunchCommand.finalDirectory(report: "garbage") == (nil, nil))
  }

  /// The reporting script under a real zsh (`-f`: no dotfiles, which the sandbox and the
  /// test machine needn't have), as `ShellEscape` runs it: the exit code stands, the
  /// output carries no report, and the report names the final directory and the root.
  @Test func theReportingScriptWorksInARealZsh() async throws {
    let scratch = try ScratchDir()
    let root = try scratch.dir("ms")
    _ = try scratch.dir("ms/docs/fixtures")
    let marker = LaunchCommand.freshReportMarker()
    let events = ShellEscapePaneTests.Events()
    let escape = ShellEscape(
      executable: "/bin/zsh",
      arguments: [
        "+m", "-fc", LaunchCommand.reportingScript(marker: marker), "zsh",
        "echo \"[$1]\"; cd fixtures; exit 3", root.path,
      ],
      environment: ["PATH": "/usr/bin:/bin"],
      currentDirectory: root.appendingPathComponent("docs"), reportMarker: marker,
      deliver: events.add)
    try escape.start()
    let (output, code) = try await events.finished()
    #expect(output == "[]\n", "the line's `$1` is empty, as at a prompt")
    #expect(code == 3)
    let report = try #require(events.report)
    #expect(LaunchCommand.finalDirectory(report: report) == ("docs/fixtures", nil))
  }
}
