---
name: supacode-cli
description: Control Supacode from the terminal. Use when running Supacode CLI commands, managing worktrees, panes, and tabs programmatically, or when inside a Supacode terminal session.
---

# Supacode CLI

Control Supacode from the terminal. The `supacode` command is available in all Supacode terminal sessions.

A worktree's layout is a split tree of **panes**; each pane holds a strip of
**tabs**; each tab is one terminal. Split a pane to grow the tree; add a tab to
a pane to stack terminals in the same split.

## CRITICAL: ID Tracking

**NEVER call `supacode tab new` or `supacode pane split` without capturing the
output.** These commands print the new tab's UUID to stdout. You MUST capture
it into a variable, or you cannot target the tab afterward.

Pane and tab commands resolve an omitted `-w` / `-p` / `-t` from the **focused**
worktree / pane / tab. That is the target the user is currently looking at, so
**always pass the ids explicitly**, also `-w` for a new tab: the user may be
looking at another worktree.

### Correct pattern — ALWAYS follow this:

**Run all related commands in a SINGLE Bash call** so captured variables
are available to subsequent commands. If you split across tool calls,
variables like `$TAB_ID` will be lost.

```sh
# 1. ALWAYS capture the UUID from tab new / pane split.
#    -w names your own worktree; without it the tab opens where the user is looking.
TAB_ID=$(supacode tab new -w "$SUPACODE_WORKTREE_ID" -i "npm start")

# 2. pane split opens a new pane; -p accepts a pane, tab, or content UUID.
SPLIT_ID=$(supacode pane split -w "$SUPACODE_WORKTREE_ID" -p "$TAB_ID" -d v -i "npm test")

# 3. ALWAYS use captured IDs for subsequent operations.
supacode tab focus -w "$SUPACODE_WORKTREE_ID" -t "$SPLIT_ID"
supacode tab close -w "$SUPACODE_WORKTREE_ID" -t "$SPLIT_ID"
supacode tab close -w "$SUPACODE_WORKTREE_ID" -t "$TAB_ID"
```

### WRONG — never do this:

```sh
# BAD: not capturing the UUID: you lose the reference.
supacode tab new -i "npm start"

# BAD: relying on the focused default for something you created: it targets
# whatever the user is looking at, not your new pane.
supacode pane split -d v -i "npm test"

# BAD: splitting commands across separate Bash calls — variables are lost.
# Call 1: TAB_ID=$(supacode tab new)
# Call 2: supacode pane split -p "$TAB_ID" ...  ← $TAB_ID is empty!
```

## CRITICAL: Archiving or Deleting the Current Worktree

`supacode worktree archive` and `supacode worktree delete` remove the worktree
from Supacode's active terminals. Run against the worktree you are working in,
they close your own terminal: commands after the call do not run. Both require
`-w <id>`. Worktrees
removed directly through Git disappear the same way once Supacode refreshes.
`--background` does not change this; it only leaves focus untouched.

Make archiving or deleting your own worktree your FINAL operation. Finish all
edits, checks, commits, integration, and reporting first, and do not chain or
schedule follow-up commands after it.

## Sandboxed Harnesses

`supacode` talks to the app over a Unix domain socket. Sandboxes that deny
socket connections fail every command with "Operation not permitted"; that is
the sandbox, not Supacode. Re-run the command with escalated permissions
(approve the elevation prompt) or from an unsandboxed shell.

## Environment

Inside Supacode terminals, these environment variables are set automatically:

| Variable | Description |
|----------|-------------|
| `SUPACODE_SOCKET_PATH` | Socket for app communication. |
| `SUPACODE_WORKTREE_ID` | Deprecated. Current worktree (percent-encoded path). |
| `SUPACODE_TAB_ID` | Deprecated. Current tab UUID. |
| `SUPACODE_SURFACE_ID` | Deprecated. Current content UUID (used by `surface` commands). |
| `SUPACODE_REPO_ID` | Deprecated. Current repository (percent-encoded path). |

The id variables are **deprecated and will be removed in the next release**.
Today they are still read:

- `worktree` commands default an omitted `-w` to `$SUPACODE_WORKTREE_ID`, the
  worktree you call from, not the focused one. `worktree archive` and
  `worktree delete` have no default and require `-w`.
- `repo worktree-new` and `settings repo` default an omitted `-r` to
  `$SUPACODE_REPO_ID`.
- The deprecated `surface` commands default to the worktree, tab, and surface
  variables.

Pane and tab commands ignore them and resolve an omitted worktree/pane/tab from
the focused target instead. `pane focus` has no default pane: it needs `-p` or
`-d`.

