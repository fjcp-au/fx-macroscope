import Foundation
import Testing

@testable import MacsModel

@Suite struct McpServerKeyTests {
  @Test func canonicalFormLowersSchemeAndHostAndDropsTrailingSlash() {
    let key = McpServerKey("HTTPS://MCP.Example.COM/Public/MCP/#frag")
    #expect(key?.description == "https://mcp.example.com/Public/MCP")
    #expect(key?.origin.absoluteString == "https://mcp.example.com")
  }

  @Test func keepsAPort() {
    #expect(McpServerKey("http://127.0.0.1:8080/mcp/")?.description == "http://127.0.0.1:8080/mcp")
    #expect(McpServerKey("http://127.0.0.1:8080/mcp/")?.host == "127.0.0.1:8080")
    #expect(McpServerKey("https://MCP.example.com/mcp")?.host == "mcp.example.com")
    #expect(McpServerKey("http://[::1]:8080/mcp")?.host == "[::1]:8080")
    #expect(McpServerKey("http://[::1]/mcp")?.host == "[::1]")
  }

  @Test func refusesWhatIsNotAnHTTPURL() {
    #expect(McpServerKey("ftp://example.com/mcp") == nil)
    #expect(McpServerKey("not a url") == nil)
    #expect(McpServerKey("/just/a/path") == nil)
  }

  @Test func configDecodesTheWireNames() throws {
    let json = #"{"client_id":"abc","scopes":["a","b"],"callback_port":8123,"metadata_url":"https://auth.example.com/meta"}"#
    let config = try JSONDecoder().decode(McpOAuthConfig.self, from: Data(json.utf8))
    #expect(config.clientID == "abc")
    #expect(config.scopes == ["a", "b"])
    #expect(config.callbackPort == 8123)
    #expect(config.metadataURL?.absoluteString == "https://auth.example.com/meta")
    let empty = try JSONDecoder().decode(McpOAuthConfig.self, from: Data("{}".utf8))
    #expect(empty == McpOAuthConfig())
  }

  @Test func tokenStatesUseTheWireStrings() {
    #expect(McpTokenState.needsSignIn.rawValue == "needs_sign_in")
    #expect(McpTokenState.needsFXMacroscope.rawValue == "needs_fxmacroscope")
  }

  @Test func failureMessagesNeverCarryServerText() {
    #expect(McpOAuthFailure.needsClientID.message == "Needs a client id in config.")
  }
}

@Suite struct McpWWWAuthenticateTests {
  @Test func readsTheBearerChallengesParameters() {
    let header =
      #"Bearer realm="mcp", resource_metadata="https://mcp.example.com/.well-known/oauth-protected-resource/mcp", scope="files:read files:write""#
    let params = McpWWWAuthenticate.bearerParams(header)
    #expect(params["resource_metadata"] == "https://mcp.example.com/.well-known/oauth-protected-resource/mcp")
    #expect(params["scope"] == "files:read files:write")
    #expect(params["realm"] == "mcp")
  }

  @Test func skipsOtherSchemesAndReadsEscapesAndTokens() {
    let header = #"Basic realm="other", Bearer error=insufficient_scope, scope="a \"b\"""#
    let params = McpWWWAuthenticate.bearerParams(header)
    #expect(params["realm"] == nil)
    #expect(params["error"] == "insufficient_scope")
    #expect(params["scope"] == #"a "b""#)
  }

  @Test func noBearerMeansNoParameters() {
    #expect(McpWWWAuthenticate.bearerParams(#"Basic realm="x""#).isEmpty)
    #expect(McpWWWAuthenticate.bearerParams("").isEmpty)
  }
}

@Suite struct McpOAuthDiscoveryTests {
  let key = McpServerKey("https://mcp.example.com/public/mcp")!
  let issuer = "https://auth.example.com"

