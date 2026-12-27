import Foundation
import Observation

/// Why an agent's harness asked for a server's token (`mcp-token-wanted`'s `reason`).
package enum McpTokenWantedReason: String, Equatable, Sendable, Codable {
  case startup
  case unauthorized
  case insufficientScope = "insufficient_scope"
}

/// One OAuth server, as the MCP Servers pane lists it.
package struct McpOAuthServerEntry: Equatable, Sendable, Identifiable {
  package var key: McpServerKey
  /// The name the agents' config gives it; its host until an agent has asked.
  package var name: String
  package var config: McpOAuthConfig
  /// Every scope a 403 has challenged, asked for again at the next sign-in.
  package var challenged: [String]
  package var status: McpOAuthServerStatus
  package var signingIn = false
  /// Why the last sign-in failed; cleared by the next one.
  package var failure: McpOAuthFailure?
  /// Its banner is up: an agent needs the human to sign in.
  package var needsYou = false

  package var id: McpServerKey { key }

  package init(key: McpServerKey, name: String? = nil, config: McpOAuthConfig = .init()) {
    self.key = key
    self.name = name ?? key.url.host() ?? key.description
    self.config = config
    challenged = []
    status = McpOAuthServerStatus(key: key, state: .needsSignIn)
  }
}

/// The MCP Servers row's state, from its servers: the first case that matches, in order.
package enum McpOAuthServersSummary: Equatable, Sendable {
  /// No agent has asked for an OAuth server.
  case none
  /// So many servers have a banner up.
  case needsYou(Int)
  case signingIn
  case refreshing
  /// So many servers are signed in.
  case signedIn(Int)
  /// Every server is signed out, and none is wanted.
  case signedOut

  package init(_ entries: [McpOAuthServerEntry]) {
    let waiting = entries.filter(\.needsYou).count
    let signedIn = entries.filter { $0.status.state == .ok }.count
    if entries.isEmpty {
      self = .none
    } else if waiting > 0 {
      self = .needsYou(waiting)
    } else if entries.contains(where: \.signingIn) {
      self = .signingIn
    } else if entries.contains(where: { $0.status.state == .refreshing }) {
      self = .refreshing
    } else if signedIn > 0 {
      self = .signedIn(signedIn)
    } else {
      self = .signedOut
    }
  }
}

/// One sign-in, behind a seam so the model can be tested without a browser.
package protocol McpOAuthSigningIn: Sendable {
  func signIn(
    _ key: McpServerKey, config: McpOAuthConfig, challenged: [String],
    stored: McpOAuthTokenSet?, registerAgain: Bool
  ) async throws -> McpOAuthTokenSet
}

extension McpOAuthSignIn: McpOAuthSigningIn {}

/// What the model needs from the app: the sheet, and the banners.
@MainActor
package protocol McpOAuthPrompting: AnyObject {
  /// Shows "Sign in to NAME (host)?" and says whether the human confirmed.
  func confirmSignIn(key: McpServerKey, name: String) async -> Bool
  /// Posts "NAME (host) needs you to sign in", with a Sign In button.
  func showSignInBanner(key: McpServerKey, name: String)
  func withdrawSignInBanner(key: McpServerKey)
}

