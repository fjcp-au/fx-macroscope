import Foundation

/// The list's file icons (macs-3, fx-agents-arch's Finder look design): the real icon of
/// each file and folder, as Finder draws it, loaded once per kind and kept.
///
/// - **A file** shares its icon with every file of its extension (`.md`, `.swift`), and a
///   file with none shares the plain document's.
/// - **A plain folder** shares the folder icon.
/// - **A folder with an extension** (an app, a bundle) has its own, by path.
/// - **The loader** is the app's (`NSWorkspace`'s icon in the app, a stand-in in tests), so
///   this stays free of AppKit.
@MainActor
package final class FileIconCache<Icon> {
  /// What one icon serves.
  package enum Key: Hashable {
    case folder
    case file(ext: String)
    case item(path: String)
  }

  private var icons: [Key: Icon] = [:]
  private let load: @MainActor (URL) -> Icon

  package init(load: @escaping @MainActor (URL) -> Icon) {
    self.load = load
  }

  /// The key `url`'s icon is kept under.
  package nonisolated static func key(for url: URL, isFolder: Bool) -> Key {
    let ext = url.pathExtension.lowercased()
    if isFolder { return ext.isEmpty ? .folder : .item(path: url.standardizedFileURL.path) }
    return .file(ext: ext)
  }

  /// `url`'s icon: the kept one of its kind, or loaded from `url` and kept.
  package func icon(for url: URL, isFolder: Bool) -> Icon {
    let key = Self.key(for: url, isFolder: isFolder)
    if let icon = icons[key] { return icon }
    let icon = load(url)
    icons[key] = icon
    return icon
  }

  /// How many icons are kept.
  package var count: Int { icons.count }

  /// Forgets every icon (an app's icon can change when it updates).
  package func removeAll() {
    icons.removeAll()
  }
}
