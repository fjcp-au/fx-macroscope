import AppKit
import MacsModel

/// Saves and restores every table's column widths (130530): AppKit keeps them in the app's
/// preferences under the table's autosave name. The main list and the suite pane's tables
/// all go through here, so they behave alike.
@MainActor
enum ColumnAutosave {
  /// The main list's base name, kept so widths saved before 130530 still apply.
  static let list = "au.fjcp.fx-macroscope.list-columns"
  /// The suite pane's tables.
  static let auditTrail = "au.fjcp.fx-macroscope.columns.audit-trail"
  static let microboxes = "au.fjcp.fx-macroscope.columns.microboxes"
  static let unread = "au.fjcp.fx-macroscope.columns.unread"

  /// `base` with the key of `model`'s macrospace: each macrospace keeps its own widths, the
  /// "(no macrospace)" window too. Nil for a window with neither yet (its columns are the
  /// defaults, unsaved).
  static func name(_ base: String, for model: AppModel) -> String? {
    let key = model.macrospace?.settingsKey ?? (model.anonymous != nil ? AnonymousMacroSpace.settingsKey : nil)
    return key.map { base + "." + $0 }
  }

  /// Saves and restores `table`'s columns under `name` (nil turns it off). Call it after
  /// the columns are added, so the saved widths apply to them; AppKit skips a saved column
  /// the table no longer has. Returns whether the name changed.
  @discardableResult
  static func apply(to table: NSTableView, name: String?) -> Bool {
    guard name != table.autosaveName else { return false }
    table.autosaveTableColumns = false
    table.autosaveName = name
    if name != nil { table.autosaveTableColumns = true }
    return true
  }
}
