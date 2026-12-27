import Foundation
import MicroProtocol


/// What to run inside a pane. Plain data, so it is unit-testable and independent of the
/// terminal library.
package struct LaunchCommand: Equatable, Sendable {
  package init(
    executable: String,
    arguments: [String],
    environment: [String: String],
    currentDirectory: URL? = nil,
    remoteTarget: RemoteTarget? = nil
  ) {
    self.executable = executable
    self.arguments = arguments
    self.environment = environment
    self.currentDirectory = currentDirectory
    self.remoteTarget = remoteTarget
  }

  package var executable: String
  package var arguments: [String]
  package var environment: [String: String]
  /// Where the process runs. Nil over ssh: the process has no local directory, and
  /// consumers (a transcript's file links, image paste) must not read one.
  package var currentDirectory: URL?
  /// Where a REMOTE session lives: the registered host and the microspace path. Nil
  /// for a local session. The scp bridge pastes into `path/tmp/pasted` over the
  /// host's SSH config; the session itself never needs it (the remote path rides
  /// the launch script alone). Default nil, so local launches pass none.
  package var remoteTarget: RemoteTarget? = nil

  /// The remote identity a paste bridge needs, carried on the launch command so it
  /// reaches the pane by the same road as everything else.
  package struct RemoteTarget: Equatable, Sendable {
    package init(host: SSHHost, path: String) {
      self.host = host
      self.path = path
    }

    package var host: SSHHost
    package var path: String
  }

  /// MICA's argument for a brand-new conversation.
  package static let newConversation = "-"

  /// What MICA is given to resume a saved conversation: its stamp alone. A rename appends
  /// `-slug` to the directory name, so a saved full name goes stale, and the stamp never
  /// does. Nil (a new conversation), and a name that isn't stamp-shaped, pass through.
  package static func resumeArgument(_ conversation: String?) -> String {
    guard let conversation else { return newConversation }
    guard ConversationIndex.isStampName(conversation) else { return conversation }
    return Conversation.stamp(of: conversation)
  }

  /// MICA's command: its absolute path in last known good's `bin` (`InstallFolder`), else
  /// found on the login shell's `PATH`. There is one MICA, the Rust build,
  /// since v1.14.1 retired the Python/Rust switch (its `-r` suffix is gone too).
  package static var microAgentCommand: String { InstallFolder.shellWord("fx-microharness") }

  /// MICA's bare name, for a remote host: this Mac's install folder means nothing there, so a
  /// remote start always uses the remote login shell's `PATH`.
  package static let bareMicroAgentCommand = "fx-microharness"

  /// MICA's command line before the conversation argument — the whole invocation since
  /// MICA 1.46.0 made the protocol the core's only mode: every `fx-microharness` process
  /// speaks the JSONL protocol (v1) on stdin and stdout from the first byte.
  package static var micaInvocation: String { microAgentCommand }

  /// What a session restores into from a saved macrospace. Both fields nil (the
  /// default) means a brand-new session. A saved `conversation` resumes that MICA
  /// conversation; a saved `directory` starts the agent there instead of the microspace
  /// root — falling back to the microspace when the directory no longer exists.
  package struct Resume: Equatable, Sendable {
    package var conversation: String?
    package var directory: String?
    package static let fresh = Resume()

    package init(conversation: String? = nil, directory: String? = nil) {
      self.conversation = conversation
      self.directory = directory
    }

    /// What `session` resumes into: its saved conversation and directory.
    package init(_ session: Session) {
      self.init(conversation: session.savedConversation, directory: session.savedDirectory)
    }
  }

  /// `fx-microharness <conversation>` in `directory`, through an interactive login zsh so
  /// `PATH` and other exports
  /// match the human's terminal. `exec` makes MICA the pane's process, so the pane exits when
  /// MICA does. The conversation goes in as zsh's `$1`, never into the script text: it may
  /// one day come from a terminal title, which any program can set.
  /// The invocation is bare — the protocol core has no flags (MICA 1.46.0) — and the
  /// shell stays interactive, so MICA is found exactly as a terminal session finds it —
  /// any stray `.zshrc` output on stdout is shown as plain text, never mistaken for
  /// protocol.
  ///
  /// `directory` is the microspace root: MICA freezes its launch directory as the root
  /// (MICA 1.69.0). A session in a subdirectory starts there by `cwd` (relative to the
  /// root), passed as `--cwd` (fx-microharness 1.70.0), as zsh's `$2`; it overrides a
  /// resumed conversation's saved directory.
  package static func microAgent(
    in directory: URL, cwd: String? = nil, conversation: String = newConversation,
    inheriting parent: [String: String] = ProcessInfo.processInfo.environment
  ) -> LaunchCommand {
    let invocation = micaInvocation
    let cwd = cwd.flatMap { $0.isEmpty || $0 == "." ? nil : $0 }
    return LaunchCommand(
      executable: "/bin/zsh",
      arguments: cwd.map {
        ["-l", "-i", "-c", #"exec \#(invocation) --cwd "$2" "$1""#, "zsh", conversation, $0]
      } ?? ["-l", "-i", "-c", #"exec \#(invocation) "$1""#, "zsh", conversation],
      environment: terminalEnvironment(inheriting: parent),
      currentDirectory: directory)
  }

  /// MICA's flag for a plain folder (fx-microharness 1.71.0): open it as an anonymous
  /// microspace, its state in MICA's state dir and nothing written in the folder.
  package static let anonymousFlag = "--anonymous"

  /// This `microAgent` launch run anonymously: `--anonymous` straight after MICA's
  /// command. Anything else comes back as it was.
  package func anonymous() -> LaunchCommand {
    let exec = "exec \(Self.micaInvocation)"
    guard arguments.count > 3, arguments[3].hasPrefix(exec + " ") || arguments[3] == exec,
      !arguments[3].hasPrefix("\(exec) \(Self.anonymousFlag)")
    else { return self }
    var command = self
    command.arguments[3] = "\(exec) \(Self.anonymousFlag)" + arguments[3].dropFirst(exec.count)
    return command
  }

  /// fx-macromail's command, found on the login shell's `PATH` exactly as MICA's is.
  package static var macromailCommand: String { InstallFolder.shellWord("fx-macromail") }

  /// The window's mail mover: `fx-macromail run -r <root>` in `root`, through an
  /// interactive login zsh as `microAgent` runs MICA (the same `PATH`, `exec` so the
  /// mover is the process, the root as zsh's `$1` and never in the script text). It
  /// speaks fx-macromail's JSONL protocol on stdin and stdout.
  package static func macromail(
    root: URL, inheriting parent: [String: String] = ProcessInfo.processInfo.environment
  ) -> LaunchCommand {
    LaunchCommand(
      executable: "/bin/zsh",
      arguments: ["-l", "-i", "-c", #"exec \#(macromailCommand) run -r "$1""#, "zsh", root.path],
      environment: terminalEnvironment(inheriting: parent),
      currentDirectory: root)
  }

  /// fx-macroharness's command, found on the login shell's `PATH` exactly as MICA's is.
  package static var macroHarnessCommand: String { InstallFolder.shellWord("fx-macroharness") }

  /// The window's macro harness: `fx-macroharness --root <root>` in `root`, through an
  /// interactive login zsh as `microAgent` runs MICA (the same `PATH`, which the harness
  /// passes on to the MICAs it starts; `exec` so the harness is the process, and its
  /// children are the MICAs; the root as zsh's `$1`, never in the script text). It
  /// speaks the macro harness protocol on stdin and stdout. `resumeOnce` (Option held as
  /// the window opened) adds `--resume <value>` (`ResumeSetting.onceOption`, the value as
  /// zsh's `$2`), so it holds what it would resume until the human says go, this once,
  /// whatever the files say.
  package static func macroHarness(
    root: URL, resumeOnce: ResumeSetting? = nil,
    inheriting parent: [String: String] = ProcessInfo.processInfo.environment
  ) -> LaunchCommand {
    var script = #"exec \#(macroHarnessCommand) --root "$1""#
    var values = [root.path]
    if let resumeOnce {
      script += #" \#(ResumeSetting.onceOption) "$2""#
      values.append(resumeOnce.rawValue)
    }
    return LaunchCommand(
      executable: "/bin/zsh",
      arguments: ["-l", "-i", "-c", script, "zsh"] + values,
      environment: terminalEnvironment(inheriting: parent),
      currentDirectory: root)
  }

  /// The "(no macrospace)" window's harness: `fx-macroharness --anonymous` with a
  /// `--folder` for each of `folders` (fx-macroharness 0.14.0), through a login zsh as
  /// `macroHarness`; the folders are zsh's positional arguments, never in the script
  /// text. It starts in the home folder: it has no root.
  package static func anonymousMacroHarness(
    folders: [URL], inheriting parent: [String: String] = ProcessInfo.processInfo.environment
  ) -> LaunchCommand {
    LaunchCommand(
      executable: "/bin/zsh",
      arguments: ["-l", "-i", "-c", #"exec \#(macroHarnessCommand) --anonymous "$@""#, "zsh"]
        + folders.flatMap { ["--folder", $0.path] },
      environment: terminalEnvironment(inheriting: parent),
      currentDirectory: FileManager.default.homeDirectoryForCurrentUser)
  }

  /// What a session of `kind` runs in `microspace`: locally, or over SSH on its host.
  /// `resume` carries what a macrospace restore wants to continue (see `Resume`); a
  /// fresh session passes the default. A MICA session runs the protocol (no TTY).
  package static func session(
    _ kind: Session.Kind, in microspace: MicroSpace,
    resume: Resume = .fresh,
    inheriting parent: [String: String] = ProcessInfo.processInfo.environment
  ) -> LaunchCommand {
    return switch (microspace.location, kind) {
    case (.local(let url), .microAgent):
      microAgent(
        resuming: resume.directory, into: url,
        conversation: resumeArgument(resume.conversation), inheriting: parent)
    case (.remote(let host, let path), .microAgent):
      remote(
        .microAgent, on: host,
        in: resume.directory ?? path,
        conversation: resumeArgument(resume.conversation), inheriting: parent)
    }
  }

  /// A local MICA session (new, restarted or restored): launched at the microspace root,
  /// and into its saved directory (a subdirectory the picker chose, v1.23.0) by `--cwd`
  /// when it still exists inside the root; else the root itself.
  private static func microAgent(
    resuming directory: String?, into root: URL, conversation: String,
    inheriting parent: [String: String]
  ) -> LaunchCommand {
    let cwd = directory.flatMap { path -> String? in
      var isDirectory: ObjCBool = false
      guard FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory),
        isDirectory.boolValue
      else { return nil }
      // Both resolved, so a symlinked path matches its target.
      return Workdir.relative(
        root: root.standardizedFileURL.resolvingSymlinksInPath().path,
        dir: URL(fileURLWithPath: path).standardizedFileURL.resolvingSymlinksInPath().path)
    }
    return microAgent(
      in: root, cwd: cwd, conversation: conversation, inheriting: parent)
  }

  /// `ssh` to the host, then, in the remote user's login shell, `cd` into the
  /// microspace and start the session through an interactive login shell, so the remote
  /// `PATH` (where MICA lives) matches a terminal there. MICA sessions are protocol
  /// transcripts (v1.23.0): `-T` — the pipes carry the protocol and no TTY may sit
  /// between them — and `BatchMode=yes`, because no pane can answer ssh's own prompts
  /// (an unknown host key or a passphrase fails at once; ssh's stderr says why, in the
  /// transcript). Every remote value is
  /// single-quoted, because the remote shell parses the command line. No variable of the
  /// app's rides along: the `FX_MACS_CLIENT_HOST` it once set had no reader, and went
  /// with fx-agents-arch's `docs/2026-11-29-own-environment-variables-design.md`.
  package static func remote(
    _ kind: Session.Kind, on host: SSHHost,
    in path: String, conversation: String = newConversation,
    inheriting parent: [String: String] = ProcessInfo.processInfo.environment
  ) -> LaunchCommand {
    let start =
      switch kind {
      case .microAgent:
        #"exec "$SHELL" -l -i -c 'exec \#(bareMicroAgentCommand) "$1"' sh "#
          + ShellQuote.quote(conversation)
      }
    let script = "cd \(ShellQuote.quote(path)) && \(start)"
    return LaunchCommand(
      executable: "/usr/bin/ssh",
      arguments: ["-T", "-o", "BatchMode=yes"] + sshOptions
        + host.connectionOptions + ["--", host.destination, script],
      environment: terminalEnvironment(inheriting: parent),
      // The process runs over ssh; it has no local directory. The dummy HOME here was
      // read as the session's `baseURL` — a remote paste then saved the image onto
      // this Mac, where the SSH'd agent could never read it (v1.22.8's silent loss).
      // The remote path lives in the launch script alone.
      currentDirectory: nil,
      // The paste bridge's destination: the registered host and the microspace path.
      remoteTarget: LaunchCommand.RemoteTarget(host: host, path: path))
  }

  /// Keepalives, so a dead network ends the session instead of freezing it.
  package static let sshOptions = ["-o", "ServerAliveInterval=30", "-o", "ServerAliveCountMax=4"]

  /// Variables passed through from the app's environment when set. `SSH_AUTH_SOCK` reaches GUI
  /// apps from launchd, not from dotfiles, so the login shell can't rebuild it.
  package static let inheritedKeys = [
    "HOME", "USER", "LOGNAME", "PATH", "SHELL", "TMPDIR", "SSH_AUTH_SOCK", "LANG",
  ]

  /// A minimal, terminal-appropriate environment. The login shell rebuilds `PATH` from
  /// The human's dotfiles; the inherited `PATH` is only a fallback. Locale comes from the app
  /// (`LANG` and any `LC_*`); apps launched from Finder have neither, so `LANG` falls back
  /// to the system locale.
  package static func terminalEnvironment(
    inheriting parent: [String: String], fallbackLocale: String = systemLocale()
  ) -> [String: String] {
    var env = ["TERM": "xterm-256color", "COLORTERM": "truecolor", "LANG": fallbackLocale]
    for (key, value) in parent where inheritedKeys.contains(key) || key.hasPrefix("LC_") {
      env[key] = value
    }
    return env
  }

  /// The macOS locale as a POSIX `LANG` value (`en_AU` becomes `en_AU.UTF-8`), or
  /// `en_US.UTF-8` when the identifier isn't a plain language_REGION pair or the system has
  /// no such locale.
  package static func systemLocale(
    identifier: String = Locale.current.identifier,
    exists: (String) -> Bool = { FileManager.default.fileExists(atPath: "/usr/share/locale/\($0)") }
  ) -> String {
    let base = identifier.split(separator: "@").first.map(String.init) ?? ""
    let candidate = "\(base).UTF-8"
    let isPair = base.wholeMatch(of: /[a-z]{2,3}_[A-Z]{2}/) != nil
    return isPair && exists(candidate) ? candidate : "en_US.UTF-8"
  }

  /// `KEY=value` pairs, sorted for determinism.
  package var environmentList: [String] {
    environment.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }
  }
}
