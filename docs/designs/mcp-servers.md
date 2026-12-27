# MCP servers and their sign-ins

How FXMacroscope signs the agents in to MCP servers that use OAuth: the MCP row, its pane, the sign-in banners and the sheet. The design is fx-agents-arch's `docs/2026-12-03-mcp-client-oauth-design.md` (item 091120). The tokens' storage and refresh are in MacsModel (`McpOAuth*.swift`); where the row sits in column 1 is in [the navigation column](navigation-column.md).


## The idea

- **FXMacroscope holds the sign-ins:** it signs in through the browser, keeps each server's tokens in the Keychain, and refreshes them before they expire.
- **The agents never sign in themselves:** the harness asks FXMacroscope for a token, and gets one or a reason why not.
- **The human sees each server** in the MCP row's pane, and signs in or out there.
- **A server that needs him** puts up a banner, once, until he signs in.


## The row

- **Its name, "MCP"** (5 Dec, item 103643; "MCP servers" before, item 110656), wherever it is named: the row, its pane's title and Favourites (`McpServersRow.title`).
- **Where:** in Omniservices, the top Services group, after Providers: the Pacer, the Auditor, Providers, MCP, the Locator.
- **Always there,** even with no servers; its pane then says "No MCP servers yet".
- **A place:** in Back and Forward (`Place.mcpServers`), Add to Favourites (`place:mcp-servers`) and the saved selection. It is not added to Favourites on first launch.
- **Side slots:** the pane keeps the side slots as they are, as the Locator does.
- **Its state** (`McpServersRow.navState`, from `McpOAuthServersSummary`), the first that matches:
  - **Waiting on you** while any server's banner is up ("Needs sign-in", or "2 need sign-in").
  - **Working** while one signs in or refreshes.
  - **Resting** while any is signed in.
  - **Off** with no servers, or all signed out.
- **Signed out by choice is Off,** never Waiting on you: only a banner makes the row ask for the human.


## The pane

- **One section per server** (`McpServersPaneView`), named by the agent's config, else by the URL's host.
- **Each section shows:**
  - its state in words (`McpServerRowPresentation.stateWords`): Signing in…, Needs you to sign in, Signed in, Refreshing or Signed out;
  - the server's URL;
  - the issuer's host and the expiry;
  - why the last sign-in failed, and "Not saved" when the Keychain refused the tokens, both in orange.
- **Sign In** starts a browser sign-in; it is greyed while one is under way.
- **Sign Out** drops the tokens; it is greyed when there is nothing to drop.
- **Never a token:** nothing in the pane, a banner or a log shows one.


## Banners and the sheet

- **Both name the host beside the config's name** ("Notion (mcp.notion.com)", with the port when the key has one): a config can call any server "GitHub".
- **A banner, "NAME (host) needs you to sign in":** posted once per server (`McpSignInPrompter`, through `AttentionNotifier.notifyMcpSignIn`) when:
  - a signed-in server becomes signed out (a refresh failed for good, or a 401 came with no refresh token);
  - an agent wants a token from a signed-out server;
  - an agent needs a scope the token lacks (`insufficient_scope`).
  - **Its Sign In button** starts the sign-in without bringing the app forward (`WindowManager.signInMcp`).
  - **A click on it** shows the MCP pane in the most recent window (`WindowManager.showMcpServers`).
  - **It is withdrawn** when the server is signed in, or the human signs it out.
  - **Closing it** reports its dismissal, as every banner does (`.customDismissAction`): it names no ask, so it is only cleared here.
  - **A scope banner stays up through refreshes:** the token still works without the scope, so only a sign-in that succeeds, or a sign-out, withdraws it.
- **An agent's login request** (`mcp-login-asked`) asks first, in a sheet: "Sign in to NAME (host)?", with Sign In and Cancel (`McpSignInPrompter.showSheet`).
- **An agent's logout request** (`mcp-logout-asked`) signs out with no sheet.


## Decisions

- **When to refresh:** at 80% of the lifetime, or 5 minutes before expiry, whichever comes first.
  - **Never before half the lifetime:** this sets the time for any token of under 10 minutes.
  - **Why:** a token of 5 minutes or less would otherwise be refreshed the moment it arrives, in a loop.
- **Refresh failures** other than `invalid_grant` back off and retry until the token expires; `invalid_grant` signs the server out and posts the banner.
- **An agent's 401** (`unauthorized`) refreshes the token, or signs the server out and posts the banner when there is no refresh token.
  - **Within 30 s of a sign-in or refresh,** every 401 gets the token as it is: the server may not know the new token yet.
  - **After that,** the next 401 acts, so a server that keeps refusing costs at most one refresh every 30 s.
- **Only https servers sign in,** or http to a loopback address: a plain-http key is refused (`insecureServer`) before anything is sent.
  - **Why:** anyone on the way could name their own sign-in service in the metadata, and later read the token.
- **No redirect is followed** (`McpOAuthURLSession.follow`): a 307 or 308 would re-send a token request's code or refresh token to wherever it points.
  - **A 3xx is the answer:** a metadata fetch reads it as no document, and a token request as `tokenRefused`.
- **The protected resource's metadata** must name a `resource` (RFC 9728 makes it required): on the server's site, at the server's path or a parent of it, whole segments only.
  - **A missing `resource`** fails as `resourceMismatch`.
  - **A `resource_metadata` URL in a 401** is used only when it is https (or http to a loopback address); otherwise discovery falls back to the well-known paths.
- **The browser's tab** gets a neutral page ("FXMacroscope has the browser's answer"), served before the code and `iss` are checked; the pane shows whether the sign-in worked.
- **A server known only from the Keychain** (no agent has named it since launch) shows its URL's host as its name, and uses the default config.
- **A sign-in that times out** on a stored client registration makes the next sign-in register again.
- **No stop at quit:** `McpOAuthServers.stop()` is async, so the app doesn't call it; the process's exit ends the refresh timers.


## Not yet wired

- **The wire:** the harness's requests (`mcp-token-wanted`, login, logout) and the `mcp-token` reply travel over scopekit's protocol, which comes in fx-scopekit's next release.
- **Until then** the tokens go nowhere: `McpTokenParkedSender` (`App/McpServersLaunch.swift`) drops them, and nothing calls `tokenWanted`, `loginAsked` or `logoutAsked`.
- **When it lands:** move the scopekit pin, replace the parked sender with one that sends `mcp-token`, and route the three requests to `McpOAuthServers`.
- **The full-flow test comes with the pin move:** a sign-in, refresh and sign-out against a mock server on loopback TCP, in an outside suite (the sandbox refuses TCP).


## Code

- `Sources/MacsModel/McpOAuthServers.swift`: the servers, their summary and what each needs.
- `Sources/fx-macroscope/App/AppModel+McpServers.swift`: the row's id, its state and its selection.
- `Sources/fx-macroscope/App/McpServersLaunch.swift`: builds the servers at launch, with the Keychain, the token endpoint and the browser sign-in.
- `Sources/fx-macroscope/App/McpSignInPrompter.swift`: the banners and the sheet.
- `Sources/fx-macroscope/Views/McpServersPaneView.swift`: the pane.
- **Tests:** `McpOAuthServersTests` (MacsModel), `McpServersRowTests`.
