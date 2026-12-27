# Transcript styling pass (v1.22.0)

The human's 21 Oct walkthrough of the markdown rendering turned into a full styling
review of every transcript surface. This plan records the decisions; the hand
check for it is in `product-backlog.md`.


## Baseline

All text sits on the current dark background in the current white, in the
system font. Every rule below layers onto that and changes nothing else.


## Decisions

1. **Markdown answers — keep, two tweaks.** Links take the accent blue (the
   quote-bar/table-header hue) instead of the bright system blue: easier on the
   eyes on dark. Hovering shows an underline and the pointing-hand cursor, and
   a plain click opens (no ⌘). Everything else in the markdown renderer ships
   as built: headings, inline styles, lists, quotes, tables, code cards.

2. **Submissions (`.submission`)** — the `›` chevron goes (it collides with the
   expand chevrons on tool rows); the accent-tinted card stays; the text becomes
   the normal system font. What you type is what you see.

3. **Decisions (`.decision`)** — the same card with an outcome icon: a tick for
   approvals (including the 5-minute kind), a cross for denials, chosen from the
   entry's own label prefix; the composed text ("Approved: …", comment included)
   stays as is. No protocol change.

4. **Shell rows (`.shell`)** — the submission card treatment in monospaced: the
   printed `$`/`$$` stays (honest and already there — no separate icon), the
   command bold, output plain mono underneath. Exit code 0 shows dim; non-zero
   shows red. The "added to the conversation" note stays, in the grey MICA
   notices wear.

5. **Tool calls (`.tool`)** — attention colours become red / **yellow** / blue
   (red-orange is lost on the human's colour vision); the row gains a faint tint of
   its colour to set it off from answers. Expansion shows everything MICA sent
   — which is sometimes only the heading line again, because the protocol's
   tool-banner event carries a one-line summary and nothing more. MACS stops
   offering an expander when there is genuinely nothing more; the rich payloads
   (full arguments, diffs) are a MICA-side addition — backlog.

6. **Progress (`.progress`)** — joins status in the dim grey. Green meant
   nothing in the transcript (the events are near-dead since the 1.46 core
   streams steps as tool calls), and green now means nothing anywhere.

7. **Notices (`.notice`)** — both voices render grey. The wanted red-for-
   problems needs MICA to classify severity; text-matching from MACS would
   guess. Backlog (MICA side).

8. **Diagnostics (`.diagnostic`)** — red, warning triangle, proportional text
   (was monospaced orange).

9. **Earlier block (`.earlier`)** — keeps the mono card but gains a hard
   divider below it: a visible line between the compacted past and the live
   future.

10. **Spinners (Working/Starting)** — the thinking dots come back, as the
    spinner's fuel. MACS already receives `thinking-dot` events and discards
    them; now each dot spins the spinner to full speed and it decays to a stop
    over ~5 starved seconds, re-energising on the next dot. A still spinner
    then honestly means nothing is arriving. The native spinner is replaced by
    our own arc so nothing animates behind MACS's back; the integrator is a
    pure, tested function.

11. **Bottom bar** — the composer's field is proportional (not mono) on the
    accent tint, previewing the submission card it becomes. Approval and
    question cards keep their content but put every button on one side (left):
    Deny / Approve for 5 Minutes / Approve together, Withdraw / Send together —
    no split rows on a wide window.


## Micro-decisions taken (the human: "do what you think best")

- Link blue = `Color.accentColor`, matching the quote bar and table header
  tint exactly — one accent, not two blues.
- Shell rows keep the printed `$`/`$$` rather than an icon: the character is
  already the row's voice, and an icon would say the same thing twice.


## MICA-side follow-ups (backlog, cross-repo)

- **Tool-call payloads**: the protocol's `tool-banner` event should carry the
  full arguments (and diffs for edit-like tools) so MACS can show what actually
  happened instead of the summary line.
- **Notice severity**: a classification on the notice event so MACS can render
  problems red and routine notes grey without guessing.


## Rollout

One commit for the plan, one for the code + tests + docs, tagged v1.22.0
(build 84) — bump written before the tag, per the discipline learned on the
v1.21.3 wobble — then built, installed, and hand-checked from the backlog.
