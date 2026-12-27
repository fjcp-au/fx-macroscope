import Foundation

/// A server's stored set (the design's "The stored set"): what refresh, sign-out and the
/// next sign-in need, kept in the Keychain as JSON. Only `accessToken` ever leaves
/// FXMacroscope, and only in `mcp-token`.
package struct McpOAuthTokenSet: Equatable, Sendable, Codable {
  package var issuer: URL
  package var tokenEndpoint: URL
  package var revocationEndpoint: URL?
  package var clientID: String
  package var redirectPort: UInt16
  /// The scopes as asked, space-separated.
  package var scope: String
  package var accessToken: String
  package var refreshToken: String?
  package var expiresAt: Date
  /// When this access token was issued, for the refresh timing; not one of the design's
  /// fields, so an older set without it reads as issued an hour before it expires.
  package var issuedAt: Date?

  package init(
    issuer: URL, tokenEndpoint: URL, revocationEndpoint: URL?, clientID: String,
    redirectPort: UInt16, scope: String, accessToken: String, refreshToken: String?,
    expiresAt: Date, issuedAt: Date?
  ) {
    self.issuer = issuer
    self.tokenEndpoint = tokenEndpoint
    self.revocationEndpoint = revocationEndpoint
    self.clientID = clientID
    self.redirectPort = redirectPort
    self.scope = scope
    self.accessToken = accessToken
    self.refreshToken = refreshToken
    self.expiresAt = expiresAt
    self.issuedAt = issuedAt
  }

  enum CodingKeys: String, CodingKey {
    case issuer
    case tokenEndpoint = "token_endpoint"
    case revocationEndpoint = "revocation_endpoint"
    case clientID = "client_id"
    case redirectPort = "redirect_port"
    case scope
    case accessToken = "access_token"
    case refreshToken = "refresh_token"
    case expiresAt = "expires_at"
    case issuedAt = "issued_at"
  }

  /// The `Authorization` header value `mcp-token` carries.
  package var authorization: String { "Bearer \(accessToken)" }

  /// The client this set was signed in with, for the next sign-in to reuse.
  package var client: McpOAuthClient {
    McpOAuthClient(clientID: clientID, redirectPort: redirectPort, registered: true)
  }

  /// The set with its tokens dropped and its registration kept (`invalid_grant`).
  package var registrationOnly: McpOAuthTokenSet {
    var kept = self
    kept.accessToken = ""
    kept.refreshToken = nil
    kept.expiresAt = .distantPast
    return kept
  }

  package var hasTokens: Bool { !accessToken.isEmpty }

  /// Never the tokens: a set may be printed in a log or a failure.
  package var redacted: String {
    "McpOAuthTokenSet(issuer: \(issuer), client: \(clientID), expires: \(expiresAt))"
  }
}

extension McpOAuthTokenSet: CustomStringConvertible, CustomDebugStringConvertible {
  package var description: String { redacted }
  package var debugDescription: String { redacted }
}

/// The token endpoint (RFC 6749 §4.1.3 and §6), and revocation (RFC 7009).
package struct McpOAuthTokenEndpoint: Sendable {
  package let http: any McpOAuthHTTP
  /// When a token endpoint gives no `expires_in`.
  package static let defaultLifetime: TimeInterval = 3600

  package init(http: any McpOAuthHTTP) { self.http = http }

  /// Exchanges the callback's code for the first set.
  package func exchange(code: String, pending: McpOAuthPending, now: Date) async throws
    -> McpOAuthTokenSet
  {
    let fields = [
      ("grant_type", "authorization_code"),
      ("code", code),
      ("redirect_uri", pending.client.redirectURI),
      ("client_id", pending.client.clientID),
      ("code_verifier", pending.verifier),
      ("resource", pending.key.description),
    ]
    let answer = try await post(pending.server.tokenEndpoint, fields)
    return McpOAuthTokenSet(
      issuer: pending.server.issuer, tokenEndpoint: pending.server.tokenEndpoint,
      revocationEndpoint: pending.server.revocationEndpoint, clientID: pending.client.clientID,
      redirectPort: pending.client.redirectPort, scope: McpOAuthScopes.join(pending.scopes),
      accessToken: answer.accessToken, refreshToken: answer.refreshToken,
      expiresAt: now.addingTimeInterval(answer.lifetime), issuedAt: now)
  }

  /// Refreshes `set`; a server that sends no new refresh token leaves the old one.
  /// Throws `invalidGrant` when the refresh token is no good any more.
  package func refresh(_ set: McpOAuthTokenSet, key: McpServerKey, now: Date) async throws
    -> McpOAuthTokenSet
  {
    guard let refreshToken = set.refreshToken else { throw McpOAuthFailure.invalidGrant }
    var fields = [
      ("grant_type", "refresh_token"),
      ("refresh_token", refreshToken),
      ("client_id", set.clientID),
      ("resource", key.description),
    ]
    if !set.scope.isEmpty { fields.append(("scope", set.scope)) }
    let answer = try await post(set.tokenEndpoint, fields)
    var renewed = set
    renewed.accessToken = answer.accessToken
    renewed.refreshToken = answer.refreshToken ?? refreshToken
    renewed.expiresAt = now.addingTimeInterval(answer.lifetime)
    renewed.issuedAt = now
    return renewed
  }

  /// Revokes the set's refresh token (else its access token), when the server can.
  /// Best effort: sign-out goes on whatever the server says.
  package func revoke(_ set: McpOAuthTokenSet) async {
    guard let endpoint = set.revocationEndpoint else { return }
    let token = set.refreshToken ?? set.accessToken
    guard !token.isEmpty else { return }
    let hint = set.refreshToken == nil ? "access_token" : "refresh_token"
    _ = try? await http.postForm(
      endpoint, [("token", token), ("token_type_hint", hint), ("client_id", set.clientID)])
  }

  struct Answer: Decodable {
    var accessToken: String
    var tokenType: String?
    var expiresIn: Double?
    var refreshToken: String?

    var lifetime: TimeInterval {
      guard let expiresIn, expiresIn > 0 else { return McpOAuthTokenEndpoint.defaultLifetime }
      return expiresIn
    }

    enum CodingKeys: String, CodingKey {
      case accessToken = "access_token"
      case tokenType = "token_type"
      case expiresIn = "expires_in"
      case refreshToken = "refresh_token"
    }
  }

  struct ErrorAnswer: Decodable { var error: String }

  private func post(_ url: URL, _ fields: [(String, String)]) async throws -> Answer {
    let (data, response) = try await http.postForm(url, fields)
    guard (200..<300).contains(response.statusCode) else {
      let error = try? JSONDecoder().decode(ErrorAnswer.self, from: data)
      throw error?.error == "invalid_grant"
        ? McpOAuthFailure.invalidGrant : McpOAuthFailure.tokenRefused
    }
    guard let answer = try? JSONDecoder().decode(Answer.self, from: data),
      !answer.accessToken.isEmpty,
      answer.tokenType.map({ $0.lowercased() == "bearer" }) ?? true
    else { throw McpOAuthFailure.malformedTokenResponse }
    return answer
  }
}
