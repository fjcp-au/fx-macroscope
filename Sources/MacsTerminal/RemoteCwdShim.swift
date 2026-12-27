import Foundation
import MacsModel

/// Installs MACS's OSC 7 zsh hook on a remote host over SSH, so remote shells report
/// their working directory the same way local ones do (v1.5.0's ZDOTDIR shim, but
/// sourced from the remote `~/.zshrc` instead of injected via the environment — MACS
/// owns the local launch environment, never the remote one). Remote shells then save
/// and restore their directory through macrospaces like local shells.
///
/// The hook appends a guarded, self-describing block to the remote `~/.zshrc`, backing
/// the file up first. The block is versioned: the current version installs once (a
/// re-run is a no-op), and a host carrying an older block has it swapped for the
/// current one — v1 had no `preexec` line, so remote shells never read as Working
/// (review ISSUE-011). The installer never edits anything else and never touches
/// `.zprofile`/`.zshenv`.
package enum RemoteCwdShim {
  /// Marks MACS's block inside the remote `.zshrc`, any version.
  package static let marker = "fxmacroscope-cwd-hook"
  /// The current block's version tag; present means up to date. v3: the path is fully
  /// percent-encoded (v2 encoded spaces only).
  static let version = "v3"
  /// The last line of the current block, so a later version can cut it out exactly.
  package static let endMarker = "# \(marker) end"
  /// The v1 block's last line (it had no end marker).
  static let v1LastLine = "add-zsh-hook precmd fxmacroscope-report-cwd"

  /// The block appended to the remote `~/.zshrc`: emit OSC 7 per prompt and OSC 133;B
  /// per command, exactly as the local shim does (`file://host/path`, percent-encoded by
  /// the same function; zsh's own `$HOST` names the machine), then stop — nothing of the
  /// user's is sourced or overridden.
  package static func zshrcBlock() -> String {
    """
    # \(marker) \(version): written by FXMacroscope so the app can follow the shell's
    # working directory (OSC 7, like iTerm2's shell integration) and see commands start
    # (OSC 133;B). Remove this block, down to its end line, to stop.
    autoload -Uz add-zsh-hook
    \(OSC7.zshFunction(named: "fxmacroscope-report-cwd"))
    fxmacroscope-report-cmd-start() { printf '\\e]133;B\\e\\\\'; }
    add-zsh-hook precmd fxmacroscope-report-cwd
    add-zsh-hook preexec fxmacroscope-report-cmd-start
    \(endMarker)
    """
  }

  /// The remote one-shot: no-op when current, else back up, cut any older block out,
  /// append the current one, and say which happened. A block runs from its marker line
  /// to its end line (v2 on: the marker line carries a version) or, in a file holding
  /// only v1's unversioned block, to v1's last hook line — chosen per file, since v2+
  /// blocks contain that hook line too (a fixed "either" range stopped there and left
  /// the block's tail behind).
  ///
  /// Two guards (review 2026-10-20 ISSUE-009). The cut runs only when every marker line
  /// has its own end line after it: an edited or missing end line would otherwise run
  /// the cut to the end of the file and delete the user's config, so the install
  /// refuses instead (`unsafe-to-upgrade`). And the backup is the FIRST install's copy,
  /// never overwritten; each later change saves a timestamped one beside it, so the
  /// pristine `.zshrc` always survives.
  package static func installScript(home: String = "$HOME") -> String {
    // `home` is unquoted on purpose: the default `$HOME` must expand remotely. Only the
    // test passes a literal path (a scratch directory with no shell metacharacters).
    let zshrc = "\"\(home)/.zshrc\""
    let backup = "\"\(home)/.zshrc.fxmacroscope-backup\""
    let staging = "\"\(home)/.zshrc.fxmacroscope-tmp\""
    let current = ShellQuote.quote("# \(marker) \(version)")
    let any = ShellQuote.quote(marker)
    let starts = ShellQuote.quote("^# \(marker)")
    let balanced = ShellQuote.quote(balancedBlocksAwk)
    let cut = ShellQuote.quote(cutBlocksAwk)
    return [
      "if grep -qF \(current) \(zshrc) 2>/dev/null; then",
      "  echo already-installed",
      "else",
      "  if [ -f \(zshrc) ]; then",
      "    if [ -e \(backup) ]; then",
      "      cp \(zshrc) \(backup)\".$(date +%Y%m%d%H%M%S)\" || exit 1",
      "    else",
      "      cp \(zshrc) \(backup) || exit 1",
      "    fi",
      "  fi",
      "  if grep -qF \(any) \(zshrc) 2>/dev/null; then",
      "    if grep -q \(ShellQuote.quote("^# \(marker) v")) \(zshrc); then",
      "      end=\(ShellQuote.quote("^\(endMarker)$"))",
      "    else",
      "      end=\(ShellQuote.quote("^\(v1LastLine)$"))",
      "    fi",
      "    if ! awk -v start=\(starts) -v end=\"$end\" \(balanced) \(zshrc); then",
      "      echo unsafe-to-upgrade",
      "      exit 1",
      "    fi",
      "    awk -v start=\(starts) -v end=\"$end\" \(cut) \(zshrc) > \(staging) && mv \(staging) \(zshrc) || exit 1",
      "    result=upgraded",
      "  else",
      "    result=installed",
      "  fi",
      "  cat >> \(zshrc) <<'FXMACROSCOPE_EOF'",
      zshrcBlock(),
      "FXMACROSCOPE_EOF",
      "  echo $result",
    ].joined(separator: "\n")
      + "\nfi"
  }

  /// Exits 0 when every marker line (`start`) is followed by an end line (`end`) before
  /// the next marker or the end of the file — the shape `cutBlocksAwk` needs to stay
  /// inside the block. The end line also matches `start` (it begins with the marker), so
  /// it is tested first; a stray end line outside a block counts as an unclosed start,
  /// which is right — the cut would open a block there too. Plain POSIX awk (`~` with ERE),
  /// so any remote host runs it.
  static let balancedBlocksAwk =
    "open && $0 ~ end { open = 0; next } "
    + "$0 ~ start { if (open) bad = 1; open = 1; next } "
    + "END { exit (bad || open) ? 1 : 0 }"

  /// Prints the file minus every block, marker line to end line inclusive.
  static let cutBlocksAwk =
    "open { if ($0 ~ end) open = 0; next } "
    + "$0 ~ start { open = 1; next } "
    + "{ print }"

  /// What `outcome(for:)` says when the block's end line is missing or edited.
  package static let unsafeToUpgrade =
    "the existing FXMacroscope block in ~/.zshrc has no intact end line, so it can't be "
    + "replaced safely — delete the block by hand (it starts with \"# \(marker)\"), then "
    + "install again"

  /// What the installer's stdout means, for the UI: nil when the hook installed (or was
  /// already there, or was upgraded), else the reason — a damaged old block, a
  /// connection error, a permission failure.
  package static func outcome(for output: String) -> String? {
    for line in output.split(separator: "\n").reversed() {
      let line = line.trimmingCharacters(in: .whitespaces)
      if ["installed", "already-installed", "upgraded"].contains(line) { return nil }
      if line == "unsafe-to-upgrade" { return unsafeToUpgrade }
    }
    return output.trimmingCharacters(in: .whitespacesAndNewlines)
  }
}

