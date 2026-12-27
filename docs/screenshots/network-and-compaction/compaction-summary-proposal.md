# A compaction's summary in a resumed session: findings and proposal

Backlog `20261111051853-compaction-summary-scrollback`; arch's request `20261112112030-arch-macs`.

- **The fixture:** the opening of a real segment of MACS's own conversation, which a compaction began. Its 18 KB summary and the first entries after it are replayed with `omitted: 412`, as a resumed session's capped replay arrives.
- **The drawing:** `TranscriptSnapshotHostTests`, as the key window.

| Shot                           | What it shows                                                            |
| ------------------------------ | ------------------------------------------------------------------------ |
| `before-compaction-summary`    | scrolled to the top: the "not shown" line, the heading, the summary      |
| `after-compaction-summary`     | the same, with this round's fix                                          |
| `compare-compaction-summary`   | the two side by side                                                     |
| `after-compaction-resumed-end` | the end of the summary, the `[compacted: …]` line, and the divider below |


## What's wrong

- **Fixed: the whole summary was drawn as raw source in a code box.**
  - The claude core's summary leads with a `<system-reminder>` block: its list of the tools used before the summary, with escaped tags.
  - CommonMark reads an HTML block as running to the next blank line. The summary has none, so all 18 KB was one HTML block, which `MarkdownBlocks` draws as its source.
  - The replay now drops leading `<system-reminder>…</system-reminder>` blocks before drawing (`MicaReplay.summaryText`), and the summary draws as markdown: lists, bold, code.
- **It's all there, every time.** A resumed session opens on an 18 KB wall of the model's notes to itself, before the turns that matter.
- **Three markers for one event, in three styles:**
  - the "412 earlier entries not shown" line (centred, italic);
  - the "Summary of the earlier conversation" heading (a plain notice);
  - after the summary, MICA's `[compacted: 266842 → 5623 tokens]` notice, raw brackets and all.
- **"Earlier in this conversation" sits under the replay, not over it.** It's right (what's above it is the record), but on scrolling back it reads as a label for what's below it: the live session.
- **Not wrong:** only one divider is drawn. The stacking is of the three markers above, not of dividers.


## Proposal

- **Collapsed by default, as one quiet row:** `Earlier conversation summarised · 266,842 → 5,623 tokens` with a disclosure chevron. It's secondary text, like the "not shown" line.
  - Expanded, the summary draws as markdown (as now), indented under the row.
  - It folds in the heading and the `[compacted: …]` notice, so the event has one marker.
- **One marker above the replay, not three:**
  - "412 earlier entries not shown · Show Earlier" stays first, where it is;
  - the summary row follows;
  - the `[compacted: …]` notice is drawn into the summary row when it directly follows a compaction, instead of on its own.
- **The divider:** keep the one line but say what's above it: `Earlier in this conversation ↑`, or move the words to the top of the replay ("From the record") and leave a bare rule at its end. This is a matter of taste; the arrow is the smallest change.
- **Where the fixes belong:**
  - **MICA (what it records):** strip the `<system-reminder>` wrapper when it records a compaction. It's the claude core's transport markup, not the summary, and every front end (fx-microscope too) would otherwise strip it. The "This session is being continued from a previous conversation…" lead-in some summaries carry is the same kind of thing.
  - **The scopes:** the collapsed row and the folding of the markers are presentation, theirs alone. The `summaryText` strip stays as a guard for records already written.


## Built (12 Nov, the human's go; v1.90.0)

| Shot                             | What it shows                                                                       |
| -------------------------------- | ----------------------------------------------------------------------------------- |
| `before-compaction-row`          | the resumed session before: the heading, then the summary in full (round one's fix) |
| `after-compaction-row`           | the same replay now: one collapsed row, then the turns                              |
| `compare-compaction-row`         | the two side by side                                                                |
| `after-compaction-live`          | a live compaction: the row, its chevron greyed out (no summary is sent live)        |
| `after-compaction-row-collapsed` | the row alone, collapsed                                                            |
| `after-compaction-row-expanded`  | the row opened: the summary as markdown                                             |

- **One row per compaction**, collapsed: `Earlier conversation summarised · 266,842 → 5,623 tokens`, the figures left out where unknown (an older `[compacted: 10 messages]`), `~` where the micro loop estimated them.
- **One marker:** the heading is gone, and MICA's `[compacted: …]` notice folds into the row, its figures filling any the entry lacked. A notice with no compaction before it (the entry past the replay's cap) is a row of its own, as is every notice live, where MICA sends no compaction entry.
- **Live:** the row can't open, since the summary only comes in a replay. Its chevron greys out, with a tooltip saying why (grey out, don't hide).
- **The divider:** `Earlier in this conversation ↑`.
- **Shared for isos:**
  - `CompactionSummary` (MacsSharedCore): the figures, the summary, the row's text, and the notice's parsing.
  - `CompactionRowView` (MacsShared): the row and its expansion.
  - `MicaTranscript.compactions` and `compaction(forEntry:)` (MicroProtocol): the compaction behind a row, by entry id. The row itself stays a `.notice`, so `Content` gains no case and isos builds unchanged; an isos that doesn't read the table draws the row's text as a quiet notice.
