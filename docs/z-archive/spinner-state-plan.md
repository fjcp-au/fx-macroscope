# Spinner state across tab switches — plan (21 Oct)

## The bug

`WorkingRow` holds the spinner's motion state — `dotTimes` and `banked` — in `@State`,
which lives with the VIEW. Switching sessions in the sidebar tears the transcript view
down; switching back builds a fresh one, and `onAppear` seeds a new dot at
`Date.now`. So returning to a working tab:

- restarts the arc at full speed even if the decay had spent itself (the 5s/100% case
  The human called out — a STOPPED spinner starts spinning again, purely from the return), and
- loses the real dot history, so the speed is wrong for how long MICA has actually
  been quiet (brief away should come back still spinning, maybe slower; long away
  should come back stopped).

The transcript KEEPS ARRIVING while the tab is hidden — `MicaTranscript` lives on
`ProtocolPane` (the model), not the view — so `thinkingPulse` keeps counting up
off-screen. Only the view's reading of it dies. The fix is to move the state's home,
not to replay anything.

## Fix direction: state lives on the model, keyed per session

`MicaTranscript` already owns every other piece of turn state (`thinkingPulse`,
`activity`, entries) and survives tab switches untouched. Give it the decay inputs:

- `public private(set) var dotTimes: [Double]` (the two most recent) and
  `banked: Double` — seeded empty;
- a `noteThinkingPulse(now:)`-shaped mutator that folds and appends exactly as
  `WorkingRow.onChange` does today (same `SpinnerPhysics.folded` call — the physics
  stays pure and tested);
- the turn-start seed: `apply` already stamps `thinkingPulse += 1` for any
  non-exited event; the FIRST pulse of a turn (pulse going 0 → 1) seeds dotTimes
  with `now` if empty, which replaces `onAppear`'s seed and makes "returned to a
  stopped spinner stays stopped" automatic — no seed fires on appear at all.

`WorkingRow` then renders from `transcript.dotTimes` / `transcript.banked` and
observes `thinkingPulse` only to know WHEN to call the mutator... actually simpler:
`MicaTranscript.apply` calls the mutator itself when it bumps `thinkingPulse` (it
already has the non-exited branch; `Date.now` there is the same main-actor moment
the view used). The view holds NO motion state. Timeline pausing stays in the view
(`isMoving`), as today.

## What must NOT change

- `SpinnerPhysics` — pure, clockless, fully tested; untouched.
- The decay curve, full speed, 5s span, fold-to-two behaviour.
- The seeding rule's OUTCOME: a fresh turn starts the arc at full speed
  (v1.22.10's fix, kept — via the model seed, not `onAppear`).
- The transcript's pulse bump: once per non-exited event, exited exempt
  (v1.22.12's fix, regression-tested in MicaProtocol).

## New behaviour after the fix

- Away briefly (decay unspent): back → still spinning, at the speed the real
  dot history says. Correct, not restarted.
- Away past the decay span: back → stopped. Returning never spins a stopped arc.
- A thinking dot while away: the model recorded its time; coming back shows the
  decay already in flight from that dot.
- Switching tabs mid-turn never disturbs the arc at all.

## Tests (MicaProtocol package — TranscriptTests.swift)

1. First pulse of a turn seeds a dot; a second pulse adds one; position over a
   known gap matches `SpinnerPhysics` directly.
2. Five-second-old seed + return: `isMoving` false — the stopped spinner stays
   stopped (THE regression the human cares about).
3. Dot arriving while "away" (just: a later `now`) is reflected in position —
   the model held it, the view only renders.
4. Exited events still never bump or seed.
5. Seed fires once per turn: a second `onAppear`-shaped render (query the model
   twice) changes nothing.

## Then: the four UI tweaks riding the same ship (v1.22.15)

1. Status line swap — `Composer.status` parts order: provider first, context
   second; fix the test that pins the string.
2. Run-shell `…` — replace `+N` with `…` after a space, ONLY for multi-line
   commands (single-line stays bare, the human); expand shows EVERY line including
   the first (accepting the duplicate) — `shellLines` drops its `lines.count > 1`
   guard's first-line skip... precisely: emit `$ ` + every line, headline keeps
   the first. Update `hiddenCount` → ellipsis and its tests.
3. Human-input background — `Mine` card and the composer field share
   `Color.accentColor.opacity(0.1)`; the human finds the resulting dark blue too
   dark. Try the tab-bar inactive/active tints he named (a lighter grey/teal,
   or the brighter blue); direction is his on sight — build with one candidate,
   he relaunches and judges.