## Commands

### App

```
supacode                          # Bring Supacode to front.
supacode open                     # Same as above.
```

### Worktree

```
supacode worktree list [-f] [--status <status>] [--not-archived] [--with-status]  # List worktree IDs (-f = focused only).
supacode worktree status [-w <id>]                  # Read status/archived/focused for one worktree.
supacode worktree focus [-w <id>]                   # Focus worktree.
supacode worktree run [-w <id>] [-c <uuid>] [--background]         # Run script (default: primary run-kind; -c for a specific UUID).
supacode worktree stop [-w <id>] [-c <uuid>] [--background]        # Stop script (default: all run-kind; -c for a specific UUID).
supacode worktree script list [-w <id>]             # List configured scripts (id / kind / name).
supacode worktree archive -w <id> [--background]                   # Archive worktree.
supacode worktree unarchive [-w <id>] [--background]               # Unarchive worktree.
supacode worktree delete -w <id> [--background]                    # Delete worktree.
supacode worktree pin [-w <id>] [--background]                     # Pin worktree.
supacode worktree unpin [-w <id>] [--background]                   # Unpin worktree.
supacode worktree appearance [-w <id>] [--title <title>] [--color <value>]  # Read stored title/tint overrides; flags update them (empty title or color none clears).
```

### Pane

A pane is a split-tree leaf holding a strip of tabs. `-w` defaults to the
focused worktree; `-p` defaults to the focused pane, except for `pane focus`,
which needs `-p` or `-d`. `-p` accepts a pane, tab, or content UUID.

```
supacode pane list [-w <id>] [-f]                                   # List pane UUIDs (-f = focused only).
supacode pane focus [-w <id>] [-p <id>] [-d l|r|u|d]                # Focus a pane by id, or its neighbor by direction.
supacode pane split [-w <id>] [-p <token>] [-d h|v] [-i <cmd>] [-n <uuid>] [--background]  # Split into a new pane (prints the new tab UUID).
supacode pane close [-w <id>] [-p <token>] [--background]           # Close a pane and all its tabs.
supacode pane zoom [-w <id>] [-p <token>]                           # Toggle a pane's zoom.
supacode pane equalize [-w <id>]                                    # Equalize every split ratio.
supacode pane window [-w <id>] [-p <token>]                         # Toggle a pane's window mode.
```

### Tab

`-t` defaults to the focused tab, except for `tab send`, which requires it.

```
supacode tab list [-w <id>] [-f]                                    # List tab UUIDs in worktree (-f = focused only).
supacode tab focus [-w <id>] [-t <id>]                              # Focus tab.
supacode tab new [-w <id>] [-i <cmd>] [-n <uuid>] [--title <title>] [-p <pane-token>] [--background]  # Create tab in a pane (prints UUID to stdout).
supacode tab rename [-w <id>] [-t <id>] --title <title>             # Rename tab (empty title clears override; script tabs are locked).
supacode tab send [-w <id>] -t <id> -i <text> [--background]        # Type text into a tab's terminal and press Return: a shell command, or a prompt for an agent already running there.
supacode tab move [-w <id>] [-t <id>] -d l|r|u|d [--background]     # Move a tab into a new split.
supacode tab close [-w <id>] [-t <id>] [--background]               # Close tab.
```

To hand another agent a task, name its worktree and tab and keep the user's
focus: `supacode tab send -w <id> -t <id> -i "Run the tests" --background`.

Text with several lines arrives as one message only in programs that accept
pasted text as a block (agents, zsh, fish); elsewhere every line is run on its
own.

`tab send` fails rather than dropping input. A hibernated tab is woken and the
command reports that it is waking: run it again. A read-only tab (a finished
script), a tab whose program has ended and a tab with no terminal are errors.

### Surface (deprecated)

A surface is now a tab's content. These commands still work and still read the
deprecated `$SUPACODE_TAB_ID` / `$SUPACODE_SURFACE_ID`, but they are deprecated
and **will be removed in the next release**; prefer the pane/tab equivalents.

```
supacode surface split …   # Deprecated: use `supacode pane split`.
supacode surface focus …   # Deprecated: use `supacode tab focus`.
supacode surface close …   # Deprecated: use `supacode tab close`.
supacode surface list …    # Deprecated: use `supacode tab list`.
```

### Repository

