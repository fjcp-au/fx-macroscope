import MacroHarness

/// The sidebar's row icons, the human's picks (8 Nov, from arch's `sidebar-icon-options.png`):
/// outlines, in the icon column after the chevron's. Macromail's is `MacromailRow.symbol`,
/// a session's `SessionRowPresentation.kindSymbol`.
/// The macrospace's own is drawn, not a symbol: `ListIcon.macrospace`.
enum SidebarSymbols {
  /// The "(no macrospace)" window's root: a macrospace with no folder.
  static let anonymous = "circle.dashed"
  /// Its note where the Mailer row would be.
  static let mailNotMoved = "envelope"
  /// A level's "and N more" row (macs-12): the rows maha didn't send.
  static let more = "ellipsis"
  /// The Auditor row: the harness's audit log.
  static let audit = "lock.shield"
  /// The Providers row (item 092509): the Claude accounts and the emergency provider.
  static let providers = "person.2.circle"
  /// The MCP Servers row (item 091120): the servers the agents sign in to with OAuth.
  static let mcpServers = "puzzlepiece.extension"
  /// The Favourites section's heading.
  static let favourites = "star"
  static let folder = "folder"
  /// The scratch window's Notes row (macs-6).
  static let notes = "note.text"
  static let microspace = "cube"
  /// A plain folder in the "(no macrospace)" window, run as an anonymous microspace.
  static let plainFolder = folder
  static let agent = "sparkles"
  /// A shell is a worker: the cog, as its row's icon draws it (tour finding 90, item
  /// 135232).
  static let shell = "gearshape"
  /// A reminder's row (a scheduled prompt): the alarm clock, filled while Due or Waiting.
  static let reminder = "alarm"
  static let reminderFill = "alarm.fill"
  /// A declared process's row (item 074504): two cogs, a shell's cog doubled.
  static let process = "gearshape.2"
  static let processFill = "gearshape.2.fill"
  /// The unsandboxed shell's, always in the caution yellow (`StatusTone.caution`; the
  /// unsandboxed mark design, macs-10): it says so. The shield is the Audit trail's alone.
  static let unsandboxedShell = "exclamationmark.triangle.fill"
  /// Column 1's filled forms, drawn in the folders' blue (item 232958, the row icons
  /// design); column 0 keeps the plain ones.
  static let microspaceFill = "cube.fill"
  static let notesFill = "doc.text.fill"
  /// The navigation rows' filled forms (the navigation states design): filled while the
  /// row is on, outlined while off. Altered is the Audit trail's filled shield, in red.
  static let auditFill = "lock.shield.fill"
  static let providersFill = "person.2.circle.fill"
  static let mcpServersFill = "puzzlepiece.extension.fill"
  /// The Default Provider row (item 150511): a tick in a circle, filled while it sets one.
  static let defaultProvider = "checkmark.circle"
  static let defaultProviderFill = "checkmark.circle.fill"
}
