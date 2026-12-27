import Foundation
import MicroProtocol
import MacsModel

/// A running `$`/`$$` line as `ProtocolPane` holds it: a `ShellEscape`, or a test's
/// stand-in.
package protocol ShellEscapeRun: AnyObject {
  func interrupt()
}

extension ShellEscape: ShellEscapeRun {}

/// What runs a `$`/`$$` line for MICA's `shell` gate (4 Nov): MACS runs it, so MICA
/// never runs the human's line itself, unsandboxed. It runs where MICA's own core-side
/// run did, in the human's zsh with `~/.zshrc` loaded (`-i`) and job control off (`+m`),
/// the line as one argument so zsh alone parses it.
///
/// The line runs in the `shell` gate's working directory and reports where its shell
/// finished, as fx-microtoolbox's run-shell does: an EXIT hook prints `pwd -P` and the
/// root's canonical path between two copies of a fresh marker, on stderr, leaving the
/// exit code alone; `ShellEscape` cuts the report out of the output, and
/// `finalDirectory(report:)` judges it.
package extension LaunchCommand {
  /// One `$` line's run: the command, what its stdin is, and the marker of its
  /// final-directory report (nil when it makes none).
  struct EscapeLaunch: Equatable {
    package var command: LaunchCommand
    package var input: ShellEscape.Input
    package var reportMarker: String?
  }

  /// The run for `line` beside the MICA session this command launched. Locally: zsh,
  /// with the session's environment, reading `/dev/null`. Over ssh: on the session's
  /// host, through `remoteShellEscapeInDirectoryScript`, with stdin held open for that
  /// script's watcher. `cwd` (the gate's, in `Workdir`'s form) is where it runs, under the
  /// microspace root (the session's directory, or its remote path), falling back to the
  /// root when that is no longer a directory.
  func shellEscape(
    _ line: String, in cwd: String, marker: String = LaunchCommand.freshReportMarker(),
    isDirectory: (String) -> Bool = LaunchCommand.isDirectory
  ) -> EscapeLaunch {
    guard let target = remoteTarget else {
      guard let root = currentDirectory?.path else {
        return EscapeLaunch(
          command: LaunchCommand(
            executable: "/bin/zsh", arguments: ["+m", "-ic", line], environment: environment,
            currentDirectory: currentDirectory),
          input: .none)
      }
      let start = Workdir.resolve(root: root, cwd)
      return EscapeLaunch(
        command: LaunchCommand(
          executable: "/bin/zsh",
          arguments: ["+m", "-ic", Self.reportingScript(marker: marker), "zsh", line, root],
          environment: environment,
          currentDirectory: URL(fileURLWithPath: isDirectory(start) ? start : root)),
        input: .none, reportMarker: marker)
    }
    let below = Workdir.normalise(cwd) ?? Workdir.root
    let script =
      "cd \(ShellQuote.quote(target.path)) && exec /bin/sh -c "
      + "\(ShellQuote.quote(Self.remoteShellEscapeInDirectoryScript)) sh \(ShellQuote.quote(line)) "
      + "\(ShellQuote.quote(below)) \(ShellQuote.quote(Self.reportingScript(marker: marker)))"
    return EscapeLaunch(
      command: LaunchCommand(
        executable: "/usr/bin/ssh",
        arguments: ["-T", "-o", "BatchMode=yes"] + Self.sshOptions
          + target.host.connectionOptions + ["--", target.host.destination, script],
        environment: environment, currentDirectory: nil, remoteTarget: target),
      input: .held, reportMarker: marker)
  }

  /// The zsh script a reporting run executes, with the line as `$1` and the microspace
  /// root as `$2`. `TRAPEXIT` prints `<marker><pwd -P>NUL<root, canonical><marker>` on
  /// stderr when the shell exits (a signal death or an `exec` prints nothing: not
  /// known); its own status is ignored, so the line's exit code stands. The line runs
  /// through `eval` with the arguments shifted away, so zsh alone parses it and `$1` is
  /// empty as at a prompt (a parse error reads `(eval):2:` rather than `zsh:1:`).
  static func reportingScript(marker: String) -> String {
    #"eval "TRAPEXIT() { print -rn -- \#(marker)\"\$(pwd -P)\"$'\\0'${(q)${2:A}}\#(marker) >&2; }"; "#
      + #"eval $'shift 2\n'"$1""#
  }

  /// A fresh marker per run, so a line's own output can't know it.
  static func freshReportMarker() -> String {
    "__macs_cwd_\(UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased())__"
  }

  static func isDirectory(_ path: String) -> Bool {
    var isDirectory: ObjCBool = false
    return FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory)
      && isDirectory.boolValue
  }

  /// Where a run's shell finished, from its report: `cwd` inside the microspace (in
  /// `Workdir`'s form), else `outside`, the absolute `pwd -P`. Both nil when there was no
  /// report or it doesn't parse. Judged against the root as the same shell canonicalised
  /// it, so `/var` and `/private/var` can't split them.
  static func finalDirectory(report: String?) -> (cwd: String?, outside: String?) {
    guard let parts = report?.split(separator: "\0", omittingEmptySubsequences: false),
      parts.count == 2, parts[0].hasPrefix("/"), parts[1].hasPrefix("/")
    else { return (nil, nil) }
    let dir = String(parts[0])
    if let cwd = Workdir.relative(root: String(parts[1]), dir: dir) { return (cwd, nil) }
    return (nil, dir)
  }

  /// The far end of a remote `$` line, in POSIX sh, one line (the remote login shell
  /// parses it first, whatever shell that is). From the microspace root it notes the
  /// root's canonical path, goes into the working directory (`$2`; staying at the root
  /// if that's gone), and runs the reporting zsh script (`$3`) with the line (`$1`) and
  /// the root, in a login zsh, as MICA's remote session started from one, reading
  /// `/dev/null`. A watcher reads the ssh channel (saved as fd 3: a background job's
  /// stdin would be `/dev/null`) until it closes, which is what an interrupt here does
  /// (or a dead connection); then it sends the line SIGINT, and SIGKILL two seconds
  /// later. A line that ends by itself stops the watcher, and its exit code is the
  /// run's. The watcher's own output goes nowhere, so it never holds the run's output
  /// open.
  static let remoteShellEscapeInDirectoryScript =
    #"exec 3<&0; r=$(pwd -P); cd -- "$2" 2>/dev/null; zsh +m -lic "$3" zsh "$1" "$r" </dev/null & c=$!; "#
    + watcher

  /// The watcher and the wait the remote script ends with.
  private static let watcher =
    #"{ while read -r _; do :; done <&3; kill -INT "$c" 2>/dev/null; "#
    + #"sleep 2; kill -KILL "$c" 2>/dev/null; } >/dev/null 2>&1 & w=$!; "#
    + #"wait "$c"; s=$?; kill "$w" 2>/dev/null; exit "$s""#
}
