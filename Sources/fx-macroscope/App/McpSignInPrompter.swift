import AppKit
import MacsModel

/// What the OAuth MCP servers ask of the app (fx-agents-arch's
/// `2026-12-03-mcp-client-oauth-design.md`, "macs's MCP Servers row and banners"): the sheet
/// "Sign in to NAME (host)?" for an `mcp-login-asked`, and one banner per server that needs
/// The human, through the app's notifier. Both show the host beside the config's name, which
/// could call any server "GitHub". The sheet is a seam (`confirm`), so tests answer it.
@MainActor
final class McpSignInPrompter: McpOAuthPrompting {
  /// The banners go here; nil outside an `.app` bundle, where there are none.
  weak var notifier: (any AttentionNotifier)?
  /// Shows the sheet for a server's name and host, and says whether the human confirmed.
  var confirm: @MainActor (_ name: String, _ host: String) async -> Bool

  init(
    notifier: (any AttentionNotifier)?,
    confirm: @escaping @MainActor (_ name: String, _ host: String) async -> Bool = {
      await McpSignInPrompter.showSheet(name: $0, host: $1)
    }
  ) {
    self.notifier = notifier
    self.confirm = confirm
  }

  func confirmSignIn(key: McpServerKey, name: String) async -> Bool {
    await confirm(name, key.host)
  }

  func showSignInBanner(key: McpServerKey, name: String) {
    let said = Self.banner(name: name, host: key.host)
    notifier?.notifyMcpSignIn(key: key.description, title: said.title, body: said.body)
  }

  func withdrawSignInBanner(key: McpServerKey) {
    notifier?.withdrawMcpSignIn(key: key.description)
  }

  /// The banner's words.
  static func banner(name: String, host: String) -> (title: String, body: String) {
    ("\(name) (\(host)) needs you to sign in", "Agents can't use \(name) until you sign in.")
  }

  /// The sheet's words.
  static func sheet(name: String, host: String) -> (title: String, body: String) {
    (
      "Sign in to \(name) (\(host))?",
      "An agent asked to sign in. Your browser opens at \(name)'s sign-in page."
    )
  }

  /// The sheet on the key window, or a modal alert when no window is key.
  static func showSheet(name: String, host: String) async -> Bool {
    let said = sheet(name: name, host: host)
    let alert = NSAlert()
    alert.messageText = said.title
    alert.informativeText = said.body
    alert.addButton(withTitle: "Sign In")
    alert.addButton(withTitle: "Cancel")
    let response: NSApplication.ModalResponse
    if let window = NSApp.keyWindow ?? NSApp.mainWindow {
      response = await alert.beginSheetModal(for: window)
    } else {
      NSApp.activate()
      response = alert.runModal()
    }
    return response == .alertFirstButtonReturn
  }
}
