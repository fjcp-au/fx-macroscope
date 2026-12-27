import Foundation

/// What macs sends a maha for one server: `mcp-token`, its header or null, and its state.
package struct McpTokenUpdate: Equatable, Sendable {
  package var key: McpServerKey
  package var authorization: String?
  package var state: McpTokenState

  package init(key: McpServerKey, authorization: String?, state: McpTokenState) {
    self.key = key
    self.authorization = authorization
    self.state = state
  }
}

/// Where `mcp-token` goes: every maha macs runs. A seam until the wire messages are in
/// scopekit.
package protocol McpTokenSending: Sendable {
  func send(_ update: McpTokenUpdate) async
}

/// What the MCP Servers pane shows of one server; never a token.
package struct McpOAuthServerStatus: Equatable, Sendable {
  package var key: McpServerKey
  package var state: McpTokenState
  package var issuer: URL?
  package var expiresAt: Date?
  /// The newest set is held in memory only: the Keychain refused the write (locked).
  package var unsaved: Bool

  package init(
    key: McpServerKey, state: McpTokenState, issuer: URL? = nil, expiresAt: Date? = nil,
    unsaved: Bool = false
  ) {
    self.key = key
    self.state = state
    self.issuer = issuer
    self.expiresAt = expiresAt
    self.unsaved = unsaved
  }
}

/// The time, and a way to wait for it, so the refresher's timing can be tested.
package protocol McpOAuthClock: Sendable {
  var now: Date { get }
  /// Waits until `date`, or throws `CancellationError` when the task is cancelled.
  func sleep(until date: Date) async throws
}

package struct McpOAuthSystemClock: McpOAuthClock {
  package init() {}
  package var now: Date { Date() }
  package func sleep(until date: Date) async throws {
    let wait = date.timeIntervalSinceNow
    if wait > 0 { try await Task.sleep(for: .seconds(wait)) }
    try Task.checkCancellation()
  }
}

/// The refresh rules of the design, as pure functions.
package enum McpOAuthRefreshTiming {
  /// Refresh at least this long before expiry.
  package static let margin: TimeInterval = 300
  /// An `unauthorized` ask within this long of a refresh is answered with the token as it is.
  package static let quiet: TimeInterval = 30
  /// How often a locked Keychain is tried again.
  package static let keychainRetry: TimeInterval = 30
  package static let firstBackoff: TimeInterval = 30
  package static let maxBackoff: TimeInterval = 300
  /// The longest single sleep, so a wake from system sleep is noticed within a minute.
  package static let longestSleep: TimeInterval = 60

  /// At 80% of the lifetime, or 5 minutes before expiry, whichever comes first; but never
  /// before half the lifetime (which decides it for any lifetime under 10 minutes), so a
  /// token of 5 minutes or less isn't refreshed again the moment it arrives. A set without
  /// `issuedAt` reads as issued an hour before it expires.
  package static func refreshAt(_ set: McpOAuthTokenSet) -> Date {
    let issued =
      set.issuedAt ?? set.expiresAt.addingTimeInterval(-McpOAuthTokenEndpoint.defaultLifetime)
    let lifetime = max(0, set.expiresAt.timeIntervalSince(issued))
    let wanted = min(
      issued.addingTimeInterval(lifetime * 0.8), set.expiresAt.addingTimeInterval(-margin))
    return max(issued.addingTimeInterval(lifetime * 0.5), wanted)
  }

  /// The wait after a failed refresh: 30 s, doubling to at most 5 minutes.
  package static func backoff(after previous: TimeInterval?) -> TimeInterval {
    guard let previous else { return firstBackoff }
    return min(previous * 2, maxBackoff)
  }
}

