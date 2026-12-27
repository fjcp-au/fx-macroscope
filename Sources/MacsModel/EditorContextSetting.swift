import Foundation
import MicroProtocol

/// Whether messages carry the open editor or viewer (the chip above the composer, and
/// `editor_context` on a `line`). Off by default since v1.129.0 (the human, 15 Nov: to talk
/// about a file, talk to the file's own agent). Since macs-5 it is the macrospace config's
/// `[macroscope] send-editor-context` (`MacroSpaceConfig.sendEditorContext`), set by
/// asking an agent or by editing the file (⌘, opens the user's `macrospace.toml`); it was
/// the Settings window's toggle, a user default, before. The code stays, so on is exactly
/// the behaviour of v1.128.x.
package enum EditorContextSetting {
  /// The retired user default (the Settings window's toggle), migrated once.
  package static let legacyKey = "editorContext.send"

  /// `context` if the setting is on, else none.
  package static func allowed(_ context: EditorContext?, on: Bool) -> EditorContext? {
    on ? context : nil
  }

  /// The user's own macrospace config, `$(user-config)/macrospace.toml`: where ⌘, goes,
  /// and where the migration writes.
  package static func userFile(userDirectory: URL = MacroSpaceConfig.userDirectory()) -> URL {
    userDirectory.appendingPathComponent("macrospace.toml")
  }

  /// Carries the retired default over, once: on, it becomes `send-editor-context = true`
  /// in the user's `macrospace.toml` (made when there is none; a key already there is left
  /// as it is); either way the default goes, so this runs once. True when it wrote.
  @discardableResult
  package static func migrateDefault(
    _ defaults: UserDefaults = .standard,
    userDirectory: URL = MacroSpaceConfig.userDirectory(),
    fileManager: FileManager = .default
  ) throws -> Bool {
    guard defaults.object(forKey: legacyKey) != nil else { return false }
    let on = defaults.bool(forKey: legacyKey)
    var wrote = false
    if on {
      let file = userFile(userDirectory: userDirectory)
      let existing = fileManager.fileExists(atPath: file.path)
        ? try String(contentsOf: file, encoding: .utf8) : nil
      let section = existing.map { TopLevelTOML($0, table: MacroSpaceConfig.section) }
      if section?.has(MacroSpaceConfig.sendEditorContextKey) != true {
        try fileManager.createDirectory(at: userDirectory, withIntermediateDirectories: true)
        let text = ConfigTextEdit.set(
          existing, table: MacroSpaceConfig.section, key: MacroSpaceConfig.sendEditorContextKey,
          value: "true")
        try text.write(to: file, atomically: true, encoding: .utf8)
        wrote = true
      }
    }
    defaults.removeObject(forKey: legacyKey)
    return wrote
  }
}
