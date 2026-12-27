import Foundation

/// The providers the Provider menu offers (macs-4), read from MICA's own config chain, the
/// user's `microspace.toml` then `microspace.local.toml` in `$(user-config)`, then the
/// macrospace's two in `$(macrospace-config)` (ae-macs-1: the macrospace level of the
/// every-asset design), as MICA has no command that lists them yet. A provider is an
/// `[inference.providers.NAME]` table; a shorthand is one with a `provider =` key (it names
/// a provider and one of its models).
/// The default is `[inference] provider`, the local file's winning. A file that is missing
/// or unreadable adds nothing.
package struct ProviderChoices: Equatable, Sendable {
  /// The real providers, in the order the files first name them.
  package var providers: [String] = []
  /// The shorthands, in the same order.
  package var shorthands: [String] = []
  /// `[inference] provider`: a provider's or a shorthand's name; nil when unset.
  package var defaultName: String?
  /// `[inference] provider` as the user's files set it (the global default); nil when unset.
  package var globalName: String?
  /// `[inference] provider` as the macrospace's files set it; nil when they set none.
  package var macrospaceName: String?
  /// The macrospace file that sets `macrospaceName` (`microspace.local.toml`); nil when none.
  package var macrospaceFile: String?

  /// Where a default is set (150511): the user's files, or one macrospace's.
  package enum Level: Sendable, Equatable {
    case global
    case macrospace
  }

  package static let files = ["microspace.toml", "microspace.local.toml"]
  static let prefix = "inference.providers."

  package init(
    providers: [String] = [], shorthands: [String] = [], defaultName: String? = nil,
    globalName: String? = nil, macrospaceName: String? = nil, macrospaceFile: String? = nil
  ) {
    self.providers = providers
    self.shorthands = shorthands
    self.defaultName = defaultName
    self.globalName = globalName
    self.macrospaceName = macrospaceName
    self.macrospaceFile = macrospaceFile
  }

  /// The files, broadest first: `userDirectory`'s, then those in the `.macrospace/` of the
  /// macrospace at `macrospace`, where there is one.
  package static func urls(userDirectory: URL, macrospace: URL? = nil) -> [URL] {
    let space = macrospace.map {
      $0.appending(path: MacroSpaceFolder.markerName, directoryHint: .isDirectory)
    }
    return [userDirectory, space].compactMap { $0 }.flatMap { dir in
      files.map { dir.appending(path: $0) }
    }
  }

  /// The choices in the files `urls` names.
  package static func read(userDirectory: URL, macrospace: URL? = nil) -> ProviderChoices {
    let user = urls(userDirectory: userDirectory).compactMap {
      try? String(contentsOf: $0, encoding: .utf8)
    }
    let space = macrospace.map { root in
      let own = urls(userDirectory: userDirectory, macrospace: root).dropFirst(files.count)
      return own.compactMap { url in
        (try? String(contentsOf: url, encoding: .utf8)).map { (url.lastPathComponent, $0) }
      }
    }
    return parse(user, macrospace: space ?? [])
  }

  /// The choices in `texts`, broadest first (the user's files), then the macrospace's files,
  /// each with its file name, which `macrospaceFile` reports.
  package static func parse(
    _ texts: [String], macrospace: [(file: String, text: String)] = []
  ) -> ProviderChoices {
    var choices = ProviderChoices()
    // The files' tables merge, as MICA reads them: a `provider =` in either makes a shorthand.
    var order: [String] = []
    var isShorthand: [String: Bool] = [:]
    let all =
      texts.map { (file: String?.none, text: $0) }
      + macrospace.map { (file: String?.some($0.file), text: $0.text) }
    for (fileName, text) in all {
      let file = TopLevelTOML(text)
      for table in file.tables where table.hasPrefix(prefix) {
        let name = String(table.dropFirst(prefix.count))
        // A provider's models (`NAME.models.MODEL`) are not providers.
        guard !name.isEmpty, !name.contains(".") else { continue }
        if !order.contains(name) { order.append(name) }
        let has = TopLevelTOML(text, table: table).has("provider")
        isShorthand[name] = (isShorthand[name] ?? false) || has
      }
      if let name = TopLevelTOML(text, table: "inference").string("provider") {
        choices.defaultName = name
        if let fileName {
          choices.macrospaceName = name
          choices.macrospaceFile = fileName
        } else {
          choices.globalName = name
        }
      }
    }
    choices.providers = order.filter { isShorthand[$0] != true }
    choices.shorthands = order.filter { isShorthand[$0] == true }
    return choices
  }

  /// One row of the Providers pane's radio list (macs-50, the providers-screen design's macs-e).
  package struct Row: Equatable, Sendable {
    package let name: String
    package let isShorthand: Bool
    /// It is the list's level's own default: its mark is filled.
    package let isChosen: Bool
    /// The first shorthand after MICA's providers: a thin divider goes above it.
    package let followsDivider: Bool
    /// The macrospace list's "Global default (NAME)" row: a click clears the macrospace's own.
    package var isFollowGlobal = false
  }

  /// What a click runs.
  package enum Action: Equatable, Sendable {
    case set(String)
    case unset
  }

  /// The default of `level`'s own files.
  package func name(at level: Level) -> String? {
    level == .global ? globalName : macrospaceName
  }

  /// The radio list's rows: MICA's providers, then the shorthands, with `level`'s own default
  /// chosen. The macrospace list opens with the "Global default" row, chosen while the
  /// macrospace sets none.
  package func rows(_ level: Level) -> [Row] {
    let chosen = name(at: level)
    let first = providers.isEmpty ? nil : shorthands.first
    let list =
      providers.map {
        Row(name: $0, isShorthand: false, isChosen: $0 == chosen, followsDivider: false)
      }
      + shorthands.map {
        Row(name: $0, isShorthand: true, isChosen: $0 == chosen, followsDivider: $0 == first)
      }
    guard level == .macrospace else { return list }
    let follow = Row(
      name: "", isShorthand: false, isChosen: macrospaceName == nil, followsDivider: false,
      isFollowGlobal: true)
    return [follow] + list
  }

  /// What a click on `row` runs at `level`: nil for the chosen row, which runs nothing.
  package func action(_ row: Row, _ level: Level) -> Action? {
    if row.isChosen { return nil }
    return row.isFollowGlobal ? .unset : .set(row.name)
  }

  /// The command that makes `name` the default at the user level, or of `macrospace`'s (150511).
  package static func setDefaultCommand(_ name: String, macrospace: URL? = nil) -> String {
    "\(LaunchCommand.microAgentCommand) --set-default-provider \(ShellQuote.quote(name))"
      + levelFlag(macrospace)
  }

  /// The command that clears the default of `macrospace`'s level, or of the user's.
  package static func unsetDefaultCommand(macrospace: URL? = nil) -> String {
    "\(LaunchCommand.microAgentCommand) --unset-default-provider" + levelFlag(macrospace)
  }

  private static func levelFlag(_ macrospace: URL?) -> String {
    macrospace.map { " --macrospace \(ShellQuote.quote($0.path))" } ?? ""
  }
}
