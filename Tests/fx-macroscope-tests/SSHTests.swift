import Foundation
import MacsTestSupport
import Testing

@testable import fx_macroscope
import MacsModel

/// Stands in for ssh: runs the remote command (the argument after the destination) with the
/// local `/bin/sh`, exactly as the remote login shell would, so the listing script, its
/// quoting and the parser are exercised for real without an sshd.
struct LoopbackRunner: CommandRunner {
  var home: String

  func run(_ executable: String, _ arguments: [String]) async -> CommandResult {
    guard executable == "/usr/bin/ssh", let remote = arguments.last else {
      return CommandResult(status: 255, stdout: "", stderr: "not ssh")
    }
    return await ProcessRunner().run("/usr/bin/env", ["HOME=\(home)", "/bin/sh", "-c", remote])
  }
}

/// Replies with canned results and records what it was asked.
final class CannedRunner: CommandRunner, @unchecked Sendable {
  var replies: [CommandResult]
  private(set) var calls: [[String]] = []

  init(_ replies: [CommandResult]) { self.replies = replies }

  func run(_ executable: String, _ arguments: [String]) async -> CommandResult {
    calls.append(arguments)
    return replies.isEmpty
      ? CommandResult(status: 255, stdout: "", stderr: "") : replies.removeFirst()
  }
}

struct OutsideSSHTests {
  @Test func portBecomesAnOption() {
    #expect(SSHHost(name: "a", destination: "h").connectionOptions == [])
    #expect(SSHHost(name: "a", destination: "h", port: 2222).connectionOptions == ["-p", "2222"])
  }

  @Test func problemsAreReported() {
    #expect(SSHHost(name: "laptop", destination: "user@laptop.local").problem == nil)
    #expect(SSHHost(name: " ", destination: "h").problem != nil)
    #expect(SSHHost(name: "a", destination: "").problem != nil)
    #expect(SSHHost(name: "a", destination: "-oProxyCommand=evil").problem != nil)
    #expect(SSHHost(name: "a", destination: "two words").problem != nil)
    #expect(SSHHost(name: "a", destination: "h", port: 0).problem != nil)
    #expect(SSHHost(name: "a", destination: "h", port: 70000).problem != nil)
  }

  @Test func shellQuotingSurvivesAnything() async {
    let nasty = #"it's "$(rm -rf /)" `x` \ $HOME"#
    let result = await ProcessRunner().run(
      "/bin/sh", ["-c", "printf %s " + ShellQuote.quote(nasty)])
    #expect(result.stdout == nasty)
  }
}

@MainActor
struct HostStoreTests {
  @Test func savesEditsRemovesAndPersists() throws {
    let scratch = try ScratchDir()
    let file = scratch.url.appendingPathComponent("sub/hosts.toml")
    let store = HostStore(fileURL: file)
    #expect(store.hosts.isEmpty)
    var host = SSHHost(name: " laptop ", destination: "user@laptop.local ")
    #expect(store.save(host) == nil)
    #expect(store.hosts.first?.name == "laptop")
    #expect(store.hosts.first?.destination == "user@laptop.local")
    host.name = "home"
    host.port = 2222
    store.save(host)
    #expect(store.hosts.count == 1)

    let reloaded = HostStore(fileURL: file)
    #expect(reloaded.hosts == store.hosts)
    #expect(reloaded.host(host.id)?.port == 2222)

    reloaded.remove(host.id)
    #expect(HostStore(fileURL: file).hosts.isEmpty)
  }

  @Test func refusesAnInvalidHostAndSavesNothing() {
    let store = HostStore(fileURL: nil)
    #expect(store.save(SSHHost(name: "x", destination: "-x")) != nil)
    #expect(store.hosts.isEmpty)
  }

