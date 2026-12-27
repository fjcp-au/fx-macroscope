import Foundation
import Testing
import MacsTestSupport

import MacsModel
@testable import fx_macroscope
import MacsTerminal

/// The remote OSC 7 hook: the generated block, and how the UI reads its output. The
/// installer's behaviour run for real through `/bin/sh` runs outside the sandbox — see
/// `OutsideRemoteCwdShimInstallTests` (the sandbox denies `/bin/sh`'s heredoc temp files).
struct RemoteCwdShimTests {
  @Test func theBlockReportsOsc7AndNothingElse() {
    let block = RemoteCwdShim.zshrcBlock()
    #expect(block.contains("add-zsh-hook precmd"))
    #expect(block.contains("file://%s"), "the host and path fill the file URL at runtime")
    #expect(block.contains(RemoteCwdShim.marker), "the block is findable for removal")
    #expect(!block.contains("source"), "nothing of the user's is touched")
  }

  @Test func theHookEmitsOsc7InTheRemoteShell() throws {
    // The block itself, run as zsh with a HOST set: one OSC 7 payload per prompt.
    let script =
      "HOST='laptop.local'\n" + RemoteCwdShim.zshrcBlock()
      + "\nfxmacroscope-report-cwd\n"
    let out = try TestRun.capture("/bin/zsh", ["-f", "-c", script])
    #expect(out.contains("\u{1B}]7;file://laptop.local"))
    let started = try TestRun.capture(
      "/bin/zsh", ["-f", "-c", RemoteCwdShim.zshrcBlock() + "\nfxmacroscope-report-cmd-start\n"])
    #expect(started.contains("\u{1B}]133;B\u{1B}\\"), "remote shells can read as Working")
    #expect(RemoteCwdShim.zshrcBlock().contains("add-zsh-hook preexec"))
  }

  @Test func awkwardPathsRoundTripThroughOsc7() throws {
    // Percent, hash, question mark, space and UTF-8: the shell encodes, OSC7 decodes.
    let scratch = try ScratchDir()
    let dir = try scratch.dir("a b%c#d?e/café 日本")
    let script =
      "HOST=h\n" + RemoteCwdShim.zshrcBlock() + "\ncd \(ShellQuote.quote(dir.path))"
      + "\nfxmacroscope-report-cwd\n"
    let out = try TestRun.capture("/bin/zsh", ["-f", "-c", script])
    let payload = try #require(
      out.split(separator: "\u{1B}").first { $0.hasPrefix("]7;") }.map { String($0.dropFirst(3)) })
    #expect(OSC7.path(payload) == dir.resolvingSymlinksInPath().path, "\(payload)")
  }

  @Test func theLocalShimAndTheRemoteHookEncodeAlike() {
    #expect(ZDotDirShim.zshrc.contains(OSC7.zshFunction(named: "report-cwd")))
    #expect(
      RemoteCwdShim.zshrcBlock().contains(OSC7.zshFunction(named: "fxmacroscope-report-cwd")))
  }

  @Test func outcomeReadsTheLastMarker() {
    #expect(RemoteCwdShim.outcome(for: "installed") == nil)
    #expect(RemoteCwdShim.outcome(for: "already-installed") == nil)
    #expect(RemoteCwdShim.outcome(for: "noise\ninstalled\n") == nil)
    #expect(RemoteCwdShim.outcome(for: "upgraded\n") == nil)
    #expect(RemoteCwdShim.outcome(for: "")?.isEmpty == true, "no output is a failure saying so")
    #expect(RemoteCwdShim.outcome(for: "grep: no match") != nil)
    #expect(RemoteCwdShim.outcome(for: "unsafe-to-upgrade\n") == RemoteCwdShim.unsafeToUpgrade)
  }

  // MARK: Running the install

  @Test func theInstallSendsTheScriptToTheHostUnattended() async throws {
    let runner = CannedRunner([CommandResult(status: 0, stdout: "installed\n", stderr: "")])
    let host = SSHHost(name: "laptop", destination: "user@laptop", port: 2222)
    _ = await RemoteCwdShim.install(on: host, runner: runner)
    let arguments = try #require(runner.calls.first)
    #expect(arguments == RemoteCwdShim.installArguments(for: host))
    #expect(
      arguments
        == ["-o", "BatchMode=yes", "-o", "ConnectTimeout=10", "-p", "2222", "--",
          "user@laptop", RemoteCwdShim.installScript()])
  }

  @Test(arguments: [
    (
      CommandResult(status: 0, stdout: "noise\ninstalled\n", stderr: ""),
      "cwd hook installed on laptop — new shells report their directory"
    ),
    (
      CommandResult(status: 0, stdout: "already-installed\n", stderr: ""),
      "cwd hook installed on laptop — new shells report their directory"
    ),
    (
      CommandResult(status: 0, stdout: "upgraded\n", stderr: ""),
      "cwd hook installed on laptop — new shells report their directory"
    ),
    (
      CommandResult(status: 0, stdout: "unsafe-to-upgrade\n", stderr: ""),
      "couldn't install the cwd hook on laptop: " + RemoteCwdShim.unsafeToUpgrade
    ),
    (
      CommandResult(status: 255, stdout: "", stderr: "ssh: connect to host laptop: refused"),
      "couldn't reach laptop: ssh: connect to host laptop: refused"
    ),
    (
      CommandResult(status: 1, stdout: "permission denied", stderr: ""),
      "couldn't reach laptop: permission denied"
    ),
  ])
  func theInstallReportsWhatHappened(result: CommandResult, report: String) async {
    let host = SSHHost(name: "laptop", destination: "user@laptop")
    #expect(await RemoteCwdShim.install(on: host, runner: CannedRunner([result])) == report)
    #expect(RemoteCwdShim.report(for: result, on: "laptop") == report)
  }
}

