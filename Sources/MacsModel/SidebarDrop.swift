import Foundation

/// A drop on column 1's tree that moves or copies on disk (macs-11, item 084226;
/// fx-agents-arch's panel drag and filter design, "Drops" and "Who does the work"): the
/// Finder's choice of operation, the names at the target, and the disk work. The app's
/// `AppModel+Drops` picks the folder, refuses what may not move and asks about clashes.
///
/// - **The operation:** Option copies, ⌘ moves; otherwise a move on the same volume and a
///   copy across volumes.
/// - **A file and its package** (`notes.md` and `notes.md.agent`) go together: the package
///   first, and back where it was when the file can't follow.
/// - **A name taken at the target:** Keep Both numbers the item as the Finder does
///   (`notes 2.md`, with `notes 2.md.agent`), so both names are free; a folder agent's
///   package as the harness does (`helper-2.agent`, D13).
package enum SidebarDrop {
  package enum Operation: Equatable, Sendable {
    case move
    case copy
  }

  /// The Finder's choice: Option copies, ⌘ moves, otherwise a move on the same volume and
  /// a copy across volumes.
  package static func operation(option: Bool, command: Bool, sameVolume: Bool) -> Operation {
    if option { return .copy }
    if command { return .move }
    return sameVolume ? .move : .copy
  }

  /// Whether `a` and `b` are on one volume (`volumeIdentifierKey`); true when either can't
  /// be read, and the disk then says what it can do.
  package static func sameVolume(_ a: URL, _ b: URL) -> Bool {
    func volume(_ url: URL) -> NSObject? {
      (try? url.resourceValues(forKeys: [.volumeIdentifierKey]))?.volumeIdentifier as? NSObject
    }
    guard let first = volume(a), let second = volume(b) else { return true }
    return first.isEqual(second)
  }

  /// Whether `folder` is `url` itself or inside it: a drop the Finder refuses.
  package static func isInside(_ folder: URL, _ url: URL) -> Bool {
    let folderPath = folder.standardizedFileURL.path
    let path = url.standardizedFileURL.path
    return folderPath == path || folderPath.hasPrefix(path + "/")
  }

  /// Whether `url` sits in `folder` already.
  package static func isIn(_ url: URL, _ folder: URL) -> Bool {
    url.standardizedFileURL.deletingLastPathComponent().path == folder.standardizedFileURL.path
  }

  // MARK: Names

  /// Whether `name` (and, with a package, `name` + `suffix`) is taken in `folder`.
  package static func clashes(
    _ name: String, hasPackage: Bool, suffix: String, in folder: URL,
    exists: @escaping (URL) -> Bool = { FileManager.default.fileExists(atPath: $0.path) }
  ) -> Bool {
    taken(hasPackage: hasPackage, suffix: suffix, in: folder, exists: exists)(name)
  }

  /// Keep Both's name for `url` in `folder`: the Finder's next number (`notes 2.md`), with
  /// its package's name (`notes 2.md.agent`) free too. A folder agent's package is numbered
  /// as the harness names agents (D13): `helper-2.agent`, never the Finder's `helper 2.agent`.
  package static func keepBothName(
    of url: URL, hasPackage: Bool, suffix: String, in folder: URL,
    exists: @escaping (URL) -> Bool = { FileManager.default.fileExists(atPath: $0.path) }
  ) -> String {
    let isTaken = taken(hasPackage: hasPackage, suffix: suffix, in: folder, exists: exists)
    if let ending = packageEnding(of: url, suffix: suffix) {
      let name = url.lastPathComponent
      guard isTaken(name) else { return name }
      let slug = String(name.dropLast(ending.count))
      var number = 2
      while isTaken("\(slug)-\(number)\(ending)") { number += 1 }
      return "\(slug)-\(number)\(ending)"
    }
    return SidebarFileOps.freeName(
      url.lastPathComponent, isDirectory: numbersAsFolder(url, suffix: suffix), taken: isTaken)
  }

  /// The ending that makes `url` a package (`.agent`, or `suffix`); nil for anything else.
  private static func packageEnding(of url: URL, suffix: String) -> String? {
    let name = url.lastPathComponent
    return [suffix, "." + SidebarFiles.packageExtension].first { ending in
      name.hasSuffix(ending) && name.count > ending.count
    }
  }

  /// A copy's name in its own folder, as Duplicate and the Finder's Option-drag name it
  /// (`notes copy.md`, with `notes copy.md.agent`).
  package static func copyName(
    of url: URL, hasPackage: Bool, suffix: String,
    exists: @escaping (URL) -> Bool = { FileManager.default.fileExists(atPath: $0.path) }
  ) -> String {
    let folder = url.deletingLastPathComponent()
    return SidebarFileOps.copyName(
      of: url.lastPathComponent, isDirectory: numbersAsFolder(url, suffix: suffix),
      taken: taken(hasPackage: hasPackage, suffix: suffix, in: folder, exists: exists))
  }

  /// A folder is numbered at the end of its name; a file, or a package, before its
  /// extension.
  private static func numbersAsFolder(_ url: URL, suffix: String) -> Bool {
    isFolder(url) && !SidebarFileOps.isPackage(url, suffix: suffix)
  }

  /// Whether `url` is a folder on disk; a URL from the pasteboard may lack the trailing
  /// slash, so its path alone doesn't say.
  package static func isFolder(_ url: URL) -> Bool {
    (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory ?? url.hasDirectoryPath
  }

  private static func taken(
    hasPackage: Bool, suffix: String, in folder: URL, exists: @escaping (URL) -> Bool
  ) -> (String) -> Bool {
    { name in
      exists(folder.appendingPathComponent(name))
        || (hasPackage && exists(folder.appendingPathComponent(name + suffix)))
    }
  }

  // MARK: The disk

  /// The disk's moves, copies and removals: `FileManager`'s, or a stand-in in tests. A
  /// move or copy onto a name taken meanwhile fails, and what holds it is left alone.
  package struct Disk {
    package var move: (URL, URL) throws -> Void
    package var copy: (URL, URL) throws -> Void
    package var remove: (URL) throws -> Void

    package init(
      move: @escaping (URL, URL) throws -> Void, copy: @escaping (URL, URL) throws -> Void,
      remove: @escaping (URL) throws -> Void
    ) {
      self.move = move
      self.copy = copy
      self.remove = remove
    }

    package static var fileManager: Disk {
      Disk(
        move: { try FileManager.default.moveItem(at: $0, to: $1) },
        copy: { try FileManager.default.copyItem(at: $0, to: $1) },
        remove: { try FileManager.default.removeItem(at: $0) })
    }

    func perform(_ operation: Operation, _ from: URL, _ to: URL) throws {
      switch operation {
      case .move: try move(from, to)
      case .copy: try copy(from, to)
      }
    }
  }

  /// Moves or copies `url` into `folder` as `name`, and its `package` beside it as `name` +
  /// `suffix`; returns the new URL.
  ///
  /// - **The package first:** if it can't go, nothing has moved.
  /// - **Then the item:** if it can't follow, a moved package goes back (a copied one is
  ///   removed) and the item's error is thrown; a package that can't be put right says so
  ///   instead (`PackageLeftBehind`).
  @discardableResult
  package static func transfer(
    _ url: URL, package: URL?, into folder: URL, as name: String, suffix: String,
    operation: Operation, disk: Disk = .fileManager
  ) throws -> URL {
    let target = folder.appendingPathComponent(name, isDirectory: isFolder(url))
    guard let package else {
      try disk.perform(operation, url, target)
      return target
    }
    let packageTarget = folder.appendingPathComponent(name + suffix, isDirectory: true)
    try disk.perform(operation, package, packageTarget)
    do {
      try disk.perform(operation, url, target)
    } catch {
      do {
        switch operation {
        case .move: try disk.move(packageTarget, package)
        case .copy: try disk.remove(packageTarget)
        }
      } catch {
        throw PackageLeftBehind(package: packageTarget, item: url.lastPathComponent)
      }
      throw error
    }
    return target
  }

  /// An item that couldn't follow its agent's package, when the package couldn't be put
  /// right.
  package struct PackageLeftBehind: LocalizedError, Equatable {
    package let package: URL
    package let item: String

    package init(package: URL, item: String) {
      self.package = package
      self.item = item
    }

    package var errorDescription: String? {
      "\u{201C}\(item)\u{201D} couldn\u{2019}t follow its agent\u{2019}s package, which is now at \u{201C}\(package.path)\u{201D}. Move it back beside the file."
    }
  }
}