/// Every OAuth MCP server the agents have asked for, and one refresher each, for the whole
/// app (the design's "macs's MCP Servers row and banners" and "Several windows"). The
/// harness messages reach it through `tokenWanted`, `loginAsked` and `logoutAsked`; the
/// pane's buttons call `signIn` and `signOut`.
@MainActor @Observable
package final class McpOAuthServers {
  /// Sorted by name.
  package private(set) var entries: [McpOAuthServerEntry] = []

  @ObservationIgnored private let keeper: any McpOAuthTokenKeeping
  @ObservationIgnored private let sender: any McpTokenSending
  @ObservationIgnored private let endpoint: McpOAuthTokenEndpoint
  @ObservationIgnored private let signer: any McpOAuthSigningIn
  @ObservationIgnored private let clock: any McpOAuthClock
  @ObservationIgnored package weak var prompter: (any McpOAuthPrompting)?

  @ObservationIgnored private var refreshers: [McpServerKey: McpOAuthRefresher] = [:]
  /// Servers with a banner up, so each gets one.
  @ObservationIgnored private var bannered: Set<McpServerKey> = []
  /// Servers whose banner a 403 put up: the token still works, so only a sign-in that
  /// succeeds, or a sign-out, takes it down.
  @ObservationIgnored private var scopeBannered: Set<McpServerKey> = []
  /// Refreshers still loading, so a second caller waits for the load.
  @ObservationIgnored private var loading: [McpServerKey: Task<Void, Never>] = [:]
  /// Servers whose sheet is up, so a second ask doesn't stack another.
  @ObservationIgnored private var asking: Set<McpServerKey> = []
  /// Servers signing out, whose fall to `needs_sign_in` posts no banner.
  @ObservationIgnored private var signingOut: Set<McpServerKey> = []
  /// Servers whose last sign-in, on a stored registration, timed out: the server may have
  /// refused the new port, so the next one registers again.
  @ObservationIgnored private var registerAgain: Set<McpServerKey> = []

  package init(
    keeper: any McpOAuthTokenKeeping, sender: any McpTokenSending,
    endpoint: McpOAuthTokenEndpoint, signer: any McpOAuthSigningIn,
    clock: any McpOAuthClock = McpOAuthSystemClock()
  ) {
    self.keeper = keeper
    self.sender = sender
    self.endpoint = endpoint
    self.signer = signer
    self.clock = clock
  }

  package func entry(_ key: McpServerKey) -> McpOAuthServerEntry? {
    entries.first { $0.key == key }
  }

  /// The row's state.
  package var summary: McpOAuthServersSummary { McpOAuthServersSummary(entries) }

  // MARK: Launch and quit

  /// Picks up every stored set, as macs launches.
  package func start() async {
    for key in (try? keeper.keys()) ?? [] { await refresher(key) }
  }

  /// Stops every refresher's timers, as macs quits.
  package func stop() async {
    for refresher in refreshers.values { await refresher.stop() }
  }

  // MARK: The harness's messages

  /// `mcp-token-wanted`: learns of the server, keeps any challenged scope, answers with
  /// the token, and asks the human to sign in when there is none.
  package func tokenWanted(
    key: McpServerKey, name: String, config: McpOAuthConfig, reason: McpTokenWantedReason,
    scope: String? = nil
  ) async {
    update(key, name: name, config: config)
    if reason == .insufficientScope, let scope {
      let scopes = scope.split(separator: " ").map(String.init)
      change(key) { entry in
        for scope in scopes where !entry.challenged.contains(scope) {
          entry.challenged.append(scope)
        }
      }
    }
    let refresher = await refresher(key)
    await refresher.tokenWanted(unauthorized: reason == .unauthorized)
    if reason == .insufficientScope {
      showBanner(key, forScope: true)
    } else if entry(key)?.status.state == .needsSignIn {
      showBanner(key)
    }
  }

  /// `mcp-login-asked`: the sheet first; signs in only when the human confirms.
  package func loginAsked(key: McpServerKey, name: String) async {
    update(key, name: name, config: nil)
    guard !asking.contains(key), let prompter else { return }
    asking.insert(key)
    let confirmed = await prompter.confirmSignIn(key: key, name: entry(key)?.name ?? name)
    asking.remove(key)
    if confirmed { await signIn(key) }
  }

  /// `mcp-logout-asked`: no sheet, as a sign-out only takes access away.
  package func logoutAsked(key: McpServerKey, name: String) async {
    update(key, name: name, config: nil)
    await signOut(key)
  }

  // MARK: The pane's buttons

  /// Signs in through the browser, then hands the new set to the server's refresher,
  /// which keeps it and sends it.
  package func signIn(_ key: McpServerKey) async {
    guard let current = entry(key), !current.signingIn else { return }
    change(key) {
      $0.signingIn = true
      $0.failure = nil
    }
    let refresher = await refresher(key)
    let stored = await refresher.set
    let again = registerAgain.contains(key)
    do {
      let new = try await signer.signIn(
        key, config: current.config, challenged: current.challenged, stored: stored,
        registerAgain: again)
      registerAgain.remove(key)
      await refresher.signedIn(new)
      withdrawBanner(key)
    } catch {
      let failure = error as? McpOAuthFailure ?? .unreachable
      if failure == .timedOut, stored != nil, current.config.clientID == nil {
        registerAgain.insert(key)
      }
      change(key) { $0.failure = failure }
    }
    change(key) { $0.signingIn = false }
  }

  /// Deletes the set, revokes it where the server can, and sends a null token.
  package func signOut(_ key: McpServerKey) async {
    signingOut.insert(key)
    await refresher(key).signOut()
    signingOut.remove(key)
    withdrawBanner(key)
    change(key) { $0.failure = nil }
  }

  // MARK: Inner workings

  /// The refresher's status, as it reports each change; a sign-in lost on its own (an
  /// expiry, `invalid_grant`, a 401 without a refresh token) posts the banner. A token
  /// that works again takes it down, unless a 403 put it up.
  func apply(_ status: McpOAuthServerStatus) {
    let before = entry(status.key)?.status.state
    change(status.key) { $0.status = status }
    if status.state == .ok {
      if !scopeBannered.contains(status.key) { withdrawBanner(status.key) }
    } else if status.state == .needsSignIn, let before, before != .needsSignIn,
      !signingOut.contains(status.key)
    {
      showBanner(status.key)
    }
  }

  /// The server's refresher, made and loaded the first time it's needed.
  @discardableResult
  private func refresher(_ key: McpServerKey) async -> McpOAuthRefresher {
    if let existing = refreshers[key] {
      // Made by a caller whose load may still be running: wait for it.
      await loading[key]?.value
      return existing
    }
    if entry(key) == nil { insert(McpOAuthServerEntry(key: key)) }
    let made = McpOAuthRefresher(
      key: key, endpoint: endpoint, keeper: keeper, sender: sender, clock: clock,
      report: { [weak self] status in await self?.apply(status) })
    // Stored before the load, so a second caller during it never makes another.
    refreshers[key] = made
    let load = Task { await made.load() }
    loading[key] = load
    await load.value
    loading[key] = nil
    return made
  }

  /// Learns a server's name and config; a nil config keeps what it had.
  private func update(_ key: McpServerKey, name: String, config: McpOAuthConfig?) {
    if entry(key) == nil {
      insert(McpOAuthServerEntry(key: key, name: name, config: config ?? .init()))
      return
    }
    change(key) {
      $0.name = name
      if let config { $0.config = config }
    }
    entries.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
  }

  private func insert(_ entry: McpOAuthServerEntry) {
    entries.append(entry)
    entries.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
  }

  private func change(_ key: McpServerKey, _ body: (inout McpOAuthServerEntry) -> Void) {
    guard let index = entries.firstIndex(where: { $0.key == key }) else { return }
    body(&entries[index])
  }

  private func showBanner(_ key: McpServerKey, forScope: Bool = false) {
    if forScope { scopeBannered.insert(key) }
    guard !bannered.contains(key), let entry = entry(key) else { return }
    bannered.insert(key)
    change(key) { $0.needsYou = true }
    prompter?.showSignInBanner(key: key, name: entry.name)
  }

  /// Takes the banner down, whatever put it up.
  private func withdrawBanner(_ key: McpServerKey) {
    scopeBannered.remove(key)
    guard bannered.remove(key) != nil else { return }
    change(key) { $0.needsYou = false }
    prompter?.withdrawSignInBanner(key: key)
  }
}
