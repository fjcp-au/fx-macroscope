import Foundation

/// The scp bridge: a remote paste stages the images on this Mac only long enough to
/// copy them to the remote microspace's `tmp/pasted/` over the session's SSH config
/// (the registered host from hosts.toml). One `mkdir -p`, one `scp`, and the staging
/// copy is cleaned up whatever the result — the remote copy is the only keeper. The
/// attachment note then names the same microspace-relative paths as a local paste,
/// so the model's `read-binary` sees no difference. v1.24.0 (backlog
/// [^image-paste-scp], the bridge half of image paste).
/// Everything here is nonisolated: pure argv builders and short-lived processes;
/// completions hop to the main actor before they fire.
package enum SCPBridge {
  /// Why a transfer failed, worded for the status line.
  package struct Failure: Error, Sendable {
    package init(message: String) {
      self.message = message
    }

    package var message: String
  }
  /// A staged file: its chip name (`paste-<stamp>-<n>.png`, microspace-relative)
  /// and its local staging URL.
  package struct Staged: Sendable {
    package init(name: String, url: URL) {
      self.name = name
      self.url = url
    }

    package var name: String
    package var url: URL
  }

  /// Where a paste stages while it transfers: under TMPDIR, unique per paste stamp.
  package static func stagingDirectory(stamp: String) -> URL {
    FileManager.default.temporaryDirectory.appending(path: "fxma-paste-\(stamp)")
  }

  /// Saves images through `PastedImage.save` (made readable: resized, re-encoded,
  /// within the byte budget) into the staging folder; returns the staged files in
  /// paste order, and every image's result for the composer's report. A datum that
  /// isn't an image is skipped, never half-written.
  package static func stage(_ images: [Data], stamp: String, into staging: URL)
    -> (files: [Staged], results: [PastedImage.Saved])
  {
    var staged: [Staged] = []
    var results: [PastedImage.Saved] = []
    for (offset, data) in images.enumerated() {
      let result = PastedImage.save(data, index: offset + 1, stamp: stamp, into: staging)
      results.append(result)
      if case .file(let name, _) = result {
        staged.append(
          Staged(name: name, url: PastedImage.pastedFolder(in: staging).appending(path: name)))
      }
    }
    return (staged, results)
  }

  /// Removes a paste's staging folder whole — every transfer ends this way, success
  /// or failure; the remote copy is the only one that matters.
  package static func cleanUp(_ staging: URL) {
    try? FileManager.default.removeItem(at: staging)
  }

  /// The remote drop-box: `<microspace path>/tmp/pasted`.
  package static func remoteFolder(_ target: LaunchCommand.RemoteTarget) -> String {
    target.path + "/tmp/pasted"
  }

  /// ssh's argv for creating the remote drop-box. The remote command runs through
  /// the remote login shell, so the path is shell-quoted; `BatchMode` keeps a
  /// keyless host refusing fast instead of prompting (a paste can't answer one).
  package static func mkdirArguments(_ target: LaunchCommand.RemoteTarget) -> [String] {
    let base = ["-o", "BatchMode=yes"] + LaunchCommand.sshOptions
    let destination = ["--", target.host.destination]
    let command = "mkdir -p \(ShellQuote.quote(remoteFolder(target)))"
    return base + target.host.connectionOptions + destination + [command]
  }

  /// scp's argv for the staged files into the remote drop-box (the trailing slash
  /// makes it a directory copy). The remote path is NOT shell-quoted: macOS's scp
  /// speaks the SFTP protocol, where the path rides verbatim — quoting would put
  /// literal quotes in the name. (`mkdir -p` above is a shell command, so there the
  /// quoting is right.)
  package static func scpArguments(_ files: [Staged], _ target: LaunchCommand.RemoteTarget) -> [String] {
    let base = ["-o", "BatchMode=yes"] + LaunchCommand.sshOptions
    let sourcePaths = files.map(\.url.path)
    let destination = "\(target.host.destination):\(remoteFolder(target))/"
    return base + target.host.connectionOptions + ["--"] + sourcePaths + [destination]
  }

  /// Creates the remote folder, then copies the staged files into it. The completion
  /// fires on the main actor with the chip names in transfer order, or the failing
  /// stage's stderr tail — the visible half of the failure UI.
  package static func transfer(
    _ files: [Staged], to target: LaunchCommand.RemoteTarget,
    completion: @escaping @MainActor @Sendable (Result<[String], Failure>) -> Void
  ) {
    run("/usr/bin/ssh", mkdirArguments(target)) { mkdirResult in
      switch mkdirResult {
      case .failure(let failure):
        completion(.failure(Failure(message: "folder setup failed: \(failure.message)")))
      case .success:
        run("/usr/bin/scp", scpArguments(files, target)) { scpResult in
          switch scpResult {
          case .success:
            completion(.success(files.map(\.name)))
          case .failure(let failure):
            completion(.failure(Failure(message: "transfer failed: \(failure.message)")))
          }
        }
      }
    }
  }

  /// One ssh-family process: exits 0, or the stderr tail as the failure message. The
  /// completion hops to the main actor — callers update UI with the result.
  private static func run(
    _ path: String, _ arguments: [String],
    completion: @escaping @MainActor @Sendable (Result<Void, Failure>) -> Void
  ) {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: path)
    process.arguments = arguments
    let stderr = Pipe()
    process.standardError = stderr
    do {
      try process.run()
    } catch {
      Task { @MainActor in
        completion(.failure(Failure(message: "could not run \(path): \(error.localizedDescription)")))
      }
      return
    }
    process.terminationHandler = { _ in
      if process.terminationStatus == 0 {
        Task { @MainActor in completion(.success(())) }
        return
      }
      let detail = String(data: stderr.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8)
        ?? ""
      let tail = detail.split(separator: "\n").suffix(2).joined(separator: " · ")
      Task { @MainActor in
        completion(
          .failure(Failure(message: tail.isEmpty ? "exit \(process.terminationStatus)" : tail)))
      }
    }
  }
}