/// One server's tokens, from sign-in to sign-out: keeps the set, refreshes it on time, and
/// sends each change. An actor, so two refreshes of one server never overlap.
package actor McpOAuthRefresher {
  package nonisolated let key: McpServerKey
  private let endpoint: McpOAuthTokenEndpoint
  private let keeper: any McpOAuthTokenKeeping
  private let sender: any McpTokenSending
  private let clock: any McpOAuthClock
  private let report: @Sendable (McpOAuthServerStatus) async -> Void

  private(set) var set: McpOAuthTokenSet?
  private(set) var state: McpTokenState = .needsSignIn
  private(set) var unsaved = false
  private var lastRefreshed: Date?
  private var backoff: TimeInterval?
  private var retryAt: Date?
  /// Bumped by sign-in and sign-out, so a refresh that was in flight doesn't bring back
  /// what they replaced.
  private var generation = 0
  private var inFlight: Task<Void, Never>?
  private var timer: Task<Void, Never>?
  private var writer: Task<Void, Never>?
  /// When the timer is due; nil when nothing is.
  private(set) var nextWake: Date?

  package init(
    key: McpServerKey, endpoint: McpOAuthTokenEndpoint, keeper: any McpOAuthTokenKeeping,
    sender: any McpTokenSending, clock: any McpOAuthClock = McpOAuthSystemClock(),
    report: @escaping @Sendable (McpOAuthServerStatus) async -> Void = { _ in }
  ) {
    self.key = key
    self.endpoint = endpoint
    self.keeper = keeper
    self.sender = sender
    self.clock = clock
    self.report = report
  }

  package var status: McpOAuthServerStatus {
    McpOAuthServerStatus(
      key: key, state: state, issuer: set?.issuer,
      expiresAt: set?.hasTokens == true ? set?.expiresAt : nil, unsaved: unsaved)
  }

  // MARK: Events

  /// Picks up the stored set at launch. Sends nothing until asked, unless it refreshes.
  package func load() async {
    set = try? keeper.load(key)
    guard let current = set, current.hasTokens else {
      state = .needsSignIn
      await reportStatus()
      return
    }
    if clock.now < current.expiresAt {
      state = .ok
      schedule()
      await reportStatus()
    } else if current.refreshToken != nil {
      state = .refreshing
      await reportStatus()
      await refresh()
    } else {
      await expireWithoutRefresh()
    }
  }

  /// Takes the set a sign-in made: keeps it, then sends it.
  package func signedIn(_ new: McpOAuthTokenSet) async {
    generation += 1
    set = new
    state = .ok
    backoff = nil
    retryAt = nil
    lastRefreshed = clock.now
    keep(new)
    await sender.send(update)
    schedule()
    await reportStatus()
  }

  /// Answers `mcp-token-wanted`: an `unauthorized` one refreshes, or without a refresh
  /// token asks for a sign-in, unless the token is fresh from the last 30 s; any other
  /// gets the token as it is.
  package func tokenWanted(unauthorized: Bool) async {
    let fresh =
      lastRefreshed.map { clock.now.timeIntervalSince($0) < McpOAuthRefreshTiming.quiet }
      ?? false
    guard unauthorized, state == .ok, !fresh else {
      await sender.send(update)
      return
    }
    if set?.refreshToken != nil {
      await refresh()
    } else {
      await dropTokens()
    }
  }

  /// Signs out: deletes the item, revokes at the server when it can, then sends null.
  package func signOut() async {
    generation += 1
    let old = set
    set = nil
    state = .needsSignIn
    unsaved = false
    backoff = nil
    retryAt = nil
    cancelTimers()
    try? keeper.delete(key)
    if let old, old.hasTokens { await endpoint.revoke(old) }
    await sender.send(update)
    await reportStatus()
  }

  /// Stops the timers, as macs quits; the Keychain keeps the set.
  package func stop() {
    cancelTimers()
  }

  // MARK: Refresh

  /// What the timer does when it is due: the expiry first, then a refresh if one can be.
  func wake() async {
    nextWake = nil
    guard let current = set, current.hasTokens else { return }
    if current.refreshToken == nil {
      if clock.now >= current.expiresAt { await expireWithoutRefresh() } else { schedule() }
      return
    }
    if state == .ok, clock.now >= current.expiresAt {
      state = .refreshing
      await sender.send(update)
      await reportStatus()
    }
    await refresh()
  }

  /// One refresh at a time: a second ask waits for the one in flight.
  func refresh() async {
    if let inFlight {
      await inFlight.value
      return
    }
    let task = Task { await self.performRefresh() }
    inFlight = task
    await task.value
    inFlight = nil
  }

  private func performRefresh() async {
    guard let current = set, current.hasTokens else { return }
    let started = generation
    do {
      let renewed = try await endpoint.refresh(current, key: key, now: clock.now)
      guard generation == started else { return }
      set = renewed
      state = .ok
      backoff = nil
      retryAt = nil
      lastRefreshed = clock.now
      keep(renewed)
      await sender.send(update)
    } catch McpOAuthFailure.invalidGrant {
      guard generation == started else { return }
      await dropTokens()
      return
    } catch {
      guard generation == started else { return }
      let delay = McpOAuthRefreshTiming.backoff(after: backoff)
      backoff = delay
      retryAt = clock.now.addingTimeInterval(delay)
      if clock.now >= current.expiresAt, state != .refreshing {
        state = .refreshing
        await sender.send(update)
      }
    }
    schedule()
    await reportStatus()
  }

  /// No refresh token and the token expired: sign in again, keeping the registration.
  private func expireWithoutRefresh() async {
    await dropTokens()
  }

  private func dropTokens() async {
    let kept = set?.registrationOnly
    set = kept
    state = .needsSignIn
    backoff = nil
    retryAt = nil
    cancelTimers()
    if let kept { keep(kept) }
    await sender.send(update)
    await reportStatus()
  }

  private var update: McpTokenUpdate {
    McpTokenUpdate(
      key: key, authorization: state == .ok ? set?.authorization : nil, state: state)
  }

  // MARK: Timers

  /// When the timer should next wake: the retry after a failure (or the expiry, if that
  /// comes first while the token still works), else the refresh time; with no refresh
  /// token, the expiry.
  func dueAt() -> Date? {
    guard let current = set, current.hasTokens, state != .needsSignIn else { return nil }
    guard current.refreshToken != nil else { return current.expiresAt }
    if let retryAt {
      return state == .ok ? min(retryAt, current.expiresAt) : retryAt
    }
    return McpOAuthRefreshTiming.refreshAt(current)
  }

  private func schedule() {
    timer?.cancel()
    nextWake = dueAt()
    guard let when = nextWake else {
      timer = nil
      return
    }
    let clock = self.clock
    timer = Task { [weak self] in
      do {
        while clock.now < when {
          let step = min(when, clock.now.addingTimeInterval(McpOAuthRefreshTiming.longestSleep))
          try await clock.sleep(until: step)
        }
      } catch { return }
      await self?.wake()
    }
  }

  private func cancelTimers() {
    timer?.cancel()
    timer = nil
    nextWake = nil
    writer?.cancel()
    writer = nil
  }

  // MARK: The Keychain

  /// Writes the set; a locked Keychain keeps it in memory, and the write is tried again
  /// every 30 s until it takes.
  private func keep(_ new: McpOAuthTokenSet) {
    do {
      try keeper.save(new, for: key)
      unsaved = false
      writer?.cancel()
      writer = nil
    } catch {
      unsaved = true
      guard writer == nil else { return }
      let clock = self.clock
      writer = Task { [weak self] in
        while !Task.isCancelled {
          do {
            try await clock.sleep(
              until: clock.now.addingTimeInterval(McpOAuthRefreshTiming.keychainRetry))
          } catch { return }
          guard let self else { return }
          if await self.retryWrite() { return }
        }
      }
    }
  }

  /// Tries the held write again; true once it took (or nothing is left to write).
  func retryWrite() async -> Bool {
    guard unsaved, let current = set else {
      writer = nil
      return true
    }
    do {
      try keeper.save(current, for: key)
    } catch {
      return false
    }
    unsaved = false
    writer = nil
    await reportStatus()
    return true
  }

  private func reportStatus() async {
    await report(status)
  }
}