// MARK: Running the install

package extension RemoteCwdShim {
  /// Installs the hook on `host` over ssh (Open Remote MicroSpace › Install cwd Hook)
  /// and says how it went, as the sheet's footer shows it. Unattended: BatchMode, so a
  /// host that wants a password fails rather than waits.
  static func install(on host: SSHHost, runner: any CommandRunner = ProcessRunner()) async
    -> String
  {
    let result = await runner.run("/usr/bin/ssh", installArguments(for: host))
    return report(for: result, on: host.name)
  }

  /// ssh's arguments for the install: the host's options, then the script as the remote
  /// command.
  static func installArguments(for host: SSHHost) -> [String] {
    ["-o", "BatchMode=yes", "-o", "ConnectTimeout=10"]
      + host.connectionOptions + ["--", host.destination, installScript()]
  }

  /// The footer text for an install's result. Success starts with "cwd hook", which the
  /// sheet keys its colour on.
  static func report(for result: CommandResult, on hostName: String) -> String {
    switch (result.status == 0, outcome(for: result.stdout)) {
    case (true, nil):
      "cwd hook installed on \(hostName) — new shells report their directory"
    case (true, .some(let why)):
      "couldn't install the cwd hook on \(hostName): \(why)"
    case (false, _):
      "couldn't reach \(hostName): \(result.stderr.isEmpty ? result.stdout : result.stderr)"
    }
  }
}
