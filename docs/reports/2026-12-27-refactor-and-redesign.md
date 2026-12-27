# Refactor and redesign — final report

**Date:** 2026-12-27 · **Range:** `a54074f1..50311237` · **Scope:** new interface, safety fixes, speed, terminal engine upgrade

The new interface is in the code. In the measured build, launch, close, split and switching are 25 to 53 % faster than before. Memory shows no proven difference. The last commits were not measured.

**Before installing:** quit the old app with "Quit and Terminate Sessions". The new zmx cannot take over sessions of the old one. Old tabs would be blank, their programs would keep running unseen, and the new app could not end them.

## What changed for you

**Interface.** The drawings in `docs/mockups/` are the specification.

- **Sidebar and toolbar:** one status per worktree. Groups at the top show what needs you and what failed. There is a status filter and a detail strip. Failures stay as messages instead of dialogs.
- **Tabs and panes:** one status mark per tab, a count of what the tab strip cannot show, a frame around each pane. A tab whose program ended stays and offers the next step.
- **Switcher, palette, bell, menu bar and Dock:** they list agents and worktrees by state.
- **Changed files, pull request pane, settings and dialogs** are redesigned. Settings have a search.
- A failed command shows the program's own reason instead of the command line.
- Panes without the keyboard are no longer dimmed by default. Your Ghostty config can still dim them.
- Agents that report their own state (OSC 7501) are now understood.

**Safety.**

- Deleting a worktree from its question names what would be lost and offers to archive instead. It checks again before deleting. Automatic deletes do not do this; see Known limits.
- Removing a remote repository asks first.
- Merging and closing a pull request ask first and act only on the confirmed pull request.
- A link that opens, creates, runs or stops something always asks. Commands from the command line can still run without asking.
- Quitting from the Dock asks like Cmd-Q does. Logout is never blocked.
- Programs cannot read the clipboard without consent.
- A failed worktree creation does not delete folders it did not create.
- When a clone fails, passwords and queries in its address are hidden.
- `supacode worktree delete` and `archive` need `-w`. `supacode tab send` is new and needs `-t`.

**Engine and services.**

- Ghostty 1.4.0 and zmx 1.0.2.
- PostHog analytics and Sentry crash reporting are removed.
- There is no updater. Automatic update integration had already been removed before this work.

## Speed

**Conditions**

- Release builds, measured in the same run. **Before** is `f78544cf`: the old interface, after a first set of safety fixes. **After** is `850a7701`.
- Apple M1 Pro, macOS 26.6.2, Dell S2721Q at 60 Hz.
- Load average 7.2 to 13.8 on 10 cores.
- Values are medians in milliseconds. **Spread** is the larger of the two interquartile ranges. A difference smaller than the spread is not proven.

| Action | n before / after | Before | After | Difference | Spread |
| --- | --- | --- | --- | --- | --- |
| Launch to usable terminal | 4 / 4 | 2668.3 | 1913.9 | -754.4 (-28 %) | 208.4 |
| Close pane | 17 / 17 | 242.6 | 181.5 | -61.1 (-25 %) | 42.8 |
| Split, layout changed | 19 / 20 | 291.7 | 160.7 | -131.0 (-45 %) | 42.4 |
| Split, new pane usable | 17 / 17 | 338.1 | 193.7 | -144.4 (-43 %) | 41.3 |
| Tab switch, warm | 60 / 60 | 168.9 | 78.7 | -90.2 (-53 %) | 60.6 |
| Worktree switch, warm | 30 / 30 | 204.9 | 102.6 | -102.3 (-50 %) | 46.6 |

**Within the spread, so not proven**

| Measure | n before / after | Before | After | Difference | Spread |
| --- | --- | --- | --- | --- | --- |
| Key to frame, 3 panes printing | 60 / 60 | 99.6 | 53.1 | -46.5 (-47 %) | 52.3 |
| Key handled, timed inside the app | 60 / 60 | 23.6 | 14.2 | -9.4 (-40 %) | 24.1 |

The key-handled difference is also smaller than one screen frame.

**One sample each, no spread**

| Measure | Before | After |
| --- | --- | --- |
| Idle CPU, 8 worktrees, % of one core | 3.2 | 3.3 |
| Memory, 8 worktrees, MiB | 602.6 | 537.1 |

- **Memory:** no proven difference.
- **Missed samples:** one launch per build and one split of the old build had no matching frame within 3 s.
- **Not measured in this run:** typing into an idle terminal, new tab, close tab, pane focus change and Ghostty itself.
- The measuring tool and the raw results are not part of this branch.

## Faults found and fixed

**Present before this work**

