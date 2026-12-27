import Foundation
import Testing

@testable import MacsModel

private let tokenURL = "https://auth.example.com/token"
private let revokeURL = "https://auth.example.com/revoke"
private let serverKey = McpServerKey("https://mcp.example.com/mcp")!
private let start = Date(timeIntervalSince1970: 3_000_000)

/// A clock the test moves by hand; its sleeps never end on their own, so only the test
/// wakes the refresher.
final class McpOAuthFakeClock: McpOAuthClock, @unchecked Sendable {
  private let lock = NSLock()
  private var current: Date
  /// Each sleep moves the clock to its end and returns, for the timer's own test.
  let jumps: Bool

  init(_ start: Date, jumps: Bool = false) {
    current = start
    self.jumps = jumps
  }

  var now: Date { lock.withLock { current } }
  func set(_ date: Date) { lock.withLock { current = date } }

  func sleep(until date: Date) async throws {
    if jumps {
      lock.withLock { current = max(current, date) }
      try Task.checkCancellation()
      return
    }
    while true { try await Task.sleep(for: .seconds(3600)) }
  }
}

/// Records what the refresher sends, and what the Keychain held at that moment.
actor McpOAuthFakeSender: McpTokenSending {
  private let keeper: McpOAuthMemoryKeeper?
  private(set) var sent: [McpTokenUpdate] = []
  private(set) var keptAtSend: [String?] = []
  private var waiters: [(Int, CheckedContinuation<Void, Never>)] = []

  init(keeper: McpOAuthMemoryKeeper? = nil) { self.keeper = keeper }

  func send(_ update: McpTokenUpdate) async {
    sent.append(update)
    keptAtSend.append(try? keeper?.load(update.key)?.accessToken)
    let ready = waiters.filter { $0.0 <= sent.count }
    waiters.removeAll { $0.0 <= sent.count }
    for waiter in ready { waiter.1.resume() }
  }

  /// Waits until `count` updates have been sent.
  func waitFor(_ count: Int) async {
    if sent.count >= count { return }
    await withCheckedContinuation { waiters.append((count, $0)) }
  }
}

private func tokenSet(
  issued: Date = start, lifetime: TimeInterval = 3600, refresh: String? = "rt1"
) -> McpOAuthTokenSet {
  McpOAuthTokenSet(
    issuer: URL(string: "https://auth.example.com")!, tokenEndpoint: URL(string: tokenURL)!,
    revocationEndpoint: URL(string: revokeURL)!, clientID: "client 1", redirectPort: 50123,
    scope: "files:read", accessToken: "at1", refreshToken: refresh,
    expiresAt: issued.addingTimeInterval(lifetime), issuedAt: issued)
}

private struct Rig {
  let http = McpOAuthFakeHTTP()
  let keeper = McpOAuthMemoryKeeper()
  let clock: McpOAuthFakeClock
  let sender: McpOAuthFakeSender
  let refresher: McpOAuthRefresher

  init(jumps: Bool = false) {
    clock = McpOAuthFakeClock(start, jumps: jumps)
    sender = McpOAuthFakeSender(keeper: keeper)
    refresher = McpOAuthRefresher(
      key: serverKey, endpoint: McpOAuthTokenEndpoint(http: http), keeper: keeper,
      sender: sender, clock: clock)
  }

