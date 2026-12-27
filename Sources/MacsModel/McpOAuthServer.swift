import Foundation

// MCP client OAuth (fx-agents-arch `docs/2026-12-03-mcp-client-oauth-design.md`, item 091120):
// FXMacroscope runs every OAuth sign-in and refresh for the MCP servers an agent marks
// `auth = "oauth"`. This file holds what every part shares: the server's key, its OAuth
// config, the token state on the wire, and the failures, each with fixed words.

/// An MCP server's key: its canonical URL (the design's "The key"): no fragment, no trailing
/// slash, the scheme and host in lower case. The token sets, the Keychain item's account
/// and the harness's `mcp-token` all use it.
package struct McpServerKey: Hashable, Sendable, Codable, CustomStringConvertible {
  package let url: URL

  /// The canonical form of `raw`, or nil when it isn't an absolute http(s) URL.
  package init?(_ raw: String) {
    guard var parts = URLComponents(string: raw),
      let scheme = parts.scheme?.lowercased(), scheme == "https" || scheme == "http",
      let host = parts.host, !host.isEmpty
    else { return nil }
    parts.scheme = scheme
    parts.host = host.lowercased()
    parts.fragment = nil
    while parts.path.hasSuffix("/") { parts.path.removeLast() }
    guard let url = parts.url else { return nil }
    self.url = url
  }

  /// The key as the wire and the Keychain spell it.
  package var description: String { url.absoluteString }

  /// The server's origin (scheme, host and port), with no path.
  package var origin: URL { McpServerKey.origin(of: url) ?? url }

  /// The host, with its port when the key has one: what the sheet and the banner show
  /// beside the config's name, which could call any server anything. An IPv6 address
  /// keeps its brackets, so its port can't be read as part of it.
  package var host: String {
    var host = url.host ?? description
    if host.contains(":"), !host.hasPrefix("[") { host = "[\(host)]" }
    return url.port.map { "\(host):\($0)" } ?? host
  }

  /// The origin of any URL: what two URLs must share to be the same site.
  package static func origin(of url: URL) -> URL? {
    guard var parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
      return nil
    }
    parts.scheme = parts.scheme?.lowercased()
    parts.host = parts.host?.lowercased()
    parts.path = ""
    parts.query = nil
    parts.fragment = nil
    parts.user = nil
    parts.password = nil
    return parts.url
  }
}

/// A server's `oauth` table from the agent's config (`oauth.client-id`, `oauth.scopes`,
/// `oauth.callback-port`, `oauth.metadata-url`), as MICA passes it on in its
/// `mcp-token-wanted` (`McpOauthWire`).
package struct McpOAuthConfig: Equatable, Sendable, Codable {
  /// A client registered beforehand; nil means dynamic registration.
  package var clientID: String?
  /// The scopes to ask for; empty means the 401's `scope`, else the server's.
  package var scopes: [String]
  /// A fixed loopback port, for a client registered with a fixed redirect.
  package var callbackPort: UInt16?
  /// The authorization server's metadata URL, in place of discovery.
  package var metadataURL: URL?

  package init(
    clientID: String? = nil, scopes: [String] = [], callbackPort: UInt16? = nil,
    metadataURL: URL? = nil
  ) {
    self.clientID = clientID
    self.scopes = scopes
    self.callbackPort = callbackPort
    self.metadataURL = metadataURL
  }

  enum CodingKeys: String, CodingKey {
    case clientID = "client_id"
    case scopes
    case callbackPort = "callback_port"
    case metadataURL = "metadata_url"
  }

  package init(from decoder: Decoder) throws {
    let values = try decoder.container(keyedBy: CodingKeys.self)
    clientID = try values.decodeIfPresent(String.self, forKey: .clientID)
    scopes = try values.decodeIfPresent([String].self, forKey: .scopes) ?? []
    callbackPort = try values.decodeIfPresent(UInt16.self, forKey: .callbackPort)
    metadataURL = try values.decodeIfPresent(URL.self, forKey: .metadataURL)
  }
}

/// A server's token state as `mcp-token` carries it to the harness.
package enum McpTokenState: String, Equatable, Sendable, Codable {
  case ok
  case needsSignIn = "needs_sign_in"
  case refreshing
  case needsFXMacroscope = "needs_fxmacroscope"
}

/// Why something in a sign-in or a refresh failed. The words are fixed: no message ever
/// carries a server's own text, a token or the callback's query string (the design's
/// "Errors" and "Checking the callback").
package enum McpOAuthFailure: Error, Equatable, Sendable {
  /// The server's key is plain http to another machine, so its sign-in details could be
  /// swapped on the way.
  case insecureServer
  /// The server didn't answer, or answered something that isn't HTTP.
  case unreachable
  /// No protected resource metadata at the header's URL or the well-known paths.
  case noResourceMetadata
  /// The resource metadata names no resource, or one that doesn't cover the server.
  case resourceMismatch
  /// The resource metadata names no authorization server.
  case noAuthorizationServer
  /// No authorization server metadata at any of the spec's paths.
  case noServerMetadata
  /// The metadata's `issuer` isn't exactly the one asked for.
  case issuerMismatch
  /// The authorization server doesn't offer PKCE with S256.
  case noPKCE
  /// No `client-id` in config, and the server offers no dynamic registration.
  case needsClientID
  /// Dynamic registration was refused or answered without a client id.
  case registrationFailed
  /// The callback's `state` isn't the one sent.
  case stateMismatch
  /// The callback's `iss` is missing (when the server says it sends one) or wrong.
  case callbackIssuerMismatch
  /// The callback carried an error, or no code.
  case authorizationRefused
  /// Nobody finished the sign-in in the browser in time.
  case timedOut
  /// The token endpoint refused the code or the refresh token.
  case tokenRefused
  /// The token endpoint said the grant is no good any more (`invalid_grant`).
  case invalidGrant
  /// The token endpoint's answer had no access token.
  case malformedTokenResponse
  /// No loopback port could be opened for the callback.
  case noCallbackPort
  /// The Keychain refused the write (locked, say).
  case keychain

  /// The words for the MCP Servers pane and the banners.
  package var message: String {
    switch self {
    case .insecureServer: "The server's address isn't https, so signing in isn't safe."
    case .unreachable: "The server couldn't be reached."
    case .noResourceMetadata: "The server doesn't say how to sign in."
    case .resourceMismatch: "The server's sign-in details name another site."
    case .noAuthorizationServer: "The server names no sign-in service."
    case .noServerMetadata: "The sign-in service doesn't describe itself."
    case .issuerMismatch: "The sign-in service's identity didn't match."
    case .noPKCE: "The sign-in service doesn't support a safe sign-in (PKCE)."
    case .needsClientID: "Needs a client id in config."
    case .registrationFailed: "The sign-in service refused to register FXMacroscope."
    case .stateMismatch: "The sign-in answer didn't match the request."
    case .callbackIssuerMismatch: "The sign-in answer came from the wrong service."
    case .authorizationRefused: "The sign-in was refused or cancelled."
    case .timedOut: "The sign-in wasn't finished within 5 minutes."
    case .tokenRefused: "The sign-in service refused the token request."
    case .invalidGrant: "The sign-in has expired; sign in again."
    case .malformedTokenResponse: "The sign-in service's answer had no token."
    case .noCallbackPort: "No local port could be opened for the sign-in."
    case .keychain: "The Keychain refused to keep the sign-in."
    }
  }
}