enum TestRun {
  /// Captured one-shot for tests: stdout+stderr together, like the app's `ProcessRunner`.
  /// `env` is merged over this process's environment (later keys win).
  static func capture(
    _ executable: String, _ arguments: [String], env: [String: String] = [:]
  ) throws -> String {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: executable)
    process.arguments = arguments
    process.environment = ProcessInfo.processInfo.environment.merging(env) { _, new in new }
    let pipe = Pipe()
    process.standardOutput = pipe
    process.standardError = pipe
    // No inherited terminal: an interactive zsh (`-i`) on the runner's tty would be stopped
    // by SIGTTIN in a run outside the sandbox and never exit. A deadline backstops anything else.
    process.standardInput = FileHandle.nullDevice
    try process.run()
    let deadline = DispatchWorkItem { if process.isRunning { process.terminate() } }
    DispatchQueue.global().asyncAfter(deadline: .now() + 60, execute: deadline)
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    deadline.cancel()
    return String(decoding: data, as: UTF8.self)
  }
}

/// The ZDOTDIR shim's prompt signals, run for real: OSC 7 from the `precmd` hook (which
/// doubles as the back-at-prompt signal) and OSC 133;B from the `preexec` one (a command
/// started) — together the plain shell's Working state, the thing MICA sessions get
/// from their title icon.
struct ZDotDirShimPromptTests {
  @Test func theShimAnnouncesCommandStartsAndPrompts() throws {
    let scratch = try ScratchDir()
    let home = try scratch.dir("home")
    try Data("".utf8).write(to: home.appendingPathComponent(".zshrc"))
    // USER_ZDOTDIR points the shim's hand-back at the scratch home, so the test never
    // sources the real ~/.zshrc. The manual hook calls stand in for add-zsh-hook
    // firing them (preexec / precmd) — the same mechanism report-cwd has used since v1.5.
    let script = ZDotDirShim.zshrc + "\nreport-cmd-start\nreport-cwd\n"
    let out = try TestRun.capture(
      "/bin/zsh", ["-f", "-c", script], env: ["USER_ZDOTDIR": home.path, "HOST": "laptop.local"])
    #expect(out.contains("\u{1B}]133;B\u{1B}\\"), "command started: \(out.debugDescription)")
    #expect(out.contains("\u{1B}]7;file://laptop.local"), "back at the prompt")
  }
}

