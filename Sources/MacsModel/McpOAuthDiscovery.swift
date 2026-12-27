import Foundation

/// An authorization server's metadata (RFC 8414), the fields the sign-in and refresh use.
package struct McpAuthServerMetadata: Equatable, Sendable, Codable {
  package var issuer: URL
  package var authorizationEndpoint: URL
  package var tokenEndpoint: URL
  package var registrationEndpoint: URL?
  package var revocationEndpoint: URL?
  package var scopesSupported: [String]?
  package var codeChallengeMethodsSupported: [String]?
  /// RFC 9207: the server puts `iss` on every callback.
  package var authorizationResponseIssParameterSupported: Bool?

  package init(
    issuer: URL, authorizationEndpoint: URL, tokenEndpoint: URL,
    registrationEndpoint: URL? = nil, revocationEndpoint: URL? = nil,
    scopesSupported: [String]? = nil, codeChallengeMethodsSupported: [String]? = ["S256"],
    authorizationResponseIssParameterSupported: Bool? = nil
  ) {
    self.issuer = issuer
    self.authorizationEndpoint = authorizationEndpoint
    self.tokenEndpoint = tokenEndpoint
    self.registrationEndpoint = registrationEndpoint
    self.revocationEndpoint = revocationEndpoint
    self.scopesSupported = scopesSupported
    self.codeChallengeMethodsSupported = codeChallengeMethodsSupported
    self.authorizationResponseIssParameterSupported = authorizationResponseIssParameterSupported
  }

  enum CodingKeys: String, CodingKey {
    case issuer
    case authorizationEndpoint = "authorization_endpoint"
    case tokenEndpoint = "token_endpoint"
    case registrationEndpoint = "registration_endpoint"
    case revocationEndpoint = "revocation_endpoint"
    case scopesSupported = "scopes_supported"
    case codeChallengeMethodsSupported = "code_challenge_methods_supported"
    case authorizationResponseIssParameterSupported =
      "authorization_response_iss_parameter_supported"
  }

  /// Whether a callback with no `iss` must be refused.
  package var sendsIss: Bool { authorizationResponseIssParameterSupported == true }
}

/// A protected resource's metadata (RFC 9728), the fields discovery uses.
package struct McpResourceMetadata: Equatable, Sendable, Codable {
  package var resource: String?
  package var authorizationServers: [String]?
  package var scopesSupported: [String]?

  enum CodingKeys: String, CodingKey {
    case resource
    case authorizationServers = "authorization_servers"
    case scopesSupported = "scopes_supported"
  }
}

/// What discovery found for one server: everything a sign-in needs before registration.
package struct McpOAuthDiscovered: Equatable, Sendable {
  package var key: McpServerKey
  package var server: McpAuthServerMetadata
  /// The `scope` of the server's 401, if it named one.
  package var challengedScope: [String]
  /// The protected resource's `scopes_supported`.
  package var resourceScopes: [String]

  /// The scopes to ask for (the design's "The request"): the configured ones, else the
  /// 401's, else the resource's; then every scope a 403 has challenged; then
  /// `offline_access` when the server lists it. In order, each once.
  package func scopes(configured: [String], challenged: [String] = []) -> [String] {
    var base = configured
    if base.isEmpty { base = challengedScope }
    if base.isEmpty { base = resourceScopes }
    var all = base + challenged
    if server.scopesSupported?.contains("offline_access") == true {
      all.append("offline_access")
    }
    var seen = Set<String>()
    return all.filter { !$0.isEmpty && seen.insert($0).inserted }
  }
}