  func answerRefresh(_ token: String, lifetime: Int = 3600) async {
    await http.on(
      "POST", tokenURL,
      .init(status: 200, body: #"{"access_token":"\#(token)","expires_in":\#(lifetime)}"#))
  }

  func refreshAsks() async -> Int { await http.asked().filter { $0 == "POST \(tokenURL)" }.count }
}

@Suite struct McpOAuthRefreshTimingTests {
  @Test func refreshesAt80PercentOrFiveMinutesBeforeExpiry() {
    #expect(McpOAuthRefreshTiming.refreshAt(tokenSet(lifetime: 3600)) == start.addingTimeInterval(2880))
    #expect(McpOAuthRefreshTiming.refreshAt(tokenSet(lifetime: 600)) == start.addingTimeInterval(300))
  }

  @Test func neverRefreshesBeforeHalfTheLifetime() {
    #expect(McpOAuthRefreshTiming.refreshAt(tokenSet(lifetime: 120)) == start.addingTimeInterval(60))
    #expect(McpOAuthRefreshTiming.refreshAt(tokenSet(lifetime: 300)) == start.addingTimeInterval(150))
  }

  @Test func aSetWithoutIssuedAtReadsAsAnHourLong() {
    var set = tokenSet(lifetime: 3600)
    set.issuedAt = nil
    #expect(McpOAuthRefreshTiming.refreshAt(set) == start.addingTimeInterval(2880))
  }

  @Test func backsOffFrom30SecondsToFiveMinutes() {
    #expect(McpOAuthRefreshTiming.backoff(after: nil) == 30)
    #expect(McpOAuthRefreshTiming.backoff(after: 30) == 60)
    #expect(McpOAuthRefreshTiming.backoff(after: 160) == 300)
    #expect(McpOAuthRefreshTiming.backoff(after: 300) == 300)
  }
}

@Suite struct McpOAuthRefresherTests {
  @Test func aSignInIsKeptThenSentThenScheduled() async {
    let rig = Rig()
    await rig.refresher.signedIn(tokenSet())
    #expect(await rig.sender.sent == [McpTokenUpdate(key: serverKey, authorization: "Bearer at1", state: .ok)])
    #expect(await rig.sender.keptAtSend == ["at1"])
    #expect(await rig.refresher.nextWake == start.addingTimeInterval(2880))
    #expect(await rig.refresher.status.expiresAt == start.addingTimeInterval(3600))
  }

  @Test func aDueRefreshWritesTheKeychainBeforeItSends() async throws {
    let rig = Rig()
    await rig.answerRefresh("at2")
    await rig.refresher.signedIn(tokenSet())
    rig.clock.set(start.addingTimeInterval(2880))
    await rig.refresher.wake()
    let sent = await rig.sender.sent
    #expect(sent.last == McpTokenUpdate(key: serverKey, authorization: "Bearer at2", state: .ok))
    #expect(await rig.sender.keptAtSend.last == "at2")
    #expect(try rig.keeper.load(serverKey)?.refreshToken == "rt1")
    #expect(await rig.refresher.nextWake == start.addingTimeInterval(2880 + 2880))
  }

  @Test func invalidGrantKeepsTheRegistrationAndAsksForASignIn() async throws {
    let rig = Rig()
    await rig.http.on("POST", tokenURL, .init(status: 400, body: #"{"error":"invalid_grant"}"#))
    await rig.refresher.signedIn(tokenSet())
    await rig.refresher.refresh()
    #expect(await rig.sender.sent.last == McpTokenUpdate(key: serverKey, authorization: nil, state: .needsSignIn))
    let kept = try #require(try rig.keeper.load(serverKey))
    #expect(kept.clientID == "client 1")
    #expect(!kept.hasTokens)
    #expect(kept.refreshToken == nil)
    #expect(await rig.refresher.nextWake == nil)
  }

  @Test func aFailureBacksOffAndKeepsTheOldToken() async {
    let rig = Rig()
    await rig.http.on("POST", tokenURL, .init(status: 503))
    await rig.refresher.signedIn(tokenSet())
    rig.clock.set(start.addingTimeInterval(2880))
    await rig.refresher.wake()
    #expect(await rig.refresher.nextWake == start.addingTimeInterval(2880 + 30))
    rig.clock.set(start.addingTimeInterval(2880 + 30))
    await rig.refresher.wake()
    #expect(await rig.refresher.nextWake == start.addingTimeInterval(2880 + 30 + 60))
    #expect(await rig.sender.sent.count == 1)
    #expect(await rig.refresher.state == .ok)
  }

  @Test func theRetryNeverPassesTheExpiry() async {
    let rig = Rig()
    await rig.http.on("POST", tokenURL, .init(status: 503))
    await rig.refresher.signedIn(tokenSet(lifetime: 600))
    rig.clock.set(start.addingTimeInterval(590))
    await rig.refresher.wake()
    #expect(await rig.refresher.nextWake == start.addingTimeInterval(600))
  }

  @Test func atExpiryAFailingRefreshSendsNullRefreshingOnce() async {
    let rig = Rig()
    await rig.http.on("POST", tokenURL, .init(status: 503))
    await rig.http.on("POST", tokenURL, .init(status: 503))
    await rig.answerRefresh("at2")
    await rig.refresher.signedIn(tokenSet(lifetime: 600))
    rig.clock.set(start.addingTimeInterval(600))
    await rig.refresher.wake()
    let refreshing = McpTokenUpdate(key: serverKey, authorization: nil, state: .refreshing)
    #expect(await rig.sender.sent.last == refreshing)
    rig.clock.set(start.addingTimeInterval(630))
    await rig.refresher.wake()
    #expect(await rig.sender.sent.filter { $0 == refreshing }.count == 1)
    #expect(await rig.refresher.nextWake == start.addingTimeInterval(630 + 60))
    rig.clock.set(start.addingTimeInterval(690))
    await rig.refresher.wake()
    #expect(await rig.sender.sent.last?.state == .ok)
  }

  @Test func withoutARefreshTokenTheExpiryAsksForASignIn() async {
    let rig = Rig()
    await rig.refresher.signedIn(tokenSet(refresh: nil))
    #expect(await rig.refresher.nextWake == start.addingTimeInterval(3600))
    rig.clock.set(start.addingTimeInterval(3600))
    await rig.refresher.wake()
    #expect(await rig.sender.sent.last == McpTokenUpdate(key: serverKey, authorization: nil, state: .needsSignIn))
    #expect(await rig.refreshAsks() == 0)
  }

  @Test func aLockedKeychainKeepsTheSetInMemoryAndRetries() async throws {
    let rig = Rig()
    rig.keeper.setLocked(true)
    await rig.refresher.signedIn(tokenSet())
    #expect(await rig.sender.sent.last?.authorization == "Bearer at1")
    #expect(await rig.refresher.status.unsaved)
    #expect(await rig.refresher.retryWrite() == false)
    rig.keeper.setLocked(false)
    #expect(await rig.refresher.retryWrite())
    #expect(await rig.refresher.status.unsaved == false)
    #expect(try rig.keeper.load(serverKey)?.accessToken == "at1")
  }

  @Test func anUnauthorizedAskRefreshesUnlessTheTokenIsFresh() async {
    let rig = Rig()
    await rig.answerRefresh("at2")
    await rig.refresher.signedIn(tokenSet())
    rig.clock.set(start.addingTimeInterval(20))
    await rig.refresher.tokenWanted(unauthorized: true)
    #expect(await rig.refreshAsks() == 0)
    #expect(await rig.sender.sent.last?.authorization == "Bearer at1")
    rig.clock.set(start.addingTimeInterval(31))
    await rig.refresher.tokenWanted(unauthorized: true)
    #expect(await rig.refreshAsks() == 1)
    #expect(await rig.sender.sent.last?.authorization == "Bearer at2")
  }

  @Test func aShortLivedTokenIsNotRefreshedAgainBeforeItsFloor() async {
    let rig = Rig()
    await rig.answerRefresh("at2", lifetime: 120)
    await rig.refresher.signedIn(tokenSet(lifetime: 120))
    #expect(await rig.refresher.nextWake == start.addingTimeInterval(60))
    rig.clock.set(start.addingTimeInterval(60))
    await rig.refresher.wake()
    #expect(await rig.refreshAsks() == 1)
    #expect(await rig.refresher.nextWake == start.addingTimeInterval(60 + 60))
  }

  @Test func anUnauthorizedAskWithoutARefreshTokenAsksForASignIn() async throws {
    let rig = Rig()
    await rig.refresher.signedIn(tokenSet(refresh: nil))
    rig.clock.set(start.addingTimeInterval(20))
    await rig.refresher.tokenWanted(unauthorized: true)
    #expect(await rig.sender.sent.last?.authorization == "Bearer at1")
    rig.clock.set(start.addingTimeInterval(31))
    await rig.refresher.tokenWanted(unauthorized: true)
    #expect(await rig.sender.sent.last == McpTokenUpdate(key: serverKey, authorization: nil, state: .needsSignIn))
    #expect(await rig.refreshAsks() == 0)
    #expect(await rig.refresher.nextWake == nil)
    let kept = try #require(try rig.keeper.load(serverKey))
    #expect(!kept.hasTokens)
    #expect(kept.clientID == "client 1")
  }

  @Test func anAskWithNoSignInGetsNull() async {
    let rig = Rig()
    await rig.refresher.load()
    await rig.refresher.tokenWanted(unauthorized: false)
    #expect(await rig.sender.sent == [McpTokenUpdate(key: serverKey, authorization: nil, state: .needsSignIn)])
  }

  @Test func signOutDeletesRevokesThenSendsNull() async throws {
    let rig = Rig()
    await rig.refresher.signedIn(tokenSet())
    await rig.refresher.signOut()
    #expect(try rig.keeper.load(serverKey) == nil)
    #expect(await rig.http.lastForm(revokeURL)["token"] == "rt1")
    #expect(await rig.sender.sent.last == McpTokenUpdate(key: serverKey, authorization: nil, state: .needsSignIn))
    #expect(await rig.sender.keptAtSend.last == .some(nil))
    #expect(await rig.refresher.nextWake == nil)
  }

  @Test func loadPicksUpAStoredSet() async throws {
    let rig = Rig()
    try rig.keeper.save(tokenSet(), for: serverKey)
    await rig.refresher.load()
    #expect(await rig.refresher.state == .ok)
    #expect(await rig.refresher.nextWake == start.addingTimeInterval(2880))
    #expect(await rig.sender.sent.isEmpty)
  }

  @Test func loadRefreshesAnExpiredSet() async throws {
    let rig = Rig()
    await rig.answerRefresh("at2")
    try rig.keeper.save(tokenSet(issued: start.addingTimeInterval(-7200)), for: serverKey)
    await rig.refresher.load()
    #expect(await rig.sender.sent.last?.authorization == "Bearer at2")
    #expect(try rig.keeper.load(serverKey)?.accessToken == "at2")
  }

  @Test func loadDropsAnExpiredSetThatCantRefresh() async throws {
    let rig = Rig()
    try rig.keeper.save(tokenSet(issued: start.addingTimeInterval(-7200), refresh: nil), for: serverKey)
    await rig.refresher.load()
    #expect(await rig.refresher.state == .needsSignIn)
    #expect(try rig.keeper.load(serverKey)?.clientID == "client 1")
    #expect(try rig.keeper.load(serverKey)?.hasTokens == false)
  }

  @Test func theTimerWakesTheRefresherOnItsOwn() async {
    let rig = Rig(jumps: true)
    await rig.refresher.signedIn(tokenSet(refresh: nil))
    await rig.sender.waitFor(2)
    #expect(await rig.sender.sent.last?.state == .needsSignIn)
  }
}
