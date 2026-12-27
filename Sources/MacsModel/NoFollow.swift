import Darwin
import Foundation

/// A symbolic link that one of FXMacroscope's own file actions met and refused (061732,
/// fx-agents-arch's `docs/2026-11-29-no-symlinks-by-default-design.md`): the link's path,
/// and where it leads.
package struct LinkRefused: Error, Equatable, LocalizedError {
  package let path: String
  package let target: String

  package init(path: String, target: String) {
    self.path = path
    self.target = target
  }

  package var errorDescription: String? {
    "“\(path)” is a symbolic link to “\(target)”: FXMacroscope's own file actions don't follow links."
  }
}

/// Why a no-follow file action failed, other than a link.
package enum FileActionError: Error, Equatable, LocalizedError {
  /// `path` doesn't lie under the folder the action starts from.
  case outside(path: String, root: String)
  /// A system call failed on `path`, with `code` (an `errno`).
  case system(operation: String, path: String, code: Int32)
  /// Neither a file nor a folder (a socket, a pipe, a device).
  case unsupported(path: String)

  package var errorDescription: String? {
    switch self {
    case .outside(let path, let root): "“\(path)” isn't inside “\(root)”."
    case .system(let operation, let path, let code):
      "Couldn't \(operation) “\(path)”: \(String(cString: strerror(code)))."
    case .unsupported(let path): "“\(path)” is neither a file nor a folder."
    }
  }
}

/// An open folder, reached without following a link. Every create, rename and removal is
/// relative to its handle, so nothing is checked by path and then opened by path.
package final class NoFollowDirectory {
  /// The folder's path, for messages.
  package let path: String
  fileprivate let fd: Int32

  fileprivate init(fd: Int32, path: String) {
    self.fd = fd
    self.path = path
  }

  deinit { close(fd) }

  fileprivate func child(_ name: String) -> String {
    path == "/" ? "/" + name : path + "/" + name
  }
}

