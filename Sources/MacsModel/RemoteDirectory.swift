import Foundation

/// One directory on an SSH host, as the remote browser shows it.
package struct RemoteListing: Equatable, Sendable {
  package init(path: String, isMicroSpace: Bool, entries: [Entry]) {
    self.path = path
    self.isMicroSpace = isMicroSpace
    self.entries = entries
  }

  package struct Entry: Equatable, Hashable, Sendable {
    package init(name: String, isMicroSpace: Bool) {
      self.name = name
      self.isMicroSpace = isMicroSpace
    }

    package let name: String
    /// Carries a microspace marker folder, so it can be opened as it is.
    package let isMicroSpace: Bool
    package var isHidden: Bool { name.hasPrefix(".") }
  }

  /// The directory's absolute physical path on the host (`pwd -P`).
  package let path: String
  package let isMicroSpace: Bool
  /// Subdirectories, in the Finder's order (`localizedStandardCompare`: case-insensitive,
  /// numbers in natural order; backlog 20261124063356).
  package let entries: [Entry]

  package var parent: String? {
    path == "/" ? nil : (path as NSString).deletingLastPathComponent
  }

  package func child(_ entry: Entry) -> String {
    (path as NSString).appendingPathComponent(entry.name)
  }
}

package enum RemoteListingError: Error, Equatable, LocalizedError {
  case noSuchDirectory(String)
  /// ssh itself failed: unreachable, refused, authentication, unknown host key.
  case connection(String)
  case unreadableReply

  package var errorDescription: String? {
    switch self {
    case .noSuchDirectory(let path): "“\(path)” isn't a folder on the host."
    case .connection(let detail):
      "Couldn't connect. \(detail)".trimmingCharacters(in: .whitespaces)
    case .unreadableReply: "The host's reply couldn't be read."
    }
  }
}

/// Lists remote directories with one `ssh` exec each. The remote side runs a small POSIX
/// `sh` script, whatever the user's login shell is, so the output format is fixed.
package enum RemoteDirectory {
  /// Marks the start of the script's output, so anything a remote dotfile prints first
  /// is skipped.
  package static let sentinel = "fx-macroscope-listing-1"

  /// The script that lists `path` (empty or `~` for home, `~/x` relative to home).
  /// Prints the sentinel, the physical path, `M1`/`M0` for the marker, then one line per
  /// subdirectory: `W name` (a microspace) or `D name`.
  package static func script(for path: String) -> String {
    let target: String
    if path.isEmpty || path == "~" {
      target = #""$HOME""#
    } else if path.hasPrefix("~/") {
      target = #""$HOME"/"# + ShellQuote.quote(String(path.dropFirst(2)))
    } else {
      target = ShellQuote.quote(path)
    }
    // The marker folder marks a microspace. The name is a compile-time constant with no
    let test = MicroSpaceValidator.markerNames
      .map { "[ -d \($0) ]" }.joined(separator: " || ")
    let entryTest = MicroSpaceValidator.markerNames
      .map { "[ -d \"$d/\($0)\" ]" }.joined(separator: " || ")
    return """
      cd \(target) 2>/dev/null || { echo NODIR; exit 3; }
      echo \(sentinel)
      pwd -P
      if \(test); then echo M1; else echo M0; fi
      for d in .* *; do
        case "$d" in .|..) continue;; esac
        [ -d "$d" ] || continue
        if \(entryTest); then printf 'W %s\\n' "$d"; else printf 'D %s\\n' "$d"; fi
      done
      """
  }

  /// The full `ssh` invocation: batch mode, since nobody can answer a prompt here. A host
  /// whose key isn't known yet, or a key needing a passphrase, fails with ssh's message.
  package static func arguments(for host: SSHHost, path: String) -> [String] {
    ["-o", "BatchMode=yes", "-o", "ConnectTimeout=10"] + host.connectionOptions
      + ["--", host.destination, "sh -c " + ShellQuote.quote(script(for: path))]
  }

  package static func parse(
    status: Int32, stdout: String, stderr: String, requested path: String
  ) -> Result<RemoteListing, RemoteListingError> {
    let lines = stdout.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
    if status == 3, lines.contains("NODIR") { return .failure(.noSuchDirectory(path)) }
    // ssh reserves 255 for its own failures.
    if status == 255 {
      return .failure(.connection(stderr.trimmingCharacters(in: .whitespacesAndNewlines)))
    }
    guard status == 0, let start = lines.firstIndex(of: sentinel), lines.count > start + 2,
      lines[start + 1].hasPrefix("/")
    else { return .failure(.unreadableReply) }
    let entries = lines[(start + 3)...].compactMap { line -> RemoteListing.Entry? in
      guard line.count > 2 else { return nil }
      let name = String(line.dropFirst(2))
      switch line.prefix(2) {
      case "W ": return .init(name: name, isMicroSpace: true)
      case "D ": return .init(name: name, isMicroSpace: false)
      default: return nil
      }
    }
    return .success(
      RemoteListing(
        path: lines[start + 1], isMicroSpace: lines[start + 2] == "M1",
        entries: entries.sorted {
          $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }))
  }
}

extension CommandRunner {
  package func list(_ path: String, on host: SSHHost) async -> Result<RemoteListing, RemoteListingError> {
    let result = await run("/usr/bin/ssh", RemoteDirectory.arguments(for: host, path: path))
    return RemoteDirectory.parse(
      status: result.status, stdout: result.stdout, stderr: result.stderr, requested: path)
  }
}