  @Test func aCorruptFileMeansNoHostsAndIsNeverOverwritten() throws {
    let scratch = try ScratchDir()
    let file = scratch.url.appendingPathComponent("hosts.toml")
    try Data("not toml".utf8).write(to: file)
    let store = HostStore(fileURL: file)
    #expect(store.hosts.isEmpty)
    #expect(store.loadProblem?.contains(file.path) == true)
    store.save(SSHHost(name: "a", destination: "h"))
    #expect(store.hosts.count == 1, "edits still work in memory")
    #expect(try String(contentsOf: file, encoding: .utf8) == "not toml", "the file is left alone")
  }

  @Test func anUnreadableFileIsGuardedLikeACorruptOne() throws {
    let scratch = try ScratchDir()
    let file = scratch.url.appendingPathComponent("hosts.toml")
    let bytes = Data([0x5B, 0x5B, 0xFF, 0xFE, 0x0A])  // not UTF-8
    try bytes.write(to: file)
    let store = HostStore(fileURL: file)
    #expect(store.hosts.isEmpty)
    #expect(store.loadProblem?.contains(file.path) == true)
    store.save(SSHHost(name: "a", destination: "h"))
    #expect(try Data(contentsOf: file) == bytes, "the file is left alone")
  }

  @Test func aFailedWriteIsReportedNotSwallowed() throws {
    let scratch = try ScratchDir()
    // A plain file where the directory should be: createDirectory fails.
    let blocker = scratch.url.appendingPathComponent("config")
    try Data("x".utf8).write(to: blocker)
    let store = HostStore(fileURL: blocker.appendingPathComponent("hosts.toml"))
    #expect(store.loadProblem == nil)
    store.save(SSHHost(name: "a", destination: "h"))
    #expect(store.hosts.count == 1, "the edit is kept in memory")
    #expect(store.saveProblem != nil)
  }

  @Test func theRetiredRustFlagIsDroppedOnTheNextSave() throws {
    let scratch = try ScratchDir()
    let file = scratch.url.appendingPathComponent("hosts.toml")
    try Data(
      """
      [[hosts]]
      id            = "613F5002-DEC8-4578-9F2F-E437B894DD56"
      name          = "air"
      destination   = "user@air.local"
      use-rust-mica = true
      """.utf8
    ).write(to: file)
    let store = HostStore(fileURL: file)
    let host = try #require(store.hosts.first, "a v1.13 file still loads")
    store.save(host)
    #expect(try !String(contentsOf: file, encoding: .utf8).contains("use-rust-mica"))
  }
}

struct HostsFileTests {
  @Test func rendersReadableTOMLAndReadsItBack() throws {
    let hosts = [
      SSHHost(
        id: UUID(uuidString: "613F5002-DEC8-4578-9F2F-E437B894DD56")!, name: "example-mac",
        destination: "user@example-mac.local"),
      SSHHost(name: #"odd "name" \ with ☃"#, destination: "box", port: 2222),
    ]
    let text = HostsFile.render(hosts)
    #expect(
      text.contains(
        """
        [[hosts]]
        id          = "613F5002-DEC8-4578-9F2F-E437B894DD56"
        name        = "example-mac"
        destination = "user@example-mac.local"
        """))
    #expect(text.contains("port        = 2222"))
    #expect(try HostsFile.parse(text).get() == hosts)
  }

  @Test func handEditsReadThroughCommentsAndDefaults() throws {
    let text = """
      # mine
      [[hosts]]
      id = "613F5002-DEC8-4578-9F2F-E437B894DD56"   # keep
      name = "air"
      destination = "user@air.local"
      note = "unknown keys are skipped"
      """
    let host = try #require(try HostsFile.parse(text).get().first)
    #expect(host.name == "air")
    #expect(host.port == nil)
    #expect(try HostsFile.parse("").get().isEmpty)
    #expect(try HostsFile.parse(HostsFile.header).get().isEmpty)
  }