```
supacode repo list                                                     # List repository IDs.
supacode repo open <path>                                              # Open repository.
supacode repo worktree-new [-r <id>] [--branch <name>] [--base <ref>] [--upstream <ref> | --no-upstream] [--fetch] [--name <folder>] [--location <dir>] [--pin] [--reuse-existing-branch] [--background]  # Create worktree (prints the new worktree ID to stdout; --upstream sets the new branch's tracking branch, --no-upstream clears it; --pin pins it as soon as creation starts, local repositories only; --reuse-existing-branch checks out an existing --branch that no worktree has checked out, local repositories only).
```

### Settings

```
supacode settings [<section>]        # Open settings (general|notifications|worktrees|developer|shortcuts|scripts|github).
supacode settings repo [-r <id>]     # Open repository settings.
supacode settings repo scripts [-r <id>]  # Open repository Scripts settings.
```

### Socket

```
supacode socket                      # List active socket paths.
```

## Output Formats

`list` commands output one ID per line: percent-encoded paths for worktrees and
repositories, UUIDs for panes and tabs. Use these IDs directly as `-w`, `-p`,
`-t`, `-r`, `-c` flag values.

`worktree list` filters with `--status main|pinned|unpinned|archived`
(comma-separated) or `--not-archived` (not both); `--with-status` appends a
tab-separated status column.

`worktree status` outputs `status=<value>`, `archived=<true|false>`, and
`focused=<true|false>` for a single worktree.

`worktree script list` outputs tab-separated `<uuid>\t<kind>\t<displayName>`
rows. When stdout is a TTY, running scripts are ANSI-underlined; captured or
piped output carries no running indicator.

`worktree appearance` with no flags outputs `title=<stored override>`,
`color=<stored override or none>`, and `displayTitle=<effective title>`.
With `--title` / `--color`, omitted update flags preserve existing values;
`--title ""` clears the title override and `--color none` clears the tint.

## Background Mode

Pass `--background` when acting on behalf of a user working elsewhere: it
leaves the sidebar selection and keyboard focus untouched, and new panes and
tabs stay in the background instead of becoming active. It is accepted by every
action that would otherwise focus its target (`tab new`, `tab send`, `tab move`,
`pane split`, `pane close`, `repo worktree-new`, `worktree run`/`stop`/
`archive`/`unarchive`/`delete`/`pin`/`unpin`, and `tab close`); the `focus`,
`zoom`, `equalize`, and `window` commands do not accept it.

`worktree archive` and `worktree delete` never select their target either way —
a worktree on its way out of the sidebar does not take your selection with it.
For those two the flag governs only the script tab they may open.

## Flag Reference

| Flag | Short | Default | Description |
|------|-------|---------|-------------|
| `--worktree` | `-w` | `worktree`/`surface`: `$SUPACODE_WORKTREE_ID`; pane/tab: focused worktree | Worktree ID. Required by `worktree archive` and `delete`. |
| `--pane` | `-p` | focused pane | Pane token: a pane, tab, or content UUID. `pane focus` has no default: pass `-p` or `-d`. |
| `--tab` | `-t` | `tab`: focused tab; `surface`: `$SUPACODE_TAB_ID` | Tab UUID. Required by `tab send`. |
| `--script` | `-c` | - | Script UUID (for `worktree run`/`stop`). |
| `--title` | - | - | Tab title for `tab new`/`rename`, or sidebar title for `worktree appearance`; an empty string clears it for `rename` and `appearance` (rejected by `tab new`). |
| `--color` | - | - | Sidebar tint override; pass `none` to clear. |
| `--repo` | `-r` | `$SUPACODE_REPO_ID` | Repository ID. |
| `--input` | `-i` | - | Command to run in a new terminal, or the text `tab send` types into an existing one. |
| `--direction` | `-d` | `horizontal` | Split direction (`h`/`v`) for splits; neighbor direction (`l`/`r`/`u`/`d`) for `pane focus` and `tab move`. |
| `--id` | `-n` | random | UUID for a new tab. |
| `--focused` | `-f` | - | Print only the focused item in `list` commands. |
| `--reuse-existing-branch` | - | - | For `repo worktree-new`: check out the existing local `--branch`, which no worktree may have checked out. Local repositories only. Keeps its commit and upstream and ignores `--base`, `--fetch`, `--upstream` and `--no-upstream`. Deleting the worktree also deletes the branch by default. |
| `--background` | - | - | Do not move the selection or focus; see Background Mode. |
| `--surface` | `-s` | `$SUPACODE_SURFACE_ID` | Deprecated. Surface UUID for the deprecated `surface` commands. |
| `--timeout` | - | app default | Seconds to wait for the app's response; `0` waits indefinitely. |