  @Test func resourceMetadataPathsGoFromThePathToTheRoot() {
    let urls = McpOAuthDiscovery.resourceMetadataURLs(key, headerURL: nil).map(\.absoluteString)
    #expect(
      urls == [
        "https://mcp.example.com/.well-known/oauth-protected-resource/public/mcp",
        "https://mcp.example.com/.well-known/oauth-protected-resource",
      ])
    let rootKey = McpServerKey("https://mcp.example.com")!
    #expect(
      McpOAuthDiscovery.resourceMetadataURLs(rootKey, headerURL: nil).map(\.absoluteString)
        == ["https://mcp.example.com/.well-known/oauth-protected-resource"])
  }

  @Test func anInsecureHeaderURLIsIgnored() {
    let plain = URL(string: "http://mcp.example.com/prm")!
    #expect(
      McpOAuthDiscovery.resourceMetadataURLs(key, headerURL: plain)
        == McpOAuthDiscovery.resourceMetadataURLs(key, headerURL: nil))
    let secure = URL(string: "https://mcp.example.com/prm")!
    #expect(McpOAuthDiscovery.resourceMetadataURLs(key, headerURL: secure) == [secure])
  }

  @Test func aResourceCoversItsOwnPathAndWhatIsBelowIt() {
    func covers(_ named: String) -> Bool {
      McpOAuthDiscovery.resource(URL(string: named)!, covers: key)
    }
    #expect(covers("https://mcp.example.com/public/mcp"))
    #expect(covers("https://mcp.example.com/public/mcp/"))
    #expect(covers("https://mcp.example.com/public"))
    #expect(covers("https://mcp.example.com"))
    #expect(!covers("https://mcp.example.com/public/mc"))
    #expect(!covers("https://mcp.example.com/other/mcp"))
    #expect(!covers("https://mcp.example.com/public/mcp/v2"))
    #expect(!covers("https://mcp.example.com:8443/public/mcp"))
  }

  @Test func serverMetadataPathsFollowTheSpecsOrder() {
    let withPath = McpOAuthDiscovery.serverMetadataURLs(URL(string: "https://auth.example.com/tenant1")!)
    #expect(
      withPath.map(\.absoluteString) == [
        "https://auth.example.com/.well-known/oauth-authorization-server/tenant1",
        "https://auth.example.com/.well-known/openid-configuration/tenant1",
        "https://auth.example.com/tenant1/.well-known/openid-configuration",
      ])
    let bare = McpOAuthDiscovery.serverMetadataURLs(URL(string: "https://auth.example.com/")!)
    #expect(
      bare.map(\.absoluteString) == [
        "https://auth.example.com/.well-known/oauth-authorization-server",
        "https://auth.example.com/.well-known/openid-configuration",
      ])
  }

  @Test func discoversFromThe401sHeader() async throws {
    let http = McpOAuthFakeHTTP()
    let prm = "https://mcp.example.com/prm"
    await http.on(
      "POST", key.description,
      .init(
        status: 401,
        headers: ["WWW-Authenticate": #"Bearer resource_metadata="\#(prm)", scope="files:read""#]))
    await http.onJSON(prm, #"{"resource":"https://mcp.example.com/public/mcp","authorization_servers":["\#(issuer)"],"scopes_supported":["files:read","files:write"]}"#)
    await http.onJSON(
      "\(issuer)/.well-known/oauth-authorization-server",
      fakeServerMetadata(issuer: issuer, scopes: ["files:read", "offline_access"]))

    let found = try await McpOAuthDiscovery(http: http).discover(key, config: McpOAuthConfig())
    #expect(found.server.issuer.absoluteString == issuer)
    #expect(found.server.tokenEndpoint.absoluteString == "\(issuer)/token")
    #expect(found.challengedScope == ["files:read"])
    #expect(found.resourceScopes == ["files:read", "files:write"])
    #expect(
      await http.asked() == [
        "POST \(key)", "GET \(prm)", "GET \(issuer)/.well-known/oauth-authorization-server",
      ])
  }

  @Test func theUnauthenticatedInitializeCarriesNoAuthorization() async throws {
    let http = McpOAuthFakeHTTP()
    _ = try? await McpOAuthDiscovery(http: http).discover(key, config: McpOAuthConfig())
    let first = await http.requests.first
    #expect(first?.httpMethod == "POST")
    #expect(first?.value(forHTTPHeaderField: "Authorization") == nil)
    let body = first?.httpBody.flatMap { String(data: $0, encoding: .utf8) } ?? ""
    #expect(body.contains(#""method":"initialize""#))
  }

  @Test func fallsBackToTheWellKnownPathsInOrder() async throws {
    let http = McpOAuthFakeHTTP()
    await http.on("POST", key.description, .init(status: 401, headers: ["WWW-Authenticate": "Bearer"]))
    await http.onJSON(
      "https://mcp.example.com/.well-known/oauth-protected-resource",
      #"{"resource":"https://mcp.example.com","authorization_servers":["\#(issuer)"]}"#)
    await http.onJSON("\(issuer)/.well-known/openid-configuration", fakeServerMetadata(issuer: issuer))

    let found = try await McpOAuthDiscovery(http: http).discover(key, config: McpOAuthConfig())
    #expect(found.server.issuer.absoluteString == issuer)
    #expect(
      await http.asked() == [
        "POST \(key)",
        "GET https://mcp.example.com/.well-known/oauth-protected-resource/public/mcp",
        "GET https://mcp.example.com/.well-known/oauth-protected-resource",
        "GET \(issuer)/.well-known/oauth-authorization-server",
        "GET \(issuer)/.well-known/openid-configuration",
      ])
  }

  @Test func noResourceMetadataFails() async {
    let http = McpOAuthFakeHTTP()
    await #expect(throws: McpOAuthFailure.noResourceMetadata) {
      try await McpOAuthDiscovery(http: http).discover(key, config: McpOAuthConfig())
    }
  }

  @Test func aResourceOnAnotherSiteFails() async {
    let http = McpOAuthFakeHTTP()
    await http.onJSON(
      "https://mcp.example.com/.well-known/oauth-protected-resource/public/mcp",
      #"{"resource":"https://evil.example.net/mcp","authorization_servers":["\#(issuer)"]}"#)
    await #expect(throws: McpOAuthFailure.resourceMismatch) {
      try await McpOAuthDiscovery(http: http).discover(key, config: McpOAuthConfig())
    }
  }

  /// RFC 9728 makes `resource` required, and its check a must (§3.3).
  @Test func aMissingResourceFails() async {
    let http = McpOAuthFakeHTTP()
    await http.onJSON(
      "https://mcp.example.com/.well-known/oauth-protected-resource/public/mcp",
      #"{"authorization_servers":["\#(issuer)"]}"#)
    await #expect(throws: McpOAuthFailure.resourceMismatch) {
      try await McpOAuthDiscovery(http: http).discover(key, config: McpOAuthConfig())
    }
  }

  /// Plain http to another machine: nothing is sent, not even the first `initialize`.
  @Test func aPlainHTTPServerIsRefusedBeforeAnythingIsSent() async {
    let http = McpOAuthFakeHTTP()
    let plain = McpServerKey("http://mcp.example.com/public/mcp")!
    await #expect(throws: McpOAuthFailure.insecureServer) {
      try await McpOAuthDiscovery(http: http).discover(plain, config: McpOAuthConfig())
    }
    #expect(await http.asked().isEmpty)
  }

  @Test func aPlainHTTPServerOnThisMachineIsAllowed() async {
    let http = McpOAuthFakeHTTP()
    let local = McpServerKey("http://127.0.0.1:8080/mcp")!
    await #expect(throws: McpOAuthFailure.noResourceMetadata) {
      try await McpOAuthDiscovery(http: http).discover(local, config: McpOAuthConfig())
    }
    #expect(await http.asked().first == "POST \(local)")
  }

  /// A 307 or 308 would re-send a token request's body to wherever it points.
  @Test func noRedirectIsEverFollowed() throws {
    let from = try #require(URL(string: "https://auth.example.com/token"))
    for (status, to) in [
      (307, "https://evil.example.net/token"), (308, "http://auth.example.com/token"),
      (302, "https://auth.example.com/token2"),
    ] {
      let response = try #require(
        HTTPURLResponse(
          url: from, statusCode: status, httpVersion: "HTTP/1.1", headerFields: ["Location": to]))
      let next = URLRequest(url: try #require(URL(string: to)))
      #expect(McpOAuthURLSession.follow(response, to: next) == nil)
    }
  }

  @Test func aResourceForAnotherPathOnTheSameSiteFails() async {
    let http = McpOAuthFakeHTTP()
    await http.onJSON(
      "https://mcp.example.com/.well-known/oauth-protected-resource/public/mcp",
      #"{"resource":"https://mcp.example.com/private","authorization_servers":["\#(issuer)"]}"#)
    await #expect(throws: McpOAuthFailure.resourceMismatch) {
      try await McpOAuthDiscovery(http: http).discover(key, config: McpOAuthConfig())
    }
  }

  @Test func theIssuerMustMatchExactly() async {
    let http = McpOAuthFakeHTTP()
    await http.onJSON(
      "https://mcp.example.com/.well-known/oauth-protected-resource/public/mcp",
      #"{"resource":"https://mcp.example.com/public/mcp","authorization_servers":["\#(issuer)"]}"#)
    await http.onJSON(
      "\(issuer)/.well-known/oauth-authorization-server",
      fakeServerMetadata(issuer: "https://auth.example.com/other"))
    await #expect(throws: McpOAuthFailure.issuerMismatch) {
      try await McpOAuthDiscovery(http: http).discover(key, config: McpOAuthConfig())
    }
  }

  @Test func aTrailingSlashOnABareIssuerStillMatches() {
    #expect(
      McpOAuthDiscovery.sameIssuer(
        URL(string: "https://auth.example.com/")!, URL(string: "https://auth.example.com")!))
    #expect(
      !McpOAuthDiscovery.sameIssuer(
        URL(string: "https://Auth.example.com")!, URL(string: "https://auth.example.com")!))
  }

  @Test func aServerWithoutS256Fails() async {
    let http = McpOAuthFakeHTTP()
    await http.onJSON(
      "https://mcp.example.com/.well-known/oauth-protected-resource/public/mcp",
      #"{"resource":"https://mcp.example.com/public/mcp","authorization_servers":["\#(issuer)"]}"#)
    await http.onJSON(
      "\(issuer)/.well-known/oauth-authorization-server",
      fakeServerMetadata(issuer: issuer, methods: ["plain"]))
    await #expect(throws: McpOAuthFailure.noPKCE) {
      try await McpOAuthDiscovery(http: http).discover(key, config: McpOAuthConfig())
    }
  }

  @Test func anInsecureEndpointFails() async {
    let http = McpOAuthFakeHTTP()
    let plain = "http://auth.example.com"
    await http.onJSON(
      "https://mcp.example.com/.well-known/oauth-protected-resource/public/mcp",
      #"{"resource":"https://mcp.example.com/public/mcp","authorization_servers":["\#(plain)"]}"#)
    await #expect(throws: McpOAuthFailure.noServerMetadata) {
      try await McpOAuthDiscovery(http: http).discover(key, config: McpOAuthConfig())
    }
    #expect(McpOAuthDiscovery.isSecure(URL(string: "http://127.0.0.1:9000/token")!))
  }

  @Test func aConfiguredMetadataURLReplacesServerDiscovery() async throws {
    let http = McpOAuthFakeHTTP()
    let meta = "https://login.example.org/custom/meta"
    await http.onJSON(
      "https://mcp.example.com/.well-known/oauth-protected-resource/public/mcp",
      #"{"resource":"https://mcp.example.com/public/mcp","authorization_servers":["\#(issuer)"]}"#)
    await http.onJSON(meta, fakeServerMetadata(issuer: "https://login.example.org/custom"))
    let config = McpOAuthConfig(metadataURL: URL(string: meta))
    let found = try await McpOAuthDiscovery(http: http).discover(key, config: config)
    #expect(found.server.issuer.absoluteString == "https://login.example.org/custom")
    #expect(!(await http.asked()).contains { $0.contains("auth.example.com") })
  }

  @Test func aConfiguredMetadataURLMustNameAnIssuerOnItsSite() async {
    let http = McpOAuthFakeHTTP()
    let meta = "https://login.example.org/meta"
    await http.onJSON(
      "https://mcp.example.com/.well-known/oauth-protected-resource/public/mcp",
      #"{"resource":"https://mcp.example.com/public/mcp"}"#)
    await http.onJSON(meta, fakeServerMetadata(issuer: "https://elsewhere.example.org"))
    await #expect(throws: McpOAuthFailure.issuerMismatch) {
      try await McpOAuthDiscovery(http: http).discover(
        key, config: McpOAuthConfig(metadataURL: URL(string: meta)))
    }
  }

  @Test func scopesFollowTheDesignsOrder() {
    let server = McpAuthServerMetadata(
      issuer: URL(string: issuer)!, authorizationEndpoint: URL(string: "\(issuer)/a")!,
      tokenEndpoint: URL(string: "\(issuer)/t")!, scopesSupported: ["read", "offline_access"])
    let found = McpOAuthDiscovered(
      key: key, server: server, challengedScope: ["read"], resourceScopes: ["read", "write"])
    #expect(found.scopes(configured: []) == ["read", "offline_access"])
    #expect(found.scopes(configured: ["write"], challenged: ["admin"]) == ["write", "admin", "offline_access"])
    var plain = found
    plain.challengedScope = []
    plain.server.scopesSupported = nil
    #expect(plain.scopes(configured: [], challenged: ["read"]) == ["read", "write"])
  }
}