  @Test func problemsNameTheLine() {
    let base = #"[[hosts]]\#nid = "613F5002-DEC8-4578-9F2F-E437B894DD56"\#nname = "a"\#n"#
    let cases: [(String, Int, String)] = [
      ("name = \"a\"\n", 1, "expected [[hosts]]"),
      (base + "destination = \"h\"\nuse-rust-mica = yes\n", 5, "can't read"),
      (base + "destination = \"h\"\nport = \"22\"\n", 1, "port must be a number"),
      (base, 1, "destination"),
      ("[[hosts]]\nid = \"nope\"\nname = \"a\"\ndestination = \"h\"\n", 1, "UUID"),
      (base + "destination = \"unterminated\n", 4, "can't read"),
      (base + "just words\n", 4, "key = value"),
    ]
    for (text, line, reason) in cases {
      guard case .failure(let error) = HostsFile.parse(text) else {
        Issue.record("accepted: \(text)")
        continue
      }
      #expect(error.line == line, "\(text)")
      #expect(error.description.contains(reason), "\(error)")
    }
  }

  @Test func quotingEscapesControlCharacters() throws {
    let nasty = "tab\there\nnew \u{1} bell \u{7F}"
    let quoted = HostsFile.quote(nasty)
    #expect(!quoted.contains("\n") && !quoted.contains("\t"))
    #expect(HostsFile.unquote(quoted)?.0 == nasty)
    #expect(HostsFile.unquote(#""bad \q""#) == nil)
  }
}

struct RemoteMicroSpaceTests {
  let host = SSHHost(name: "home laptop", destination: "user@laptop.local")

  @Test func identityNameAndTitle() {
    let ws = MicroSpace(host: host, path: "/Users/me//Dev/./proj/")
    #expect(ws.name == "proj")
    #expect(ws.title == "proj [home laptop]")
    #expect(ws.displayPath == "user@laptop.local:/Users/me/Dev/proj")
    #expect(ws.url == nil)
    #expect(ws.host == host)
    #expect(ws.id == MicroSpace(host: host, path: "/Users/me/Dev/proj").id)
    #expect(ws.id != MicroSpace(url: URL(fileURLWithPath: "/Users/me/Dev/proj")).id)
    let other = SSHHost(name: "other", destination: "x")
    #expect(ws.id != MicroSpace(host: other, path: "/Users/me/Dev/proj").id)
  }

  @Test func localMicroSpacesKeepTheirPathAsID() {
    let ws = MicroSpace(url: URL(fileURLWithPath: "/tmp/ws-a"))
    #expect(ws.title == ws.name)
    #expect(ws.host == nil)
    #expect(ws.displayPath == ws.url?.path)
  }

