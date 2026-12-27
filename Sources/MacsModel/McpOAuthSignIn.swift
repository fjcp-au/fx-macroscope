import Foundation

/// One sign-in, from discovery to the first token set (the design's "Sign-in"). It doesn't
/// keep the set or send it: the server's refresher does both, in that order.
package struct McpOAuthSignIn: Sendable {
  package let http: any McpOAuthHTTP
  package let makeListener: @Sendable () -> any McpOAuthCallbackListening
  /// Opens the authorization URL in the default browser; false when it couldn't.
  package let openURL: @Sendable (URL) async -> Bool
  package let now: @Sendable () -> Date
  package let callbackTimeout: TimeInterval

  package init(
    http: any McpOAuthHTTP,
    makeListener: @escaping @Sendable () -> any McpOAuthCallbackListening = {
      McpOAuthLoopbackListener()
    },
    openURL: @escaping @Sendable (URL) async -> Bool,
    now: @escaping @Sendable () -> Date = { Date() },
    callbackTimeout: TimeInterval = 300
  ) {
    self.http = http
    self.makeListener = makeListener
    self.openURL = openURL
    self.now = now
    self.callbackTimeout = callbackTimeout
  }

  /// Signs in to `key`. `stored` is the server's last set (its registration and port are
  /// reused when its issuer still matches); `challenged` holds the scopes 403s asked for;
  /// `registerAgain` drops a registration the server may have refused (a sign-in on a new
  /// port that timed out).
  package func signIn(
    _ key: McpServerKey, config: McpOAuthConfig, challenged: [String] = [],
    stored: McpOAuthTokenSet? = nil, registerAgain: Bool = false
  ) async throws -> McpOAuthTokenSet {
    let discovered = try await McpOAuthDiscovery(http: http).discover(key, config: config)
    let reusable = stored.flatMap {
      McpOAuthDiscovery.sameIssuer($0.issuer, discovered.server.issuer) ? $0 : nil
    }

    let state = McpOAuthPKCE.randomToken()
    let verifier = McpOAuthPKCE.randomToken()
    let listener = makeListener()
    defer { listener.close() }
    let accepts: @Sendable (URLComponents) -> Bool = {
      $0.path == "/callback" && McpOAuthPending.value("state", in: $0) == state
    }
    let port = try await openPort(
      listener, fixed: config.callbackPort, stored: reusable?.redirectPort, accepts: accepts)

    let client: McpOAuthClient
    if config.clientID == nil, let reusable, !registerAgain, !reusable.clientID.isEmpty {
      client = McpOAuthClient(clientID: reusable.clientID, redirectPort: port, registered: true)
    } else {
      client = try await McpOAuthRegistration(http: http).client(
        for: discovered.server, config: config, port: port)
    }

    let pending = McpOAuthPending(
      key: key, server: discovered.server, client: client,
      scopes: discovered.scopes(configured: config.scopes, challenged: challenged),
      verifier: verifier, state: state)
    guard await openURL(pending.authorizationURL) else {
      throw McpOAuthFailure.authorizationRefused
    }
    let callback = try await listener.wait(timeout: callbackTimeout)
    let code = try pending.code(from: callback)
    return try await McpOAuthTokenEndpoint(http: http).exchange(
      code: code, pending: pending, now: now())
  }

  /// The configured port, else the stored one, else any; a taken stored port gives way
  /// to any other (RFC 8252 §7.3), once the failed listener is closed; a taken
  /// configured one fails.
  func openPort(
    _ listener: any McpOAuthCallbackListening, fixed: UInt16?, stored: UInt16?,
    accepts: @escaping @Sendable (URLComponents) -> Bool
  ) async throws -> UInt16 {
    if let fixed { return try await listener.open(port: fixed, accepts: accepts) }
    if let stored, stored != 0,
      let port = try? await listener.open(port: stored, accepts: accepts)
    {
      return port
    }
    if let stored, stored != 0 { listener.close() }
    return try await listener.open(port: 0, accepts: accepts)
  }
}
