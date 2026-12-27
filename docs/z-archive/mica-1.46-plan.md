# Plan: catching up with MICA 1.46.0 (the pure protocol core)

Status: done (planned 20 Oct; coded, tested, shipped and installed 21 Oct, v1.21.0 build 79). Written from the fx-microagent side the day MICA 1.46.0 shipped (commit `deedbddb`, tag v1.46.0, pushed to origin). The plan's one combined install became three same-day steps at the human's direction ("just install MACS"): MACS first, then MICA's 1.46.0 binaries and microscope's phase 8 build (his). All confirmed installed and running. The human's hand check passed the same day: `$ git status` in a live v1.21.0 agent pane ran core-side and streamed the shell events, no hang (the `$$`, Stop-on-sleep and downgrade-message variants stay covered by the stand-in tests). Catch-up complete.

MICA 1.46.0 removes the last invocation flags: `--jsonl`, `--ui-host` and `-c` are gone. The core is now protocol-only — every `fx-microagent` process speaks the JSONL protocol on stdin/stdout from the first byte. MACS is already a protocol client, so this is nearly free, but two concrete things break, and one of them hangs every `$`/`$$` line.


## Break 1: the invocation carries a deleted flag

`TerminalPane.micaInvocation(jsonl:)` appends `--jsonl` (both the local zsh spawn and the `remote(...)` ssh path). Against 1.46 the core exits 2 at usage before saying anything, and the pane shows the too-old message — which is now backwards: the core is too *new*.

Fix: drop the flag. Spawn exactly `fx-microagent` (a name, if the pane still supports one, is already the whole invocation). The `jsonl:` argument and its call sites can go — every MICA session is a protocol session now.

Note the new failure mode this creates: a core *older* than 1.46 spawned bare starts in TUI mode and writes terminal garbage to what MACS reads as the protocol pipe. The existing "MICA doesn't speak the protocol / too old" pane state is the right place to catch that; consider wording it so it covers both directions (e.g. "MICA at <path> is not a protocol core — update it (v1.46+)").


## Break 2: the new `shell` gate (the one that hangs)

MICA 1.46 moved `$` and `$$` execution core-side. A `$`/`$$` line submitted at the prompt is now answered with a **gate request** before anything runs:

```json
{"type":"shell","command":"git status","shared":false}
```

MICA then blocks until the matching reply arrives (v1 protocol rule: a reply sent while no gate is up waits for the next gate, so the answer may be sent any time before the next gate closes). MACS today decodes this as `.unknown`, `MicaTranscript.apply` skips it, no reply is ever sent, and the session hangs until stdin closes.

Fix, in the MicaProtocol package:

- `MicaMessage` gains `case shell(command: String, shared: Bool)` — decode `"shell"` in the same table as `shell-started`; it is a gate, so add it to the switch that currently lists `.prompt, .approve, .reply` (Wire.swift:73).
- `MicaInput` gains `case eof`, wire line `{"type":"eof"}`.

What MACS should do with a `shell` gate: **answer `eof` immediately and unconditionally.** The core then runs the command itself and streams the results as `shell-started` / `shell-output` / `shell-done` events, which MACS already decodes and renders — so the transcript needs no new card and the command still appears, run by MICA, with its output and exit code. (Answering `eof` means "don't run it in my terminal, you do it"; there is deliberately no way for the client to run it locally — the events are the delivery mechanism either way.)

`shared: true` (`$$`) needs no special handling: the shared escapes are core-side too, and the events say `shared` already.


## What does NOT need changing

- `hello` now always carries a `ui` object; MACS ignores unknown fields, fine.
- `protocolVersion` is still 1.
- `MicaInput.line("...")` for `$`/`$$` submissions is unchanged — only the core's *reply* to them is new.
- No one-shot `-c` equivalent is needed: MACS is a persistent pane client; the core's new `-c` (send one text, pump to stderr, exit) is the microscope's requirement, not ours.
- The interrupt path (`interrupted` / `interrupt`) is unchanged.


## Tests

- `stand-in-mica.py` (Tests/MicaProtocolTests/Fixtures/): spawn with no flags; after the first prompt, accept a `$`-line submission, send a `shell` gate, expect `{"type":"eof"}` on stdin, then send `shell-started`/`shell-output`/`shell-done` and the next prompt.
- WireTests: decode `{"type":"shell",...}` to the new case; `MicaInput.eof.wireLine` is exactly `{"type":"eof"}`.
- TranscriptTests: a `shell` gate opens and a reply closes the gate; the streamed `shell-*` events render as today.
- ProtocolSessionTests / SessionTests: whatever spawns or pipes the fixture needs the flag removed and the new exchange; grep the suite for `--jsonl` to find them.


## Docs

Grep `docs/` and Sources comments for `--jsonl` (functional-design.md has at least one, in the v1.40.0 history note — history can stay, but any *current-contract* mention should say "the protocol core, no flags"). Same for "protocol v1 (MICA 1.40.0+)" style version notes: the floor moves to 1.46.0.


## Sequencing and release

- fx-microscope's half of phase 8 lands FIRST (its work order: `../fx-microscope/docs/phase8-mica-pure-protocol-core.md`) — same contract, and MICA's install waits for it.
- Then the installs move together in one step: MICA's three binaries (`install-binaries` in the fx-microagent checkout), the fresh microscope build, and MACS's release build. A mismatched pair breaks terminal sessions at spawn.
- Running sessions keep the binary they started with until restarted — no mid-session surprise, but restart panes after installing.
- Between MICA's push and MACS's release, a MACS pane against an installed 1.46 core hangs on every `$`/`$$` (break 2). Ship this promptly after the installs.

Definition of done:

- [x] no `--jsonl` anywhere in Sources (grep clean; only the Wire.swift history comment and a test asserting its absence remain, both intentional)
- [x] `shell` gate decoded and auto-answered with `eof` (end-to-end tests against the stand-in pass; the real-core `$`/`$$` hand check is in `product-backlog.md`, "Hand checks")
- [x] too-old pane message covers a bare-spawned pre-1.46 core (rewritten to cover both directions of a version mismatch)
- [x] swift test green; fixture and suites updated (450 app tests, 48 package tests, host-only via `swift-test`)
- [x] docs swept; shipped as v1.21.0 (build 79, tagged and pushed)
- [x] MACS installed into `~/Applications` (21 Oct, `install-app`)
- [x] MICA's 1.46.0 binaries and microscope's phase 8 build installed (the human, same day; all three MICA binaries report 1.46.0)
- [x] the `$`/`$$` end-to-end hand check against the real 1.46 core (the human, 21 Oct: `$ git status` streamed core-side, no hang; the unexercised variants are in `product-backlog.md`, "Hand checks")