  @Test func remoteMicroAgentCommand() {
    let cmd = LaunchCommand.remote(
      .microAgent, on: SSHHost(name: "h", destination: "user@h", port: 2222),
      in: "/Users/me/it's here",
      inheriting: ["HOME": "/Users/me", "SSH_AUTH_SOCK": "/s"])
    #expect(cmd.executable == "/usr/bin/ssh")
    #expect(
      cmd.arguments == [
        "-T", "-o", "BatchMode=yes", "-o", "ServerAliveInterval=30", "-o",
        "ServerAliveCountMax=4", "-p", "2222", "--", "user@h",
        #"cd '/Users/me/it'\''s here' && exec "$SHELL" -l -i -c 'exec fx-microharness "$1"' sh '-'"#,
      ])
    #expect(cmd.environment["SSH_AUTH_SOCK"] == "/s")
    #expect(cmd.currentDirectory == nil, "a remote launch has no local directory")
  }

  @Test func noLaunchSetsTheOldClientHostVariable() {
    // FX_MACS_CLIENT_HOST had no reader and went with the own-variables design
    // (fx-agents-arch, 29 Nov): no launch, local or remote, sets it any more.
    let launches = [
      LaunchCommand.session(.microAgent, in: MicroSpace(host: host, path: "/srv/x")),
      LaunchCommand.session(.microAgent, in: MicroSpace(url: URL(fileURLWithPath: "/tmp/ws-a"))),
    ]
    for launch in launches {
      #expect(launch.environment["FX_MACS_CLIENT_HOST"] == nil)
      #expect(launch.arguments.allSatisfy { !$0.contains("FX_MACS_CLIENT_HOST") })
    }
  }

  @Test func localSessionsAreUnchanged() {
    let url = URL(fileURLWithPath: "/tmp/ws-a")
    let env = ["HOME": "/h"]
    #expect(
      LaunchCommand.session(.microAgent, in: MicroSpace(url: url), inheriting: env)
        == .microAgent(in: MicroSpace(url: url).url!, inheriting: env))
  }

  /// An agent session with a saved subdirectory launches MICA at the root with `--cwd`
  /// (MICA freezes its launch directory as the root; fx-microharness 1.70.0), the
  /// directory as zsh's `$2`, never in the script text; a vanished one, or none, starts
  /// at the root without it. Remote: the script's cd, as before.
  @Test func anAgentSessionResumesItsSubdirectoryLikeAShell() throws {
    let scratch = try ScratchDir()
    let root = try scratch.dir("ws")
    let deep = try scratch.dir("ws/deep/er")
    let env = ["HOME": "/h"]
    let ms = MicroSpace(url: URL(fileURLWithPath: root.path))
    let sub = LaunchCommand.session(
      .microAgent, in: ms, resume: .init(conversation: "dev", directory: deep.path), inheriting: env)
    #expect(sub.currentDirectory?.path == ms.url!.path, "launched at the root")
    #expect(
      sub.arguments
        == ["-l", "-i", "-c", #"exec fx-microharness --cwd "$2" "$1""#, "zsh", "dev", "deep/er"])
    #expect(sub == .microAgent(in: ms.url!, cwd: "deep/er", conversation: "dev", inheriting: env))
    let fresh = LaunchCommand.session(
      .microAgent, in: ms, resume: .init(directory: deep.path), inheriting: env)
    #expect(
      fresh.arguments
        == ["-l", "-i", "-c", #"exec fx-microharness --cwd "$2" "$1""#, "zsh", "-", "deep/er"],
      "a new session in a subdirectory")
    let gone = LaunchCommand.session(
      .microAgent, in: ms, resume: .init(directory: root.path + "/vanished"), inheriting: env)
    #expect(gone.currentDirectory?.path == ms.url!.path, "a vanished directory falls back")
    #expect(!gone.arguments.contains { $0.contains("--cwd") })
    let atRootDir = LaunchCommand.session(
      .microAgent, in: ms, resume: .init(directory: root.path), inheriting: env)
    #expect(!atRootDir.arguments.contains { $0.contains("--cwd") }, "the root itself needs none")
    let atRoot = LaunchCommand.session(.microAgent, in: ms, inheriting: env)
    #expect(atRoot.currentDirectory?.path == ms.url!.path, "no saved directory: the root")
    #expect(atRoot.arguments == ["-l", "-i", "-c", #"exec fx-microharness "$1""#, "zsh", "-"])
    let remoteSub = LaunchCommand.session(
      .microAgent, in: MicroSpace(host: host, path: "/srv/x"),
      resume: .init(directory: "/srv/x/deep"))
    #expect(
      remoteSub.arguments.last ==
        #"cd '/srv/x/deep' && exec "$SHELL" -l -i -c 'exec fx-microharness "$1"' sh '-'"#
    )
  }

  /// The remote script runs in the remote shell; check it does what the quoting promises
  /// by running it locally: the `cd` lands in the odd directory, and the conversation
  /// arrives intact as MICA's argument.
  @Test func remoteScriptRunsVerbatimInAShell() async throws {
    let scratch = try ScratchDir()
    let dir = try scratch.dir("it's a $dir")
    let bin = try scratch.dir("bin")
    // A scratch HOME too: the script's inner shell is a LOGIN shell, and with the real
    // HOME it reads the real ~/.profile, which rebuilds PATH and loses the fake binary —
    // on the human's Mac it could even exec the real installed MICA. A HOME with no profile
    // files keeps the run hermetic (CI's sterile runner is why it only failed locally).
    let home = try scratch.dir("home")
    let fake = bin.appendingPathComponent("fx-microharness")
    try Data("#!/bin/sh\nprintf '%s|%s' \"$PWD\" \"$1\"\n".utf8).write(to: fake)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: fake.path)
    let cmd = LaunchCommand.remote(
      .microAgent, on: host, in: dir.path, conversation: "a b; $(echo pwned)")
    let script = try #require(cmd.arguments.last)
    let result = await ProcessRunner().run(
      "/usr/bin/env",
      [
        "HOME=\(home.path)", "SHELL=/bin/sh", "PATH=\(bin.path):/usr/bin:/bin", "ENV=/dev/null",
        "/bin/sh", "-c", script,
      ])
    let physical = dir.resolvingSymlinksInPath().path
    #expect(result.stdout.hasSuffix("|a b; $(echo pwned)"))
    #expect(result.stdout.contains(physical) || result.stdout.contains(dir.path))
  }
}

