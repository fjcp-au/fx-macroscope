import Foundation
import Testing

@testable import MacsModel

private let serverKey = McpServerKey("https://mcp.example.com/mcp")!
private let start = Date(timeIntervalSince1970: 3_000_000)

private func signedSet(_ token: String = "at1") -> McpOAuthTokenSet {
  McpOAuthTokenSet(
    issuer: URL(string: "https://auth.example.com")!,
    tokenEndpoint: URL(string: "https://auth.example.com/token")!,
    revocationEndpoint: URL(string: "https://auth.example.com/revoke")!, clientID: "client 1",
    redirectPort: 50123, scope: "files:read", accessToken: token, refreshToken: "rt1",
    expiresAt: start.addingTimeInterval(3600), issuedAt: start)
}

/// A sign-in that answers from a queue, and records what it was asked.
actor McpOAuthFakeSigner: McpOAuthSigningIn {
  struct Ask: Equatable {
    var config: McpOAuthConfig
    var challenged: [String]
    var stored: String?
    var registerAgain: Bool
  }

  private var answers: [Result<McpOAuthTokenSet, McpOAuthFailure>]
  private(set) var asks: [Ask] = []

  init(_ answers: [Result<McpOAuthTokenSet, McpOAuthFailure>]) { self.answers = answers }

  func signIn(
    _ key: McpServerKey, config: McpOAuthConfig, challenged: [String],
    stored: McpOAuthTokenSet?, registerAgain: Bool
  ) async throws -> McpOAuthTokenSet {
    asks.append(
      Ask(
        config: config, challenged: challenged, stored: stored?.clientID,
        registerAgain: registerAgain))
    return try answers.removeFirst().get()
  }
}

/// Answers the sheet as told, and records the banners.
@MainActor
final class McpOAuthFakePrompter: McpOAuthPrompting {
  var confirms = true
  private(set) var sheets: [String] = []
  private(set) var shown: [String] = []
  private(set) var withdrawn: [McpServerKey] = []

  func confirmSignIn(key: McpServerKey, name: String) async -> Bool {
    sheets.append(name)
    return confirms
  }

  func showSignInBanner(key: McpServerKey, name: String) { shown.append(name) }
  func withdrawSignInBanner(key: McpServerKey) { withdrawn.append(key) }
}

@MainActor
private struct Rig {
  let http = McpOAuthFakeHTTP()
  let keeper = McpOAuthMemoryKeeper()
  let sender: McpOAuthFakeSender
  let signer: McpOAuthFakeSigner
  let prompter = McpOAuthFakePrompter()
  let clock = McpOAuthFakeClock(start)
  let servers: McpOAuthServers

  init(_ answers: [Result<McpOAuthTokenSet, McpOAuthFailure>] = [.success(signedSet())]) {
    sender = McpOAuthFakeSender(keeper: keeper)
    signer = McpOAuthFakeSigner(answers)
    servers = McpOAuthServers(
      keeper: keeper, sender: sender, endpoint: McpOAuthTokenEndpoint(http: http),
      signer: signer, clock: clock)
    servers.prompter = prompter
  }

  func wanted(_ reason: McpTokenWantedReason, scope: String? = nil) async {
    await servers.tokenWanted(
      key: serverKey, name: "files", config: McpOAuthConfig(scopes: ["files:read"]),
      reason: reason, scope: scope)
  }
}

@MainActor
@Suite struct McpOAuthServersTests {
  @Test func anAskForAnUnknownServerListsItAnswersNullAndPostsOneBanner() async {
    let rig = Rig()
    await rig.wanted(.startup)
    await rig.wanted(.unauthorized)
    #expect(rig.servers.entries.map(\.name) == ["files"])
    #expect(rig.servers.entry(serverKey)?.status.state == .needsSignIn)
    let sent = await rig.sender.sent
    #expect(sent.map(\.authorization) == [nil, nil])
    #expect(rig.prompter.shown == ["files"])
  }

  @Test func signingInKeepsSendsAndClearsTheBanner() async throws {
    let rig = Rig()
    await rig.wanted(.startup)
    await rig.servers.signIn(serverKey)
    #expect(rig.servers.entry(serverKey)?.status.state == .ok)
    #expect(rig.servers.entry(serverKey)?.signingIn == false)
    #expect(try rig.keeper.load(serverKey)?.accessToken == "at1")
    let sent = await rig.sender.sent
    #expect(sent.last?.authorization == "Bearer at1")
    #expect(rig.prompter.withdrawn == [serverKey])
  }

  @Test func aChallengedScopeIsAskedForAtTheNextSignIn() async {
    let rig = Rig()
    await rig.wanted(.insufficientScope, scope: "files:write admin")
    await rig.wanted(.insufficientScope, scope: "files:write")
    #expect(rig.servers.entry(serverKey)?.challenged == ["files:write", "admin"])
    await rig.servers.signIn(serverKey)
    let asks = await rig.signer.asks
    #expect(asks.first?.challenged == ["files:write", "admin"])
    #expect(asks.first?.config.scopes == ["files:read"])
  }

  @Test func theRowSaysNeedsYouWhileABannerIsUpThenSignedIn() async {
    let rig = Rig()
    #expect(rig.servers.summary == .none)
    await rig.wanted(.startup)
    #expect(rig.servers.entry(serverKey)?.needsYou == true)
    #expect(rig.servers.summary == .needsYou(1))
    await rig.servers.signIn(serverKey)
    #expect(rig.servers.entry(serverKey)?.needsYou == false)
    #expect(rig.servers.summary == .signedIn(1))
    await rig.servers.signOut(serverKey)
    #expect(rig.servers.summary == .signedOut)
  }

