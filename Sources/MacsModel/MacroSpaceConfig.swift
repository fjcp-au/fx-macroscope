import Foundation
import MacsSharedCore

/// The macrospace config (config v2, fx-agents-arch's `docs/config-v2-design.md`): what
/// FXMacroscope takes from the macrospace's config files, read to the same rules as
/// fx-macroharness and fx-macromail read them.
///
/// - **The files, broadest first:** `$(user-config)/macrospace.toml`, its
///   `macrospace.local.toml`, then the macrospace's `.macrospace/config.toml` and its
///   `config.local.toml`; a missing file says nothing
/// - **Each file says what it is:** `format = "fx-macrospace-config"` and `version = 2`;
///   one without them (an empty one too), or with another version, is an error naming it
/// - **`exclude`** (top level): the walk's patterns; the narrowest file that sets it wins,
///   taken whole, and `defaultExclude` when none does
/// - **`[macroscope]`:** FXMacroscope's own section, the narrower file winning key by key;
///   an unknown key in it is an error. Other programs' sections (`[macroharness]`) are
///   theirs, and left alone
/// - **`[macroscope] color`:** the window colour (`WindowColor`); a bad value is no error
///   (the macrospace still opens), only a warning (`colorProblem`) and no colour
/// - **`[macroscope.agent-colors]`:** pins, an agent's start stamp (quoted key) to a palette
///   name or `none` (`agentColors`, nil for `none`); a bad one is only a warning
///   (`agentColorProblems`) and no pin
/// - **`[macroscope] agent-color-default`:** `none` or `auto` (`agentColorDefault`, 144913): what
///   an agent with no pin gets; a bad value is a warning (`agentColorDefaultProblem`) and `auto`
/// - **`[macroscope] send-editor-context`:** whether messages carry the open editor or
///   viewer (`EditorContextSetting`; macs-5, replacing the Settings window's toggle); a
///   boolean, off when no file sets it; a value that is no boolean is no error, only a
///   warning (`sendEditorContextProblem`) and off, as for `color`
/// - **`[macroscope] log-level`:** the level FXMacroscope logs at (macs-19), a string kept
///   as written; the app reads it from the user's files alone, at launch (`AppLogLevel`),
///   so a macrospace's files may hold it to no effect
/// - **`[macroharness] resume`:** the one key of the harness's it reads, to show it
///   (`ResumeSetting`); the harness's other keys are its own. A value macs doesn't know is
///   not an error (the key is the harness's, which does its own check): it shows no choice
package struct MacroSpaceConfig: Hashable, Sendable {
  package init(
    exclude: [String] = defaultExclude, sharePort: Int? = nil, resume: ResumeSetting? = nil
  ) {
    self.exclude = exclude
    self.sharePort = sharePort
    self.resume = resume
  }

  package static let format = "fx-macrospace-config"
  package static let version = 2
  package static let section = "macroscope"
  package static let sharePortKey = "share-port"
  package static let colorKey = "color"
  package static let sendEditorContextKey = "send-editor-context"
  package static let logLevelKey = "log-level"
  package static let agentColorDefaultKey = "agent-color-default"
  package static let composerSlowAfterKey = "composer-slow-after"
  /// The keys `[macroscope]` may hold.
  package static let keys = [
    sharePortKey, colorKey, sendEditorContextKey, logLevelKey, agentColorDefaultKey,
    composerSlowAfterKey,
  ]

  /// Directory names the walk skips (fnmatch, case-sensitive).
  package var exclude: [String] = defaultExclude
  /// `[macroscope] share-port`: the port the window's harness listens on when it's
  /// shared with the phone. Nil when no file sets it, and the port saved from the
  /// window's last share (this Mac's settings) is used instead.
  package var sharePort: Int?
  /// `[macroscope] color`: the window's colour, nil when no file sets it, the narrowest
  /// sets `none`, or its value won't do (then `colorProblem` says why).
  package var color: WindowColor?
  /// The warning for a `color` value that won't do, from the narrowest file that sets
  /// the key; nil when it is fine or unset.
  package var colorProblem: String?
  /// `[macroscope.agent-colors]` (073538): pins, an agent's start stamp to a palette name;
  /// the narrower file wins key by key. A pin that won't do is left out, with a warning.
  /// A `none` pin is `.some(nil)`: that agent has no colour (144913).
  package var agentColors: [String: WindowColor.Name?] = [:]
  /// What an unpinned agent gets (144913): `auto`, the hash of its stamp, unless a file says `none`.
  package enum AgentColorDefault: String, Hashable, Sendable { case auto, none }
  /// `[macroscope] agent-color-default`: `auto` when no file sets it or its value won't do.
  package var agentColorDefault: AgentColorDefault = .auto
  /// The warning for an `agent-color-default` value that won't do, from the narrowest file
  /// that sets the key; nil when it is fine or unset.
  package var agentColorDefaultProblem: String?
  private var agentColorProblemsByKey: [String: String] = [:]
  /// The warnings for pins that won't do, from the narrowest files that set them.
  package var agentColorProblems: [String] {
    agentColorProblemsByKey.keys.sorted().compactMap { agentColorProblemsByKey[$0] }
  }
  package static let agentColorsTable = "\(section).agent-colors"
  /// `[macroscope] send-editor-context`: messages carry the open editor or viewer. Off
  /// when no file sets it.
  package var sendEditorContext = false
  /// The warning for a `send-editor-context` value that is no boolean, from the narrowest
  /// file that sets the key; nil when it is fine or unset.
  package var sendEditorContextProblem: String?
  /// `[macroscope] log-level`, as written: nil when no file sets it. The level's word is
  /// checked at launch (`AppLogLevel.resolve`), where an unknown one is an error.
  package var logLevel: String?
  /// `[macroscope] composer-slow-after`: seconds with no `queued` reply before a sending chip
  /// says "sending (slow)" (175625). Nil when no file sets it; the launch then refuses to start.
  package var composerSlowAfter: Int?
  /// `[macroharness] resume`: nil when no file sets it (the harness then resumes automatically).
  package var resume: ResumeSetting?
  /// The narrowest file that sets `[macroharness] resume` sets a value macs doesn't know (the
  /// harness checks its own key); `resume` is then nil, and no setting shows as chosen.
  package private(set) var resumeUnrecognised = false

  /// What a macrospace without `exclude` walks with: the design's own example.
  package static let defaultExclude = [".*", "__*", "node_modules", "target"]

  /// A config file that won't do: the file, `~`-abbreviated, and what's wrong with it.
  package struct Error: Swift.Error, Equatable, LocalizedError {
    package var file: String
    package var reason: String

    package init(_ file: URL, _ reason: String) {
      self.file = (file.path as NSString).abbreviatingWithTildeInPath
      self.reason = reason
    }

    package var errorDescription: String? { "\(file): \(reason)" }
  }

  // MARK: Where the files are

  /// `$(user-config)`: `$XDG_CONFIG_HOME/fx-agents/`, else `~/.config/fx-agents/`.
  package static func userDirectory(
    environment: [String: String] = ProcessInfo.processInfo.environment
  ) -> URL {
    let nonEmpty = { (name: String) in environment[name].flatMap { $0.isEmpty ? nil : $0 } }
    let base =
      nonEmpty("XDG_CONFIG_HOME").map { URL(fileURLWithPath: $0, isDirectory: true) }
      ?? URL(fileURLWithPath: nonEmpty("HOME") ?? NSHomeDirectory(), isDirectory: true)
      .appending(path: ".config", directoryHint: .isDirectory)
    return base.appending(path: "fx-agents", directoryHint: .isDirectory)
  }

  /// The files, broadest first: the user's, then the macrospace's at `macrospace`.
  package static func files(userDirectory: URL, macrospace: URL?) -> [URL] {
    let user = ["macrospace.toml", "macrospace.local.toml"].map {
      userDirectory.appendingPathComponent($0)
    }
    let space = macrospace.map { root in
      ["config.toml", "config.local.toml"].map {
        root.appendingPathComponent(MacroSpaceFolder.markerName).appendingPathComponent($0)
      }
    }
    return user + (space ?? [])
  }

  // MARK: Reading them

  /// The config `files` make, or the first thing wrong with one of them.
  package static func load(files: [URL], fileManager: FileManager = .default) throws -> MacroSpaceConfig {
    var config = MacroSpaceConfig()
    for file in files where fileManager.fileExists(atPath: file.path) {
      let text: String
      do {
        text = try String(contentsOf: file, encoding: .utf8)
      } catch {
        throw Error(file, "can't read it: \(error.localizedDescription)")
      }
      do {
        try config.apply(text)
      } catch let reason as Reason {
        throw Error(file, reason.text)
      }
    }
    return config
  }

  /// What's wrong with one file, before it's named.
  package struct Reason: Swift.Error {
    package var text: String
    package init(_ text: String) { self.text = text }
  }

  /// One file's settings over those of the files before it.
  package mutating func apply(_ text: String) throws {
    let top = TopLevelTOML(text)
    try Self.checkVersion(top)
    if top.has("exclude") {
      guard let exclude = top.strings("exclude") else {
        throw Reason("`exclude` is a list of patterns (strings)")
      }
      self.exclude = exclude
    }
    // `[macroharness] resume` is the harness's key, which checks its own value: a value macs
    // doesn't know is no error here (it would take `exclude` and `share-port` down with
    // it), only a setting macs can't show (`resumeUnrecognised`). The dotted form at the
    // top level, `macroharness.resume = …`, is the same key.
    let resumeKey = "\(ResumeSetting.table).\(ResumeSetting.key)"
    var resumeText = top.has(resumeKey) ? top.string(resumeKey) : nil
    var resumeSet = top.has(resumeKey)
    if top.tables.contains(ResumeSetting.table) {
      let harness = TopLevelTOML(text, table: ResumeSetting.table)
      if harness.has(ResumeSetting.key) {
        resumeText = harness.string(ResumeSetting.key)
        resumeSet = true
      }
    }
    if resumeSet {
      resume = resumeText.flatMap(ResumeSetting.init(rawValue:))
      resumeUnrecognised = resume == nil
    }
    if top.tables.contains(Self.agentColorsTable) { applyAgentColors(text) }
    guard top.tables.contains(Self.section) else { return }
    let section = TopLevelTOML(text, table: Self.section)
    for key in section.keys {
      guard Self.keys.contains(key) else {
        throw Reason(
          "[\(Self.section)] has no key `\(key)` (its keys: \(Self.keys.joined(separator: ", ")))")
      }
    }
    if section.has(Self.sharePortKey) {
      guard let port = section.integer(Self.sharePortKey), (1...65535).contains(port) else {
        throw Reason("[\(Self.section)] `\(Self.sharePortKey)` is a port, a number from 1 to 65535")
      }
      sharePort = port
    }
    if section.has(Self.composerSlowAfterKey) {
      guard let seconds = section.integer(Self.composerSlowAfterKey), seconds > 0 else {
        throw Reason(
          "[\(Self.section)] `\(Self.composerSlowAfterKey)` is a number of seconds above 0")
      }
      composerSlowAfter = seconds
    }
    if section.has(Self.logLevelKey) {
      guard let level = section.string(Self.logLevelKey) else {
        throw Reason("[\(Self.section)] `\(Self.logLevelKey)` is a level, a string such as \"debug\"")
      }
      // A blank value is unset: a broader file's level stands.
      if !level.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { logLevel = level }
    }
    // A bad colour, or a switch that is no boolean, is a warning, not an error: it would
    // stop the macrospace opening over a minor key (arch, 24 Nov; macs-5's review, 27 Nov).
    // A narrower file's value replaces the warning too.
    if section.has(Self.sendEditorContextKey) {
      if let on = section.bool(Self.sendEditorContextKey) {
        sendEditorContext = on
        sendEditorContextProblem = nil
      } else {
        sendEditorContext = false
        sendEditorContextProblem =
          "[\(Self.section)] `\(Self.sendEditorContextKey)` is true or false; it is off"
      }
    }
    if section.has(Self.agentColorDefaultKey) {
      let word = section.string(Self.agentColorDefaultKey)?
        .trimmingCharacters(in: .whitespaces).lowercased()
      if let word, let value = AgentColorDefault(rawValue: word) {
        agentColorDefault = value
        agentColorDefaultProblem = nil
      } else {
        agentColorDefault = .auto
        agentColorDefaultProblem =
          "[\(Self.section)] `\(Self.agentColorDefaultKey)` is \"none\" or \"auto\"; it is \"auto\""
      }
    }
    if section.has(Self.colorKey) {
      let text = section.string(Self.colorKey)
      if let text, let parsed = WindowColor.parse(text) {
        color = parsed
        colorProblem = nil
      } else {
        color = nil
        colorProblem =
          "[\(Self.section)] " + WindowColor.problem(key: Self.colorKey, value: text ?? "…")
      }
    }
  }

  /// One file's `[macroscope.agent-colors]` pins; a bad name or value is a warning, never an error.
  private mutating func applyAgentColors(_ text: String) {
    let table = TopLevelTOML(text, table: Self.agentColorsTable)
    for rawKey in table.keys {
      let stamp = Self.unquotedKey(rawKey)
      // `none`, or the palette's names only (core and extras, design D3); a system name,
      // `#hex` and the rest are no pin.
      if let parsed = table.string(rawKey).flatMap(WindowColor.parse),
        parsed == nil || Self.isPaletteName(parsed)
      {
        if case .named(let name)? = parsed {
          agentColors[stamp] = .some(name)
        } else {
          agentColors[stamp] = .some(nil)
        }
        agentColorProblemsByKey[stamp] = nil
      } else {
        // A bad pin is ignored: a broader file's good pin for the stamp stands.
        agentColorProblemsByKey[stamp] =
          "[\(Self.agentColorsTable)] `\(stamp)` is not a colour name such as \"vermilion\", or \"none\"; it is ignored"
      }
    }
  }

  private static func isPaletteName(_ color: WindowColor?) -> Bool {
    guard case .named(let name)? = color else { return false }
    return name.isPalette
  }

  private static func unquotedKey(_ key: String) -> String {
    guard key.count >= 2, let first = key.first, first == "\"" || first == "'", key.last == first
    else { return key }
    return String(key.dropFirst().dropLast())
  }

  /// The file's `format` and `version` lines, checked as fx-macroharness checks them.
  package static func checkVersion(_ top: TopLevelTOML) throws {
    let format = top.string("format")
    let version = top.integer("version")
    let header = "`format = \"\(Self.format)\"` and `version = \(Self.version)`"
    switch (format, version) {
    case (Self.format, Self.version):
      return
    case (nil, nil):
      throw Reason("it needs \(header) at the top")
    case (Self.format, let other?):
      throw Reason(
        "version \(other), but this FXMacroscope reads only version \(Self.version); \(other > Self.version ? "update FXMacroscope to open it" : "it needs `version = \(Self.version)`")")
    case (Self.format, nil):
      throw Reason("no `version`: it needs `version = \(Self.version)`")
    case (let other?, _):
      throw Reason("`format = \"\(other)\"` isn't a macrospace config (\(header))")
    case (nil, _?):
      throw Reason("no `format`: it needs `format = \"\(Self.format)\"`")
    }
  }
}
