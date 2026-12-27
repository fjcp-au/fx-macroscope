import Darwin
import Foundation
import MacsSharedCore

/// A macrospace (restructuring 9): a folder holding `.macrospace/config.toml`, whose
/// microspaces are found by walking it. MACS reads its config (`MacroSpaceConfig`, config
/// v2: the user's files and the macrospace's, layered) and writes it only once, when
/// File › New Macrospace… makes the folder a macrospace (`create`). The sidebar's state
/// is this Mac's settings (`MacroSpaceSettings`), never a file in the macrospace
/// (fx-agents-arch's `docs/macrospace-design.md`).
package struct MacroSpaceFolder: Hashable, Sendable {
  package init(root: URL, config: Config) {
    self.root = root
    self.config = config
  }

  package static let markerName = ".macrospace"
  package static let configName = "config.toml"

  /// The folder itself, standardized and symlink-resolved: a macrospace's identity.
  package let root: URL
  package let config: Config

  /// The config, layered from the user's files and the macrospace's.
  package typealias Config = MacroSpaceConfig

  package enum Error: Swift.Error, Equatable, LocalizedError {
    case noMarker(URL)
    /// A config file won't do: it names the file and what's wrong.
    case config(MacroSpaceConfig.Error)
    case exists(URL)
    case unwritable(URL, String)

    package var errorDescription: String? {
      switch self {
      case .noMarker(let url):
        "“\(url.lastPathComponent)” isn't a macrospace: it has no .macrospace/config.toml."
      case .config(let error):
        "The macrospace's config won't do. \(error.file): \(error.reason)"
      case .exists(let url):
        "“\(url.lastPathComponent)” already has a .macrospace folder."
      case .unwritable(let url, let reason):
        "“\(url.lastPathComponent)” couldn't be made a macrospace: \(reason)"
      }
    }
  }

  /// The folder's name, as the window's title shows it.
  package var name: String { root.lastPathComponent }

  /// The per-Mac key for this macrospace (its settings): `local:` and the path.
  package var settingsKey: String { Self.settingsKey(for: root) }

  /// The settings key of the macrospace at `root` (standardized and symlink-resolved).
  package static func settingsKey(for root: URL) -> String { "local:\(root.path)" }

  /// Reads `root`'s config, layered over the user's (`userDirectory`, `$(user-config)`).
  /// Fails when there's no marker, or a file won't read or isn't version 2.
  package static func open(
    _ url: URL, userDirectory: URL = MacroSpaceConfig.userDirectory(),
    fileManager: FileManager = .default
  ) throws -> MacroSpaceFolder {
    let root = url.standardizedFileURL.resolvingSymlinksInPath()
    let file = root.appendingPathComponent(markerName).appendingPathComponent(configName)
    guard fileManager.fileExists(atPath: file.path) else { throw Error.noMarker(root) }
    do {
      let config = try MacroSpaceConfig.load(
        files: MacroSpaceConfig.files(userDirectory: userDirectory, macrospace: root),
        fileManager: fileManager)
      return MacroSpaceFolder(root: root, config: config)
    } catch let error as MacroSpaceConfig.Error {
      throw Error.config(error)
    }
  }

  /// The nearest folder at or above `path` holding `.macrospace/`, as fx-macromail finds it.
  package static func root(containing path: URL, fileManager: FileManager = .default) -> URL? {
    var components = path.standardizedFileURL.resolvingSymlinksInPath().pathComponents
    while !components.isEmpty {
      let dir = URL(fileURLWithPath: NSString.path(withComponents: components), isDirectory: true)
      var isDirectory: ObjCBool = false
      let marker = dir.appendingPathComponent(markerName).path
      if fileManager.fileExists(atPath: marker, isDirectory: &isDirectory), isDirectory.boolValue {
        return dir.standardizedFileURL
      }
      components.removeLast()
    }
    return nil
  }

  // MARK: Making one (File › New Macrospace…)

  /// The config a new macrospace gets: the design's own example.
  package static let defaultConfigText = """
    # This folder is a macrospace: its microspaces are found by walking it.
    format  = "fx-macrospace-config"
    version = 2

    # Directories whose names match any of these patterns (fnmatch, case-sensitive) are not walked.
    exclude = [
        ".*",
        "__*",
        "node_modules",
        "target",
    ]

    """

  /// Whether `url` has a `.macrospace/` already (a file of that name counts too: either
  /// way, nothing is written over it).
  package static func hasMarker(_ url: URL, fileManager: FileManager = .default) -> Bool {
    fileManager.fileExists(atPath: url.appendingPathComponent(markerName).path)
  }

  /// Makes `url` a macrospace: `.macrospace/config.toml` with `defaultConfigText`. The time
  /// MACS writes a config.toml (File › New Macrospace…, and the scratch macrospace's first
  /// launch, `ScratchSpace.ensureMacrospace`), so never where `.macrospace` exists.
  @discardableResult
  package static func create(
    at url: URL, userDirectory: URL = MacroSpaceConfig.userDirectory(),
    fileManager: FileManager = .default
  ) throws -> MacroSpaceFolder {
    let root = url.standardizedFileURL.resolvingSymlinksInPath()
    guard !hasMarker(root, fileManager: fileManager) else { throw Error.exists(root) }
    let marker = root.appendingPathComponent(markerName)
    do {
      try fileManager.createDirectory(at: marker, withIntermediateDirectories: false)
      try defaultConfigText.write(
        to: marker.appendingPathComponent(configName), atomically: true, encoding: .utf8)
    } catch {
      throw Error.unwritable(root, error.localizedDescription)
    }
    return try open(root, userDirectory: userDirectory, fileManager: fileManager)
  }

  /// The nearest macrospace strictly above `url`, if any.
  package static func root(above url: URL, fileManager: FileManager = .default) -> URL? {
    let path = url.standardizedFileURL.resolvingSymlinksInPath()
    guard path.pathComponents.count > 1 else { return nil }
    return root(containing: path.deletingLastPathComponent(), fileManager: fileManager)
  }

  /// The first folder strictly below `url` holding `.macrospace/`, found the way a
  /// macrospace there would walk (default excludes, no symlinks, never inside a
  /// microspace). Bounded: it gives up after `budget` folders, so picking a folder as
  /// big as a home directory can't stall the app.
  package static func macrospace(
    below url: URL, budget: Int = 20_000, fileManager: FileManager = .default
  ) -> URL? {
    let root = url.standardizedFileURL.resolvingSymlinksInPath()
    var queue = [root]
    var visited = 0
    while !queue.isEmpty, visited < budget {
      let dir = queue.removeFirst()
      visited += 1
      for child in subdirectories(of: dir, fileManager: fileManager) {
        let name = child.lastPathComponent
        guard !Config.defaultExclude.contains(where: { fnmatch($0, name, 0) == 0 }) else {
          continue
        }
        if hasMarker(child, fileManager: fileManager) { return child }
        if !isMicroSpace(child, fileManager: fileManager) { queue.append(child) }
      }
    }
    return nil
  }

  // MARK: The walk

  /// The macrospace's microspaces, in walk order: from the root in name order, never
  /// following symlinks, skipping excluded names, and never going inside a microspace.
  /// The root itself is never one (its `.macrospace/` is what makes it a macrospace).
  package func walk(fileManager: FileManager = .default) -> [URL] {
    var found: [URL] = []
    visit(root, into: &found, fileManager: fileManager)
    return found
  }

  private func visit(_ dir: URL, into found: inout [URL], fileManager: FileManager) {
    for child in Self.subdirectories(of: dir, fileManager: fileManager)
    where !isExcluded(child.lastPathComponent) {
      if Self.isMicroSpace(child, fileManager: fileManager) {
        found.append(child)
      } else {
        visit(child, into: &found, fileManager: fileManager)
      }
    }
  }

  /// Whether the walk skips a directory called `name`.
  package func isExcluded(_ name: String) -> Bool {
    config.exclude.contains { fnmatch($0, name, 0) == 0 }
  }

  /// The real (not symlinked) subdirectories of `dir`, in name order (code-point order,
  /// as fx-macromail sorts them).
  package static func subdirectories(of dir: URL, fileManager: FileManager) -> [URL] {
    let names = (try? fileManager.contentsOfDirectory(atPath: dir.path)) ?? []
    return names.sorted { $0.unicodeScalars.lexicographicallyPrecedes($1.unicodeScalars) }
      .map { dir.appendingPathComponent($0) }
      .filter { isRealDirectory($0, fileManager: fileManager) }
  }

  /// A directory, and not a symlink to one.
  package static func isRealDirectory(_ url: URL, fileManager: FileManager) -> Bool {
    guard let attributes = try? fileManager.attributesOfItem(atPath: url.path) else { return false }
    return attributes[.type] as? FileAttributeType == .typeDirectory
  }

  package static func isMicroSpace(_ dir: URL, fileManager: FileManager) -> Bool {
    MicroSpaceValidator.markerNames.contains {
      isRealDirectory(dir.appendingPathComponent($0), fileManager: fileManager)
    }
  }

  /// Whether `path` is the root or inside it.
  package func contains(_ path: URL) -> Bool {
    let candidate = path.standardizedFileURL.resolvingSymlinksInPath().path
    let base = root.path
    return candidate == base || candidate.hasPrefix(base == "/" ? "/" : base + "/")
  }

  // MARK: The sidebar's state (this Mac's settings since config v2)

  /// What the sidebar keeps per macrospace, in this Mac's settings
  /// (`MacroSpaceSettings.sidebar(for:)`).
  package struct SidebarState: Equatable, Sendable {
    package init(
      collapsed: Set<String> = [],
      expanded: Set<String> = [],
      agentFilter: AgentFilter = .standard,
      showsHiddenFiles: Bool = false,
      showsServices: Bool = true,
      showsIdleAgents: Bool = false,
      root: String = MacroSpaceTree.rootKey
    ) {
      self.collapsed = collapsed
      self.expanded = expanded
      self.agentFilter = agentFilter
      self.showsHiddenFiles = showsHiddenFiles
      self.showsServices = showsServices
      self.showsIdleAgents = showsIdleAgents
      self.root = root
    }

    /// The collapsed rows among those open by default (the folders on the way to
    /// microspaces, the microspaces, the folders sessions work in), as paths relative to
    /// the root (`MacroSpaceTree`'s keys, `.` for the root itself).
    package var collapsed: Set<String> = []
    /// The opened rows among those closed by default: the folders no session works in
    /// (v1.100.0).
    package var expanded: Set<String> = []
    /// The agents filter (macs-8, the panel's filter design D1): Selected, Active or All;
    /// All unless saved otherwise.
    package var agentFilter = AgentFilter.standard
    /// View › Show Hidden Files (D5): dot files and git-ignored ones listed, dimmed.
    package var showsHiddenFiles = false
    /// View › Show or Hide Services (item 133730): both Services groups listed;
    /// on until he turns it off.
    package var showsServices = true
    /// View › Show Idle Agents (003050): Active lists idle agents too; off until he turns it on.
    package var showsIdleAgents = false
    /// The list's root (macs-3, the Finder look): the folder or microspace column 1
    /// lists, as a `MacroSpaceTree` key; the macrospace (`.`) until one's chosen.
    package var root = MacroSpaceTree.rootKey
  }
}

