import Foundation
import MacsModel
import SwiftUI

/// What the MCP Servers pane says of one server: its state in words, its issuer and expiry,
/// and why the last sign-in failed (fx-agents-arch's `2026-12-03-mcp-client-oauth-design.md`,
/// "macs's MCP Servers row and banners"). Kept apart from the view so tests can read it.
enum McpServerRowPresentation {
  static let emptyTitle = "No MCP servers yet"
  static let emptyCaption =
    "A server appears here when an agent's config names it with OAuth sign-in."
  static let notSaved = "Not saved: the Keychain refused the sign-in, so it lasts until you quit."

  /// The state in words: a sign-in under way first, then a banner up, then the token's state.
  static func stateWords(_ entry: McpOAuthServerEntry) -> String {
    if entry.signingIn { return "Signing in…" }
    if entry.needsYou { return "Needs you to sign in" }
    switch entry.status.state {
    case .ok: return "Signed in"
    case .refreshing: return "Refreshing"
    case .needsSignIn, .needsFXMacroscope: return "Signed out"
    }
  }

  /// The issuer's host and the expiry, when signed in: `auth.example.com · expires 4 Dec, 18:00`.
  static func details(_ entry: McpOAuthServerEntry) -> String? {
    var parts: [String] = []
    if let host = entry.status.issuer?.host() { parts.append(host) }
    if let expires = entry.status.expiresAt, entry.status.state != .needsSignIn {
      parts.append("expires " + expires.formatted(date: .abbreviated, time: .shortened))
    }
    return parts.isEmpty ? nil : parts.joined(separator: " · ")
  }

  /// Sign Out is offered only while there is a sign-in to drop.
  static func canSignOut(_ entry: McpOAuthServerEntry) -> Bool {
    !entry.signingIn && entry.status.state != .needsSignIn
  }
}

/// The MCP Servers pane in the detail column: the app's column header, fixed over a body that
/// scrolls, at most `PacerPaneContent.maxWidth` wide, as the Locator's. One quiet section per
/// server: its state, issuer and expiry, the last failure, and Sign In and Sign Out. With no
/// servers, a short empty state. It reads `AppModel.mcpServers`, observable, so it redraws as
/// a sign-in or a refresh moves on.
struct McpServersPaneView: View {
  @Environment(AppModel.self) private var model

  var body: some View {
    let servers = model.mcpServers()
    VStack(spacing: 0) {
      ColumnHeader(symbol: SidebarSymbols.mcpServers) {
        ColumnHeaderTitle(title: McpServersRow.title)
      } actions: {
        EmptyView()
      }
      Divider()
      ScrollView {
        VStack(alignment: .leading, spacing: QuietSectionLook.sectionSpacing) {
          if let servers, !servers.entries.isEmpty {
            ForEach(Array(servers.entries.enumerated()), id: \.element.id) { index, entry in
              QuietSection(title: entry.name, isFirst: index == 0) {
                McpServerRowView(entry: entry, servers: servers)
              }
              .accessibilityIdentifier("mcp-server-\(entry.key)")
            }
          } else {
            QuietSection(title: McpServerRowPresentation.emptyTitle, isFirst: true) {
              Text(McpServerRowPresentation.emptyCaption)
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            }
          }
        }
        .frame(maxWidth: PacerPaneContent<EmptyView>.maxWidth, alignment: .leading)
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
      }
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .background(ColumnsBackground.swiftUI)
    .accessibilityIdentifier("mcp-servers-pane")
  }
}

/// One server: its state at `.medium`, the URL, the issuer and expiry in `.secondary`, the last
/// failure and "Not saved" in orange, then Sign In and Sign Out. The buttons are greyed while a
/// sign-in is under way.
struct McpServerRowView: View {
  let entry: McpOAuthServerEntry
  let servers: McpOAuthServers

  var body: some View {
    VStack(alignment: .leading, spacing: 6) {
      Text(McpServerRowPresentation.stateWords(entry)).fontWeight(.medium)
      Text(entry.key.description)
        .font(.callout.monospaced())
        .foregroundStyle(.secondary)
        .textSelection(.enabled)
      if let details = McpServerRowPresentation.details(entry) {
        Text(details).font(.callout).foregroundStyle(.secondary).monospacedDigit()
      }
      if let failure = entry.failure {
        Text(failure.message).font(.callout).foregroundStyle(.orange)
      }
      if entry.status.unsaved {
        Text(McpServerRowPresentation.notSaved).font(.callout).foregroundStyle(.orange)
      }
      HStack(spacing: 8) {
        Button("Sign In") {
          let key = entry.key
          Task { await servers.signIn(key) }
        }
        .disabled(entry.signingIn)
        .accessibilityIdentifier("mcp-sign-in-\(entry.key)")
        Button("Sign Out") {
          let key = entry.key
          Task { await servers.signOut(key) }
        }
        .disabled(!McpServerRowPresentation.canSignOut(entry))
        .accessibilityIdentifier("mcp-sign-out-\(entry.key)")
      }
      .padding(.top, 2)
    }
  }
}
