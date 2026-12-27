import MacsSharedCore

/// The marks an orphaned file conversation puts on its row (v1.104.0). A file's live agent
/// is an attached agent's row since 103935, with its session's marks.
enum FileConversationMark {
  /// An orphan's row icon.
  static let orphanSymbol = "bubble.left.and.exclamationmark.bubble.right"
  /// A lost package agent's: the broken-link mark FXIsoscope shows too (`HarnessRowText
  /// .lostSymbol`); SF Symbols has no `link.slash`.
  static let lostSymbol = "personalhotspot.slash"

  static func orphanSymbol(_ orphan: FileOrphan) -> String {
    orphan.package == nil ? orphanSymbol : lostSymbol
  }

  static func orphanHelp(_ orphan: FileOrphan) -> String {
    if orphan.package != nil {
      return "\(orphan.path)\n" + AgentPackageNotice.lost.message
    }
    return "\(orphan.path)\nThe file is gone: its agent is orphaned. Drag it onto a file, or Relink to File… from its menu"
  }
}