@Suite struct McpOAuthRegistrationTests {
  let server = McpAuthServerMetadata(
    issuer: URL(string: "https://auth.example.com")!,
    authorizationEndpoint: URL(string: "https://auth.example.com/authorize")!,
    tokenEndpoint: URL(string: "https://auth.example.com/token")!,
    registrationEndpoint: URL(string: "https://auth.example.com/register")!)

  @Test func aConfiguredClientIDIsUsedWithoutRegistering() async throws {
    let http = McpOAuthFakeHTTP()
    let client = try await McpOAuthRegistration(http: http).client(
      for: server, config: McpOAuthConfig(clientID: "fixed"), port: 8123)
    #expect(client == McpOAuthClient(clientID: "fixed", redirectPort: 8123, registered: false))
    #expect(await http.requests.isEmpty)
  }

  @Test func registersAsANativePublicClient() async throws {
    let http = McpOAuthFakeHTTP()
    await http.on(
      "POST", "https://auth.example.com/register", .init(status: 201, body: #"{"client_id":"dyn-1"}"#))
    let client = try await McpOAuthRegistration(http: http).client(
      for: server, config: McpOAuthConfig(), port: 50123)
    #expect(client == McpOAuthClient(clientID: "dyn-1", redirectPort: 50123, registered: true))
    let sent = await http.lastJSON("https://auth.example.com/register")
    #expect(sent["application_type"] == "native")
    #expect(sent["token_endpoint_auth_method"] == "none")
    #expect(sent["grant_types"] == "authorization_code refresh_token")
    #expect(sent["redirect_uris"] == "http://127.0.0.1:50123/callback")
  }

  @Test func noRegistrationEndpointNeedsAClientID() async {
    var bare = server
    bare.registrationEndpoint = nil
    await #expect(throws: McpOAuthFailure.needsClientID) {
      try await McpOAuthRegistration(http: McpOAuthFakeHTTP()).client(
        for: bare, config: McpOAuthConfig(), port: 1)
    }
  }

  @Test func aRefusedRegistrationFails() async {
    let http = McpOAuthFakeHTTP()
    await http.on(
      "POST", "https://auth.example.com/register", .init(status: 400, body: #"{"error":"nope"}"#))
    await #expect(throws: McpOAuthFailure.registrationFailed) {
      try await McpOAuthRegistration(http: http).client(
        for: server, config: McpOAuthConfig(), port: 1)
    }
  }
}