/// Discovery (the design's "Discovery"): the server's 401, its protected resource
/// metadata, then its authorization server's metadata, with the issuer checked exactly.
package struct McpOAuthDiscovery: Sendable {
  package let http: any McpOAuthHTTP

  package init(http: any McpOAuthHTTP) { self.http = http }

  package func discover(_ key: McpServerKey, config: McpOAuthConfig) async throws
    -> McpOAuthDiscovered
  {
    // Plain http to another machine: anyone on the way could name their own sign-in
    // service, and later read the token.
    guard Self.isSecure(key.url) else { throw McpOAuthFailure.insecureServer }
    let challenge = await unauthenticatedChallenge(key)
    let resource = try await resourceMetadata(key, headerURL: challenge.resourceMetadata)
    let server: McpAuthServerMetadata
    if let override = config.metadataURL {
      server = try await serverMetadata(at: override)
    } else {
      guard let first = resource.authorizationServers?.first, let issuer = URL(string: first)
      else { throw McpOAuthFailure.noAuthorizationServer }
      server = try await serverMetadata(issuer: issuer)
    }
    guard server.codeChallengeMethodsSupported?.contains("S256") == true else {
      throw McpOAuthFailure.noPKCE
    }
    return McpOAuthDiscovered(
      key: key, server: server, challengedScope: challenge.scope,
      resourceScopes: resource.scopesSupported ?? [])
  }

  // MARK: The 401

  /// What an unauthenticated `initialize` drew from the server's `WWW-Authenticate`.
  struct Challenge: Equatable {
    var resourceMetadata: URL?
    var scope: [String] = []
  }

  /// Sends an unauthenticated `initialize`, and reads the Bearer challenge of its answer.
  /// No answer, or no challenge, leaves discovery to the well-known paths.
  func unauthenticatedChallenge(_ key: McpServerKey) async -> Challenge {
    var request = URLRequest(url: key.url)
    request.httpMethod = "POST"
    request.setValue("application/json", forHTTPHeaderField: "Content-Type")
    request.setValue("application/json, text/event-stream", forHTTPHeaderField: "Accept")
    request.httpBody = Data(Self.initializeBody.utf8)
    guard let (_, response) = try? await http.send(request),
      let header = response.value(forHTTPHeaderField: "WWW-Authenticate")
    else { return Challenge() }
    let params = McpWWWAuthenticate.bearerParams(header)
    return Challenge(
      resourceMetadata: params["resource_metadata"].flatMap { URL(string: $0) },
      scope: McpOAuthScopes.split(params["scope"]))
  }

  static let initializeBody = """
    {"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18",\
    "capabilities":{},"clientInfo":{"name":"FXMacroscope","version":"1"}}}
    """

  // MARK: The protected resource's metadata

  /// The header's URL if it gave a secure one, else the well-known path with the server's
  /// path, then at the root. The `resource` it names (required, RFC 9728 §2) must cover the
  /// server's URL.
  func resourceMetadata(_ key: McpServerKey, headerURL: URL?) async throws
    -> McpResourceMetadata
  {
    for url in Self.resourceMetadataURLs(key, headerURL: headerURL) {
      guard let found = await http.getJSON(McpResourceMetadata.self, url) else { continue }
      guard let resource = found.resource, let named = URL(string: resource),
        Self.resource(named, covers: key)
      else { throw McpOAuthFailure.resourceMismatch }
      return found
    }
    throw McpOAuthFailure.noResourceMetadata
  }

  /// RFC 9728 §3.3, a little looser: the named resource is on the server's site, and its
  /// path is the server's path or a parent of it, whole segments only (`/mcp` covers
  /// `/mcp` and `/mcp/v1`, never `/mcpx`).
  static func resource(_ named: URL, covers key: McpServerKey) -> Bool {
    guard McpServerKey.origin(of: named) == key.origin else { return false }
    func trimmed(_ path: String) -> String {
      var path = path
      while path.hasSuffix("/") { path.removeLast() }
      return path
    }
    let parent = trimmed(named.path)
    let path = trimmed(key.url.path)
    return parent.isEmpty || path == parent || path.hasPrefix(parent + "/")
  }

  /// A header URL that isn't secure is ignored, as if there were none.
  static func resourceMetadataURLs(_ key: McpServerKey, headerURL: URL?) -> [URL] {
    if let headerURL, isSecure(headerURL) { return [headerURL] }
    let path = key.url.path
    let root = key.origin.appendingPathComponent(".well-known/oauth-protected-resource")
    if path.isEmpty || path == "/" { return [root] }
    return [URL(string: root.absoluteString + path) ?? root, root]
  }

  // MARK: The authorization server's metadata

  /// The metadata of `issuer`, from the first of the spec's paths that answers; its
  /// `issuer` must be exactly the one asked for.
  func serverMetadata(issuer: URL) async throws -> McpAuthServerMetadata {
    guard Self.isSecure(issuer) else { throw McpOAuthFailure.noServerMetadata }
    for url in Self.serverMetadataURLs(issuer) {
      guard let found = await http.getJSON(McpAuthServerMetadata.self, url) else { continue }
      guard Self.sameIssuer(found.issuer, issuer) else { throw McpOAuthFailure.issuerMismatch }
      try Self.checkEndpoints(found)
      return found
    }
    throw McpOAuthFailure.noServerMetadata
  }

  /// The metadata at a configured `metadata-url`; its issuer must be on that URL's site.
  func serverMetadata(at url: URL) async throws -> McpAuthServerMetadata {
    guard Self.isSecure(url),
      let found = await http.getJSON(McpAuthServerMetadata.self, url)
    else { throw McpOAuthFailure.noServerMetadata }
    guard McpServerKey.origin(of: found.issuer) == McpServerKey.origin(of: url) else {
      throw McpOAuthFailure.issuerMismatch
    }
    try Self.checkEndpoints(found)
    return found
  }

  /// RFC 8414 §3.1 and OpenID Connect Discovery, in the MCP spec's order.
  static func serverMetadataURLs(_ issuer: URL) -> [URL] {
    guard let origin = McpServerKey.origin(of: issuer) else { return [] }
    var path = issuer.path
    while path.hasSuffix("/") { path.removeLast() }
    let base = origin.absoluteString
    let urls: [String]
    if path.isEmpty {
      urls = [
        base + "/.well-known/oauth-authorization-server",
        base + "/.well-known/openid-configuration",
      ]
    } else {
      urls = [
        base + "/.well-known/oauth-authorization-server" + path,
        base + "/.well-known/openid-configuration" + path,
        base + path + "/.well-known/openid-configuration",
      ]
    }
    return urls.compactMap(URL.init(string:))
  }

  /// RFC 8414 §3.3: identical, but for a trailing slash on a bare origin.
  static func sameIssuer(_ found: URL, _ asked: URL) -> Bool {
    func trimmed(_ url: URL) -> String {
      var text = url.absoluteString
      while text.hasSuffix("/") { text.removeLast() }
      return text
    }
    return trimmed(found) == trimmed(asked)
  }

  static func checkEndpoints(_ server: McpAuthServerMetadata) throws {
    let endpoints = [server.authorizationEndpoint, server.tokenEndpoint]
      + [server.registrationEndpoint, server.revocationEndpoint].compactMap { $0 }
    guard endpoints.allSatisfy(isSecure) else { throw McpOAuthFailure.noServerMetadata }
  }

  /// https, or http to this machine only.
  static func isSecure(_ url: URL) -> Bool {
    switch url.scheme?.lowercased() {
    case "https": true
    case "http": ["127.0.0.1", "localhost", "::1", "[::1]"].contains(url.host?.lowercased() ?? "")
    default: false
    }
  }
}

