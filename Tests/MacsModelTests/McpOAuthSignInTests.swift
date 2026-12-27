import Foundation
import MacsTestSupport
import Testing

@testable import MacsModel

private let issuer = "https://auth.example.com"
private let key = McpServerKey("https://mcp.example.com/mcp")!
private let server = McpAuthServerMetadata(
  issuer: URL(string: issuer)!, authorizationEndpoint: URL(string: "\(issuer)/authorize")!,
  tokenEndpoint: URL(string: "\(issuer)/token")!,
  revocationEndpoint: URL(string: "\(issuer)/revoke")!)

private func pending(sendsIss: Bool = false) -> McpOAuthPending {
  var metadata = server
  metadata.authorizationResponseIssParameterSupported = sendsIss
  return McpOAuthPending(
    key: key, server: metadata,
    client: McpOAuthClient(clientID: "client 1", redirectPort: 50123, registered: true),
    scopes: ["files:read", "offline_access"], verifier: "the-verifier", state: "the-state")
}

private func callback(_ items: [String: String]) -> URLComponents {
  var parts = URLComponents(string: "/callback")!
  parts.queryItems = items.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) }
  return parts
}

@Suite struct McpOAuthPKCETests {
  @Test func theChallengeMatchesRFC7636AppendixB() {
    #expect(
      McpOAuthPKCE.challenge("dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk")
        == "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM")
  }

  @Test func randomTokensAre43CharactersOfBase64URL() {
    let one = McpOAuthPKCE.randomToken()
    #expect(one.count == 43)
    #expect(one.allSatisfy { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" })
    #expect(one != McpOAuthPKCE.randomToken())
  }
}

@Suite struct McpOAuthPendingTests {
  @Test func theAuthorizationURLCarriesEverything() throws {
    let url = pending().authorizationURL
    let parts = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false))
    let items = Dictionary(uniqueKeysWithValues: (parts.queryItems ?? []).map { ($0.name, $0.value ?? "") })
    #expect(url.absoluteString.hasPrefix("\(issuer)/authorize?"))
    #expect(items["response_type"] == "code")
    #expect(items["client_id"] == "client 1")
    #expect(items["redirect_uri"] == "http://127.0.0.1:50123/callback")
    #expect(items["state"] == "the-state")
    #expect(items["code_challenge"] == McpOAuthPKCE.challenge("the-verifier"))
    #expect(items["code_challenge_method"] == "S256")
    #expect(items["resource"] == "https://mcp.example.com/mcp")
    #expect(items["scope"] == "files:read offline_access")
    #expect(url.absoluteString.contains("scope=files%3Aread%20offline_access"))
  }

  @Test func onlyACallbackWithTheStateAnswers() {
    #expect(pending().answers(callback(["state": "the-state", "code": "c"])))
    #expect(!pending().answers(callback(["state": "other", "code": "c"])))
    var elsewhere = callback(["state": "the-state"])
    elsewhere.path = "/favicon.ico"
    #expect(!pending().answers(elsewhere))
  }

  @Test func aGoodCallbackGivesItsCode() throws {
    #expect(try pending().code(from: callback(["state": "the-state", "code": "abc"])) == "abc")
    let withIss = callback(["state": "the-state", "code": "abc", "iss": issuer])
    #expect(try pending(sendsIss: true).code(from: withIss) == "abc")
  }

  @Test func theCallbackChecksRefuseWithFixedFailures() {
    #expect(throws: McpOAuthFailure.stateMismatch) {
      try pending().code(from: callback(["state": "x", "code": "abc"]))
    }
    #expect(throws: McpOAuthFailure.callbackIssuerMismatch) {
      try pending().code(from: callback(["state": "the-state", "code": "abc", "iss": "https://evil.example.net"]))
    }
    #expect(throws: McpOAuthFailure.callbackIssuerMismatch) {
      try pending(sendsIss: true).code(from: callback(["state": "the-state", "code": "abc"]))
    }
    #expect(throws: McpOAuthFailure.authorizationRefused) {
      try pending().code(from: callback(["state": "the-state", "error": "access_denied"]))
    }
    #expect(throws: McpOAuthFailure.authorizationRefused) {
      try pending().code(from: callback(["state": "the-state"]))
    }
  }
}

@Suite struct McpOAuthLoopbackParsingTests {
  @Test func readsAGETsTarget() {
    let request = Data("GET /callback?code=a%20b&state=s HTTP/1.1\r\nHost: 127.0.0.1\r\n\r\n".utf8)
    let target = McpOAuthLoopback.requestTarget(request)
    #expect(target?.path == "/callback")
    #expect(target?.queryItems?.first { $0.name == "code" }?.value == "a b")
  }