struct RemoteListingParseTests {
  @Test func parsesAListingAfterDotfileNoise() {
    let out = """
      Welcome to the machine
      \(RemoteDirectory.sentinel)
      /home/me
      M0
      D zeta
      W proj
      D .config
      D Alpha
      junk
      """
    let result = RemoteDirectory.parse(status: 0, stdout: out, stderr: "", requested: "~")
    guard case .success(let listing) = result else {
      Issue.record("expected success, got \(result)")
      return
    }
    #expect(listing.path == "/home/me")
    #expect(!listing.isMicroSpace)
    #expect(listing.entries.map(\.name) == [".config", "Alpha", "proj", "zeta"])
    #expect(listing.entries.first { $0.name == "proj" }?.isMicroSpace == true)
    #expect(listing.parent == "/home")
    #expect(listing.child(listing.entries[2]) == "/home/me/proj")
  }

  @Test func rootHasNoParent() {
    let out = "\(RemoteDirectory.sentinel)\n/\nM0\n"
    guard
      case .success(let listing) = RemoteDirectory.parse(
        status: 0, stdout: out, stderr: "", requested: "/")
    else {
      Issue.record("expected success")
      return
    }
    #expect(listing.parent == nil)
    #expect(listing.entries.isEmpty)
  }

  @Test func failures() {
    #expect(
      RemoteDirectory.parse(status: 3, stdout: "NODIR\n", stderr: "", requested: "/nope")
        == .failure(.noSuchDirectory("/nope")))
    #expect(
      RemoteDirectory.parse(
        status: 255, stdout: "", stderr: "Permission denied (publickey).\n", requested: "~")
        == .failure(.connection("Permission denied (publickey).")))
    #expect(
      RemoteDirectory.parse(status: 0, stdout: "hello\n", stderr: "", requested: "~")
        == .failure(.unreadableReply))
    #expect(
      RemoteDirectory.parse(status: 1, stdout: "", stderr: "", requested: "~")
        == .failure(.unreadableReply))
  }

  @Test func sshArgumentsUseBatchModeAndPort() {
    let args = RemoteDirectory.arguments(
      for: SSHHost(name: "h", destination: "user@h", port: 2200), path: "/x")
    #expect(args.prefix(4) == ["-o", "BatchMode=yes", "-o", "ConnectTimeout=10"])
    #expect(args.contains("2200"))
    let dashDash = args.firstIndex(of: "--")
    #expect(dashDash.map { args[$0 + 1] } == "user@h")
    #expect(args.last?.hasPrefix("sh -c '") == true)
  }
}

/// The listing script run for real, through the local shell.
struct RemoteListingScriptTests {
  let host = SSHHost(name: "h", destination: "h")