- Deleting a worktree on another volume copied it to `/tmp` instead of moving it.
- Deleting a symlinked worktree could trash the link's target.
- A failed worktree creation could delete folders it had not created.
- Deleting could remove a branch that only shared the name of a detached worktree.
- Programs in a terminal could read the clipboard without consent.
- Removing a remote repository asked nothing and dropped its saved title, colour and pins.
- Repository settings could write an old copy of the whole `supacode.json` back.
- Hiding agent badges also turned off the question before quitting while agents were busy.
- "Terminate All Terminal Sessions" did not close every tab.
- Quitting from the Dock did not follow the rules of Cmd-Q.
- Closing a terminal could hang the app for good after a stall.
- Ending a terminal search could hang the app.
- A new terminal got its first frame in pixels instead of points, which cost memory.
- "Split" in the right-click menu did not split the clicked terminal.

**Introduced during this work and caught before the end**

- The Release build crashed at every launch.
- A filter bar in the sidebar made launch, closing and worktree switching slower.
- The command palette took no text from its second opening. Confirmed fixed in a running build: 5 of 5 openings, also in "Go to Worktree" and over Settings.

## Left out on purpose

- **Upstream:** changes were ported one topic at a time, not merged. The licence gate, updater, website, Devin support and upstream's interface restyling were not taken.
- **Separate macOS resource groups per session** (upstream) were skipped, because they may affect performance.
- **No compatibility code** for sessions of the old zmx.
- **Performance changes without a proven gain** were dropped, among them freeing closed terminals later.
- **The setup script as its own creation step** (drawing 8) was not built.

**Settings removed**

- The analytics and crash report switches.
- The choice of how many notifications are kept. It is now always 200 per worktree.
- The agent badges switch. A new switch decides whether agents that need you come first.
- The "Confirm Worktree Action" shortcut.
- The choices that let links run without asking. Old values are read as their nearest new one.

## Known limits and open follow-ups

| Limit | When it shows |
| --- | --- |
| **Automatic deletes do not check for losses** (uncommitted files, unpushed commits). The old version did not either. | Only if "delete after merge" or deleting archived worktrees after a period is switched on. Both are off by default. **Open decision.** |
| A restored remote tab opens in the repository root, because Ghostty does not report the remote folder. | Reopening a remote tab. |
| A remote session of a repository that is not loaded may survive stopping all sessions. | "Terminate All" or "Quit and Stop All" with such a repository. |
| The setup script does not run for worktrees on another computer. | Creating a remote worktree. |
| A pull request can read as merged while it only entered the merge queue. | Merging with `gh` on a repository with a merge queue. |
| Cmd-W closes the window when "Close Tab" is not available. The same before this work. | Pressing Cmd-W at such a moment. |
| A signed query in a saved remote's address can appear in the error. | A fetch from that remote fails. |
| Two GitLab warnings log the tool's whole answer. | Those warnings are logged. |
| The reason of a failed merge is cut off. | The sidebar is at its narrowest. |
| A failure can read only "Empty output". | Git fails without printing anything. |
| A SwiftUI AttributeGraph cycle is logged. The old version has it too. | Changing which worktree is visible. |
| Older Ghostty behaviour: a message can reach the wrong terminal, and some messages leak. | Rare: a closed terminal's address is reused. |
| Closing a pane still frees the terminal on the main thread, about 45 ms. | Every close. |
| Creating the colour panel at launch costs 70 to 85 ms. | Every launch. |
| No tests for input methods, dead keys or terminal key equivalents. | A change to terminal input could break them unnoticed. |

## Would Rust help?

1. **No: stay in Swift**, for both speed and maintenance.
2. The app's own logic is a small part of each action, about 1 to 19 ms of 50 to 340 ms.
3. No part was found whose benefit in Rust exceeds its cost.
4. The speed still to win can be won in Swift.
5. A wish for a Linux or Windows version would change the answer.

A later study of 12 areas of the code came to the same answer. The timing shares are estimates from profiles of earlier builds.

## Not verified

- **The final code's speed.** The measured build, `850a7701`, is older than the final code, `50311237`.
- **Continuous integration on the final code.** The last complete run before this report was on `971fa6bc`: 4,786 tests passed, 0 failed.
- **A full working day with real agents.**
- **Updating while old sessions still run.**
- **Checks by hand:** the menu bar panel, the sidebar sort menu, the file "…" menu, Restart and lost SSH in an ended tab, quick `--input` into a sleeping tab, and that Return does not delete when the Delete button has keyboard focus.
- **The settings search result mark:** the code is there, but the test copy could not choose a result by keyboard.