  @Test func refusesAnythingElse() {
    #expect(McpOAuthLoopback.requestTarget(Data("POST /callback HTTP/1.1\r\n\r\n".utf8)) == nil)
    #expect(McpOAuthLoopback.requestTarget(Data("GET /callback\r\n\r\n".utf8)) == nil)
    #expect(McpOAuthLoopback.requestTarget(Data("garbage".utf8)) == nil)
  }

  @Test func thePagesCarryNoQueryText() {
    #expect(
      McpOAuthLoopback.Page.done.text
        == "FXMacroscope has the browser's answer, and shows whether the sign-in worked."
        + " You can close this tab.")
  }
}

@Suite struct McpOAuthTokenEndpointTests {
  let now = Date(timeIntervalSince1970: 1_000_000)

  @Test func exchangesTheCodeWithTheVerifierAndResource() async throws {
    let http = McpOAuthFakeHTTP()
    await http.on(
      "POST", "\(issuer)/token",
      .init(status: 200, body: #"{"access_token":"at1","token_type":"Bearer","expires_in":600,"refresh_token":"rt1"}"#))
    let set = try await McpOAuthTokenEndpoint(http: http).exchange(code: "abc", pending: pending(), now: now)
    #expect(set.accessToken == "at1")
    #expect(set.refreshToken == "rt1")
    #expect(set.expiresAt == now.addingTimeInterval(600))
    #expect(set.issuedAt == now)
    #expect(set.clientID == "client 1")
    #expect(set.redirectPort == 50123)
    #expect(set.scope == "files:read offline_access")
    #expect(set.revocationEndpoint?.absoluteString == "\(issuer)/revoke")
    #expect(set.authorization == "Bearer at1")
    let form = await http.lastForm("\(issuer)/token")
    #expect(form["grant_type"] == "authorization_code")
    #expect(form["code"] == "abc")
    #expect(form["code_verifier"] == "the-verifier")
    #expect(form["redirect_uri"] == "http://127.0.0.1:50123/callback")
    #expect(form["client_id"] == "client 1")
    #expect(form["resource"] == "https://mcp.example.com/mcp")
  }

  @Test func noExpiresInMeansAnHour() async throws {
    let http = McpOAuthFakeHTTP()
    await http.on("POST", "\(issuer)/token", .init(status: 200, body: #"{"access_token":"at1"}"#))
    let set = try await McpOAuthTokenEndpoint(http: http).exchange(code: "c", pending: pending(), now: now)
    #expect(set.expiresAt == now.addingTimeInterval(3600))
    #expect(set.refreshToken == nil)
  }

  @Test func refusalsGiveFixedFailures() async {
    let http = McpOAuthFakeHTTP()
    await http.on("POST", "\(issuer)/token", .init(status: 400, body: #"{"error":"invalid_grant","error_description":"secret text"}"#))
    await http.on("POST", "\(issuer)/token", .init(status: 401, body: #"{"error":"invalid_client"}"#))
    await http.on("POST", "\(issuer)/token", .init(status: 200, body: #"{"token_type":"Bearer"}"#))
    await http.on("POST", "\(issuer)/token", .init(status: 200, body: #"{"access_token":"x","token_type":"MAC"}"#))
    let endpoint = McpOAuthTokenEndpoint(http: http)
    await #expect(throws: McpOAuthFailure.invalidGrant) {
      try await endpoint.exchange(code: "c", pending: pending(), now: now)
    }
    await #expect(throws: McpOAuthFailure.tokenRefused) {
      try await endpoint.exchange(code: "c", pending: pending(), now: now)
    }
    await #expect(throws: McpOAuthFailure.malformedTokenResponse) {
      try await endpoint.exchange(code: "c", pending: pending(), now: now)
    }
    await #expect(throws: McpOAuthFailure.malformedTokenResponse) {
      try await endpoint.exchange(code: "c", pending: pending(), now: now)
    }
  }

  @Test func refreshKeepsTheOldRefreshTokenWhenNoneComes() async throws {
    let http = McpOAuthFakeHTTP()
    await http.on("POST", "\(issuer)/token", .init(status: 200, body: #"{"access_token":"at2","expires_in":900}"#))
    let set = McpOAuthTokenSet.sample(now: now)
    let later = now.addingTimeInterval(500)
    let renewed = try await McpOAuthTokenEndpoint(http: http).refresh(set, key: key, now: later)
    #expect(renewed.accessToken == "at2")
    #expect(renewed.refreshToken == "rt1")
    #expect(renewed.expiresAt == later.addingTimeInterval(900))
    let form = await http.lastForm("\(issuer)/token")
    #expect(form["grant_type"] == "refresh_token")
    #expect(form["refresh_token"] == "rt1")
    #expect(form["resource"] == "https://mcp.example.com/mcp")
    #expect(form["scope"] == "files:read")
  }

  @Test func noRefreshTokenIsAnInvalidGrant() async {
    var set = McpOAuthTokenSet.sample(now: now)
    set.refreshToken = nil
    await #expect(throws: McpOAuthFailure.invalidGrant) {
      try await McpOAuthTokenEndpoint(http: McpOAuthFakeHTTP()).refresh(set, key: key, now: now)
    }
  }

  @Test func revokesTheRefreshToken() async {
    let http = McpOAuthFakeHTTP()
    await McpOAuthTokenEndpoint(http: http).revoke(.sample(now: now))
    let form = await http.lastForm("\(issuer)/revoke")
    #expect(form["token"] == "rt1")
    #expect(form["token_type_hint"] == "refresh_token")
  }

  @Test func aSetRoundTripsAndNeverPrintsItsTokens() throws {
    let set = McpOAuthTokenSet.sample(now: now)
    let data = try JSONEncoder().encode(set)
    #expect(try JSONDecoder().decode(McpOAuthTokenSet.self, from: data) == set)
    #expect(!"\(set)".contains("at1"))
    #expect(!String(reflecting: set).contains("rt1"))
    #expect(!set.registrationOnly.hasTokens)
    #expect(set.registrationOnly.clientID == set.clientID)
  }
}

@Suite struct McpOAuthSignInTests {
  let now = Date(timeIntervalSince1970: 2_000_000)

  private func serverHTTP(registration: Bool = true) async -> McpOAuthFakeHTTP {
    let http = McpOAuthFakeHTTP()
    await http.onJSON(
      "https://mcp.example.com/.well-known/oauth-protected-resource/mcp",
      #"{"resource":"https://mcp.example.com/mcp","authorization_servers":["\#(issuer)"],"scopes_supported":["files:read"]}"#)
    await http.onJSON(
      "\(issuer)/.well-known/oauth-authorization-server",
      fakeServerMetadata(issuer: issuer, registration: registration, scopes: ["offline_access"]))
    await http.on("POST", "\(issuer)/register", .init(status: 201, body: #"{"client_id":"dyn-1"}"#))
    await http.on(
      "POST", "\(issuer)/token",
      .init(status: 200, body: #"{"access_token":"at1","expires_in":600,"refresh_token":"rt1"}"#))
    return http
  }

  private func signIn(_ http: McpOAuthFakeHTTP, _ listener: McpOAuthFakeListener, iss: String? = issuer)
    -> McpOAuthSignIn
  {
    McpOAuthSignIn(
      http: http, makeListener: { listener },
      openURL: fakeBrowser(listener) { _ in
        [URLQueryItem(name: "code", value: "the-code")] + (iss.map { [URLQueryItem(name: "iss", value: $0)] } ?? [])
      },
      now: { [now] in now })
  }

  @Test func aFirstSignInRegistersOnAnyPortAndExchanges() async throws {
    let http = await serverHTTP()
    let listener = McpOAuthFakeListener()
    let set = try await signIn(http, listener).signIn(key, config: McpOAuthConfig())
    #expect(set.accessToken == "at1")
    #expect(set.clientID == "dyn-1")
    #expect(set.redirectPort == 50_999)
    #expect(set.scope == "files:read offline_access")
    #expect(listener.opened == [0])
    #expect(listener.closed)
    #expect(await http.lastJSON("\(issuer)/register")["redirect_uris"] == "http://127.0.0.1:50999/callback")
    #expect(await http.lastForm("\(issuer)/token")["code"] == "the-code")
  }

  @Test func aStoredSetsRegistrationAndPortAreReused() async throws {
    let http = await serverHTTP()
    let listener = McpOAuthFakeListener()
    var stored = McpOAuthTokenSet.sample(now: now)
    stored.redirectPort = 41_000
    let set = try await signIn(http, listener).signIn(key, config: McpOAuthConfig(), stored: stored)
    #expect(set.clientID == "client 1")
    #expect(set.redirectPort == 41_000)
    #expect(listener.opened == [41_000])
    let asked = await http.asked()
    #expect(!asked.contains("POST \(issuer)/register"))
  }

  @Test func aTakenStoredPortGivesWayToAnother() async throws {
    let http = await serverHTTP()
    let listener = McpOAuthFakeListener()
    listener.takenPorts = [41_000]
    var stored = McpOAuthTokenSet.sample(now: now)
    stored.redirectPort = 41_000
    let set = try await signIn(http, listener).signIn(key, config: McpOAuthConfig(), stored: stored)
    #expect(listener.opened == [41_000, 0])
    #expect(Array(listener.events.prefix(3)) == ["open 41000", "close", "open 0"])
    #expect(set.redirectPort == 50_999)
    #expect(set.clientID == "client 1")
  }

  @Test func aTakenConfiguredPortFails() async {
    let http = await serverHTTP()
    let listener = McpOAuthFakeListener()
    listener.takenPorts = [8123]
    await #expect(throws: McpOAuthFailure.noCallbackPort) {
      try await signIn(http, listener).signIn(key, config: McpOAuthConfig(clientID: "fixed", callbackPort: 8123))
    }
  }

  @Test func anIssuerChangeRegistersAgain() async throws {
    let http = await serverHTTP()
    let listener = McpOAuthFakeListener()
    var stored = McpOAuthTokenSet.sample(now: now)
    stored.issuer = URL(string: "https://old.example.com")!
    let set = try await signIn(http, listener).signIn(key, config: McpOAuthConfig(), stored: stored)
    #expect(set.clientID == "dyn-1")
    #expect(listener.opened == [0])
  }

  @Test func registerAgainDropsTheStoredRegistration() async throws {
    let http = await serverHTTP()
    let set = try await signIn(http, McpOAuthFakeListener()).signIn(
      key, config: McpOAuthConfig(), stored: .sample(now: now), registerAgain: true)
    #expect(set.clientID == "dyn-1")
  }

  @Test func aCallbackFromTheWrongIssuerIsRefused() async {
    let http = await serverHTTP()
    await #expect(throws: McpOAuthFailure.callbackIssuerMismatch) {
      try await signIn(http, McpOAuthFakeListener(), iss: "https://evil.example.net").signIn(
        key, config: McpOAuthConfig())
    }
  }

  @Test func noBrowserMeansNoSignIn() async {
    let http = await serverHTTP()
    let signIn = McpOAuthSignIn(http: http, makeListener: { McpOAuthFakeListener() }, openURL: { _ in false })
    await #expect(throws: McpOAuthFailure.authorizationRefused) {
      try await signIn.signIn(key, config: McpOAuthConfig())
    }
  }
}

/// Runs the real listener on loopback TCP, which the sandbox refuses.
@Suite(.enabled(if: outsideTestsEnabled, "needs a loopback TCP listener; run via swift-test-outside"))
struct OutsideMcpOAuthLoopbackTests {
  @Test func theListenerTakesTheAcceptedCallbackAndCloses() async throws {
    let listener = McpOAuthLoopbackListener()
    let port = try await listener.open(port: 0) {
      McpOAuthPending.value("state", in: $0) == "good"
    }
    #expect(port != 0)
    let session = URLSession(configuration: .ephemeral)
    let (_, stray) = try await session.data(from: URL(string: "http://127.0.0.1:\(port)/callback?state=bad")!)
    #expect((stray as? HTTPURLResponse)?.statusCode == 400)
    let (body, good) = try await session.data(
      from: URL(string: "http://127.0.0.1:\(port)/callback?state=good&code=abc")!)
    #expect((good as? HTTPURLResponse)?.statusCode == 200)
    #expect(String(decoding: body, as: UTF8.self).contains("close this tab"))
    let answer = try await listener.wait(timeout: 5)
    #expect(McpOAuthPending.value("code", in: answer) == "abc")
  }

  @Test func theWaitTimesOut() async throws {
    let listener = McpOAuthLoopbackListener()
    _ = try await listener.open(port: 0) { _ in true }
    await #expect(throws: McpOAuthFailure.timedOut) { try await listener.wait(timeout: 0.2) }
  }
}

extension McpOAuthTokenSet {
  static func sample(now: Date) -> McpOAuthTokenSet {
    let base = "https://auth.example.com"
    return McpOAuthTokenSet(
      issuer: URL(string: base)!, tokenEndpoint: URL(string: "\(base)/token")!,
      revocationEndpoint: URL(string: "\(base)/revoke")!, clientID: "client 1",
      redirectPort: 50123, scope: "files:read", accessToken: "at1", refreshToken: "rt1",
      expiresAt: now.addingTimeInterval(3600), issuedAt: now)
  }
}
