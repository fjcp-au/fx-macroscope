# Log lines

- What the app's periodic log lines mean, in `~/.local/state/fx-macroscope/logs/` `current.log`
- Each is written once a minute, and only when there is something to report where noted


## main thread

- **Example:** `main thread: 3 hangs over 250 ms in 60 s, longest 612 ms`
- **Written:** once a minute, only in a minute with a hang (175721)
- **A hang:** the main queue ran a tiny block more than 250 ms after it was posted
- **Probe:** a thread posts the block every 100 ms (`MainThreadWatchdog`)
- **Counted only** while the app is active and not hidden
- **Sleep:** timed on a clock that stops while the Mac sleeps, so a sleep is never a hang
- **Use:** compare hangs per minute before and after a change that should help responsiveness


## list passes

- **Example:** `list passes: 120 in 60 s, 4.2 ms each, longest 31.0 ms, by sidebarRevision 118, selection 2, none 17`
- **Written:** once a minute, for every minute with a sidebar pass
- **The figures:** passes, mean cost, longest cost
- **`by`:** what had changed since the previous pass, most first
  - only when the log is at debug or below (140642); otherwise the line ends after the figures
  - `sidebarRevision`: the rows' shown fields changed
  - `idleTick`: an idle linger ended
  - `selection`: the sidebar selection changed
  - `mailMarks`: a session's mail mark changed
  - `reminders`: a session gained or lost a reminder
  - `runningShells`: a session's running-shell state changed
  - `none`: no value listed here changed, so the pass had no visible reason
  - `first`: the first pass after launch, which has nothing to compare with
  - **One pass can count under several** names, so the counts may add up to more than the passes
- **Snapshot:** `ListPassSnapshot` holds the values; each pass compares its own with the last pass's
- **Clock:** a clock that stops in sleep, so a pass spanning a sleep is not logged as minutes long
- **Signposts:** see the next section


## Signposts

- **Where:** Instruments, subsystem `au.fjcp.fx-macroscope`, category `responsiveness`
- **Intervals:**
  - `list pass`: one sidebar pass
  - `refreshConversations`: the conversations read for the microspaces
  - `harness batch`: the routing of one batch of harness events
  - `terminal feed`: one feed of bytes to a shell's terminal view
  - `sidebar click`: from a sidebar click to the end of that run-loop turn, where the display commits


## nav-traffic

- **Example:** `tree messages: 240 in the last minute, 200 with the rows held (no pass), 40 changed (each may start a pass; see the list passes line); changed: agents x30, files x10`
- **Written:** once a minute
- **The figures:** the harness's tree messages that arrived, those that left the rows unchanged, and those that changed them
- **`changed:`** the five names that changed most often, or `none`
- **Use:** beside `list passes`, to see how many tree messages turn into passes


## sidebar bumps

- **Example:** `sidebar bumps: state=12, customTitle=3, other=1`
- **Written:** once a minute, only in a minute with a bump (213029), summed over every macrospace
- **Meaning:** the first session field that differed on each rise of the sidebar's revision, one count per bump
- **Top 8** fields, the rest as `other`
- **Use:** name what starts the list passes; each should be a field the sidebar shows


## slow list pass

- **Example:** `slow list pass: 612.4 ms, by sidebarRevision 1`
- **Written:** for every pass over 500 ms (213029)
- **Meaning:** one pass took over half a second, with the causes it had
- **`by`:** only when the log is at debug or below; otherwise the line ends after the milliseconds
- **Use:** find the long passes the minute's mean hides


## list passes (all lists)

- **Example:** `list passes (all lists): 240 in the minute, 4.0 ms each, longest 31.0 ms`
- **Written:** once a minute, only in a minute with a pass; sums the three lists' passes (213029)
- **Meaning:** the passes, mean cost and longest cost of all three lists together
- **Use:** the app's whole sidebar load in one line, beside the per-list `list passes` lines


## main thread cpu

- **Example:** `main thread cpu: 34% of the minute; process cpu 61% of a core`
- **Written:** every minute while the main thread is over 20%, and every 10th minute otherwise (213029)
- **Counts** in the background too, unlike the `main thread` hang line
- **Use:** the idle check: with no agent working, the process should average under 5% of a core and the main thread under 20%


## memory

- **Example:** `footprint 412.3 MB; harness lines 120345, main hops 812`
- **Written:** once a minute, with the `main thread` line after it when there is one
- **Figures:** the app's footprint, the harness lines handled, and the hops to the main queue so far
