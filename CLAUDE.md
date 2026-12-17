# CLAUDE.md: Overherd

For an agent (or the maintainer, months later) picking this up with no memory
of how it was built. Read this first. Then read `docs/PLAN.md` (what's left,
the decisions not to reopen, the review findings already accepted),
`README.md` (what users see) and `branding/BRANDING.md` (the name, logo and
palette). The reasons below matter as much as the rules.

This file becomes public with the repo: no personal details, nothing about
the maintainer's work setup.

## Status (2026-12-16)

Built and in daily use on the maintainer's bar since 2026-12-02; idle cost
measured (docs/PLAN.md, Measured cost). Strict review done in five rounds,
the last with no critical or high (each round's commit lists its findings),
then four release-review rounds against the marketplace reviewer's
December rules (a5e45c3, 36e038c, c3b0efc, 207075d: no agent text in argv,
every file through a bounded read, generic toasts by default, opaque click
handles, deadlines around whole pipelines, no command from the settings
file, Omarchy 4.6). Tested live on Omarchy 4.6.1 and 4.5.0; mutation set
220. "Seen" is one rule (`Model.step`, the `seenWhen` setting);
`src/Windows.qml` holds the window facts. Public; 1.0.1 listed and verified
on the Omarchy plugin marketplace (2026-12-15, #18161). Since then 1.0.2
(the reviewer's newer rules), 1.0.3 and 1.0.4 (their findings on the
[Verify], #18670: a save bound to the file read, then only into the file
shown, never retried onto another) and 1.0.5 (nothing a save replaces is
ever deleted); the listing stays at 1.0.1 until a
newer commit is verified (docs/PLAN.md, Open).

## What Overherd is

An Omarchy shell plugin: one top-bar icon and one panel that answer **which
of my coding agents need me right now**, from anywhere on the desktop. The
icon counts the agents that need you (blocked on a question or a permission,
or finished and not yet seen); with nobody waiting, it shows how many are
working (`showWorking`). The panel lists agents by urgency (title,
where it runs, the question it's waiting on, model and context use when
known) with compact usage bars underneath. One click lands you on the agent:
it focuses the agent in Herdr and raises Herdr's window, or opens one if none
is open; an agent in a plain terminal gets its window focused. Clickable
notifications fire only when the agent isn't already on screen, and a
command (for the user to bind) jumps to the most urgent agent.

It watches two sources, both pushed to it rather than polled: **Herdr's
socket API event stream** (every agent in every Herdr session, Codex and
Grok included, with the Herdr window closed or open) and **Claude Code's own
per-session state files** (Claude sessions anywhere, inside Herdr or not).
Usage numbers come from **Omarchy's own usage records**, the ones the
built-in Agents widget displays. It deliberately does not install agent
hooks, edit any agent's settings, touch credentials, write to Herdr, or open
a network listener. It is not a session manager and doesn't replace Herdr.

## The people and the projects around it

- **Maintainer: Cody** (GitHub `cwilliams5`). Came to Linux from Windows and
  knows Windows deeply. Explain Linux things plainly, with Windows
  comparisons where they help. Cody reviews anything outward-facing
  (publishing, posting, filing upstream) before it happens, and writes any
  upstream bug report in his own words.
- **Sister projects:**
  - **Earmark** (`cwilliams5/herdr-earmark`, a Herdr plugin): archives
    closed agent sessions, suspends idle agents in place, and puts
    model / effort / context % tokens on Herdr's agent rows with
    `pane report-metadata`. Overherd may *read* those tokens for its rows;
    it never writes them. A suspended agent has no live process: show it as
    suspended (or not at all), never as "needs you". Overherd must not need
    Earmark.
  - **Herdr** itself (`herdrdev/herdr`): the terminal workspace manager the
    agents run in. Overherd is a client of its public socket API only.
  - **The built-in `omarchy.agents` widget**: usage and limits. Overherd's
    compact bars read the same records; full detail (accounts, sign-in,
    history) stays in the built-in.
- **On Cody's laptop:** working copy at `~/Work/omarchy-overherd`;
  installed from GitHub and listed in the dotfiles' plugin list
  (`~/Work/dotfiles`, `home/.chezmoidata/plugins.yaml`). See "Live" under
  Working on it.
- **Origin:** a review of 67 Claude / Herdr / agent-status plugins
  (2026-12-02, kept outside the repo at `~/Work/agent-review/REPORT.md`, with
  per-plugin reviews in `reviews/` and read-only clones in `clones/`). No
  plugin did the whole job; the closest was Herd (cgranier/omarchy-herd,
  MIT). Overherd takes ideas from it and from others, no code (decided
  2026-12-02; see Credits).

## Identity

- Name: Overherd. Repo: `cwilliams5/omarchy-overherd` (public since
  2026-12-12). Licence: MIT (`LICENSE`).
- Ids:
  - plugin id `io.github.cwilliams5.overherd`
  - settings file `~/.config/omarchy/overherd.json` (hand-editable, so
    dotfile managers can track it)
  - IPC target `io.github.cwilliams5.overherd.control` (the bare id is left
    for the bar icon's panel, as Quiesce and Locus do)
  - log prefix `overherd:`
- Branding: `branding/` (`python3 branding/build.py` regenerates it). The
  mark is "Herd on the scope" in the Signal palette. See BRANDING.md.

## Layout

```
manifest.json          kinds service + bar-widget; entry points in src/
src/Service.qml        the one working copy: settings, Herdr sessions, Claude
                       sessions, the merge, notifications, usage, jump, IPC
src/Windows.qml        what's in view (Hyprland's state) and which windows are each
                       agent's (`overherd-jump where`, kept between lookups)
src/HerdrSession.qml   one Herdr session: life / per-pane status / snapshot sockets
src/ClaudeSessions.qml Claude's sessions folder, one watched file each, /proc check,
                       the waiting request from the transcript's tail
src/GrokSessions.qml   Grok's registry, each session's event log (state), title,
                       request, details (tests/grok-sessions.test.sh)
src/CodexWindows.qml   Codex outside Herdr from window titles; Codex details from
                       rollouts
src/BarWidget.qml      the bar icon (count) and its panel: the agents view and,
                       behind the gear, the settings view
src/OverherdMark.qml   the logo drawn as QML shapes (bar icon, panel header)
src/Model.js           pure logic (tests/model.test.js)
src/Settings.js        the settings file's rules (tests/settings.test.js)
src/Registry.js        which copy of the service does the work (one per shell)
bin/overherd-jump      run on a click / toast / key: focus the agent, raise or
                       launch its window (tests/jump.test.sh)
tests/run              every suite; see Working on it (tests/read.test.sh: bin/overherd-read;
                       tests/write.test.sh: bin/overherd-write; tests/runs.test.sh: Run,
                       BoundedRead and TailRead when a program can't start or a read ends;
                       tests/static.test.sh: shapes the reviewer blocks;
                       tests/notify-server.py: a stand-in notification server)
tests/live-sample.py   the live cost: the running shell's children, read-only
media/                 the README's images; media/make/ makes them in a hidden
                       Omarchy desktop (rig.sh: sealed nested Hyprland, Omarchy's
                       real shell, a throwaway Herdr with made-up agents; it shares
                       the session's runtime folder, so it reads the click salt
                       there; shoot.sh; compose.sh), never on the real desktop
src/BoundedRead.qml    whole files through bin/overherd-read, one run at a time (rule 8)
src/TailRead.qml       the end of one file through bin/overherd-read --tail (rule 8)
bin/overherd-read      the bounded read (Python): names in its environment, regular files
                       only, capped, non-blocking, each with its SHA-256; --tail, --find
bin/overherd-write     the settings save: an atomic exchange, only into the file read
                       and only if it still holds what was read (Transom's write-swap)
src/CappedWrite.qml    runs bin/overherd-write, the text on its stdin (Transom's)
src/Run.qml            a Process that says when its program never started (tests/runs.test.sh)
spikes/                phase A's results (RESULTS.md; their scripts are in git history)
branding/              name, logo, palette (BRANDING.md, build.py)
icon.svg               the repo icon (the tile), also the notifications' picture
preview.png            the marketplace card: the README's hero (media/make/compose.sh)
docs/PLAN.md           what's left, decisions, accepted findings, measured cost
```

## Omarchy plugin design

Decided at setup, with Cody. The `omarchy-plugin` skill
(`~/.claude/skills/omarchy-plugin/`) has the reasons, the how-to and the
Omarchy facts behind each answer.

- **A top-bar widget? Yes, and it's the product.** The icon is Overherd;
  removing it (or disabling the plugin) turns Overherd off, notifications
  included. Its service still runs once, not once per monitor, so one
  subscription and one notification sender serve every bar.
- **Settings live in the plugin's own file**, `~/.config/omarchy/overherd.json`,
  outside the plugin folder; the widget only views and edits it. Omarchy
  keeps a widget's own settings in its bar entry in `shell.json`, and
  dragging the widget off or `omarchy plugin disable` deletes that entry:
  turned back on, the plugin would have forgotten everything. Follow the
  skill's settings rules (never save over a file that couldn't be fully
  read; re-read before saving; a broken file at start-up runs on safe
  defaults and says so).

## Rules that must not be broken (and why)

1. **No agent hooks, ever, and never write `~/.claude/settings.json` (or
   Codex's or Grok's config).** Why: the review found plugins whose hooks
   point into their own folder; remove the plugin without its uninstall step
   and `python3 <missing file>` exits 2, which in Claude Code erases prompts,
   blocks stopping and auto-denies permissions, in every session. Hooks on
   every tool call also tax every session. Many users track that file in
   their dotfiles. Claude's own session files give the state without hooks.
2. **Read Herdr; never write it.** Only reads, event subscriptions and
   `agent.focus` / `pane.focus`. Never `pane report-agent`,
   `release-agent`, `report-agent-session`, `report-metadata`, Herdr's
   `config.toml` or `plugins.json`. Why: `report-agent` takes lifecycle
   authority over a pane away from Herdr's own integrations, and metadata
   belongs to whoever reported it (Earmark, for one).
3. **Event-driven: no periodic polling of agent state.** Any safety re-read
   is slow (tens of seconds) and runs only while connected. Reconnects back
   off. Why: the field polls every 1.5-5 s forever, some spawning 45-60
   processes a tick; one plugin respawns ~80 processes a second while
   Herdr's server is down because its reconnect timer refires at once.
4. **One service for all monitors.** Why: per-monitor copies double the
   subscriptions and the notifications.
5. **Untrusted text stays text.** Titles, workspace names, cwd paths,
   `waitingFor` and anything an agent printed are attacker-influenced
   (agents read web pages and repos): `Text.PlainText` everywhere, never in
   a shell string, ids checked against a strict pattern before they reach
   argv. Why: QML's default `AutoText` renders HTML, so an `<img>` in a title
   fetches a remote URL. Toasts too (`Model.toastText`): Omarchy renders a
   toast's body as markup, decoding entities first (so escaping comes undone)
   and linking bare URLs, so the text is defanged: lookalike characters for
   `< > &` and a word joiner inside `://` (tested through Omarchy's own
   Markup.js); a headline or body that starts like an option is read as
   one by some senders, so neither starts with `-`.
6. **Agent text never in a command line.** Titles, requests, workspace
   names and socket paths reach `bin/overherd-jump` in its environment
   (a `Process`'s `environment`); its arguments are only a subcommand and
   ids (pane id, pid, window address). Notifications go through
   `overherd-jump notify` (D-Bus, Omarchy's own hints), never
   `omarchy-notification-send`, which passes the text on to `busctl` as
   arguments. A "needs you" toast says the kind of wait and where the agent
   runs; the request itself only with the notifications' "With what the
   agent asks" (`notifyRequests`, off), since toasts stay in Omarchy's
   history (#15528, #17307). Jumps and toasts run as Processes under
   `timeout -k`, one at a time (jumps: the latest wins; toasts: a queue of
   20), never detached (#17219); a jump counts as seen only once the helper
   says it landed (#17056); a failed window lookup is said as that, never
   read as "no window" (it would open a second Herdr window); a second
   jump to a Herdr session within 3 s of one that could launch its window
   launches nothing (`OVERHERD_NO_LAUNCH`: a double click). A toast's click carries an opaque handle, a
   salted hash of the agent key (#17591: a key holds a Herdr session's name
   or a Claude session's id), never the key; the salt (`overherd-jump
   salt`: 16 random bytes in `$XDG_RUNTIME_DIR/overherd/click-salt`, 0600,
   cleared at reboot) outlives reloads and shell restarts, so a toast in
   Omarchy's history still jumps (Cody, 2026-12-08: no in-memory short ids;
   2026-12-10: the salted handle). The helper refuses a click that isn't a
   handle; the service still takes a key from an older toast. Why: `/proc/<pid>/cmdline` is readable by every account on the
   machine, `/proc/<pid>/environ` only by the user's own; a request is the
   command an agent wants to run and can hold a secret. The marketplace's
   reviewer blocks this (a Medium on #16792, Dec 2026). The tests check it:
   the widget suite logs every helper run's arguments.
7. **Never touch credentials.** Usage comes from Omarchy's records
   (`omarchy-agent-usage-update` writes them). Overherd runs that updater,
   on the built-in's cadence, only when the user switches on Refresh usage
   (`refreshUsage`, off by default: it makes authenticated calls to every
   provider) and Omarchy's widget isn't on the bar, skipping the providers
   switched off in that widget (`--except`, as the widget passes them):
   the marketplace's review of 1.0.0, a Medium (#18161). An unknown `schemaVersion` hides
   the usage bars, never the agent list. Why: one usage plugin refreshes
   Claude's OAuth token itself and rewrites `.credentials.json`, racing
   every live session.
8. **Every file reaches the shell through a bounded read, never a
   `FileView` load.** `bin/overherd-read` (Python since 1.0.2: the names in
   its environment, never its arguments, since a transcript's or a Grok
   session's path names the agent's working folder, #18045; a regular
   file only, checked before it's opened so a FIFO or device never is,
   opened non-blocking and checked again through the descriptor, at most a
   cap per file and a total per batch, at most 256 files; nothing else is
   run, so no command is handed a name) under `timeout -k`, through
   `src/BoundedRead.qml` (whole files:
   the settings, `shell.json`, the manifest, Claude's session files,
   Grok's registry and session files, Omarchy's usage records, Codex's
   models cache) or `src/TailRead.qml` (the end of a transcript, an event
   log, Codex's thread index). What the shell parses is exactly what was
   read under those limits (no check-then-reopen), a NUL byte as `\001`
   (the old bash reader's `$(...)` dropped NULs uncounted, which let a file
   with NULs past the cap as "whole": 1.0.2, found by Tracery's session),
   with the SHA-256 of what it printed; output is used only when the
   helper finished, and a failed read keeps the last good state, never "no
   file" (nor does text that doesn't parse: a file caught while another
   program rewrites it keeps the last good state, 1.0.2). Files are noticed by `FileView`s that only watch
   (`preload: false`: a watch sees a create, an in-place write, a replace
   and a delete); folders (Claude's sessions, the usage records, Herdr's
   named sessions) are listed by Qt's folder model, only when they change,
   and read at most 200 / 64 files, 4 MB in all: each holds an entry per
   live session or agent, nothing that grows with history (the reviewer's
   folder findings, #15734 and #18001, are periodic scans of folders that
   do). Qt rebuilds every row of a listing when anything in the folder
   changes, so rows carry what they knew over a rebuild (Claude's
   sessions; the usage records, `pruneUsage`). Codex's day folder, which
   holds every rollout of the day, isn't listed: `--find` looks at no more
   than 10,000 of its entries (#18178). One `FileView` loads: `/proc/<pid>/stat` for a checked pid, a line
   the kernel makes. **The settings** run on the safe defaults until the
   file has been read (no notifications, no transcript reads: a file that
   says `readTranscripts: false` is never overruled by a read that hasn't
   landed); a first read that fails is a problem like a broken file, tried
   again 5 s apart at most three times and said only after (then only a
   change to the file reads it). No click is taken before the first read.
   **The settings save** goes only into the file the settings shown came
   from (`diskFile`: the identity of the read the panel shows,
   `<device>:<inode>`; for no file, `-@<device>:<inode>` of the folder it was
   missing from). It reads fresh: a read of another file (a link
   re-pointed, the file replaced, made or removed, a folder link re-pointed
   since the panel read it) drops every click and shows that file, and the
   next click is the user's choice (#18670, on 1.0.3). Otherwise it applies
   every queued click to what was read and hands the text to
   `bin/overherd-write` (Transom's write-swap, on stdin) with the read's
   SHA-256 and that identity (`<sha>@<device>:<inode>`, from the reader's
   open descriptor; `-@<device>:<inode>` for a missing file). The writer
   resolves every link on the way (the file's own and its folders'), swaps
   the new file in with `mv --exchange` only if the name still leads to that
   same file and it still holds what was read, swaps back otherwise, makes a
   missing file only while it's still missing and only in that folder, and
   writes nothing where the disk can't exchange (a check-then-replace is
   refused: #18192, #18251, #18281). It keeps the file's mode. It says the
   two refusals apart: exit 7 (`changed`), the same file edited in place, is
   read again and the clicks applied on top, once, if that read is still
   the same file; exit 10 (`moved`), the name leading to another file (a
   link re-pointed, even to identical bytes, a file replaced, removed or
   turned into a folder, a pipe or a link; read missing and there now),
   drops every click like a read of another file. Exit 9 (`kept`: two other
   saves met this one) isn't retried either; a retry that ended early
   doesn't use up the next save's. **From the swap on, nothing is ever
   deleted** (Tracery's #18687 Medium, then #18670 on 1.0.4, whose cleanup of
   the previous kept version was a deletion behind a check at one instant):
   a program that had a version open while it was in place may still be
   writing into it, so every version the name no longer holds (the one a
   clean swap displaced, and this save's own text swapped back out) is
   renamed (the same file, so such a write lands in it) to
   `.<name>.kept-<date>-<time>-<random>` beside the file (beside the link's
   target, for a link: its own folder, so its own disk), and stays: the
   user removes them (README; Cody's call, 2026-12-16: by hand, no cleanup
   code). The only deletions are of the temporary file before any swap
   (`tests/static.test.sh` checks every one). On a save the writer prints the identity of the file it made, and the read
   back must be that file holding what was written: the same bytes in
   another file (a copy put there since) drop the clicks queued behind it,
   as does a read back that doesn't match. Written out, what the file set
   stays set, even at its default (`Settings.serialize`'s `present`: a later
   default never overrules the user), and a lone surrogate is written as its
   escape (QV4's `JSON.stringify` leaves it raw and Qt's UTF-8 drops it).
   Never written if the text would be over the read cap (pretty-printing
   can grow a compact file, #17761); read back after. The helper's own commands (`hyprctl`, `herdr agent focus`) are
   read as their output arrives, at most 4 MB, the command killed past it.
   Herdr's snapshot and session list are capped at 16 MB / 4 MB with the
   deadline around the whole pipeline (#16241), failing closed (a session
   list that isn't one changes nothing, `Model.herdrSessionList`); Herdr's socket is read raw and split into
   lines under 1 MB (`Model.splitLines`; over it, the connection drops and
   backs off); at most 64 Herdr sessions are followed. A command's output
   is used only once it has exited cleanly (a snapshot or a window lookup
   that printed and then failed is a failed one, #18065), and every process
   a caller waits on is a `src/Run.qml`, which says when its program never
   started (Quickshell then sends no exit, only `running` back to false: a
   settings save would wait for ever); a reader stays busy until its answer
   is handled, a tick after its exit, so a read asked for in between waits
   its turn. The helpers read `/proc` files only up to 1 MB. Why: a big file or a FIFO read in the shell stalls every bar,
   and the marketplace's reviewer blocks a size check before an unbounded
   read (#16912, #16472, #15104), uncapped lines (#16425) and unbounded
   totals (#17159). `tests/static.test.sh` fails on a `FileView` that
   loads, a deadline inside a pipeline, a command without `timeout -k`, a
   detached run. (FileGate, a folder listing that gated a `FileView`, was
   built and removed in the release review.)
9. **No network listeners.** Why: Tailscale traffic bypasses ufw; a phone
   pairing plugin in the review exposed agent control on the tailnet.
10. **No command comes from the settings file.** The file is meant to be
    synced by dotfile managers; a command in it would run on another
    machine without local approval (a Medium on Locus, #16774). The old
    `launchCommand` was removed (an existing key is kept, unused). Outside
    strings never index a plain object without `Model.own` (a Herdr session
    named `constructor`); an unknown `__proto__` key is kept as a key.

## How it works, in one screen

- **The service** (`Service.qml`, one per shell; `Registry.js` makes a copy
  made on another plugin's bar defer to it) runs `herdr session list --json`
  once (and again when Herdr's sessions folder changes), then keeps one
  `HerdrSession` per running session and one `ClaudeSessions`. Every
  listed session's socket file is watched, running or not: a server that
  starts after the shell (Omarchy's login order) or comes back is found and
  connected at once, with no panel opened.
- **`HerdrSession`**: a long-lived socket subscribed to lifecycle events
  (any of them triggers a debounced snapshot), a long-lived socket
  subscribed to each agent pane's status (rebuilt when the set changes), and
  `herdr api snapshot` per snapshot (a short process: a socket Herdr closes
  after its reply makes Quickshell log a warning each time). Backoff 0.5 s
  doubling to 60 s (also after a rejected status subscription). A
  disconnected session's agents go with it. Focus changes take no snapshot
  (a snapshot per tab switch was the cost): which tab Herdr shows comes from
  its `tab.focused` events (`Model.focusEvent`, `setShownTab`), which carry
  the tab's id. A snapshot without an agents list is a failed one (the last
  agents stay). A status change while a snapshot is
  out asks for another (the snapshot read Herdr before it). Opening the panel takes a fresh snapshot too (titles and
  Earmark's tokens change without a lifecycle event). Each subscription's
  `subscription_started` takes one (debounced) snapshot: a status change
  between the snapshot that found the panes and the subscription going live
  sends no event (the test widens that gap with `subscribeDelay`).
- **`ClaudeSessions`**: a `FolderListModel` on `<claude>/sessions`, one
  watch-only `FileView` per file, read in batches through `BoundedRead`
  (rule 8; a row made again by Qt's rebuild starts from its predecessor's
  record, `carried`), `/proc/<pid>/stat`
  read on each change; for a
  waiting session, `tail -c 256K` of its transcript, once per wait. Every
  tail it reads also gives the session's own title (Claude's `ai-title`
  record, rewritten each turn; a user's `custom-title` wins).
- **Row details** (`details` setting): `off`, `earmark` (Earmark's
  `earmark_model` / `earmark_effort` / `earmark_ctx_<level>` tokens on the
  pane, nothing else) or `transcripts` (Earmark's exact % when present,
  else each Claude transcript's last reply: model, effort, tokens in use).
  Transcripts are read for details only while a panel is open: every
  session once when it opens, then a session again only when its state
  changes; never on a timer; never for a Herdr Claude whose row shows
  Earmark's numbers (they win: `detailsSkip`). `tail -c` seeks to the end (measured: 4.6 ms on
  an 86 MB transcript, against 75 ms to read it whole); parsing a 128 KB tail
  takes about 1 ms. With the panel closed, transcripts are read only when a
  session starts waiting (one 256 KB tail, its request) and when a Claude
  outside Herdr finishes and its title isn't known (one 128 KB tail: in a
  terminal with several windows, its window is the one showing its title). Only interactive Claude
  sessions count (`kind`); a request already read for a wait isn't read
  again (`requestRead`, kept on ClaudeSessions, not per delegate).
- **Merge** (`Model.mergeAgents`): Herdr's agents, with a Claude session
  joined by session id (its wait category and request added). A Claude or
  Grok session id no Herdr row has asks the live Herdr sessions for one
  snapshot, and once more 2 s later, once per id (`askAboutSessions`): a
  Claude in Herdr that runs `/clear` or `/resume` rewrites its file with the
  new id at once, and Herdr's report of it sends no event; Claude
  sessions Herdr doesn't know become their own rows, titled by Claude's own
  title from the transcript (never Claude's derived session name, like
  `work-e0`). Sorted by urgency, then by how long each has waited (`since`).
- **Names** (`Model.rowText`, `Model.notifyText`; the `herdrNames`
  setting, default off): a row is the agent's own title with where it runs
  under it (Herdr's workspace · tab, or the folder for a Claude outside
  Herdr). With `herdrNames` on, a Herdr agent is named by its workspace ·
  tab instead and the model / effort / context line goes under it; a
  Claude outside Herdr keeps its title, since its folder says little (Cody,
  2026-12-03). Rows and notifications use the same rules. Titles for Claude
  outside Herdr come from tails already read (details on panel open, the
  request on a wait); in `earmark` / `off` details mode, opening the panel
  reads one tail per outside-Herdr session for its title.
- **`readTranscripts`** (default on; off on a broken file's start-up
  defaults) gates every transcript read: the waiting request, details,
  titles. Each source (ClaudeSessions, GrokSessions, CodexWindows) checks
  its own `readTranscripts` property at every read; switched off it drops what was read (rows fall back to folder
  names and the wait's category), switched on it re-checks the sessions so
  a waiting one gets its request read at once. `showRequests` and the
  `transcripts` details mode refine it (Cody, 2026-12-03: one off switch for
  all reads, rather than three partial ones).
- **`GrokSessions`**: `active_sessions.json` watched (Grok's own registry);
  per live session (pid + `pid_start` against /proc), `events.jsonl`
  watched without loading (`preload: false`), and one `tail -c 8K` when it
  goes quiet (at most every 2 s while it keeps changing): `Model.grokState`.
  Title from `summary.json`, the request from `updates.jsonl`, details from
  `summary.json` / `prompt_context.json` / `signals.json` (exact %), all
  behind `readTranscripts`, read through `BoundedRead` (256 KB each) and
  `TailRead`, watched by name (Qt can't list Grok's session folders, named
  with "%2F"). A Grok Herdr also
  reports (same session id) is Herdr's row.
- **`CodexWindows`**: Codex keeps no registry of open sessions, so a window
  whose title is Codex's (`Model.codexTitle`: spinner = working, "Action
  Required" = blocked, a known thread name = idle) is a Codex row; thread
  names from the last 1 MB of `session_index.jsonl` (`TailRead`, at start
  and on its change); jump = focus that window (`overherd-jump
  window`), and a toast for it is sent, only if a `codex` process runs in
  that window's terminal (`codex_owns`: the title alone can be set by any
  program; checked in the same helper run, at decision time only). Details
  from the rollout tail (its day folder from the thread id's UUIDv7, the
  file found by `overherd-read --find`, its name kept), behind
  `readTranscripts`.
- **In view** (`Model.onScreenOf`, `Model.visibleWindows`): an agent is in
  view when a window the jump would focus is, and in Herdr, it's in the tab
  Herdr shows (`shown`; Herdr counts its whole shown tab as seen). The
  `seenWhen` setting: `visible` (default) counts the active window and any
  window on a workspace shown on its monitor, unless another window there is
  fullscreen or maximized (the fullscreen or maximized window itself counts;
  a minimized one doesn't); `focused` only the active window (from
  Quickshell's Hyprland and Wayland toplevel state: no process;
  `Model.windowRecord`). A decision is judged by what was in view when its
  event happened, not when the windows come back (a lookup can take
  seconds). Which windows are an agent's comes from `overherd-jump
  where` (read-only, the jump's own process walk: attached Herdr clients'
  windows by session, each agent pid's windows), run only when a decision
  needs it (an agent finished, or a toast is due) and never on window
  events, focus changes or a timer (Cody's call). `Windows.qml` holds all
  of it: the lookup, its kept answer (`info`), what's in view (`facts()`),
  Hyprland's events. Its answer is kept: marking a finish waits for a lookup that started after it
  (up to 10 s, then the kept answer decides); seeing an agent later uses the
  kept answer (a terminal's window keeps its address while it's open; a
  closed window leaves the kept answer, since Hyprland gives its address to
  the next window). A failed lookup decides nothing: the old answer stays,
  and it's looked up once more. One lookup is not tied to a finish (Cody,
  2026-12-04): a window opening while a Herdr agent is marked finished and
  its session had no Herdr window last time, 1.5 s later (Herdr opened by its
  own key: its client needs a moment to attach).
  Codex's window and a Herdr agent in a tab Herdr isn't showing need no
  lookup (`Model.needsWindows`). A terminal that keeps several windows in
  one process: Herdr's window is the one with Herdr's own title
  (`<hostname>: <workspace>`, `Model.herdrTitleShows`), an agent's the one
  showing its own title. No window of its own (tmux, zellij) = can't tell. A
  Claude or Grok in Herdr is joined by the session id Herdr reports
  (Herdr's integration for that agent; the README says to install it).
  Codex outside Herdr is known by its window title only (any window can
  pose as one; README).
- **Finished, not seen, toasts and seen** (`Model.step`, run by every
  merge; a jump clears the same two marks at once, `Service.seen`). Working
  -> idle is a finish, marked "finished, not seen" if not in view (Herdr
  finishes its shown tab's agent as `idle` when no client is attached, so
  this covers Herdr's agents too; one finishing idle outside the tab
  Overherd knows as shown was shown by another Herdr window, since each
  client has its own tab: not marked; Herdr's own `done` passes through). Can't tell = no mark, never guessed. A change to blocked, or to
  Herdr's own done, is a toast (`Model.toastDecision`: its kind switched on,
  not in view; still can't tell after the facts: sent, better than
  silence). One "finished" toast per agent until it's been seen (`told`: an
  agent woken by background jobs finishes again and again); one needs-you
  toast per Codex row until seen (its title can be faked by any window);
  other needs-you toasts always go out. Seen = in view (any time later,
  however the user got there), a jump (`Service.seen`), or Herdr's own done
  turning idle; it clears the mark and `told` together. What's in view
  changing (active window, workspaces, the setting) re-runs the merge, in
  memory, only while something is marked.
- **Notifications**: `overherd-jump notify` (rule 6), not transient: they
  wait in Omarchy's history for a user away from the machine (Cody). The
  helper calls `org.freedesktop.Notifications.Notify` with PyGObject the way
  `omarchy-notification-send` does (app name, urgency byte 1, `image-path`,
  `omarchy-exec-argv` as a JSON argument list), the text from
  `OVERHERD_HEAD` / `OVERHERD_BODY`. The click
  is `omarchy-shell -q io.github.cwilliams5.overherd.control jump <handle>`
  (rule 6; `Service.clickHandle` / `keyOfClick`, the salt fetched once when
  the service starts): the service's own jump, so a click counts as seen (a
  toast for an agent that's gone does nothing). After `omarchy plugin update` the shell keeps
  the old compiled QML until it restarts: `Model.VERSION` against
  manifest.json on disk gives one "restart the shell" notice per shell run
  (`Registry.firstUpdateNotice`: Registry.js outlives plugin reloads). Herdr's own pop-ups may show too while its
  window is in front (README: turn them off in Herdr). Each carries the
  `image-path` hint `<plugin>/icon.svg` (the tile): Omarchy's card shows a sender's picture only
  from the `image-path` hint, and Qt paints an SVG's `currentColor` black, so
  `build.py` writes the tile's colours out.
- **Jump**: `bin/overherd-jump` (`herdr <pane>`, `pid <pid>`, `window
  <address>`, `notify`, `salt`, read-only `where`) through Omarchy's
  `bash -lc 'exec "$@"'` pattern (`Service.helperCommand`, a Process under
  `timeout -k`), the
  socket, workspace label and title in `OVERHERD_SOCKET` / `OVERHERD_LABEL`
  / `OVERHERD_TITLE`. With no Herdr window open for that session it opens
  one with Omarchy's TUI launcher (`omarchy-launch-tui herdr`, a named
  session with `--session <name>`; not `omarchy-launch-terminal-herdr`,
  which from 4.6 focuses any Herdr window instead), without the helper's
  `OVERHERD_*` / `HERDR_*` variables or the shell's `MALLOC_CONF`.
- **Usage**: one watch-only `FileView` per Omarchy usage record, read in batches through `BoundedRead`; a
  record's bars go only when Qt's listing no longer shows it (`pruneUsage`:
  Qt rebuilds every row on any change in the folder, and a failed re-read
  keeps the last); Omarchy's
  updater runs from here only when Omarchy's Agents widget isn't on a bar
  (`Model.builtinAgentsOnBar`, the bar layout in `shell.json`;
  `refreshUsage`, off by default, `auto` once switched on in the panel; no `shell.json`, one that can't be read or one
  without a bar counts as Omarchy's default bar, which has the widget, so
  Overherd never starts a second updater on a guess), on that widget's cadence (15 min; 3 min only near
  an account switch with several accounts, `Model.nearAccountSwitch`; the
  first run 20 s after start, so a burst of plugin reloads starts one),
  `--limits-only` (the bars show only limits), for `usageAgents` when set. It reads stored sign-ins
  and calls each provider, as the widget does.
- **The widget** (`BarWidget.qml`, root `Panel` like Omarchy's own Agents
  widget): `BarIconButton` with `OverherdMark` as its `iconComponent` (the
  sweep and lit sheep turn urgent with the count) and the count as its
  label; `KeyboardPanel` with two views: agents (sections from
  `ScriptModel`s) and settings (the gear, or `g`; Esc or the back arrow
  returns; arrows move through the settings, Enter toggles). The keyboard
  cursor follows an agent (`cursorKey`), not a row position.

## Platform facts this depends on (re-check after updates)

Found during the review on Omarchy 4.5.0-3, Hyprland 0.56.2 (Lua config),
Quickshell 0.3.2, Qt 6.12.0, Herdr 0.9.5 (socket protocol 22), Claude Code
2.1.334, Codex 0.173, Grok 1.0.98.

- **Herdr socket API:** `events.subscribe` keeps a connection open and pushes
  events (`pane.agent_status_changed`, `pane.*`, `tab.*`, `workspace.*`);
  on `events_lost` resubscribe and reconcile from a snapshot. Effective
  agent status: `idle`, `working`, `blocked`, `done` (finished while not
  viewed), `unknown`. `herdr session list --json` gives each session's
  socket path (XDG settings can move it; don't hard-code). `agent.focus`
  marks a `done` agent as seen, even with no client attached.
- **Herdr's own notifications and sounds are client-side:** with no client
  attached the server drops them (`src/server/headless.rs`
  `send_to_foreground_client`). `delivery = "system"` is a plain
  `notify-send` with no click action on Linux. Herdr plugin event hooks, by
  contrast, run on the server with no client.
- **Herdr's jump key exists but is unbound:** `focus_agent =
  "prefix+alt+1..9"` with `agent_panel_sort = "priority"` jumps to the most
  urgent agent (client open only).
- **Herdr's client window:** a terminal window, its class set by whatever
  launched it (Omarchy's TUI launcher, or a terminal's `--class`). Find it
  through the process tree (a `herdr` client process's ancestor window), not
  by class or title (the default title is `<hostname>: <workspace>`, and
  users change it); a single-instance terminal can own several windows with
  one pid. Verified (spike A3): `agent focus`
  works with no client attached, marks a `done` agent seen, and a client
  attaching afterwards lands on that agent; `done` arises with no client.
  Verified live (A3b): focusing the window's address
  (`hl.dsp.focus({ window = "address:..." })`, falling back to
  `focuswindow`) switches workspace and focuses it, across Herdr spaces and
  sessions too. `omarchy-launch-tui` blocks until the terminal exits: launch
  it detached.
- **Claude Code's session files:** `~/.claude/sessions/<pid>.json` (under
  `CLAUDE_CONFIG_DIR` when set), one per live process, rewritten when its
  state changes. Keys include `pid`, `procStart`, `sessionId`, `cwd`,
  `name`, `kind`, `status` (`busy`, `waiting`, `idle`, also `shell`) and
  `waitingFor`. Undocumented. `procStart` is field 22 of `/proc/<pid>/stat`.
  A transcript is
  `<claude>/projects/<cwd, every non-alphanumeric character as "-">/<sessionId>.jsonl`;
  the pending request is the last `assistant` record's `tool_use` (Bash
  `command`, AskUserQuestion `questions[].question`) with no `tool_result`
  after it. Seen live (spike A2,
  `spikes/a2-claude-sessions/RESULTS.md`): `busy` mid-turn, `waiting` with
  `waitingFor: "permission prompt"` or `"input needed"` (AskUserQuestion),
  `idle` otherwise; rewritten only on change; deleted on exit. `waitingFor`
  is a category, not the question (that's only in the transcript's last
  `tool_use`). Stale files: check the pid and `procStart`. No done-vs-idle
  distinction (Herdr has that). Auto permission mode is now Claude's
  default, so permission waits come only for what its classifier holds
  back.
- **Terminal titles:** Claude shows `✳` both when idle and when waiting on
  you, so titles can't tell "blocked". Codex and Grok put "Action Required"
  in the title when blocked (Herdr's detection manifests).
- **Omarchy usage records:** `$XDG_STATE_HOME/omarchy/agents/usage/<agent>.json`,
  `schemaVersion: 1`, limits as `{label, percent, resetsAt}` with varying
  labels (Claude: `Weekly (7-day)` + `Fable Weekly`, no 5-hour window at
  the time of A4); stale limits flagged. The built-in
  widget runs `omarchy-agent-usage-update` every 900 s (180 s with
  `--limits-only` near a limit) from its own Main.qml; nothing refreshes
  them if it isn't on the bar.
- **`omarchy-notification-send`** (not used: it hands the text to `busctl`
  as arguments): calls `org.freedesktop.Notifications.Notify` with app name,
  replaces 0, icon "", headline, body, no actions, hints (`urgency` byte, 0
  low / 1 normal; `image-path`; `omarchy-exec-argv`, a JSON list Omarchy
  runs on a click, no shell; `omarchy-actions` for buttons), timeout -1.
  Verified live: the click runs the program.
- **Qt's `FolderListModel` (Qt 6.12, measured 2026-12-05):** lists no FIFO,
  socket or device (no `QDir::System`); a link to a device shows size 0; a
  link to a regular file shows that file's size. It lists the folder again
  on a create, rename or delete in it, rebuilding every row (another
  program's file saved there makes a listed file vanish and come back), but
  never on a write in place: its `fileSize` stays stale until something else
  changes. It can't address a folder with "%2F" in its name (decoded to
  "/", whatever the URL's encoding). Used only to list names, never to vouch
  for a file before a read (rule 8).
- **A Quickshell `Process` whose program can't start** (measured 2026-12-16,
  Quickshell 0.3.2): `running` goes back to false with no `started` and no
  `exited`. A run that starts sends `running` true, `started`, `exited`, then
  `running` false (`src/Run.qml` tells them apart by `started`).
- **A watch-only `FileView`** (`preload: false`, `watchChanges: true`)
  fires `fileChanged` within a millisecond on a create (of a missing
  file), an in-place write, an atomic replace and a delete (measured
  2026-12-08). **`SplitParser { splitMarker: "" }`** hands a Socket's data
  over raw, chunk by chunk as read (up to ~220 KB). **`Qt.resolvedUrl`** with
  a path out of the config folder gives `qrc:/qs-blackhole`: inside the
  plugin (`Service.qml` → `../bin/...`) it resolves, so the service hands
  `bin/overherd-read`'s path to the components (`readHelper`); a test
  harness in its own config folder passes it in the environment.
- **Herdr's socket, verified (spike A1, `spikes/a1-socket/RESULTS.md`):**
  a QML `Socket` + `SplitParser` talks to it directly, no helper process.
  One request per connection (Herdr closes after the reply); one
  subscription per connection (a second request closes it, no reply);
  `pane.agent_status_changed` needs a `pane_id` and status changes emit
  nothing global, so the agent panes get their own subscription, rebuilt
  when `pane.agent_detected` / `pane.created` / `pane.closed` say the set
  changed. Pushed lifecycle event names use underscores (`tab_created`,
  `pane_agent_detected`); status events keep the dot. The status event and
  every API response lack the `report-agent --message` text. A failed
  connect fires `error` without a `connected` change. Quickshell logs every
  socket error as a warning (a Herdr close after a reply too), hence the
  CLI for snapshots. `workspace.updated` rolls up agent states, so it isn't
  a snapshot cue. Herdr's CLI takes ids before options (`pane
  report-metadata <pane> --source ...`); `--opt=value` isn't accepted.
- **Claude transcripts' replies** carry `message.model`
  (`claude-opus-5-5`), `effort` and `message.usage` (tokens), but not the
  context window: only Claude's status line gets the exact percentage
  (Earmark's source).
- **Qt 6.12:** bare `Color.x` in plugin QML can resolve to Qt's new `Color`
  type (black text, blank UI). Use `import qs.Commons as Commons` and
  `Commons.Color`.
- **Quickshell traps designed around:** never set a `Socket`'s `connected =
  false` inside its `error` handler (segfaults the shell; `Qt.callLater`);
  a widget exists once per bar (shared work lives in the service);
  `ScriptModel` for lists, never a JS array model; no native text inputs; a
  file change in any plugin reloads every service (teardown idempotent and
  cheap).
- **Grok 1.0.100 (live, 2026-12-03):** `$GROK_HOME/active_sessions.json`
  lists running sessions (`session_id`, `pid`, `pid_start` = /proc stat
  field 22, `cwd`), an entry removed on exit;
  `sessions/<cwd URL-encoded>/<id>/events.jsonl` streams `turn_started` /
  `phase_changed` (working), `permission_requested` with no
  `permission_resolved` after it (blocked), `turn_ended` (idle). Title:
  `summary.json` `generated_title`; model and effort: `summary.json` +
  `prompt_context.json` (`system_prompt_label`); exact context:
  `signals.json` (`contextTokensUsed / contextWindowTokens`); the pending
  command: the last `tool_call` in `updates.jsonl` (`rawInput.command`). Its
  terminal title ends `- grok`. **Codex 0.173 (live):** its app-server
  daemon outlives the TUI and keeps every thread's flock
  (`thread-writer-locks/`), so no file tells an open session; the rollout
  (`sessions/YYYY/MM/DD/rollout-<ts>-<thread>.jsonl`) has `task_started` /
  `task_complete` / `turn_aborted` but no approval waits. The terminal title
  has every state: `<folder>` (fresh), `<braille spinner> <thread name> |
  <folder>` (working), `[ . ] Action Required | <thread name> | <folder>`
  (blocked), `<thread name> | <folder>` (idle); thread names are in
  `session_index.jsonl`. Herdr's own Codex/Grok hooks
  act only with `HERDR_ENV=1` (a Codex or Grok outside Herdr is unseen by
  Herdr).
- **Herdr's focus events (0.9.5 source, `app/api.rs`
  `emit_focus_api_events`):** every focus change sends `workspace.focused`,
  `tab.focused` (with `tab_id`, the shown tab) and `pane.focused`; pushed as
  `tab_focused`. Ids match the snapshot's `focused_tab_id` (tested). There's
  no event for a client attaching. Herdr's default window title is
  `{hostname}: {workspace}` (`ui.window_title`).
- **Quickshell 0.3.2's Hyprland types:** a toplevel's `workspace`; a
  workspace's `active` (shown on its monitor) and `hasFullscreen`;
  `Hyprland.rawEvent` (`name`, `data`) for every IPC event. All kept by
  Quickshell from Hyprland's event socket: reading them runs nothing.
- **Claude's `shell` status:** the turn is over but a background shell task
  still runs (Claude 2.1.327). Overherd maps it to idle, so such a session
  counts as finished.
- **Omarchy 4.6.1 (read from its source 2026-12-10, not yet run on it):**
  `omarchy-launch-terminal-herdr` is launch-or-focus on the app id
  `org.omarchy.herdr`, which `omarchy-launch-tui herdr` also gives (so the
  jump uses launch-tui); `BarIconButton` widens itself for its label
  (`labelExtent`; Overherd doubles the slot only without it);
  `PanelKeyCatcher.activateRequested(int modifiers)`; a fullscreen window
  sends notifications to history (`Delivery.js` `quietReason`), an
  `omarchy-sticky` hint exists; the usage updater no longer switches
  accounts (`omarchy-agent-account-state alert`); the shell starts with
  `MALLOC_CONF`; Herdr 0.9.5 is a base package and Omarchy's agent installer
  runs `omarchy-agent-integrate-herdr` (Herdr's integration) for each agent
  it installs; a new shell `cd` renames auto-named Herdr tabs (a
  `tab_renamed` snapshot each). Unchanged: usage records, the Agents
  widget's id and cadence, notification hints, plugin manifest and IPC.
  Hyprland 0.57.2, Qt 6.12.1.
- **Upstream to watch:** Omarchy draft PR #20757 (2026-11-29) adds a built-in
  "Active Agents" panel fed by hooks it merges into agents' settings on
  update. If it lands in a good form, Overherd should be able to step aside.

## Working on it

- **Tests:** `tests/run` (about 3-6 minutes, longer on a loaded machine). `node tests/mutate.js` runs the mutation set (`tests/mutations.json`; a mutant's suites run fastest first and stop at its first kill; `--all` every suite per mutant; each suite under `timeout`, which kills its whole process group). The widget suite sets what's in view through `Service.screenOverride` (offscreen there's no Hyprland), and turns the settings file's watch off with `Service.watchSettings` (the watch also sees a save, so it would hide a save that's never read back). Node: `tests/model.test.js`,
  `tests/settings.test.js`. Offscreen, each against throwaway Herdr servers,
  scratch HOMEs and stand-in commands (never the desktop or the user's
  Herdr): `tests/jump.test.sh` (with `notify` against `tests/notify-server.py` on a private bus), `tests/read.test.sh`, `tests/write.test.sh`, `tests/runs.test.sh`, `tests/static.test.sh`, `tests/herdr-session.test.sh`,
  `tests/claude-sessions.test.sh`, `tests/widget.test.sh` (the real service
  and widget together). A failing suite keeps its scratch folder and prints
  `kept: <path>`; delete that exact path when done.
- **The QML tests are sealed off the user's session** (`tests/sealed.sh`
  and `tests/nested-bus.conf`, copied from the `omarchy-plugin` skill's
  `rig/`): every Quickshell and Herdr server a test starts runs on a
  private D-Bus that can start nothing, with a scratch HOME and XDG
  folders, its own `XDG_RUNTIME_DIR` (the widget suite and `tests/measure.sh`:
  the click salt is made there; before 2026-12-12 a test made the real one),
  no `WAYLAND_DISPLAY` / `DISPLAY` and no `QT_QPA_PLATFORMTHEME`
  (the GTK theme would reach the real compositor or Xwayland). Each suite
  ends by checking its own seals (`sealed_problems` on the real PIDs). Start
  background programs as a plain command (`"${ENVV[@]}" qs ... &`), never
  through a shell function: `$!` would be the subshell around it, and the
  seal and idle-CPU checks would measure the wrong process. `qs ipc` calls
  need `--any-display`. Anything new Overherd runs needs a stand-in first
  on PATH in the widget test.
- **Traps the tests already hit:** the widget suite's `eventually N`
  counts N*10 tries, not N seconds (each try's IPC call comes on top): on a
  busy machine it outlasts the 10 s decision limit, so a deadline is proved
  by counting what ran (lookups in the `timeout` log), never by `eventually`
  (m13 survived the 2026-12-12 run that way); a test run inside Herdr inherits
  `HERDR_SOCKET_PATH` (unset every `HERDR_*` for anything a test starts);
  `$(...)` around a background process waits on its output; the Write tool
  can turn `\u2028`-style escapes in a regex into real characters (keep
  such regexes ASCII-escaped); a FileView save lands after the call that
  made it returns (wait for the file, don't read it at once); `escape` is a
  JavaScript global, not a usable QML method name.
- **Logs:** `journalctl --user -t omarchy-shell`.
- **Live:** installed from GitHub on the maintainer's machine (a plain clone
  in `~/.config/omarchy/plugins/io.github.cwilliams5.overherd`, listed in his
  dotfiles' plugins.yaml). Deploy: push, `omarchy plugin update
  io.github.cwilliams5.overherd`, then `omarchy restart shell` (QML stays
  cached until then). Live state: `omarchy-shell
  io.github.cwilliams5.overherd.control state`.

## Credits

Everything Overherd builds on or borrows from. Add each one when it lands,
not at release. The README's "Built on" section is made from this list.

- Herdr: the socket API and event stream Overherd reads (herdrdev/herdr,
  Apache-2.0).
- Omarchy's built-in Agents widget: the usage records and their updater.
- Transom (cwilliams5/omarchy-transom, the same author, MIT): the settings
  writer, `bin/overherd-write` and `src/CappedWrite.qml` (its write-swap and
  CappedWrite, with their tests), and the NUL-as-\001 rule of its reader.
- The README's media show Omarchy's own shell, theme (Tokyo Night) and
  wallpaper, with made-up agents (https://omarchy.org, MIT).
- Herd (cgranier/omarchy-herd, MIT): the closest existing plugin; ideas
  only (strict id checks, a NEEDS YOU section, one notification sender
  across monitors). Decided 2026-12-02: no code taken.
- Ideas, no code: njpatel/omaherdr (an event-driven Herdr helper,
  Apache-2.0); Majkelll/omarchy-herdr (finding Herdr's window through the
  process tree); drewdunne/omarchy-herdr-dot (an agent counts as seen after
  a second in view); stappmus/Udder (notify only when Herdr isn't showing
  it); TammyX44/Signpost (the alert recipe); Edward-Kulyk/omarchy-claude-sessions
  PR #1 (watching Claude's session files without polling);
  iammhador/omarchy-claude-pulse and cybercivizen/omarchy-clawdius (reading
  Claude's session registry); brianblakely/omarchy-everything (the jump
  chain); 5d0tal1gat0r/omarchy-agent-watcher (its waiting/done/seen model).

## Distribution

The Omarchy plugin marketplace: it's a shell plugin (a bar widget with a
panel and a service), which is what the marketplace ships. No Hyprland
config to install, so no `install.sh`.

## Releasing

1. CLAUDE.md current (status, rules, platform facts, Credits).
2. The `go-public` skill: README and media, independent reviews, the privacy
   scan last, then publish and distribute.

## Voice and conventions

Plain, practical, Windows terms where they help, no hype, no emoji. Call
things by Herdr's names (workspace, tab, pane, agent) and Claude's
(session). "Overherd" in sentences; the lowercase wordmark only as a logo.
