import Foundation

/// The OSC 7 payload MACS's shim emits and SwiftTerm forwards: `file://host/path`,
/// percent-encoded. Parses to a plain path — local or remote, host-stripped. Nil when
/// it isn't a well-formed file URL (the pane ignores those).
package enum OSC7 {
  package static func path(_ payload: String?) -> String? {
    guard let payload, let url = URL(string: payload), url.scheme == "file",
      !url.path.isEmpty
    else { return nil }
    return url.path
  }

  /// The zsh function that reports the working directory as OSC 7, named `name`. Every
  /// byte outside RFC 3986's unreserved set (and `/`) is percent-encoded — spaces, `%`,
  /// `#`, `?`, non-ASCII — so `path(_:)` always gets a URL it can decode (review
  /// 2026-10-20 ISSUE-009: only spaces were encoded, and other paths stopped updating).
  /// Byte-wise under `nomultibyte` + `LC_ALL=C`, so UTF-8 encodes per byte. Shared by the
  /// local shim and the remote hook, so the two can't drift.
  package static func zshFunction(named name: String) -> String {
    """
    \(name)() {
      setopt localoptions nomultibyte
      local LC_ALL=C url_path= ch hex i
      for (( i = 1; i <= ${#PWD}; i++ )); do
        ch=${PWD[i]}
        if [[ $ch == [-/._~A-Za-z0-9] ]]; then
          url_path+=$ch
        else
          printf -v hex '%02X' "'$ch"
          url_path+=%${hex: -2}
        fi
      done
      printf '\\e]7;file://%s%s\\e\\\\' "${HOST}" "${url_path}"
    }
    """
  }
}

/// Prepares the `ZDOTDIR` shim that makes plain zsh report its working directory
/// (OSC 7), which SwiftTerm parses and MACS stores per shell session. With `ZDOTDIR`
/// pointing here, zsh reads ALL its startup files from this directory, so the shim
/// carries one per stage that defers to the user's own (review ISSUE-001): `.zshenv`
/// and `.zprofile` source the user's copies; `.zshrc` installs the hooks, hands
/// `ZDOTDIR` (and the history file `/etc/zshrc` aimed at the shim) back to the user,
/// then sources their `.zshrc` — so zsh reads the user's `.zlogin` itself, and children
/// never see the shim. The user's directory is `$USER_ZDOTDIR` when the caller had one,
/// else `$HOME`, and follows a `.zshenv` that moves it (the XDG `~/.config/zsh` style).
/// The same pattern as VS Code's and iTerm2's shell integration. Best effort — if the
/// directory can't be written (a sandboxed test, a full disk), shells launch without it.
package enum ZDotDirShim {
  /// The generated startup files, by name.
  package static let files: [String: String] = [
    ".zshenv": zshenv, ".zprofile": zprofile, ".zshrc": zshrc,
  ]

  /// Runs first in every shell: settles the user's directory, then their `.zshenv` with
  /// `ZDOTDIR` showing their own value (and catching a move to a new one).
  package static let zshenv = #"""
    # Written by FXMacroscope: its ZDOTDIR shim (see .zshrc). Loads your own .zshenv.
    _macs_shim=$ZDOTDIR
    _macs_user=${USER_ZDOTDIR:-$HOME}
    if [[ -f "$_macs_user/.zshenv" ]]; then
      ZDOTDIR=$_macs_user
      source "$_macs_user/.zshenv"
      _macs_user=${ZDOTDIR:-$HOME}
      ZDOTDIR=$_macs_shim
    fi
    """#

  /// Login shells: the user's `.zprofile` (Homebrew's `shellenv` usually lives here).
  package static let zprofile = #"""
    # Written by FXMacroscope: its ZDOTDIR shim (see .zshrc). Loads your own .zprofile.
    if [[ -f "$_macs_user/.zprofile" ]]; then
      ZDOTDIR=$_macs_user
      source "$_macs_user/.zprofile"
      _macs_user=${ZDOTDIR:-$HOME}
      ZDOTDIR=$_macs_shim
    fi
    """#

  /// Interactive shells: the hooks, then everything handed back to the user.
  package static let zshrc = #"""
    # Written by FXMacroscope so the app can follow the shell's working directory.
    # It hooks OSC 7 (the same escape iTerm2's shell integration uses) and OSC 133;B
    # at every preexec — a command started; the back-at-prompt signal is OSC 7 itself,
    # which fires here in precmd — then hands back to your real config: ZDOTDIR and
    # the history file go back to yours, your .zshrc loads, and zsh reads your .zlogin.
    autoload -Uz add-zsh-hook
    \#(OSC7.zshFunction(named: "report-cwd"))
    report-cmd-start() { printf '\e]133;B\e\\'; }
    add-zsh-hook precmd report-cwd
    add-zsh-hook preexec report-cmd-start
    : ${_macs_shim:=$ZDOTDIR} ${_macs_user:=${USER_ZDOTDIR:-$HOME}}
    [[ "$HISTFILE" == "$_macs_shim/.zsh_history" ]] && HISTFILE=$_macs_user/.zsh_history
    if [[ -z "$USER_ZDOTDIR" && "$_macs_user" == "$HOME" ]]; then
      unset ZDOTDIR
    else
      export ZDOTDIR=$_macs_user
    fi
    unset USER_ZDOTDIR
    [[ -f "$_macs_user/.zshrc" ]] && source "$_macs_user/.zshrc"
    unset _macs_shim _macs_user
    """#

  /// Where the shim lives: MACS's XDG cache, `~/.cache/fx-macroscope/zdotdir/` —
  /// the sibling of the `~/.config/fx-macroscope/` config. Never `~/Library/Caches`.
  /// Idempotent: written once, rewritten if the content drifts. Nil when it can't be
  /// written — callers launch without the hook.
  package static func directory(fileManager: FileManager = .default) -> URL? {
    write(to: cacheDirectory(home: fileManager.homeDirectoryForCurrentUser))
  }

  /// Writes the startup files into `dir` (rewriting any that drifted); `dir` when they
  /// all read back intact, else nil.
  package static func write(to dir: URL, fileManager: FileManager = .default) -> URL? {
    try? fileManager.createDirectory(at: dir, withIntermediateDirectories: true)
    for (name, script) in files {
      let file = dir.appendingPathComponent(name)
      guard (try? String(contentsOf: file, encoding: .utf8)) != script else { continue }
      try? Data(script.utf8).write(to: file, options: .atomic)
      guard (try? String(contentsOf: file, encoding: .utf8)) == script else { return nil }
    }
    return dir
  }

  /// The shim's home: `~/.cache/fx-macroscope/zdotdir/` under the given home directory
  /// — XDG, the sibling of the `~/.config/fx-macroscope/` config.
  package static func cacheDirectory(home: URL) -> URL {
    home.appendingPathComponent(".cache/fx-macroscope/zdotdir", isDirectory: true)
  }
}
