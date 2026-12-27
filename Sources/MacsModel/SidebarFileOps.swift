import Foundation

/// Why a name the human typed can't make a file.
package enum FileNameProblem: Error, Equatable, LocalizedError {
  case empty
  /// `.` and `..` are folders already, and a `/` would put the file somewhere else.
  case notAName(String)
  case exists(String)

  package var errorDescription: String? {
    switch self {
    case .empty: "Give the file a name."
    case .notAName(let name): "“\(name)” can't be a file's name."
    case .exists(let name): "“\(name)” exists already in that folder."
    }
  }
}

/// What the Explorer's right-click menu does to the disk (fx-agents-arch backlog
/// `20261117115236-macs-explorer-right-click-to` and `20261117115540-macs-explorer-right-click-to`):
/// make an empty text file, copy a file or folder beside itself as Finder does, and move
/// one to the Bin. Nothing here deletes: a binned item is `FileManager.trashItem`'s, so
/// Finder's Put Back works. New files, new folders, copies and renames go through
/// `NoFollow` (061732): a symbolic link on the way, or inside a folder being copied, is
/// refused with `LinkRefused`, never followed. A link above the start folder
/// (`startFolder(of:below:)`, the path to it) is resolved once, as the design's decision 2
/// says. Each action takes `start`, how it finds that folder (the disk in production, a
/// fenced search in tests).
package enum SidebarFileOps {
  /// The name offered for a new text file.
  package static let defaultNewName = "untitled.txt"

  /// New Folder's starting name, Finder's own (the human, 22 Nov, backlog `20261122045346`).
  package static let defaultNewFolderName = "untitled folder"

  // MARK: New text file

  /// `name` as it will be used (trimmed), or why it can't be: empty, `.`, `..`, with a
  /// `/` in it, or taken in `folder` (`exists` says; the disk in production).
  package static func validated(
    _ name: String, in folder: URL,
    exists: (URL) -> Bool = { FileManager.default.fileExists(atPath: $0.path) }
  ) throws -> String {
    let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { throw FileNameProblem.empty }
    guard trimmed != ".", trimmed != "..", !trimmed.contains("/"), !trimmed.contains("\0")
    else { throw FileNameProblem.notAName(trimmed) }
    guard !exists(folder.appendingPathComponent(trimmed)) else {
      throw FileNameProblem.exists(trimmed)
    }
    return trimmed
  }

  /// Makes an empty file called `name` in `folder`, never over one that's there (a link
  /// included); returns its URL.
  package static func createTextFile(
    named name: String, in folder: URL,
    start: (URL) -> URL? = { SidebarFileOps.startFolder(of: $0) }
  ) throws -> URL {
    let name = try validated(name, in: folder)
    let directory = try open(folder, start)
    do {
      try NoFollow.createFile(named: name, in: directory, contents: Data())
    } catch FileActionError.system(_, _, EEXIST) {
      throw FileNameProblem.exists(name)
    }
    return folder.appendingPathComponent(name)
  }

  /// Makes an empty folder `name` in `folder`, under the same name rules as a new file;
  /// a name in use is refused, never merged into.
  package static func createFolder(
    named name: String, in folder: URL,
    start: (URL) -> URL? = { SidebarFileOps.startFolder(of: $0) }
  ) throws -> URL {
    let name = try validated(name, in: folder)
    let directory = try open(folder, start)
    do {
      try NoFollow.makeDirectory(named: name, in: directory)
    } catch FileActionError.system(_, _, EEXIST) {
      throw FileNameProblem.exists(name)
    }
    return folder.appendingPathComponent(name, isDirectory: true)
  }

  // MARK: Untitled (the tour's findings 17 and 20)

  /// How many times an untitled item is tried under a new free name, when each one chosen
  /// is taken in the moment before it's made.
  static let untitledAttempts = 20

  /// The first name Finder would give a new item called `base`: `base` itself, then
  /// `untitled 2.txt`, `untitled 3.txt` (a folder has no extension: `untitled folder 2`);
  /// the first one `taken` doesn't say is in use.
  package static func freeName(
    _ base: String, isDirectory: Bool, taken: (String) -> Bool
  ) -> String {
    if !taken(base) { return base }
    let ns = base as NSString
    let ext = isDirectory ? "" : ns.pathExtension
    let stem = ext.isEmpty ? base : ns.deletingPathExtension
    let tail = ext.isEmpty ? "" : "." + ext
    var number = 2
    while true {
      let candidate = "\(stem) \(number)\(tail)"
      if !taken(candidate) { return candidate }
      number += 1
    }
  }

  /// Makes an empty `untitled.txt` in `folder`, or the next free name (`untitled 2.txt`),
  /// never over anything there (a link included); returns its URL.
  package static func createUntitledTextFile(
    in folder: URL, start: (URL) -> URL? = { SidebarFileOps.startFolder(of: $0) }
  ) throws -> URL {
    try createUntitled(defaultNewName, isDirectory: false, in: folder, start: start)
  }

  /// Makes an empty `untitled folder` in `folder`, or the next free name
  /// (`untitled folder 2`); returns its URL.
  package static func createUntitledFolder(
    in folder: URL, start: (URL) -> URL? = { SidebarFileOps.startFolder(of: $0) }
  ) throws -> URL {
    try createUntitled(defaultNewFolderName, isDirectory: true, in: folder, start: start)
  }

  /// A name taken by anything (a link or a dangling link included) is taken; one taken
  /// between choosing it and making the item moves on to the next free one.
  private static func createUntitled(
    _ base: String, isDirectory: Bool, in folder: URL, start: (URL) -> URL?
  ) throws -> URL {
    let directory = try open(folder, start)
    for _ in 0..<untitledAttempts {
      let name = freeName(base, isDirectory: isDirectory) {
        NoFollow.kind(of: $0, in: directory) != nil
      }
      do {
        if isDirectory {
          try NoFollow.makeDirectory(named: name, in: directory)
        } else {
          try NoFollow.createFile(named: name, in: directory, contents: Data())
        }
        return folder.appendingPathComponent(name, isDirectory: isDirectory)
      } catch FileActionError.system(_, _, EEXIST) {
        continue
      }
    }
    throw FileNameProblem.exists(base)
  }

  // MARK: Duplicate

  /// The name Finder gives a copy of `name` beside it: `name copy.ext`, then
  /// `name copy 2.ext`, `name copy 3.ext`; the first one `taken` doesn't say is in use.
  /// A copy of a copy numbers on from the original's name (`a copy.txt` → `a copy 2.txt`).
  /// A folder has no extension (`v1.2` → `v1.2 copy`), nor has a dot file.
  package static func copyName(
    of name: String, isDirectory: Bool, taken: (String) -> Bool
  ) -> String {
    let ns = name as NSString
    let ext = isDirectory ? "" : ns.pathExtension
    var stem = ext.isEmpty ? name : ns.deletingPathExtension
    stem = withoutCopySuffix(stem)
    let tail = ext.isEmpty ? "" : "." + ext
    var number = 1
    while true {
      let marker = number == 1 ? " copy" : " copy \(number)"
      let candidate = stem + marker + tail
      if !taken(candidate) { return candidate }
      number += 1
    }
  }

  /// `a copy` and `a copy 3` as `a`; anything else as it is.
  private static func withoutCopySuffix(_ stem: String) -> String {
    if stem.hasSuffix(" copy") { return String(stem.dropLast(5)) }
    guard let range = stem.range(of: #" copy \d+$"#, options: .regularExpression) else {
      return stem
    }
    return String(stem[..<range.lowerBound])
  }

  /// Copies the file or folder at `url` beside itself under its copy name; returns the
  /// copy's URL. A link at `url`, on the way to it, or anywhere inside a folder being
  /// copied is refused (the design: links in repos too). A copy name taken in the moment
  /// between choosing it and making the copy is `FileNameProblem.exists`. An agent's
  /// package (`packageSuffix`, or `.agent`) is numbered before its suffix, as a drop's copy
  /// is (`w copy.agent`), so the copy stays a package (macs-13).
  @discardableResult
  package static func duplicate(
    _ url: URL, packageSuffix: String = SidebarFileOps.packageSuffix,
    start: (URL) -> URL? = { SidebarFileOps.startFolder(of: $0) }
  ) throws -> URL {
    let folder = url.deletingLastPathComponent()
    let directory = try open(folder, start)
    let original = url.lastPathComponent
    try NoFollow.refuseLink(original, in: directory)
    let isDirectory =
      NoFollow.kind(of: original, in: directory) == .folder && !isPackage(url, suffix: packageSuffix)
    // A name taken by anything, a link or a dangling link included, is taken.
    let name = copyName(of: original, isDirectory: isDirectory) {
      NoFollow.kind(of: $0, in: directory) != nil
    }
    do {
      try NoFollow.copyItem(named: original, as: name, in: directory)
    } catch FileActionError.system(_, _, EEXIST) {
      throw FileNameProblem.exists(name)
    }
    return folder.appendingPathComponent(name)
  }

  // MARK: Opening without following

  /// `folder`, opened with every link below its start folder refused.
  private static func open(_ folder: URL, _ start: (URL) -> URL?) throws -> NoFollowDirectory {
    try NoFollow.openDirectory(folder, root: start(folder))
  }

  /// The start folder of an action in `url`, the one a link above is resolved for: the
  /// outermost folder at or above `url` holding a `.microspace/`, else the nearest holding
  /// a `.macrospace/` (a macrospace folder outside every microspace); nil when there is
  /// neither, and the walk starts at `/`. The outermost microspace, so a link inside one
  /// microspace to another is still below the root. Only folders below `ceiling` count
  /// (a test's scratch folder may itself sit in a microspace).
  package static func startFolder(of url: URL, below ceiling: URL? = nil) -> URL? {
    let stop = ceiling?.standardizedFileURL.path ?? "/"
    var microspace: URL?
    var macrospace: URL?
    var dir = url.standardizedFileURL
    while dir.path != "/", dir.path != stop {
      if holds(".microspace", dir) { microspace = dir }
      if macrospace == nil, holds(".macrospace", dir) { macrospace = dir }
      dir = dir.deletingLastPathComponent()
    }
    return microspace ?? macrospace
  }

  private static func holds(_ name: String, _ folder: URL) -> Bool {
    FileManager.default.fileExists(atPath: folder.appendingPathComponent(name).path)
  }

  // MARK: Rename (macs-3)

  /// `name` as a new name for `url` (trimmed), under the new file's rules; nil when it is
  /// the name already, so nothing moves. A change of case alone is a rename, not a clash;
  /// `rename` makes the same-entry check.
  package static func validatedRename(
    _ name: String, of url: URL,
    exists: (URL) -> Bool = { FileManager.default.fileExists(atPath: $0.path) }
  ) throws -> String? {
    let current = url.lastPathComponent
    let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
    if trimmed == current { return nil }
    let folder = url.deletingLastPathComponent()
    let caseOnly = trimmed.lowercased() == current.lowercased()
    return try validated(name, in: folder) { caseOnly ? false : exists($0) }
  }

  /// Renames the item at `url` to `name` in its folder; returns its new URL. The folder is
  /// opened without following (061732): a link on the way is refused, and a link at `url`
  /// is renamed as itself, never entered. A name taken meanwhile is
  /// `FileNameProblem.exists`, and what holds it is left alone; a change of case alone that
  /// meets `EEXIST` is renamed without the exclusive flag only when the new name is the
  /// item itself (`NoFollow.isSameEntry`). `move` stands in for the disk in tests, and
  /// `renameAt` and `same` for its two steps.
  @discardableResult
  package static func rename(
    _ url: URL, to name: String,
    move: ((URL, URL) throws -> Void)? = nil,
    renameAt: (String, String, NoFollowDirectory, Bool) throws -> Void = {
      try NoFollow.rename($0, to: $1, in: $2, exclusive: $3)
    },
    same: (String, String, NoFollowDirectory) -> Bool = {
      NoFollow.isSameEntry($0, as: $1, in: $2)
    },
    start: (URL) -> URL? = { SidebarFileOps.startFolder(of: $0) }
  ) throws -> URL {
    let folder = url.deletingLastPathComponent()
    let target = folder.appendingPathComponent(name)
    if let move {
      try move(url, target)
      return target
    }
    let directory = try open(folder, start)
    let current = url.lastPathComponent
    let caseOnly = name.lowercased() == current.lowercased()
    do {
      try renameAt(current, name, directory, true)
    } catch FileActionError.system(_, _, EEXIST) {
      guard caseOnly, same(current, name, directory) else { throw FileNameProblem.exists(name) }
      try renameAt(current, name, directory, false)
    }
    return target
  }

  // MARK: Agent packages

  /// The suffix of a file agent's package beside its file (`notes.md.agent`): `.agent`,
  /// except in a debug build given `MICA_TEST_PACKAGE_SUFFIX` (say `.agent-test`), as
  /// fx-microprotocol's `package_suffix()` has it. The sandbox refuses any write at or under
  /// a `*.agent`, so the inside tests make their packages with the test suffix.
  package static var packageSuffix: String {
    #if DEBUG
      if let suffix = ProcessInfo.processInfo.environment["MICA_TEST_PACKAGE_SUFFIX"],
        suffix.count > 1, suffix.hasPrefix("."), !suffix.contains("/")
      {
        return suffix
      }
    #endif
    return "." + SidebarFiles.packageExtension
  }

  /// The package of the file at `url`, beside it, when there is one on disk (`suffix` is
  /// the package suffix).
  package static func package(
    of url: URL, suffix: String,
    exists: (URL) -> Bool = { FileManager.default.fileExists(atPath: $0.path) }
  ) -> URL? {
    let package = url.deletingLastPathComponent()
      .appendingPathComponent(url.lastPathComponent + suffix, isDirectory: true)
    return exists(package) ? package : nil
  }

  /// Whether `url` is an agent's package itself (a `.agent` folder, or one with `suffix`),
  /// which is never renamed or binned by hand.
  package static func isPackage(_ url: URL, suffix: String) -> Bool {
    let name = url.lastPathComponent
    return ["." + SidebarFiles.packageExtension, suffix].contains { ending in
      name.hasSuffix(ending) && name.count > ending.count
    }
  }

  // MARK: Move to Bin

  /// Moves `url` to the Bin with `FileManager.trashItem`, so Finder can put it back; a
  /// hard delete is never made. A file's agent package (`package`) goes with it, so Put
  /// Back brings back the pair:
  ///
  /// - **The package first:** if it can't go, nothing has moved.
  /// - **Then the file:** if it can't go, the package is put back from the Bin, and the
  ///   file's error is thrown; a package that can't be put back says so instead.
  ///
  /// `trash` is the move, returning where the item went (the Bin in production, a stand-in
  /// in tests); `putBack` moves a binned item back to where it was.
  package static func moveToBin(
    _ url: URL, package: URL? = nil,
    trash: (URL) throws -> URL? = SidebarFileOps.binnedURL(of:),
    putBack: (URL, URL) throws -> Void = { try FileManager.default.moveItem(at: $0, to: $1) }
  ) throws {
    guard let package else {
      _ = try trash(url)
      return
    }
    let binnedPackage = try trash(package)
    do {
      _ = try trash(url)
    } catch {
      do {
        guard let binnedPackage else { throw PackageLeftInBin(package: package) }
        try putBack(binnedPackage, package)
      } catch {
        throw PackageLeftInBin(package: package)
      }
      throw error
    }
  }

  /// The Bin itself: moves `url` there and returns where it went.
  package static func binnedURL(of url: URL) throws -> URL? {
    var binned: NSURL?
    try FileManager.default.trashItem(at: url, resultingItemURL: &binned)
    return binned as URL?
  }

  /// A file that couldn't go to the Bin after its agent package had gone, and the package
  /// couldn't be put back.
  package struct PackageLeftInBin: LocalizedError, Equatable {
    package let package: URL

    package init(package: URL) {
      self.package = package
    }

    package var errorDescription: String? {
      "The file couldn\u{2019}t be moved, and its agent\u{2019}s package \u{201C}\(package.lastPathComponent)\u{201D} is in the Bin. Put it back from there."
    }
  }
}
