# Network activity in agent sessions: findings and proposal

Backlog `20261111051852-network-activity-display`; arch's request `20261112112030-arch-macs`.

- **The shots** are replays of real stretches of MACS's own conversation, drawn as the key window by `TranscriptSnapshotHostTests` from fixtures in `Tests/fx-macroscope-tests/Fixtures/transcripts/`
- **Each pair:** `before-…` is how the replay was drawn, `after-…` is with this round's fix, and `compare-…` puts them side by side

| Shot                   | What it shows                                                                         |
| ---------------------- | ------------------------------------------------------------------------------------- |
| `net-many-allowed`     | a release: `publish-release` and `install-release` calling GitHub (`(unsandboxed)`)   |
| `net-refused-repeated` | a sandboxed `swift build` refused `github.com:443`, over and over                     |
| `net-mixed`            | refused fetches, allowed web searches, and `[rate limit: …]` notices between the rows |


## What's wrong

- **Fixed: a run of the same report drew every repeat.** The refused build drew the same red three-line paragraph 16 times.
  - MICA has collapsed a run into one line and a `× N` count line live since fx-microharness 715a579 (9 Nov), but older records hold every repeat.
  - Newer records hold the first line and the count line, so a replay drew both.
  - The replay now draws a run as one line, `… × N`, either way (`MicaReplay.netRun`).
- **Reports sit under the wrong tool row: the most misleading thing on screen.**
  - With the claude core, an MCP tool (`publish-release`, `fetch-url`, `web-search`) runs, and its proxy reports arrive, before the stream reports the `tool_use`.
  - So the reports are recorded, and drawn, under the call before.
  - In `net-many-allowed`, `scripts/release-assets` (no network at all) carries `publish-release`'s GitHub connections, and `PUBLISH RELEASE` carries `install-release`'s.
  - In `net-mixed`, each `FETCH URL`'s denial sits above it, under the previous call.
  - The scopes can't fix this from the text: nothing ties a report to its call.
- **A denial is a paragraph, not a call to action.**
  - The host and port lead, then the reason, then the whole rule in TOML, in red monospace that wraps to three lines.
  - The rule is the useful part but can't be copied on its own.
  - The useful part would be: which host was refused, and the rule to add.
- **Allowed lines are as tall as tool rows.** A release's GitHub traffic takes more rows than the calls that caused it. `(unsandboxed)` repeats on every line, though the call's own row already says so.
- **`[rate limit: allowed_warning (seven_day)]` is drawn raw**, brackets and all, between tool rows. The usage gauge (v1.37.0) already shows the same thing, quietly and in one place.


## Proposal

- **One line per call, with an expander** (needs the call id, below).
  - Under each tool row, a single quiet line: `network: api.github.com, uploads.github.com`. Each host is named once, in order of first use, with a count only when it's above one (`api.github.com × 7`).
  - Expanding it shows every report as it came, as the live log line does today.
- **A denial as its own line, under its call, in the warning colour.**
  - It reads `Refused github.com:443 — not in the sandbox's network rules`, followed by a **Copy Rule** button. The button copies `{ action = "allow", op = "network", host = "github.com", port = 443 }`.
  - The wildcard hint goes in the help tag.
  - Repeats fold into `× N`, as now.
- **Drop `(unsandboxed)` from each allowed host** when the call's row already carries the unsandboxed (stop) attention; keep it otherwise.
- **Rate-limit notices go to the gauge, not the transcript.** If a notice must stay, make it a one-line `usage: 7-day window nearing its cap` in the warning colour, never the raw bracket.
- **What MICA or the proxy would need to send** (said here, not sent):
  - **Each `net:` report tagged with the tool call's id** (`call`, as `tool-banner` and `tool-output` already carry it), in the live notice and in the record's `notice` entry. With that, the scopes can attach reports to the right row whatever order they arrive in.
  - **A structured report:** `{ verdict: allowed|denied, host, port, unsandboxed, rule }` beside the text, so a denial's rule needn't be parsed out of prose.
  - **Rate-limit notices** stay out of the transcript once `usage-limits` is sent; that's a fact the gauge already has.
- **Until then**, nothing in the scopes can safely move a report to another row: guessing "the next call" would be wrong whenever the order is right (a sandboxed `run-shell`).


## Built (v1.90.0)

MICA sends the structured report since fx-microharness b35f239: a `net` field on the `notice` and `activity-event` lines, and on the recorded notice, with the call's id (arch's request `20261112124015-arch-macs`, the human's go). MACS draws it as proposed.

- **The shots:** `built-…` is the same replay as `before-…`, from the `-field` copies of the fixtures (the `net` field added to each report, as a newer record holds it); `built-call-network-…` is one call's line on its own, closed and opened
- **One quiet line per call,** attached by `call`, never by position: in `built-net-many-allowed`, `PUBLISH RELEASE` and `INSTALL RELEASE` each carry their own GitHub traffic, and `scripts/release-assets` none
- **A refusal is one short warning** with **Copy Rule** (`net.rule`); a refusal with no rule (a deny rule matched) keeps the button, greyed out, with a help tag saying why
- **`(unsandboxed)`** shows on an opened line only when the row doesn't already say so
- **Routine `[rate limit: …]` notices** (`allowed`, `allowed_warning`) are left to the gauge; a rejection stays in the transcript
- **A report with no `call`** (a core's own traffic, a `$` run) and **an older record or harness** (no `net`) are drawn as before, with the replay's `× N` collapsing
- **A report whose call never gets a row** (its `tool_call` was before the replay's cap) is drawn as the notice it was, at the end of the replay, or at the next prompt live

| Shot                           | What it shows                                                                        |
| ------------------------------ | ------------------------------------------------------------------------------------ |
| `built-net-many-allowed`       | each release call with its own hosts and counts                                      |
| `built-net-refused-repeated`   | the refused build: one warning, `× 16`, with Copy Rule                               |
| `built-net-mixed`              | the fetches' refusals under their own rows; the rate-limit notices gone to the gauge |
| `built-call-network-collapsed` | a call's line, closed: hosts reached, then each refusal                              |
| `built-call-network-expanded`  | the same, opened: every report; a refusal with no rule has Copy Rule greyed out      |
