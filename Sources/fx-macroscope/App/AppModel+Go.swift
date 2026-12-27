import Foundation
import MacsModel
import MacsSharedCore
import MicroProtocol

/// Column 0's fixed rows (macs-3, fx-agents-arch's Finder look design, "The Go menu"): the
/// suite's own places, each also a Favourites entry. The AppKit Go menu lists none of them
/// since 30 Nov; it keeps Back, Forward and the tabs.
///
/// - **The macrospace** becomes column 1's root.
/// - **The Mailer, the Pacer, the Auditor, Providers, MCP Servers, the Resumer and the Locator** show their pane in columns 2 onward; column 1 keeps its root.
/// - **Providers** (item 092509) is always there: with no figures its row is greyed.
/// - **MCP Servers** (item 091120) is always there: with no servers its row is off.
/// - **The Locator** (tour finding 14) is always there: with no source its row is quiet.
/// - **A place the window hasn't got** has no row in column 0.
extension AppModel {
  /// One of the suite's places, in column 0's order.
  enum GoPlace: CaseIterable {
    case macrospace, macromail, pacer, audit, providers, mcpServers, resuming, location, defaultProvider

    /// The row's title.
    var title: String {
      switch self {
      case .macrospace: "Macrospace"
      case .macromail: MacromailRow.title
      case .pacer: "Pacer"
      case .audit: AuditSidebarRow.title
      case .providers: ProvidersRow.title
      case .mcpServers: McpServersRow.title
      case .resuming: ResumingSidebarRow.title
      case .location: LocationRow.title
      case .defaultProvider: DefaultProviderRow.title
      }
    }

    /// Its name in a Favourites entry (`FavouriteFolders`); every place has one, Resuming's
    /// included (item 124253: an ordinary favourite).
    var favouriteName: String {
      switch self {
      case .macrospace: "macrospace"
      case .macromail: "macromail"
      case .pacer: "pacer"
      case .audit: "audit"
      case .providers: "providers"
      case .mcpServers: "mcp-servers"
      case .resuming: "resuming"
      case .location: "location"
      case .defaultProvider: "default-provider"
      }
    }

    /// Its Favourites entry (`place:<name>`).
    @MainActor var favouriteEntry: String { FavouriteFolders.entry(place: favouriteName) }

    /// The row's id in the selection; nil for the macrospace, which is a root, not a row.
    @MainActor var rowID: AnyHashable? {
      switch self {
      case .macrospace: nil
      case .macromail: AnyHashable(AppModel.macromailRowID)
      case .pacer: AnyHashable(AppModel.pacerRowID)
      case .audit: AnyHashable(AppModel.auditRowID)
      case .providers: AnyHashable(AppModel.providersRowID)
      case .mcpServers: AnyHashable(AppModel.mcpServersRowID)
      case .resuming: AnyHashable(AppModel.resumingRowID)
      case .location: AnyHashable(AppModel.locationRowID)
      case .defaultProvider: AnyHashable(AppModel.defaultProviderRowID)
      }
    }
  }

  /// The window has the place: a mail mover only in a local macrospace, a pacer with a
  /// harness, the Auditor when the harness offers it; the Resumer (item 234044) and
  /// the Locator (tour finding 14) always.
  func canGo(_ place: GoPlace) -> Bool {
    switch place {
    case .macrospace: true
    case .macromail: anonymous == nil
    case .pacer: showsPacer
    case .audit: offersAudit
    case .providers: true
    case .mcpServers: true
    case .resuming: true
    case .location: true
    case .defaultProvider: providerRoot != nil
    }
  }

  /// Goes there: the macrospace as the root, any other place's pane. Nothing for a place
  /// the window hasn't got.
  func goTo(_ place: GoPlace) {
    guard canGo(place) else { return }
    switch place {
    case .macrospace: setListRoot(MacroSpaceTree.rootKey)
    case .macromail: selectMacromail()
    case .pacer: selectPacer()
    case .audit: selectAudit()
    case .providers: selectProviders()
    case .mcpServers: selectMcpServers()
    case .resuming: selectResuming()
    case .location: selectLocation()
    case .defaultProvider: selectDefaultProvider()
    }
  }

  /// The place whose pane shows now, for column 0's highlight; nil for any other selection.
  var shownGoPlace: GoPlace? {
    guard let selection = sidebarSelection else { return nil }
    return GoPlace.allCases.first { $0.rowID == selection }
  }

  /// The Pacer's mark in column 0, from the harness's figures.
  var pacerMark: PacerMark { PacerMark(usage.pacing) }
}

/// The Pacer's mark at the right of its row in column 0 (the design: "a green tick for On
/// course, yellow for Slowing, orange for Stopped, grey for Off"); its words are the
/// tooltip.
enum PacerMark: Equatable {
  case onCourse, slowing, stopped, off

  /// The pacer's typed state as a mark, read as its pane reads it: a stop wins; then Off
  /// (no figures yet, the policy in force off, or a speed this build doesn't know); then
  /// Slowing; Maximum and Economy are on course.
  init(_ pacing: Pacing?) {
    guard let pacing else {
      self = .off
      return
    }
    switch pacing.speed {
    case .stopped?: self = .stopped
    case _ where (pacing.override?.policy ?? pacing.policy) == .off: self = .off
    case .slowing?: self = .slowing
    case .onCourse?, .maximum?, .economy?: self = .onCourse
    case .other?, nil: self = .off
    }
  }

  var symbol: String {
    switch self {
    case .onCourse: "checkmark.circle.fill"
    case .slowing: "tortoise.circle.fill"
    case .stopped: "stop.circle.fill"
    case .off: "circle.slash"
    }
  }
}