  @Test func theSummaryTakesTheFirstCaseThatMatches() {
    var waiting = McpOAuthServerEntry(key: serverKey)
    waiting.needsYou = true
    var signing = McpOAuthServerEntry(key: McpServerKey("https://b.example.com")!)
    signing.signingIn = true
    var refreshing = McpOAuthServerEntry(key: McpServerKey("https://c.example.com")!)
    refreshing.status.state = .refreshing
    var ok = McpOAuthServerEntry(key: McpServerKey("https://d.example.com")!)
    ok.status.state = .ok
    #expect(McpOAuthServersSummary([ok, refreshing, signing, waiting]) == .needsYou(1))
    #expect(McpOAuthServersSummary([ok, refreshing, signing]) == .signingIn)
    #expect(McpOAuthServersSummary([ok, refreshing]) == .refreshing)
    #expect(McpOAuthServersSummary([ok, ok]) == .signedIn(2))
  }

  @Test func anInsufficientScopeBannersEvenWhenSignedIn() async {
    let rig = Rig()
    await rig.wanted(.startup)
    await rig.servers.signIn(serverKey)
    await rig.wanted(.insufficientScope, scope: "admin")
    #expect(rig.prompter.shown == ["files", "files"])
  }

  @Test func anInsufficientScopeBannerOutlastsARefresh() async {
    let rig = Rig([.success(signedSet()), .success(signedSet("at2"))])
    await rig.wanted(.startup)
    await rig.servers.signIn(serverKey)
    await rig.wanted(.insufficientScope, scope: "admin")
    rig.servers.apply(McpOAuthServerStatus(key: serverKey, state: .ok))
    #expect(rig.servers.entry(serverKey)?.needsYou == true)
    #expect(rig.prompter.withdrawn == [serverKey])
    await rig.servers.signIn(serverKey)
    #expect(rig.servers.entry(serverKey)?.needsYou == false)
    #expect(rig.prompter.withdrawn == [serverKey, serverKey])
  }

  @Test func anUnauthorizedAskWithoutARefreshTokenPostsTheBanner() async {
    var once = signedSet()
    once.refreshToken = nil
    let rig = Rig([.success(once)])
    await rig.wanted(.startup)
    await rig.servers.signIn(serverKey)
    rig.clock.set(start.addingTimeInterval(31))
    await rig.wanted(.unauthorized)
    #expect(rig.servers.entry(serverKey)?.status.state == .needsSignIn)
    #expect(rig.servers.entry(serverKey)?.needsYou == true)
    #expect(rig.prompter.shown == ["files", "files"])
    let sent = await rig.sender.sent
    #expect(sent.last == McpTokenUpdate(key: serverKey, authorization: nil, state: .needsSignIn))
  }

  @Test func aFailedSignInShowsWhyAndAFixedMessage() async {
    let rig = Rig([.failure(.needsClientID)])
    await rig.wanted(.startup)
    await rig.servers.signIn(serverKey)
    let entry = rig.servers.entry(serverKey)
    #expect(entry?.failure == .needsClientID)
    #expect(entry?.signingIn == false)
    #expect(entry?.status.state == .needsSignIn)
  }

  @Test func aTimedOutSignInOnAStoredRegistrationRegistersAgainNextTime() async throws {
    let rig = Rig([.failure(.timedOut), .success(signedSet("at2"))])
    try rig.keeper.save(signedSet().registrationOnly, for: serverKey)
    await rig.servers.start()
    await rig.servers.signIn(serverKey)
    await rig.servers.signIn(serverKey)
    let asks = await rig.signer.asks
    #expect(asks.map(\.registerAgain) == [false, true])
    #expect(asks.map(\.stored) == ["client 1", "client 1"])
  }

  @Test func aLoginAskWaitsForTheSheet() async {
    let rig = Rig()
    rig.prompter.confirms = false
    await rig.servers.loginAsked(key: serverKey, name: "files")
    #expect(rig.prompter.sheets == ["files"])
    #expect(await rig.signer.asks.isEmpty)
    rig.prompter.confirms = true
    await rig.servers.loginAsked(key: serverKey, name: "files")
    #expect(await rig.signer.asks.count == 1)
    #expect(rig.servers.entry(serverKey)?.status.state == .ok)
  }

  @Test func aLogoutAskSignsOutAtOnceWithNoBanner() async throws {
    let rig = Rig()
    await rig.wanted(.startup)
    await rig.servers.signIn(serverKey)
    await rig.servers.logoutAsked(key: serverKey, name: "files")
    #expect(rig.prompter.sheets.isEmpty)
    #expect(try rig.keeper.load(serverKey) == nil)
    #expect(rig.servers.entry(serverKey)?.status.state == .needsSignIn)
    let sent = await rig.sender.sent
    #expect(sent.last == McpTokenUpdate(key: serverKey, authorization: nil, state: .needsSignIn))
    #expect(rig.prompter.shown == ["files"])
  }

  @Test func aSignInLostOnItsOwnPostsTheBanner() async {
    let rig = Rig()
    await rig.wanted(.startup)
    await rig.servers.signIn(serverKey)
    rig.servers.apply(McpOAuthServerStatus(key: serverKey, state: .needsSignIn))
    #expect(rig.prompter.shown == ["files", "files"])
  }

  @Test func launchListsTheStoredServersWithoutABanner() async throws {
    let rig = Rig()
    try rig.keeper.save(signedSet(), for: serverKey)
    await rig.servers.start()
    #expect(rig.servers.entries.map(\.name) == ["mcp.example.com"])
    #expect(rig.servers.entry(serverKey)?.status.state == .ok)
    #expect(rig.prompter.shown.isEmpty)
    await rig.wanted(.startup)
    #expect(rig.servers.entries.map(\.name) == ["files"])
    let sent = await rig.sender.sent
    #expect(sent.last?.authorization == "Bearer at1")
  }
}