/// FXMacroscope's own file actions, opened one path component at a time with `O_NOFOLLOW`
/// (061732): a link below the folder an action starts from is refused with `LinkRefused`,
/// never followed. No declared links are honoured here: every declared link sits outside
/// the microspaces.
package enum NoFollow {
  /// What sits at a name in a folder, the name itself (a link is not followed).
  package enum Kind: Equatable, Sendable {
    case file
    case folder
    case link
    case other
  }

  /// How many system links one walk may pass through.
  private static let systemHops = 8

  // MARK: Opening a folder

  /// Opens the folder at `url`, one component at a time.
  ///
  /// - `root`: the folder the action starts from (a microspace, fx-macroscope's state
  ///   folder); a link in the path to it is resolved once, as a start folder's is
  ///   (the design's decision 2), and below it every link is refused, macOS's own included
  /// - Without `root` the walk starts at `/`, and only a system link is followed: one owned
  ///   by root, in a folder only root can write (`/tmp`, `/var`, `/etc`)
  /// - `create` makes the missing folders, each relative to its parent's handle
  /// - Each folder is opened for search only (`O_SEARCH`): enough to make, rename and
  ///   remove names in it, and a folder above that may not be read (`/private/var/folders`
  ///   in a sandbox) is still passed; a folder to be listed is opened again to read
  package static func openDirectory(
    _ url: URL, root: URL? = nil, create: Bool = false
  ) throws -> NoFollowDirectory {
    let wanted = url.standardizedFileURL.pathComponents
    guard let root else {
      return try walk(
        from: "/", components: Array(wanted.dropFirst()), create: create, hops: systemHops)
    }
    let base = root.standardizedFileURL.pathComponents
    guard wanted.count >= base.count, Array(wanted.prefix(base.count)) == base else {
      throw FileActionError.outside(path: url.path, root: root.path)
    }
    return try walk(
      from: resolved(root, create: create), components: Array(wanted.dropFirst(base.count)),
      create: create, hops: 0)
  }

  /// `root` with every link in its path resolved, made first when `create` says so.
  private static func resolved(_ root: URL, create: Bool) throws -> String {
    if create {
      try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }
    guard let real = realpath(root.path, nil) else {
      throw FileActionError.system(operation: "open", path: root.path, code: errno)
    }
    defer { free(real) }
    return String(cString: real)
  }

  private static func walk(
    from start: String, components: [String], create: Bool, hops: Int
  ) throws -> NoFollowDirectory {
    let startFD = open(start, O_SEARCH | O_CLOEXEC)
    guard startFD >= 0 else {
      throw FileActionError.system(operation: "open", path: start, code: errno)
    }
    var directory = NoFollowDirectory(fd: startFD, path: start)
    var index = 0
    var made = false
    while index < components.count {
      let name = components[index]
      if name == "/" || name == "." || name.isEmpty {
        index += 1
        continue
      }
      let fd = openat(directory.fd, name, O_SEARCH | O_NOFOLLOW | O_CLOEXEC)
      if fd >= 0 {
        directory = NoFollowDirectory(fd: fd, path: directory.child(name))
        index += 1
        made = false
        continue
      }
      let code = errno
      if let target = linkTarget(name, in: directory) {
        guard hops > 0, isSystemLink(name, in: directory) else {
          throw LinkRefused(path: directory.child(name), target: target)
        }
        // Carry on from the link's target, walked from `/` like any other path. Split by
        // hand: `standardizedFileURL` turns `/private/var` back into `/var`, the link
        // itself, and the walk would go round until its hops ran out.
        let via = target.hasPrefix("/") ? target : directory.child(target)
        let rest = components[(index + 1)...]
        let next = via.split(separator: "/").map(String.init)
        return try walk(from: "/", components: next + rest, create: create, hops: hops - 1)
      }
      if code == ENOENT, create, !made {
        guard mkdirat(directory.fd, name, 0o755) == 0 || errno == EEXIST else {
          throw FileActionError.system(
            operation: "make the folder", path: directory.child(name), code: errno)
        }
        made = true
        continue
      }
      throw FileActionError.system(operation: "open", path: directory.child(name), code: code)
    }
    return directory
  }

  /// A link owned by root, in a folder root owns and no one else can write: macOS's own
  /// (`/tmp`, `/var`, `/etc`), which no agent can plant.
  private static func isSystemLink(_ name: String, in directory: NoFollowDirectory) -> Bool {
    var link = stat()
    var folder = stat()
    guard fstatat(directory.fd, name, &link, AT_SYMLINK_NOFOLLOW) == 0,
      fstat(directory.fd, &folder) == 0
    else { return false }
    let othersWrite = Int(S_IWGRP) | Int(S_IWOTH)
    return link.st_uid == 0 && folder.st_uid == 0 && Int(folder.st_mode) & othersWrite == 0
  }

  /// Where the link `name` in `directory` leads, or nil when `name` is not a link.
  private static func linkTarget(_ name: String, in directory: NoFollowDirectory) -> String? {
    guard kind(of: name, in: directory) == .link else { return nil }
    var buffer = [CChar](repeating: 0, count: Int(PATH_MAX) + 1)
    let count = readlinkat(directory.fd, name, &buffer, Int(PATH_MAX))
    guard count >= 0 else { return "?" }
    return String(decoding: buffer.prefix(count).map { UInt8(bitPattern: $0) }, as: UTF8.self)
  }

  /// The error for a failed call on `name`: `LinkRefused` when a link is in the way.
  private static func failure(
    _ operation: String, _ name: String, in directory: NoFollowDirectory, code: Int32
  ) -> any Error {
    if let target = linkTarget(name, in: directory) {
      return LinkRefused(path: directory.child(name), target: target)
    }
    return FileActionError.system(operation: operation, path: directory.child(name), code: code)
  }

  // MARK: What is there

  /// What sits at `name` in `directory`, or nil when nothing does.
  package static func kind(of name: String, in directory: NoFollowDirectory) -> Kind? {
    var info = stat()
    guard fstatat(directory.fd, name, &info, AT_SYMLINK_NOFOLLOW) == 0 else { return nil }
    switch Int(info.st_mode) & Int(S_IFMT) {
    case Int(S_IFREG): return .file
    case Int(S_IFDIR): return .folder
    case Int(S_IFLNK): return .link
    default: return .other
    }
  }

  /// Whether `name` and `other` in `directory` are one entry (as on a case-insensitive disk,
  /// where `notes.txt` and `Notes.txt` are one name): both succeed an `fstatat` without
  /// following links, with the same device and inode, and the entry is a folder or has one
  /// link, so a hard link under the other case never passes as the same file.
  package static func isSameEntry(
    _ name: String, as other: String, in directory: NoFollowDirectory
  ) -> Bool {
    var first = stat()
    var second = stat()
    guard fstatat(directory.fd, name, &first, AT_SYMLINK_NOFOLLOW) == 0,
      fstatat(directory.fd, other, &second, AT_SYMLINK_NOFOLLOW) == 0,
      first.st_dev == second.st_dev, first.st_ino == second.st_ino
    else { return false }
    return Int(first.st_mode) & Int(S_IFMT) == Int(S_IFDIR) || first.st_nlink == 1
  }

  /// Throws `LinkRefused` when `name` in `directory` is a link.
  package static func refuseLink(_ name: String, in directory: NoFollowDirectory) throws {
    if let target = linkTarget(name, in: directory) {
      throw LinkRefused(path: directory.child(name), target: target)
    }
  }

  // MARK: Files

  /// Makes the file `name` in `directory` with `contents`, never over anything there
  /// (`EEXIST` when the name is taken, by a link too).
  package static func createFile(
    named name: String, in directory: NoFollowDirectory, contents: Data, mode: mode_t = 0o644
  ) throws {
    let fd = openat(directory.fd, name, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, mode)
    guard fd >= 0 else {
      throw FileActionError.system(operation: "create", path: directory.child(name), code: errno)
    }
    defer { close(fd) }
    do {
      try write(contents, to: fd, path: directory.child(name))
    } catch {
      unlinkat(directory.fd, name, 0)
      throw error
    }
  }

  /// Writes `contents` to `name` in `directory` atomically: a new file beside it, renamed
  /// over it. A link at `name` is refused, not replaced.
  package static func replaceFile(
    named name: String, in directory: NoFollowDirectory, contents: Data
  ) throws {
    try refuseLink(name, in: directory)
    let temporary = ".\(name).\(UUID().uuidString).tmp"
    try createFile(named: temporary, in: directory, contents: contents)
    guard renameat(directory.fd, temporary, directory.fd, name) == 0 else {
      let code = errno
      unlinkat(directory.fd, temporary, 0)
      throw FileActionError.system(operation: "save", path: directory.child(name), code: code)
    }
  }

  /// The contents of the file `name` in `directory`, or nil when there is none; a link, a
  /// folder or anything else that isn't a plain file is refused.
  package static func readFile(named name: String, in directory: NoFollowDirectory) throws -> Data? {
    // O_NONBLOCK: a pipe planted at the name can't hang the open.
    let fd = openat(directory.fd, name, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
    guard fd >= 0 else {
      let code = errno
      if code == ENOENT { return nil }
      throw failure("read", name, in: directory, code: code)
    }
    let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
    var info = stat()
    guard fstat(fd, &info) == 0, Int(info.st_mode) & Int(S_IFMT) == Int(S_IFREG) else {
      throw FileActionError.unsupported(path: directory.child(name))
    }
    return try handle.readToEnd() ?? Data()
  }

  private static func write(_ data: Data, to fd: Int32, path: String) throws {
    try data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
      var offset = 0
      while offset < raw.count {
        let written = Darwin.write(fd, raw.baseAddress! + offset, raw.count - offset)
        if written < 0 {
          if errno == EINTR { continue }
          throw FileActionError.system(operation: "write", path: path, code: errno)
        }
        offset += written
      }
    }
  }

  // MARK: Folders, renames, removals

  /// Makes the folder `name` in `directory`, never over anything there.
  package static func makeDirectory(named name: String, in directory: NoFollowDirectory) throws {
    guard mkdirat(directory.fd, name, 0o755) == 0 else {
      throw FileActionError.system(
        operation: "make the folder", path: directory.child(name), code: errno)
    }
  }

  /// Renames `name` to `newName` in `directory`; a link is moved as itself, never entered.
  /// `exclusive` never replaces what holds `newName` (`EEXIST` instead); otherwise it is
  /// replaced, as `rename(2)` does.
  package static func rename(
    _ name: String, to newName: String, in directory: NoFollowDirectory,
    exclusive: Bool = false
  ) throws {
    let flags = exclusive ? UInt32(RENAME_EXCL) : 0
    guard renameatx_np(directory.fd, name, directory.fd, newName, flags) == 0 else {
      throw FileActionError.system(operation: "rename", path: directory.child(name), code: errno)
    }
  }

  /// Removes the file or link `name` in `directory` (the link itself, never its target);
  /// nothing there is not an error.
  package static func removeFile(named name: String, in directory: NoFollowDirectory) throws {
    guard unlinkat(directory.fd, name, 0) == 0 || errno == ENOENT else {
      throw FileActionError.system(operation: "remove", path: directory.child(name), code: errno)
    }
  }

  // MARK: Copying

  /// Copies the file or folder `name` in `directory` beside itself as `copyName`, a
  /// folder with everything in it. Any link, at `name` or inside a folder, is refused; a
  /// folder is searched for one first. A copy that fails part way (a link planted since
  /// the search, an unreadable file, a full disk) is removed again, so none is left half
  /// made; a copy name already taken is `EEXIST`, and what holds it is left alone.
  package static func copyItem(
    named name: String, as copyName: String, in directory: NoFollowDirectory
  ) throws {
    try refuseLink(name, in: directory)
    if kind(of: name, in: directory) == .folder {
      try refuseLinks(inside: child(name, of: directory))
    }
    var made = false
    do {
      try copy(name, from: directory, as: copyName, into: directory, made: &made)
    } catch {
      if made { removeTree(copyName, in: directory) }
      throw error
    }
  }

  /// Removes `name` in `directory` and, for a folder, everything in it, through the
  /// handles: a link is removed as itself, never entered. What can't be removed stays.
  private static func removeTree(_ name: String, in directory: NoFollowDirectory) {
    guard kind(of: name, in: directory) == .folder else {
      unlinkat(directory.fd, name, 0)
      return
    }
    guard let folder = try? child(name, of: directory) else { return }
    // A folder copied in full has its original's mode, which may not let us empty it.
    var info = stat()
    if fstat(folder.fd, &info) == 0, Int(info.st_mode) & 0o700 != 0o700 {
      fchmod(folder.fd, 0o700)
    }
    for entry in (try? entries(of: folder)) ?? [] {
      removeTree(entry, in: folder)
    }
    unlinkat(directory.fd, name, AT_REMOVEDIR)
  }

  /// Throws `LinkRefused` for the first link anywhere inside `directory`.
  private static func refuseLinks(inside directory: NoFollowDirectory) throws {
    for entry in try entries(of: directory) {
      switch kind(of: entry, in: directory) {
      case .link: try refuseLink(entry, in: directory)
      case .folder: try refuseLinks(inside: child(entry, of: directory))
      default: break
      }
    }
  }

  private static func copy(
    _ name: String, from source: NoFollowDirectory, as copyName: String,
    into destination: NoFollowDirectory, made: inout Bool
  ) throws {
    var info = stat()
    guard fstatat(source.fd, name, &info, AT_SYMLINK_NOFOLLOW) == 0 else {
      throw FileActionError.system(operation: "read", path: source.child(name), code: errno)
    }
    let mode = mode_t(Int(info.st_mode) & 0o7777)
    switch Int(info.st_mode) & Int(S_IFMT) {
    case Int(S_IFLNK):
      throw LinkRefused(path: source.child(name), target: linkTarget(name, in: source) ?? "?")
    case Int(S_IFREG):
      let input = openat(source.fd, name, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
      guard input >= 0 else { throw failure("read", name, in: source, code: errno) }
      defer { close(input) }
      let output = openat(
        destination.fd, copyName, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, mode)
      guard output >= 0 else {
        throw FileActionError.system(
          operation: "create", path: destination.child(copyName), code: errno)
      }
      made = true
      defer { close(output) }
      let flags = copyfile_flags_t(COPYFILE_DATA | COPYFILE_STAT | COPYFILE_XATTR)
      guard fcopyfile(input, output, nil, flags) == 0 else {
        throw FileActionError.system(operation: "copy", path: source.child(name), code: errno)
      }
    case Int(S_IFDIR):
      guard mkdirat(destination.fd, copyName, 0o700) == 0 else {
        throw FileActionError.system(
          operation: "make the folder", path: destination.child(copyName), code: errno)
      }
      made = true
      let from = try child(name, of: source)
      let to = try child(copyName, of: destination)
      for entry in try entries(of: from) {
        var inner = false
        try copy(entry, from: from, as: entry, into: to, made: &inner)
      }
      fchmod(to.fd, mode)
    default:
      throw FileActionError.unsupported(path: source.child(name))
    }
  }

  /// The folder `name` in `directory`, opened without following a link.
  private static func child(_ name: String, of directory: NoFollowDirectory) throws
    -> NoFollowDirectory
  {
    let fd = openat(directory.fd, name, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
    guard fd >= 0 else { throw failure("open", name, in: directory, code: errno) }
    return NoFollowDirectory(fd: fd, path: directory.child(name))
  }

  /// The names in `directory`, without `.` and `..`.
  private static func entries(of directory: NoFollowDirectory) throws -> [String] {
    let fd = dup(directory.fd)
    guard fd >= 0 else {
      throw FileActionError.system(operation: "list", path: directory.path, code: errno)
    }
    guard let stream = fdopendir(fd) else {
      let code = errno
      close(fd)
      throw FileActionError.system(operation: "list", path: directory.path, code: code)
    }
    defer { closedir(stream) }
    var names: [String] = []
    while let entry = readdir(stream) {
      var raw = entry.pointee.d_name
      let length = Int(entry.pointee.d_namlen)
      let name = withUnsafeBytes(of: &raw) { String(decoding: $0.prefix(length), as: UTF8.self) }
      if name != "." && name != ".." { names.append(name) }
    }
    return names
  }
}
