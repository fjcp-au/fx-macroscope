import Foundation

/// A `.agent` package opened from the Finder (a double-click, Open With, a drop on the
/// Dock icon): FXMacroscope owns the `au.fjcp.fx-agent` document type
/// (`scripts/agent-package/`), and opens the package's macrospace window with its agent
/// selected (`AppModel.openPackage`).
package enum AgentPackageOpen {
  /// Whether `url` names an agent package (its extension is `SidebarFiles.packageExtension`).
  package static func isPackage(_ url: URL) -> Bool {
    url.pathExtension == SidebarFiles.packageExtension
  }

  /// The session of `sessions` whose package `path` is, inside the microspace at `root`:
  /// the harness gives a package relative to its microspace, so both forms match. A live
  /// session comes before the others (113130): a failed start keeps the package it asked
  /// for, the same as the live agent that took the name.
  package static func row(for path: URL, root: URL, in sessions: [Session]) -> Session? {
    let absolute = resolved(path)
    let base = resolved(root)
    let relative =
      absolute.hasPrefix(base + "/") ? String(absolute.dropFirst(base.count + 1)) : nil
    let matches = sessions.filter { session in
      guard session.kind == .microAgent, let package = session.package else { return false }
      let trimmed = package.hasSuffix("/") ? String(package.dropLast()) : package
      return trimmed == absolute || trimmed == relative
        || (trimmed.hasPrefix("/") && resolved(URL(fileURLWithPath: trimmed)) == absolute)
    }
    return matches.first { $0.state.isLive } ?? matches.first
  }

  private static func resolved(_ url: URL) -> String {
    let path = url.standardizedFileURL.resolvingSymlinksInPath().path
    return path.hasSuffix("/") && path.count > 1 ? String(path.dropLast()) : path
  }
}
