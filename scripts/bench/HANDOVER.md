# Running the performance baseline

Measures an isolated Release build of Supacode next to a copy of Ghostty. State at 9c92f3a0: the smoke run worked (`results/2026-12-26-smoke.md`), the full run has not been done, and the changes in 9c92f3a0 have not run against a window yet.

Run everything from the root of this worktree. **Do not rebuild or re-sign `.build/bench/SupacodeBenchHelper.app` without need.** Its Screen Recording and Accessibility permissions are tied to its bundle id and signing certificate.

## Before starting

| Needed | Checked by the script? |
| --- | --- |
| The Mac's user agreed to the slot, hands off keyboard and mouse | No. Lost focus stops the scenario with an error |
| Pointer resting on the display under test (`--display external`, the default, or `builtin`) | Yes, "move the pointer to the display under test" |
| Helper permissions | Yes, `run` stops before opening a bench window. `profile` does not check |
| No builds or tests running, load low | No. Load is recorded before and after each scenario; look at `uptime` first |
| Screen unlocked and awake | No. `caffeinate -d` below keeps it awake |
| Installed Supacode undisturbed: pid, sockets, zmx sessions, link handler, settings files | Yes, compared before and after `run`; a difference is listed under Errors. `profile` does not compare |
| Isolation folders inside scratch | Yes, refuses to launch |

The build is fixed at the commit it was made from. The results name the checked-out commit instead, so note the build commit too: today's app is c2c71557 plus the socket override in 2427591f; later commits change only scripts.

## The slot, about 75 minutes

    export PYTHONDONTWRITEBYTECODE=1

    # 1. Optional, only with the user's yes, and only if yabai runs: ignore the bench apps
    yabai -m rule --add label=bench app="^(SupacodeBench|GhosttyBench)$" manage=off

    # 2. Quick pass over every scenario, about 15 min. Fix errors before going on
    caffeinate -d python3 -u scripts/bench/bench.py run --quick

    # 3. Full run, about 36 min (Supacode 25, Ghostty 11)
    caffeinate -d python3 -u scripts/bench/bench.py run

    # 4. Does the sandbox cost latency? About 9 min. Compare with the quick pass. Drop this first if time is short
    caffeinate -d python3 -u scripts/bench/bench.py run --quick --apps supacode --no-sandbox

    # 5. Where do warm switches spend their time? About 3 min
    caffeinate -d python3 -u scripts/bench/bench.py profile

    # 6. Always, also after a failure, if step 1 was done
    yabai -m rule --remove bench

Durations are extrapolated from the smoke run, not measured. The rule changes the running yabai only, not its config file. Without it, yabai may tile each new Ghostty tab and spoil the window size.

`--no-sandbox` removes only the second barrier. The scratch home, config, sockets and zmx folder still apply.

## Results

`run` writes `.build/bench/results/<time>.md` and `.json`; `profile` writes `profile-tabs.txt` and `profile-worktrees.txt` there. That folder is ignored by git: copy the `.md` files of the baseline to `scripts/bench/results/` and commit them.

- **Milliseconds:** key press to the first frame that shows the result, or launch to a usable terminal.
- **Of that, main thread busy:** the part of each sample Supacode's main thread spent in turns over 8.3 ms. Close to the total means main-thread work is the cause; far below means the time is elsewhere.
- **Main thread busy:** all such turns of a scenario, app start and setup included. "agent status changes" covers only the changes and the layout saves they trigger.
- **Command key:** CPU per press and release, idle use taken off.
- **Missed / Errors:** should be "none". "already usable in the first captured frame" means that launch time is an upper limit.
- **Load:** if CPU was not mostly idle, repeat rather than interpret.
- The `.json` also has every sample and the load per scenario.

**Harness floor:** at most about 30 ms at 60 Hz, the whole idle typing case, which includes real work. Frames are timed when shown, so each number is rounded up by 0 to 16.7 ms. Compare differences between runs or apps, not absolute values, and treat less than one frame as noise.

Before/after numbers: layout save = "agent status changes"; closing a terminal = "close pane" and "close tab"; Command press = "Command key".

**Profile symbols:** the app is stripped, so `sample` prints `??? (in supacode)` with a load address L and an address A. Resolve with:

    atos -o .build/bench/supacode.xcarchive/dSYMs/supacode.app.dSYM/Contents/Resources/DWARF/supacode -arch arm64 -l L A

## Untested, may fail

| What | Likely sign | First thing to try |
| --- | --- | --- |
| Capture of all windows of the app | "cannot find pane colour", or everything missed | Check `sourceRect` in `helper.swift` (points, relative to the display). Going back to `desktopIndependentWindow` works for Supacode, but not for Ghostty tabs |
| Ghostty tabs, new tab, close tab, cold launch | Missed frames, "cannot reach a 120x36 grid" | Use the yabai rule. Otherwise leave these out and say so |
| Visiting 30 worktrees | "pane N never started" | Longer pauses in `visitWorktrees`; from the tenth on it uses Command-Control-Down |
| New launch timing | "the app never launched", "no window for pid" | Longer waits in `awaitLaunch` and `startCaptureAtLaunch` |
| Agent status and Command key with 8 and 30 worktrees | Script error | Both worked with 1 worktree |
| `profile` | Samples show setup instead of switching | Change the 25 s wait before `sample` |

A failed step can save a picture of the bench window as `failure.png` in the run's scratch folder, which is deleted at the end; copy it while the step's app is still open.

After a change to `helper.swift` only, no app build is needed; use the same certificate:

    h=.build/bench/SupacodeBenchHelper.app
    swiftc -parse-as-library -swift-version 6 -O -target arm64-apple-macos26.0 scripts/bench/helper.swift -o $h/Contents/MacOS/helper
    codesign --force --sign "Apple Development" $h

`scripts/bench/build.sh` rebuilds everything (34 minutes at low priority on a busy M1 Pro) and takes the build lock itself.

## Stopping in the middle

    pkill -INT -f "bench.py (run|profile)"

This closes the bench app, ends its own zmx sessions, removes the scratch folder and, for `run`, writes what it has. Allow up to 40 seconds. Then check:

    pgrep -fl "SupacodeBench|GhosttyBench|bench.py"   # expect nothing
    ls -d /private/tmp/scb.*                          # expect no match

Do not use `kill -9` on the script: it skips the cleanup. If a scratch folder is left, end only its sessions, listed by their `supa-*` names in its `z` folder, then remove that folder:

    ZMX_DIR=/private/tmp/scb.XXXX/z .build/bench/SupacodeBench.app/Contents/Resources/zmx/zmx kill supa-...

Never end zmx sessions or Supacode by process name: the installed app uses the same names.

## Left outside scratch

macOS stores these by bundle id, whatever HOME says. All belong to the bench apps only. Remove them after the last run, with the user's okay:

    ~/Library/Preferences/app.supabit.supacode.bench.plist
    ~/Library/Preferences/com.mitchellh.ghostty.bench.plist
    $(getconf DARWIN_USER_TEMP_DIR)app.supabit.supacode.bench.savedState
    $(getconf DARWIN_USER_CACHE_DIR)app.supabit.supacode.bench
    $(getconf DARWIN_USER_CACHE_DIR)com.mitchellh.ghostty.bench

When the bench is no longer needed, also remove SupacodeBenchHelper from Screen Recording and Accessibility in System Settings.
