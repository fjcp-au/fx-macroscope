import Foundation
import Observation

/// The registered SSH hosts, app-wide, saved to `hosts.toml` after every change. A missing
/// file means no hosts yet; it's never fatal. A file that can't be read is never
/// overwritten — unparseable, or not readable at all (bad bytes, permissions): the hosts
/// stay empty, edits stay in memory, and `loadProblem` says why. A write that fails is
/// reported in `saveProblem`, never swallowed.
@MainActor
@Observable
package final class HostStore {
  package private(set) var hosts: [SSHHost] = []
  /// Why `hosts.toml` couldn't be read, worded for the user; nil when it's fine.
  package private(set) var loadProblem: String?
  /// Why the last write of `hosts.toml` failed; nil after a good one.
  package private(set) var saveProblem: String?
  @ObservationIgnored private let fileURL: URL?

  /// `fileURL` nil keeps hosts in memory only (tests, previews).
  package init(fileURL: URL?) {
    self.fileURL = fileURL
    guard let fileURL else { return }
    if let text = try? String(contentsOf: fileURL, encoding: .utf8) {
      switch HostsFile.parse(text) {
      case .success(let saved): hosts = saved
      case .failure(let error):
        loadProblem =
          "\(fileURL.path) couldn't be read (\(error)), so no hosts were loaded "
          + "and changes won't be saved until it's fixed."
      }
    } else if FileManager.default.fileExists(atPath: fileURL.path) {
      // There but unreadable: guard it exactly like an unparseable one, or the next
      // save would replace the user's hosts with an empty list (review 2026-10-21).
      loadProblem =
        "\(fileURL.path) couldn't be read (not UTF-8 text, or not readable), so no hosts "
        + "were loaded and changes won't be saved until it's fixed."
    }
  }

  /// `~/.config/fx-macroscope/hosts.toml`, beside `config.toml`.
  nonisolated package static var defaultFileURL: URL {
    URL.homeDirectory.appendingPathComponent(".config/fx-macroscope/hosts.toml")
  }

  package func host(_ id: SSHHost.ID) -> SSHHost? {
    hosts.first { $0.id == id }
  }

  /// Adds a new host or replaces the one with the same ID. Refuses (returning the reason)
  /// a host with a problem.
  @discardableResult
  package func save(_ host: SSHHost) -> String? {
    var host = host
    host.name = host.name.trimmingCharacters(in: .whitespaces)
    host.destination = host.destination.trimmingCharacters(in: .whitespaces)
    if let problem = host.problem { return problem }
    if let index = hosts.firstIndex(where: { $0.id == host.id }) {
      hosts[index] = host
    } else {
      hosts.append(host)
    }
    persist()
    return nil
  }

  package func remove(_ id: SSHHost.ID) {
    hosts.removeAll { $0.id == id }
    persist()
  }

  private func persist() {
    guard let fileURL, loadProblem == nil else { return }
    do {
      try FileManager.default.createDirectory(
        at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
      try Data(HostsFile.render(hosts).utf8).write(to: fileURL, options: .atomic)
      saveProblem = nil
    } catch {
      saveProblem =
        "Couldn't save \(fileURL.path) (\(error.localizedDescription)); the change is kept "
        + "until FXMacroscope quits."
    }
  }
}
