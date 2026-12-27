import Foundation

/// A directory carrying a microspace marker folder, on this Mac or on a registered SSH host.
/// Identified by where it is, so the same directory opened twice is the same microspace.
package struct MicroSpace: Identifiable, Hashable, Sendable {
  package typealias ID = String

  package enum Location: Hashable, Sendable {
    case local(URL)
    /// An absolute path on the host. The host is captured when the microspace opens.
    case remote(SSHHost, path: String)
  }

  package let location: Location
  /// A scratch microspace (`ScratchSpace`, v1.105.0+): listed last, under its heading.
  package var isScratch = false
  /// The shared scratch microspace (`scratch/scratch`, fx-macroharness 1.125.0), which holds
  /// every new scratch agent: it shows as "scratch".
  package var isSharedScratch = false

  package init(url: URL) {
    location = .local(url.standardizedFileURL.resolvingSymlinksInPath())
  }

  package init(host: SSHHost, path: String) {
    location = .remote(host, path: Self.normalized(path))
  }

  /// A local microspace's ID is its path, so `macs` URLs can find it by path.
  package var id: ID {
    switch location {
    case .local(let url): url.path
    case .remote(let host, let path): "ssh://\(host.id.uuidString)\(path)"
    }
  }

  package var name: String {
    switch location {
    case .local(let url): url.lastPathComponent
    case .remote(_, let path): (path as NSString).lastPathComponent
    }
  }

  /// The name, suffixed with the host's in brackets for a remote microspace:
  /// "proj [home laptop]" (the human, 13 Oct — name first, host last). Local: just the name.
  /// A scratch microspace's is its folder's name, as any other's (26 Nov, item
  /// 20261124120317; it was its newest agent's name, so it read as an agent).
  package var title: String {
    host.map { "\(name) [\($0.name)]" } ?? name
  }

  /// The local directory; nil for a remote microspace.
  package var url: URL? {
    if case .local(let url) = location { url } else { nil }
  }

  package var host: SSHHost? {
    if case .remote(let host, _) = location { host } else { nil }
  }

  /// Where it is, for tooltips: a path, or `destination:path` for a remote one.
  package var displayPath: String {
    switch location {
    case .local(let url): url.path
    case .remote(let host, let path): "\(host.destination):\(path)"
    }
  }

  /// Collapses `//`, `.` and a trailing `/` so the same remote directory gets one ID.
  /// `..` is left alone: the lister reports the remote side's own `pwd -P`.
  package static func normalized(_ path: String) -> String {
    let parts = path.split(separator: "/").filter { $0 != "." }
    return "/" + parts.joined(separator: "/")
  }
}
