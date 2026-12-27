import AppKit
import MacsModel

/// Builds the app's one `McpOAuthServers` at launch: the Keychain, the real HTTP, the browser
/// and the banners (fx-agents-arch's `2026-12-03-mcp-client-oauth-design.md`, macs-3 and
/// macs-4). The tokens go nowhere yet: `McpTokenParkedSender` stands in until fx-scopekit
/// carries `mcp-token` and its pin moves.
@MainActor
enum McpServersLaunch {
  static func make(prompter: McpSignInPrompter) -> McpOAuthServers {
    let servers = McpOAuthServers(
      keeper: McpOAuthKeychainStore(), sender: McpTokenParkedSender(),
      endpoint: McpOAuthTokenEndpoint(http: McpOAuthURLSession()),
      signer: McpOAuthSignIn(
        http: McpOAuthURLSession(),
        openURL: { url in await MainActor.run { NSWorkspace.shared.open(url) } }))
    servers.prompter = prompter
    return servers
  }
}

/// The token sender until the wire carries `mcp-token`: it sends nothing.
struct McpTokenParkedSender: McpTokenSending {
  func send(_ update: McpTokenUpdate) async {}
}