  @Test func listsDirectoriesMarksMicroSpacesAndSkipsFiles() async throws {
    let scratch = try ScratchDir()
    try scratch.dir("home/proj/.microspace")
    try scratch.dir("home/plain")
    try scratch.dir("home/.hidden")
    try scratch.dir("home/it's odd")
    try Data().write(to: scratch.url.appendingPathComponent("home/file.txt"))
    // Foundation's resolvingSymlinksInPath keeps `/var` rather than `/private/var`; `pwd -P`
    // on the remote side reports the physical path, so compare against realpath.
    let home = try #require(
      realpath(scratch.url.appendingPathComponent("home").path, nil).map { resolved in
        // Named, not `$0`: Swift 6.3's #require expansion rejects `$0` inside `defer`.
        defer { free(resolved) }
        return String(cString: resolved)
      })
    let runner = LoopbackRunner(home: home)

    let listing = try await runner.list("~", on: host).get()
    #expect(listing.path == home)
    #expect(!listing.isMicroSpace)
    #expect(listing.entries.map(\.name) == [".hidden", "it's odd", "plain", "proj"])
    #expect(listing.entries.filter(\.isMicroSpace).map(\.name) == ["proj"])

    let inside = try await runner.list("~/proj", on: host).get()
    #expect(inside.isMicroSpace)
    #expect(inside.path == home + "/proj")

    let odd = try await runner.list(home + "/it's odd", on: host).get()
    #expect(odd.path == home + "/it's odd")
  }

  @Test func theMicrospaceMarkerMarksListsToo() async throws {
    let scratch = try ScratchDir()
    try scratch.dir("home/proj/.microspace")
    try scratch.dir("home/legacy/.fx-micro-agent")
    try scratch.dir("home/plain")
    let home = try #require(
      realpath(scratch.url.appendingPathComponent("home").path, nil).map { resolved in
        defer { free(resolved) }
        return String(cString: resolved)
      })
    let runner = LoopbackRunner(home: home)

    let listing = try await runner.list("~", on: host).get()
    #expect(!listing.isMicroSpace)  // home itself carries no marker; its children do
    #expect(listing.entries.filter(\.isMicroSpace).map(\.name) == ["proj"])

    let inside = try await runner.list("~/proj", on: host).get()
    #expect(inside.isMicroSpace)
  }

  @Test func missingDirectoryIsReported() async throws {
    let scratch = try ScratchDir()
    let runner = LoopbackRunner(home: scratch.url.path)
    let result = await runner.list("/definitely/not/here", on: host)
    #expect(result == .failure(.noSuchDirectory("/definitely/not/here")))
  }
}

@MainActor
struct RemoteAppModelTests {
  let factory = FakeSessionPaneFactory()
  let host = SSHHost(name: "laptop", destination: "user@laptop")

  @Test func openingARemoteMicroSpaceStartsMICAOverSSH() throws {
    let model = AppModel(factory: factory, validate: { .success($0) })
    model.openRemoteMicroSpace(on: host, at: "/Users/me/proj")
    let ws = try #require(model.store.microspaces.first)
    #expect(ws.title == "proj [laptop]")
    let started = try #require(factory.made.first?.started.first)
    #expect(started.executable == "/usr/bin/ssh")
    #expect(started.arguments.contains("user@laptop"))

    model.openRemoteMicroSpace(on: host, at: "/Users/me/proj/")
    #expect(model.store.microspaces.count == 1)
    #expect(model.store.sessions(in: ws.id).count == 1)
  }

  @Test func aMicroSpaceOpenInAnotherWindowIsRaisedNotDuplicated() {
    let manager = WindowManager(notifier: nil, factory: factory, hosts: HostStore(fileURL: nil))
    manager.validate = { .success($0) }
    let first = manager.makeModel()
    let second = manager.makeModel()
    manager.register(model: first, window: nil)
    manager.register(model: second, window: nil)
    first.openRemoteMicroSpace(on: host, at: "/p")
    first.openMicroSpace(at: URL(fileURLWithPath: "/tmp/ws-a"))
    second.openRemoteMicroSpace(on: host, at: "/p")
    second.openMicroSpace(at: URL(fileURLWithPath: "/tmp/ws-a"))
    #expect(second.store.microspaces.isEmpty)
    #expect(first.store.microspaces.count == 2)
  }
}
