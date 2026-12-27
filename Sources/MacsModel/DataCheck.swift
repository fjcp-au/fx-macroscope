import Foundation

/// `--check-data`: what the app's saved data holds that this version can't read, with no
/// side effects (fx-agents-arch's `docs/fresh-install-design.md`). The installer runs it on
/// the new binary before replacing the old one; the app runs it at launch and refuses to
/// start on a finding, so unreadable data is never silently dropped or overwritten.
package enum DataCheck {
  /// One thing that can't be read: the file's path, and why.
  package struct Finding: Equatable, Sendable {
    package var path: String
    package var reason: String

    package init(path: String, reason: String) {
      self.path = path
      self.reason = reason
    }

    /// The JSON line the installer reads: `{"path": ..., "reason": ...}`.
    package var jsonLine: String {
      let object: [String: String] = ["path": path, "reason": reason]
      let data =
        (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])) ?? Data()
      return String(decoding: data, as: UTF8.self)
    }
  }

  /// What this version can't read of the files it owns: `hosts.toml`, and the user-level
  /// macrospace config files it shares with the other fx programs. A file that isn't
  /// there is fine.
  package static func findings(
    hostsFile: URL = HostStore.defaultFileURL,
    userDirectory: URL = MacroSpaceConfig.userDirectory(),
    fileManager: FileManager = .default
  ) -> [Finding] {
    var found: [Finding] = []
    if fileManager.fileExists(atPath: hostsFile.path) {
      if let text = try? String(contentsOf: hostsFile, encoding: .utf8) {
        if case .failure(let error) = HostsFile.parse(text) {
          found.append(Finding(path: hostsFile.path, reason: "\(error)"))
        }
      } else {
        found.append(Finding(path: hostsFile.path, reason: "not UTF-8 text, or not readable"))
      }
    }
    for file in MacroSpaceConfig.files(userDirectory: userDirectory, macrospace: nil) {
      do {
        _ = try MacroSpaceConfig.load(files: [file], fileManager: fileManager)
      } catch let error as MacroSpaceConfig.Error {
        found.append(Finding(path: file.path, reason: error.reason))
      } catch {
        found.append(Finding(path: file.path, reason: error.localizedDescription))
      }
    }
    return found
  }

  /// The JSON lines for `findings`, one per line, with a trailing newline each.
  package static func report(_ findings: [Finding]) -> String {
    findings.map { $0.jsonLine + "\n" }.joined()
  }

  /// The exit status the installer reads: 0 for nothing, 1 for findings.
  package static func exitStatus(_ findings: [Finding]) -> Int32 {
    findings.isEmpty ? 0 : 1
  }
}