/// The `key = value` pairs of a TOML file's top level (before its first table header), or
/// of one `[table]`, read leniently: basic and literal strings, integers, booleans and
/// arrays of strings (which may span lines). Anything else is skipped. Enough for the
/// config files MACS reads.
package struct TopLevelTOML {
  private var raw: [String: String] = [:]
  /// The keys in the order they come.
  package private(set) var keys: [String] = []
  /// The table headers the file has (`[mail]` as `mail`), in order.
  package private(set) var tables: [String] = []

  /// The top level of `text`, or with `table`, that table's pairs.
  package init(_ text: String, table: String? = nil) {
    var pendingKey: String?
    var pending = ""
    var inside = table == nil
    // Any newline: in Swift "\r\n" is one Character, not "\n", so a split on "\n" alone
    // would leave a CRLF file as a single line.
    for rawLine in text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline) {
      let line = Self.uncommented(String(rawLine)).trimmingCharacters(in: .whitespaces)
      if let key = pendingKey {
        pending += " " + line
        if line.contains("]") {
          if inside { raw[key] = pending }
          pendingKey = nil
        }
        continue
      }
      if line.isEmpty { continue }
      if line.hasPrefix("[") {
        let name = line.trimmingCharacters(in: CharacterSet(charactersIn: "[] "))
        tables.append(name)
        inside = name == table
        continue
      }
      guard let equals = line.firstIndex(of: "=") else { continue }
      let key = line[..<equals].trimmingCharacters(in: .whitespaces)
      let value = line[line.index(after: equals)...].trimmingCharacters(in: .whitespaces)
      if value.hasPrefix("["), !value.contains("]") {
        pendingKey = key
        pending = value
      } else if inside {
        raw[key] = value
      }
      if inside, !keys.contains(key) { keys.append(key) }
    }
  }

  /// Whether `key` is set (to anything).
  package func has(_ key: String) -> Bool { raw[key] != nil }

  package func string(_ key: String) -> String? {
    raw[key].flatMap(Self.unquoted)
  }

  package func bool(_ key: String) -> Bool? {
    switch raw[key] {
    case "true": true
    case "false": false
    default: nil
    }
  }

  package func integer(_ key: String) -> Int? {
    raw[key].flatMap { Int($0.replacingOccurrences(of: "_", with: "")) }
  }

  package func strings(_ key: String) -> [String]? {
    guard let value = raw[key], value.hasPrefix("["), value.hasSuffix("]") else { return nil }
    let inner = value.dropFirst().dropLast()
    var items: [String] = []
    var current = ""
    var quote: Character?
    for character in inner {
      if let open = quote {
        if character == open {
          items.append(current)
          current = ""
          quote = nil
        } else {
          current.append(character)
        }
      } else if character == "\"" || character == "'" {
        quote = character
      }
    }
    return items
  }

  /// A quoted string's contents; nil for anything unquoted.
  private static func unquoted(_ value: String) -> String? {
    guard value.count >= 2, let first = value.first, first == "\"" || first == "'",
      value.last == first
    else { return nil }
    return String(value.dropFirst().dropLast())
  }

  /// The line without a `#` comment outside quotes.
  package static func uncommented(_ line: String) -> String {
    var quote: Character?
    for index in line.indices {
      let character = line[index]
      if let open = quote {
        if character == open { quote = nil }
      } else if character == "\"" || character == "'" {
        quote = character
      } else if character == "#" {
        return String(line[..<index])
      }
    }
    return line
  }
}