/// The shim run as a real login shell (review ISSUE-001): with `ZDOTDIR` on the shim,
/// zsh reads every startup file from it, so each must hand over to the user's own.
/// Host-only: in the sandbox the interactive login zsh prints nothing and runs into the
/// 60 s deadline (measured 24 Nov).
@Suite(.enabled(if: outsideTestsEnabled, "an interactive login zsh needs the host; run via swift-test-outside"))
struct ZDotDirShimStartupTests {
  /// Marker files in `dir`, one per startup stage, each echoing its name and `ZDOTDIR`.
  private func markers(in dir: URL, prefix: String) throws {
    for name in ["zshenv", "zprofile", "zshrc", "zlogin"] {
      let line = "echo \(prefix)_\(name) ZDOTDIR=${ZDOTDIR-unset} HISTFILE=${HISTFILE-unset}\n"
      try Data(line.utf8).write(to: dir.appendingPathComponent(".\(name)"))
    }
  }

  private func loginShell(home: URL, shim: URL, extra: [String: String] = [:]) throws -> [String] {
    let env = ["HOME": home.path, "TERM": "dumb", "ZDOTDIR": shim.path].merging(extra) { $1 }
    let args = ["-i"] + env.map { "\($0)=\($1)" }
    let out = try TestRun.capture(
      "/usr/bin/env", args + ["/bin/zsh", "-l", "-i", "-c", "true"], env: [:])
    return out.split(separator: "\n").map(String.init).filter { $0.contains("_z") }
  }

  @Test func everyStartupFileOfTheUsersStillLoads() throws {
    let scratch = try ScratchDir()
    let home = try scratch.dir("home")
    let shim = try #require(ZDotDirShim.write(to: try scratch.dir("shim")))
    try markers(in: home, prefix: "USER")
    let lines = try loginShell(home: home, shim: shim)
    try #require(lines.count == 4, "\(lines)")
    #expect(
      lines.map { String($0.prefix(while: { $0 != " " })) }
        == ["USER_zshenv", "USER_zprofile", "USER_zshrc", "USER_zlogin"], "\(lines)")
    #expect(lines[2].contains("ZDOTDIR=unset"), "the shim hands ZDOTDIR back: \(lines[2])")
    #expect(lines[3].contains("HISTFILE=\(home.path)/.zsh_history"), "history stays home")
  }

  @Test func aCallersOwnZDOTDIRIsHonoured() throws {
    let scratch = try ScratchDir()
    let home = try scratch.dir("home")
    let custom = try scratch.dir("custom")
    let shim = try #require(ZDotDirShim.write(to: try scratch.dir("shim")))
    try markers(in: custom, prefix: "CUSTOM")
    let lines = try loginShell(home: home, shim: shim, extra: ["USER_ZDOTDIR": custom.path])
    #expect(lines.count == 4, "\(lines)")
    #expect(lines.allSatisfy { $0.hasPrefix("CUSTOM_") && $0.contains("ZDOTDIR=\(custom.path)") })
  }

  @Test func aZshenvThatMovesZDOTDIRIsFollowed() throws {
    let scratch = try ScratchDir()
    let home = try scratch.dir("home")
    let xdg = try scratch.dir("home/.config/zsh")
    let shim = try #require(ZDotDirShim.write(to: try scratch.dir("shim")))
    try markers(in: xdg, prefix: "XDG")
    try Data("export ZDOTDIR=$HOME/.config/zsh\n".utf8)
      .write(to: home.appendingPathComponent(".zshenv"))
    let lines = try loginShell(home: home, shim: shim)
    #expect(
      lines.map { String($0.prefix(while: { $0 != " " })) } == [
        "XDG_zprofile", "XDG_zshrc", "XDG_zlogin",
      ], "\(lines)")
  }
}

/// The installer's behaviour run for real through `/bin/sh` against a scratch home.
/// Host-gated: `/bin/sh` stages heredoc temp files (the awk cut scripts) and MICA's
/// seatbelt denies that even inside the allowed temp dir — sandboxed runs would all
/// fail with "cannot create temp file for here document". Run via the `swift-test`
/// safe script.
@Suite(.enabled(if: outsideTestsEnabled, "/bin/sh heredocs need the host; run via swift-test-outside"))
struct OutsideRemoteCwdShimInstallTests {
  /// Run the installer script against a scratch home the way the remote shell would.
  private func install(into home: URL, existingZshrc: String? = nil) throws -> String {
    if let existingZshrc {
      try Data(existingZshrc.utf8).write(to: home.appendingPathComponent(".zshrc"))
    }
    let script = RemoteCwdShim.installScript(home: home.path)
    return try TestRun.capture("/bin/sh", ["-c", script])
  }

