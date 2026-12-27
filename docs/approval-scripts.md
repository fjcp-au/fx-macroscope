# Approvals that could be scripts

- **What this is:** each job an agent here asked the human to approve (an unsandboxed call, a y/N prompt), and whether a safe or reported script should do it instead.
- **One entry per job:** the date, what it was for, and the human's answer and reason.
- **Queued (the human, 2026-11-30 20:02+08:00):** write the worktree add and remove scripts, and the main checkout's rebase with continue and abort, once the tour-fixes wave ends and every agent is paused; not before.


## Deleting a branch that landed after a rebase

- **2026-11-30:** `git push origin --delete <branch>` (and `git branch -D`), unsandboxed.
- **Again 2026-11-30:** the same job, for another branch that landed after a worktree rebase.
- **Why:** a worktree rebased the branch locally and it landed, but origin still held the pre-rebase tip. `git-branch-delete` refuses that, as its tip "has commits that are not in origin/main".
- **Candidate:** better as a fix to `git-branch-delete` than a script: accept an origin tip whose patches all reached main (`git cherry`), as it already does locally.
- **The human's answer:** not asked yet.
- **2026-12-03, again:** `feat/file-agent-cursor` and `feat/remove-sub-windows-macs-32`, on arch's word that the human approves. Each commit's subject was found on `main` first. Deleting the origin copy first lets a plain `git branch -d` work.


## Editing `Support/Info.plist`

- **2026-12-05:** an unsandboxed `edit-file`, to set `LSMinimumSystemVersion` to 27.0 for macs-9. The sandbox refuses writes to the plist.
- **Judged:** not a script. It changes only with the macOS floor, about once a major.
- **The human's answer:** not asked; nothing to ask.


## Rebasing a branch whose feedback log conflicts

- **2026-11-30:** an unsandboxed `git rebase main`, after `git-update-branch` aborted on a `docs/feedback-log.md` conflict.
- **Done since without approval:** `git-in-worktree` with `op` rebase keeps both sides of the feedback log, so the lead worktree does these rebases now.
- **Done, 2026-12-06 (item 112942):** `.gitattributes` gives `docs/feedback-log.md` `merge=union`, so every merge and rebase keeps both sides of it, `git-update-branch` included; no script needed.
- **2026-11-30, again:** `wave/10-menus` conflicted in `docs/designs/code-layout.md`, so an unsandboxed `git rebase main`, `git checkout --ours`, `git add` and `git rebase --continue` in the main checkout.
- **Candidate, wider:** a `git-in-worktree`-style rebase for the main checkout, with `continue` and `abort`, so a conflict in any file is resolved with edit-file and finished with no prompt.
- **The human's answer (2026-11-30):** yes, queued for after the wave.
- **2026-11-30, taking a branch a worktree holds:** `git switch -c wave/10-menus <commit>`, unsandboxed, since `git-switch` creates only from HEAD. Candidate: a `from` argument for `git-switch`'s `create`.


## Resolving packages after a pin move

- **2026-11-30:** `swift package --disable-sandbox --scratch-path tmp/swift-build --cache-path tmp/swift-cache --manifest-cache local resolve`, unsandboxed, for the scopekit 11.4.1 pin.
- **Why:** a changed pin makes SwiftPM fetch every GitHub dependency, and the sandbox's proxy refuses github.com (`CONNECT tunnel failed, response 403`). After the resolve, `swift-test` builds again.
- **2026-11-30, again:** the same resolve in the main checkout and `worktrees/lead`, after the group folders went. `Package.resolved` and the SwiftPM caches still named `fx-agents/scopes/fx-scopekit`.
- **Candidate:** a reported script, `swift-resolve`, that runs only this resolve with the workspace's flags. Every pin move needs it, and so does any move of a sibling repo.
- **The human's answer:** not asked yet.


## Running the outside test suite

- **Until 2026-12-03:** `swift-test` with `unsandboxed: true`, the human's y/N, at every regression run's outside half.
- **Done since 2026-12-03 (the human, through arch):** `swift-test` is a reported script; its `outside` argument runs the outside suite with no prompt, so builds and regression runs go on overnight.
- **Reversed 2026-12-08 (220722, arch/coord-macs asked, the human OK'd the script change at 06:06):** anyone could run the outside suite unapproved. `swift-test` lost its `outside` argument and refuses `--outside` on its own. The outside suite runs only through the unsafe script `swift-test-outside`, called `unsandboxed: true`, so the human answers a y/N each run. Inside tiers stay prompt-free. When nobody can answer, the outside half is parked.


## Making a worktree for an extra engineer

- **2026-11-30:** `git worktree add -b engineer-N/idle worktrees/engineer-N main`, unsandboxed, for the tour-fixes wave's engineers.
- **Why:** `git worktree add` writes `.git`, which the sandbox keeps read-only. arch's order named a `git-worktree-add` tool, but none exists.
- **Candidate:** a safe script, `git-worktree-add`, that makes `worktrees/<name>/` from `main` on a new `<name>/idle` branch. A twin, `git-worktree-remove`, would refuse a worktree with uncommitted changes or unlanded commits. Every wave with extra engineers needs both.
- **The human's answer (2026-11-30):** yes, both scripts; queued for after the wave.
- **On hold (arch, 2026-11-30):** write nothing until the tour-fixes wave is done and every agent is paused. A new tool mid-flight drops every active agent's prompt cache.
- **2026-11-30, engineer-7:** `git worktree add -b feat/tour-guard-test worktrees/engineer-7 main`, unsandboxed; a plain `main` is refused, since the main checkout holds it.
- **2026-11-30, removing:** `git worktree remove` for engineer-2, -3, -7 and `lead` after v1.236.0, unsandboxed; `--force` for `lead`, whose only change was `Package.resolved`.
- **2026-11-30, after v1.237.0:** `git worktree remove` for engineer-4 to -7, unsandboxed; all clean and landed.


## Deleting branches that landed squashed

- **2026-11-30:** `git push origin --delete` and `git branch -D` for the tour-fixes wave's feature branches, unsandboxed.
- **Why:** they landed on `main` as hand-merged patches or squashed commits, so `git-branch-delete` refuses them as not landed. Each tip's commits were matched on `main` by subject first.
- **2026-11-30, after v1.237.0:** `git branch -D` for the earlier versions of the wave's branches (local only), unsandboxed. One commit's subject wasn't on `main`, so its code was checked there instead.
- **Candidate:** an option on `git-branch-delete` that accepts a branch whose commit subjects are all on `main`. It belongs in fx-microskills, so it goes to arch.
- **The human's answer:** not asked yet.


## Installing a reviewed script into the live tree

- **2026-12-05:** `cp` of the reviewed draft `swift-test.py` over `.microspace/reported-scripts/swift-test.py`, unsandboxed (150134).
- **Why:** the sandbox can't write `.microspace/reported-scripts/`.
- **Not a script:** a new script there changes every agent's tools, so it waits for the human anyway, as the batch rule says; his approval of the copy is the review of what goes live.


## Pushing a stack of rebased branches

- **2026-12-05:** `git push --force-with-lease origin` of several stacked branches at once, unsandboxed, after rebasing the v25 release's stack onto the new `main`.
- **Why:** `git-rebase` pushes only the branch checked out, and `git-push` never forces.
- **Candidate:** a `branches` list on `git-rebase`'s push, each pushed with `--force-with-lease`, never `main`. It belongs in fx-microskills, so it goes to arch.
- **The human's answer:** not asked yet.
