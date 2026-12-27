import FXLog
import Foundation

/// The level FXMacroscope logs at (macs-19; fx-agents-arch's
/// `docs/2026-12-05-better-logging-design.md`), chosen once at launch.
///
/// - **The order:** `--log-level LEVEL` (or `--log-level=LEVEL`), then the environment's
///   `FX_LOG_LEVEL`, then `[macroscope] log-level` from the user's files, then info
/// - **Blank is unset:** an empty or blank value passes to the next source
/// - **An unknown word is an error at start,** naming the value (`UnknownLogLevel`);
///   so is a `--log-level` with no value after it (`MissingLogLevel`)
package enum AppLogLevel {
  package static let flag = "--log-level"
  package static let environmentKey = "FX_LOG_LEVEL"
  /// The program's name: its log folder is `logs/fx-macroscope/`.
  package static let program = "fx-macroscope"
  /// The `os.Logger` subsystem each line is copied to, so `log show` keeps working.
  package static let subsystem = "au.fjcp.fx-macroscope"

  /// `--log-level` given last, with no level after it.
  package struct MissingLogLevel: Error, Equatable, CustomStringConvertible {
    package init() {}
    package var description: String { "\(AppLogLevel.flag) needs a level (trace, debug, info, warning, error or critical)" }
  }

  /// The value `--log-level` gives in `arguments` (the program's name first); nil when
  /// it isn't there. The last one given wins.
  package static func flagValue(_ arguments: [String]) throws -> String? {
    var value: String?
    var rest = arguments.dropFirst()[...]
    while let argument = rest.popFirst() {
      if argument == flag {
        guard let next = rest.popFirst() else { throw MissingLogLevel() }
        value = next
      } else if argument.hasPrefix(flag + "=") {
        value = String(argument.dropFirst(flag.count + 1))
      }
    }
    return value
  }

  /// The level, from the flag, the environment and the config's `log-level`, in that order.
  package static func resolve(
    arguments: [String], environment: [String: String], config: String?
  ) throws -> LogLevel {
    let person = [try flagValue(arguments), environment[environmentKey]].compactMap { $0 }
      .first { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    return try LogLevel.resolve(flag: person, config: config)
  }

  /// The user's `[macroscope] log-level`: from `$(user-config)/macrospace.toml` and its
  /// `.local` alone, never a macrospace's files. A file that won't load says nothing here:
  /// the launch's data check names it.
  package static func configValue(userDirectory: URL = MacroSpaceConfig.userDirectory()) -> String? {
    let files = MacroSpaceConfig.files(userDirectory: userDirectory, macrospace: nil)
    return (try? MacroSpaceConfig.load(files: files))?.logLevel
  }
}

/// `[macroscope] composer-slow-after` (175625): there is no built-in value, so a missing one
/// is an error at start, naming the setting and the file.
package enum ComposerSlowAfter {
  package struct Missing: Error, CustomStringConvertible {
    package init() {}
    package var description: String {
      "`[\(MacroSpaceConfig.section)] \(MacroSpaceConfig.composerSlowAfterKey)` is not set "
        + "(seconds before a sending chip says \"sending (slow)\"); add it to "
        + "~/.config/fx-agents/macrospace.toml"
    }
  }

  /// The seconds, from the user's files alone; throws `Missing` when no file sets it, and
  /// the config's own error when a file won't load.
  package static func resolve(
    userDirectory: URL = MacroSpaceConfig.userDirectory()
  ) throws -> TimeInterval {
    let files = MacroSpaceConfig.files(userDirectory: userDirectory, macrospace: nil)
    guard let seconds = try MacroSpaceConfig.load(files: files).composerSlowAfter else {
      throw Missing()
    }
    return TimeInterval(seconds)
  }
}
