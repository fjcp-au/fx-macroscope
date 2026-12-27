import Foundation
import MacsModel
import MacsSharedCore

/// The MCP Servers item (fx-agents-arch's `docs/2026-12-03-mcp-client-oauth-design.md`,
/// item 091120): the MCP servers the agents reach with OAuth, beside Providers in the top
/// Services group. The servers themselves are the app's one `McpOAuthServers`, through the
/// window manager; its pane (`McpServersPaneView`) lists each with Sign In and Sign Out.
///
/// - **Always there:** with no servers its row is off, and its pane says so.
/// - **Its state** is the servers' summary (`McpOAuthServersSummary`): Waiting on you only
///   while a sign-in banner is up; a server signed out by choice is off, never red.
/// - **A place** (`GoPlace.mcpServers`, `Place.mcpServers`): back and forward, Add to
///   Favourites, the saved selection.
extension AppModel {
  /// The MCP Servers row's id in the selection, fixed as the Locator's is.
  static let mcpServersRowID = UUID(uuidString: "00000000-0000-0000-0000-00000000A121")!

  /// The row's navigation state, from the servers' summary; off with no servers (tests).
  var mcpServersNavState: NavState {
    McpServersRow.navState(mcpServers()?.summary ?? .none)
  }

  /// Shows the MCP Servers pane, leaving the selected session selected underneath, as the
  /// Providers pane does. Its row is in the top Services group: a closed group opens.
  func selectMcpServers() {
    let window = macroWindow
    window.selectedServicesGroup = nil
    window.show(.mcpServers)
    leaveShell()
    window.selectedOrphan = nil
    window.selectedTreeKey = nil
    revealServiceRow(.top)
    revealCount += 1
    placeSidePanel()
    syncAttention()
  }
}

/// The MCP row's words and its states, shared by the list, column 0 and the pane.
enum McpServersRow {
  /// "MCP", the acronym alone (the human, 5 Dec, item 103643; was "MCP servers", item 110656).
  static let title = "MCP"
  static let help = "The MCP servers the agents sign in to with OAuth"

  /// The summary as the row's state: Waiting on you while a server's banner is up (its
  /// words count them when there are more than one); Working while one signs in or
  /// refreshes; Resting while any is signed in; Off with none, or all signed out.
  static func navState(_ summary: McpOAuthServersSummary) -> NavState {
    switch summary {
    case .none:
      NavState("No servers", .off)
    case .needsYou(let count):
      NavState("Needs sign-in", .waitingOnYou, words: count > 1 ? "\(count) need sign-in" : nil)
    case .signingIn:
      NavState("Signing in", .working)
    case .refreshing:
      NavState("Refreshing", .working)
    case .signedIn:
      NavState("Signed in", .resting)
    case .signedOut:
      NavState("Signed out", .off)
    }
  }
}
