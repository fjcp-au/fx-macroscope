import Foundation
import MacsSharedCore
import Testing

@testable import fx_macroscope
import MacsModel

/// The MCP Servers row (item 091120, fx-agents-arch's `2026-12-03-mcp-client-oauth-design.md`):
/// a place in the top Services group, after Providers; its words from the servers' summary;
/// its pane's words; and the sheet's and banners' words.
@MainActor
struct McpServersRowTests {
  private func model() -> AppModel {
    let model = AppModel(factory: FakeSessionPaneFactory())
    model.favourites = FavouriteFolders(defaults: UserDefaults(suiteName: "mcp-servers-\(UUID())")!)
    return model
  }

  private let key = McpServerKey("https://mcp.example.com/mcp")!

  // MARK: The selection

  @Test func theRowTakesTheSelection() {
    let model = model()
    #expect(model.canGo(.mcpServers), "always there, even with no servers")
    model.goTo(.mcpServers)
    #expect(model.macroWindow.isMcpServersSelected)
    #expect(model.sidebarSelection == AnyHashable(AppModel.mcpServersRowID))
    #expect(model.shownGoPlace == .mcpServers)
    #expect(model.currentPlace == .mcpServers)
    #expect(model.shownAgentPane == nil)
    #expect(model.shownSession == nil)
  }

  @Test func anyOtherSelectionClearsIt() {
    let model = model()
    let window = model.macroWindow
    model.selectMcpServers()
    model.selectProviders()
    #expect(!window.isMcpServersSelected)
    model.selectMcpServers()
    #expect(!window.isProvidersSelected, "and it clears the others")
    model.selectLocation()
    #expect(!window.isMcpServersSelected)
  }

  @Test func theRowsIDSelectsIt() {
    let model = model()
    model.selectSidebarRow(AnyHashable(AppModel.mcpServersRowID))
    #expect(model.macroWindow.isMcpServersSelected)
  }

  @Test func itIsAPlaceAfterProviders() {
    let all = AppModel.GoPlace.allCases
    #expect(all.firstIndex(of: .mcpServers) == all.firstIndex(of: .providers).map { $0 + 1 })
    #expect(AppModel.GoPlace.mcpServers.title == "MCP")
    #expect(McpServersRow.title == "MCP")
    #expect(AppModel.GoPlace.mcpServers.favouriteEntry == "place:mcp-servers")
  }

  // MARK: The words

  @Test func theRowsStateFollowsTheSummary() {
    #expect(McpServersRow.navState(.none) == NavState("No servers", .off))
    #expect(McpServersRow.navState(.needsYou(1)).words == "Needs sign-in")
    #expect(McpServersRow.navState(.needsYou(2)).words == "2 need sign-in")
    #expect(McpServersRow.navState(.needsYou(1)).waitingOnYou)
    #expect(McpServersRow.navState(.signingIn).level2 == .working)
    #expect(McpServersRow.navState(.refreshing).level2 == .working)
    #expect(McpServersRow.navState(.signedIn(1)).level2 == .resting)
    #expect(McpServersRow.navState(.signedOut).level2 == .off)
    #expect(!McpServersRow.navState(.signedOut).waitingOnYou, "signed out by choice is off")
  }

  @Test func withNoServersTheRowIsOff() {
    let model = model()
    #expect(model.mcpServersNavState.level2 == .off)
  }

  @Test func thePaneSaysEachServersState() {
    var entry = McpOAuthServerEntry(key: key)
    #expect(entry.name == "mcp.example.com", "its host until an agent names it")
    #expect(McpServerRowPresentation.stateWords(entry) == "Signed out")
    #expect(!McpServerRowPresentation.canSignOut(entry))
    #expect(McpServerRowPresentation.details(entry) == nil)
    entry.needsYou = true
    #expect(McpServerRowPresentation.stateWords(entry) == "Needs you to sign in")
    entry.signingIn = true
    #expect(McpServerRowPresentation.stateWords(entry) == "Signing in…")
    #expect(!McpServerRowPresentation.canSignOut(entry))
    entry.signingIn = false
    entry.needsYou = false
    entry.status = McpOAuthServerStatus(
      key: key, state: .ok, issuer: URL(string: "https://auth.example.com"),
      expiresAt: Date(timeIntervalSince1970: 1_796_072_400), unsaved: false)
    #expect(McpServerRowPresentation.stateWords(entry) == "Signed in")
    #expect(McpServerRowPresentation.canSignOut(entry))
    #expect(McpServerRowPresentation.details(entry)?.hasPrefix("auth.example.com · expires ") == true)
  }

  // MARK: The sheet and the banners

  @Test func theBannerGoesThroughTheNotifierOncePerServer() {
    let notifier = FakeAttentionNotifier()
    let prompter = McpSignInPrompter(notifier: notifier, confirm: { _, _ in false })
    prompter.showSignInBanner(key: key, name: "Notion")
    #expect(notifier.notifiedMcp.map(\.key) == [key.description])
    #expect(notifier.notifiedMcp.first?.title == "Notion (mcp.example.com) needs you to sign in")
    prompter.withdrawSignInBanner(key: key)
    #expect(notifier.withdrawnMcp == [key.description])
  }

  @Test func theSheetAsksBeforeSigningIn() async {
    let asked = AskedNames()
    let prompter = McpSignInPrompter(notifier: nil, confirm: { name, host in
      asked.names.append("\(name) at \(host)")
      return true
    })
    #expect(await prompter.confirmSignIn(key: key, name: "Notion"))
    #expect(asked.names == ["Notion at mcp.example.com"])
    #expect(
      McpSignInPrompter.sheet(name: "Notion", host: "mcp.example.com").title
        == "Sign in to Notion (mcp.example.com)?")
  }

  /// A config can call any server "GitHub": the host beside the name says which it is.
  @Test func theSheetAndBannerNameTheHostWithItsPort() async {
    let local = McpServerKey("http://127.0.0.1:8080/mcp")!
    let asked = AskedNames()
    let notifier = FakeAttentionNotifier()
    let prompter = McpSignInPrompter(notifier: notifier, confirm: { name, host in
      asked.names.append("\(name) at \(host)")
      return false
    })
    #expect(!(await prompter.confirmSignIn(key: local, name: "GitHub")))
    #expect(asked.names == ["GitHub at 127.0.0.1:8080"])
    prompter.showSignInBanner(key: local, name: "GitHub")
    #expect(notifier.notifiedMcp.first?.title == "GitHub (127.0.0.1:8080) needs you to sign in")
  }
}

/// The names the sheet was asked about.
@MainActor
private final class AskedNames {
  var names: [String] = []
}
