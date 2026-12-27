import CryptoKit
import Foundation

/// PKCE (RFC 7636) with S256, and the random `state`.
package enum McpOAuthPKCE {
  /// 32 random bytes, base64url: 43 characters, inside the RFC's 43 to 128.
  package static func randomToken() -> String {
    var generator = SystemRandomNumberGenerator()
    return SharingToken.encode((0..<32).map { _ in UInt8.random(in: .min ... .max, using: &generator) })
  }

  /// The S256 challenge of `verifier`: base64url of its SHA-256.
  package static func challenge(_ verifier: String) -> String {
    SharingToken.encode(Array(SHA256.hash(data: Data(verifier.utf8))))
  }
}

/// One sign-in waiting for its callback: what the request was sent with, and what the
/// callback and the exchange must match (the design's "Keep the issuer with the verifier
/// and `state`").
package struct McpOAuthPending: Sendable {
  package var key: McpServerKey
  package var server: McpAuthServerMetadata
  package var client: McpOAuthClient
  package var scopes: [String]
  package var verifier: String
  package var state: String

  package init(
    key: McpServerKey, server: McpAuthServerMetadata, client: McpOAuthClient, scopes: [String],
    verifier: String = McpOAuthPKCE.randomToken(), state: String = McpOAuthPKCE.randomToken()
  ) {
    self.key = key
    self.server = server
    self.client = client
    self.scopes = scopes
    self.verifier = verifier
    self.state = state
  }

  /// The authorization request to open in the browser.
  package var authorizationURL: URL {
    var parts = URLComponents(url: server.authorizationEndpoint, resolvingAgainstBaseURL: false)!
    var items = parts.queryItems ?? []
    items += [
      URLQueryItem(name: "response_type", value: "code"),
      URLQueryItem(name: "client_id", value: client.clientID),
      URLQueryItem(name: "redirect_uri", value: client.redirectURI),
      URLQueryItem(name: "state", value: state),
      URLQueryItem(name: "code_challenge", value: McpOAuthPKCE.challenge(verifier)),
      URLQueryItem(name: "code_challenge_method", value: "S256"),
      URLQueryItem(name: "resource", value: key.description),
    ]
    if !scopes.isEmpty {
      items.append(URLQueryItem(name: "scope", value: McpOAuthScopes.join(scopes)))
    }
    parts.percentEncodedQuery = items.map {
      "\(McpOAuthForm.escape($0.name))=\(McpOAuthForm.escape($0.value ?? ""))"
    }.joined(separator: "&")
    return parts.url!
  }

  /// Whether a callback answers this sign-in: its `state` is the one sent. A callback that
  /// doesn't is ignored, and the listener waits on.
  package func answers(_ callback: URLComponents) -> Bool {
    callback.path == "/callback" && Self.value("state", in: callback) == state
  }

  /// The authorization code of a callback that `answers` this sign-in, once its error and
  /// `iss` (RFC 9207) are checked. The failures carry fixed words, never the server's.
  package func code(from callback: URLComponents) throws -> String {
    guard Self.value("state", in: callback) == state else { throw McpOAuthFailure.stateMismatch }
    if let iss = Self.value("iss", in: callback) {
      guard let url = URL(string: iss), McpOAuthDiscovery.sameIssuer(url, server.issuer) else {
        throw McpOAuthFailure.callbackIssuerMismatch
      }
    } else if server.sendsIss {
      throw McpOAuthFailure.callbackIssuerMismatch
    }
    guard Self.value("error", in: callback) == nil,
      let code = Self.value("code", in: callback), !code.isEmpty
    else { throw McpOAuthFailure.authorizationRefused }
    return code
  }

  static func value(_ name: String, in parts: URLComponents) -> String? {
    parts.queryItems?.first { $0.name == name }?.value
  }
}