  /// The whole install as the sheet runs it: `RemoteCwdShim.install` through the loopback
  /// "ssh" (the remote command run by the local `/bin/sh` with a scratch HOME).
  @Test func theSheetsInstallWorksEndToEnd() async throws {
    let scratch = try ScratchDir()
    let home = try scratch.dir("home")
    let host = SSHHost(name: "laptop", destination: "user@laptop")
    let runner = LoopbackRunner(home: home.path)
    #expect(
      await RemoteCwdShim.install(on: host, runner: runner)
        == "cwd hook installed on laptop — new shells report their directory")
    let zshrc = try String(contentsOf: home.appendingPathComponent(".zshrc"), encoding: .utf8)
    #expect(zshrc.contains(RemoteCwdShim.marker))
    #expect(
      await RemoteCwdShim.install(on: host, runner: runner)
        == "cwd hook installed on laptop — new shells report their directory",
      "a re-run is a no-op that still reports success")
  }

  @Test func installAppendsTheBlockAndBacksUp() throws {
    let scratch = try ScratchDir()
    let home = try scratch.dir("home")
    let out = try install(into: home, existingZshrc: "# my config\nexport EDITOR=vim\n")
    #expect(out.contains("installed"))
    let zshrc = try String(contentsOf: home.appendingPathComponent(".zshrc"), encoding: .utf8)
    #expect(zshrc.hasPrefix("# my config\n"), "the user's file is preserved ahead of the block")
    #expect(zshrc.contains(RemoteCwdShim.marker))
    let backup = try String(
      contentsOf: home.appendingPathComponent(".zshrc.fxmacroscope-backup"), encoding: .utf8)
    #expect(backup == "# my config\nexport EDITOR=vim\n")
  }

  @Test func installCreatesAMissingZshrcWithoutABackup() throws {
    let scratch = try ScratchDir()
    let home = try scratch.dir("fresh-home")
    let out = try install(into: home)
    #expect(out.contains("installed"))
    #expect(
      try String(contentsOf: home.appendingPathComponent(".zshrc"), encoding: .utf8)
        .contains(RemoteCwdShim.marker))
    #expect(
      !FileManager.default.fileExists(
        atPath: home.appendingPathComponent(".zshrc.fxmacroscope-backup").path))
  }

  @Test func installingTwiceIsAMarkedNoOp() throws {
    let scratch = try ScratchDir()
    let home = try scratch.dir("home")
    _ = try install(into: home)
    let first = try String(contentsOf: home.appendingPathComponent(".zshrc"), encoding: .utf8)
    let out = try install(into: home)
    #expect(out.contains("already-installed"))
    let second = try String(contentsOf: home.appendingPathComponent(".zshrc"), encoding: .utf8)
    #expect(first == second, "the second run appends nothing")
  }

  /// The block v1.5–v1.11 installed: no preexec line, no end marker.
  private let v1Block = """
    # fxmacroscope-cwd-hook: written by FXMacroscope so the app can follow the shell's working
    # directory (OSC 7, like iTerm2's shell integration). Remove this block to stop.
    autoload -Uz add-zsh-hook
    fxmacroscope-report-cwd() {
      local dir=${PWD// /%20}
      printf '\\e]7;file://%s%s\\e\\\\' "${HOST}" "${dir}"
    }
    add-zsh-hook precmd fxmacroscope-report-cwd
    """

  @Test func anOlderBlockIsSwappedForTheCurrentOne() throws {
    let scratch = try ScratchDir()
    let home = try scratch.dir("home")
    let before = "# mine\nexport A=1\n" + v1Block + "\nexport B=2\n"
    let out = try install(into: home, existingZshrc: before)
    #expect(out.contains("upgraded"), "\(out)")
    let zshrc = try String(contentsOf: home.appendingPathComponent(".zshrc"), encoding: .utf8)
    #expect(zshrc.hasPrefix("# mine\nexport A=1\nexport B=2\n"), "the user's lines stay: \(zshrc)")
    #expect(zshrc.components(separatedBy: "add-zsh-hook precmd").count == 2, "one block only")
    #expect(zshrc.contains("add-zsh-hook preexec"))
    #expect(
      try String(
        contentsOf: home.appendingPathComponent(".zshrc.fxmacroscope-backup"), encoding: .utf8)
        == before)
    #expect(try install(into: home).contains("already-installed"), "then it's current")
  }

  /// The block v1.12–v1.18 installed: an end line, but it contains v1's last line too.
  private let v2Block = """
    # fxmacroscope-cwd-hook v2: written by FXMacroscope so the app can follow the shell's
    # working directory (OSC 7, like iTerm2's shell integration) and see commands start
    # (OSC 133;B). Remove this block, down to its end line, to stop.
    autoload -Uz add-zsh-hook
    fxmacroscope-report-cwd() {
      local dir=${PWD// /%20}
      printf '\\e]7;file://%s%s\\e\\\\' "${HOST}" "${dir}"
    }
    fxmacroscope-report-cmd-start() { printf '\\e]133;B\\e\\\\'; }
    add-zsh-hook precmd fxmacroscope-report-cwd
    add-zsh-hook preexec fxmacroscope-report-cmd-start
    # fxmacroscope-cwd-hook end
    """

  @Test func aV2BlockIsCutWholeDownToItsEndLine() throws {
    let scratch = try ScratchDir()
    let home = try scratch.dir("home")
    let before = "# mine\n" + v2Block + "\nexport B=2\n"
    #expect(try install(into: home, existingZshrc: before).contains("upgraded"))
    let zshrc = try String(contentsOf: home.appendingPathComponent(".zshrc"), encoding: .utf8)
    #expect(zshrc.hasPrefix("# mine\nexport B=2\n"), "\(zshrc)")
    #expect(!zshrc.contains("${PWD// /%20}"), "nothing of v2 is left behind")
    #expect(zshrc.components(separatedBy: RemoteCwdShim.endMarker).count == 2, "one block")
  }

  @Test func aBlockWithoutItsEndLineIsLeftAloneAndReported() throws {
    // v2 with the end line deleted: a range cut would run to the end of the file.
    let scratch = try ScratchDir()
    let home = try scratch.dir("home")
    let damaged = v2Block.replacingOccurrences(of: "\n" + RemoteCwdShim.endMarker, with: "")
    let before = "# mine\n" + damaged + "\nexport KEEP=1\n"
    let both = "# mine\n" + v2Block + "\n" + damaged + "\nexport KEEP=1\n"
    for original in [before, both] {
      try? FileManager.default.removeItem(at: home.appendingPathComponent(".zshrc"))
      let out = try install(into: home, existingZshrc: original)
      #expect(RemoteCwdShim.outcome(for: out) == RemoteCwdShim.unsafeToUpgrade, "\(out)")
      let after = try String(contentsOf: home.appendingPathComponent(".zshrc"), encoding: .utf8)
      #expect(after == original, "the user's file is untouched")
    }
  }

  @Test func theFirstBackupIsNeverOverwritten() throws {
    let scratch = try ScratchDir()
    let home = try scratch.dir("home")
    let pristine = "# pristine\n"
    _ = try install(into: home, existingZshrc: pristine + v1Block + "\n")
    _ = try install(into: home, existingZshrc: "# changed\n" + v2Block + "\n")
    let backup = home.appendingPathComponent(".zshrc.fxmacroscope-backup")
    #expect(try String(contentsOf: backup, encoding: .utf8) == pristine + v1Block + "\n")
    let extras = try FileManager.default.contentsOfDirectory(atPath: home.path)
      .filter { $0.hasPrefix(".zshrc.fxmacroscope-backup.") }
    #expect(extras.count == 1, "the later copy is timestamped beside it: \(extras)")
  }

  @Test func theDefaultHomeExpandsInTheRemoteShell() throws {
    // The production script passes `$HOME`; it must expand, not stay a literal name.
    let scratch = try ScratchDir()
    let home = try scratch.dir("home")
    let out = try TestRun.capture(
      "/bin/sh", ["-c", RemoteCwdShim.installScript()], env: ["HOME": home.path])
    #expect(out.contains("installed"), "\(out)")
    #expect(
      try String(contentsOf: home.appendingPathComponent(".zshrc"), encoding: .utf8)
        .contains(RemoteCwdShim.marker))
  }
}