/// Space-separated OAuth scope strings.
package enum McpOAuthScopes {
  package static func split(_ text: String?) -> [String] {
    (text ?? "").split(separator: " ").map(String.init)
  }

  package static func join(_ scopes: [String]) -> String { scopes.joined(separator: " ") }
}

/// A `WWW-Authenticate` header's Bearer challenge, read as its auth-params (RFC 9110 §11.6.1).
package enum McpWWWAuthenticate {
  /// The parameters of the header's Bearer challenge, names in lower case; empty when it
  /// has none. Other schemes' parameters are skipped.
  package static func bearerParams(_ header: String) -> [String: String] {
    var params: [String: String] = [:]
    var scheme = ""
    var rest = Substring(header)
    while true {
      rest = rest.drop { $0 == " " || $0 == "," || $0 == "\t" }
      if rest.isEmpty { break }
      let name = rest.prefix { !" \t=,".contains($0) }
      rest = rest.dropFirst(name.count)
      let afterSpaces = rest.drop { $0 == " " || $0 == "\t" }
      guard afterSpaces.first == "=" else {
        scheme = name.lowercased()
        continue
      }
      rest = afterSpaces.dropFirst().drop { $0 == " " || $0 == "\t" }
      let value: String
      if rest.first == "\"" {
        var text = ""
        var index = rest.index(after: rest.startIndex)
        while index < rest.endIndex, rest[index] != "\"" {
          if rest[index] == "\\" { index = rest.index(after: index) }
          if index < rest.endIndex { text.append(rest[index]) }
          if index < rest.endIndex { index = rest.index(after: index) }
        }
        if index < rest.endIndex { index = rest.index(after: index) }
        rest = rest[index...]
        value = text
      } else {
        let token = rest.prefix { $0 != "," && $0 != " " && $0 != "\t" }
        rest = rest.dropFirst(token.count)
        value = String(token)
      }
      if scheme == "bearer", !name.isEmpty { params[name.lowercased()] = value }
    }
    return params
  }
}
