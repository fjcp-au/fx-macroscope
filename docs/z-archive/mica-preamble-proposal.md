# MICA preamble: grounding where the human is

The remaining half of the backlog's "Say in MICA's `# System` preamble block when (and from where) the session is SSHed in". MACS's side shipped in v1.9.2; this doc is the MICA-side sketch and the issue text to raise against the fx-microagent repo.


## What MACS sends

Every remote session MACS launches (v1.9.2) exports one variable into the pane's environment, on the local side of `ssh -tt`, so ssh carries it to the remote shell and MICA inherits it:

- `FX_MACS_CLIENT_HOST=<mDNS name>` — e.g. `example-mac.local` (the same name the publish QR uses).
- Local sessions (a microspace on this Mac) set nothing — absence is the signal for "the human is here".


## What MICA should do

In the preamble composer (the code that builds the `# System` block, which runs at every launch and resume), add one environment-grounding section when, and only when, the variable is present:

```
## Environment

This MICA session runs inside FXMacroscope (a macOS terminal app) on this machine,
but it is driven over SSH from {FX_MACS_CLIENT_HOST} — the human is on THAT machine,
not this one. Consequences:

- Unsandboxed steps that pop GUI dialogs (keychain access, TCC prompts, app
  installs into ~/Applications) stall until the human approves them there.
- Prefer recording what was blocked (and why) over waiting idly; batch host-side
  questions so one approval covers them.
```

Suggested placement: directly after the harness `# System` block, before project-level instructions — it qualifies everything below it about "the human" being present.

Wording is the human's call; the load-bearing parts are (a) a concrete sentence naming the client host, (b) the practical consequence for unsandboxed tools, (c) the batch-don't-block instruction.


## Edge cases

- **Variable unset or empty**: no section at all — today's behaviour, unchanged. Never print "local" explicitly; absence already says it.
- **Multiple hops** (MACS → laptop → further): ssh does not forward the variable by default, so the far session sees nothing and claims nothing. Correct-ish: grounding degrades to "unknown", not to a wrong "local".
- **Forged value**: the variable is environment data like `$HOST` — any program in the pane could set it. It must only ever be prose in the preamble, never a trust decision (it isn't one; keep it that way).


## Ready-to-paste issue (fx-microagent repo)

```markdown
### `# System` preamble: say when (and from where) the session is SSHed in

MICA sessions driven over SSH look identical to local ones in their `# System`
block, so agents assume the human is at the machine. When a session runs inside
FXMacroscope (macOS) over `ssh -tt`, MACS exports `FX_MACS_CLIENT_HOST=<client
mDNS name>` (e.g. `example-mac.local`) into the session's environment; local
sessions have it unset.

**Ask:** when `FX_MACS_CLIENT_HOST` is set and non-empty, add a short
"Environment" section to the `# System` block saying the session is driven over
SSH from that host, the human is there (not here), and unsandboxed GUI-prompting
steps will stall until they approve — so record blockers and batch questions
instead of waiting. When unset, print nothing new.

Sketch and wording options: `docs/z-archive/mica-preamble-proposal.md` in the
fx-macroscope repo.
```
