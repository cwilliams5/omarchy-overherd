# Overherd: what's left

What's still open, the decisions not to reopen, and the review findings
already weighed and accepted. Everything built is described in `CLAUDE.md`
("How it works"); how it got there is in the git history (each strict
review round's commit lists what it found and fixed: `git log --grep
'Strict review'`; finding ids like `U2` in code comments are from those
commits). The review reports themselves are kept outside the repo.

## Status (2026-12-05)

Built and in daily use on the maintainer's bar since 2026-12-02, in place of
Omarchy's Agents widget. Live tests with Cody passed: the jump (Herdr open,
closed, across workspaces and sessions), toasts and their clicks, Grok,
Codex and Claude outside Herdr. Strict review done in five rounds; the
fifth found no critical or high. Then the release review (below): its 26
new and retargeted mutants all killed; the set is 129 (the other 103 were
last run in full before it; `node tests/mutate.js`). Cody, after using the current build
(2026-12-05): "excellent". Next: the `go-public` skill.

## Open

- [ ] **Release** with the `go-public` skill:
  - version (manifest.json and `Model.VERSION` move together)
  - README from the skeleton: the sections still in HTML comments (What you
    get, Install, Settings, Resources, Privacy, Built on), "Why another?"
    kept factual; screenshots and GIFs
  - CLAUDE.md current (status, rules, platform facts, Credits)
  - independent reviews, the privacy scan last, public repo, marketplace

## Release review (go-public stage 3, 2026-12-05)

A fresh correctness reviewer on 3f7c12a..HEAD (round 5's fixes, the
Windows.qml refactor): no critical, high or medium; the refactor changed no
behaviour. A "predict the marketplace reviewer" agent read HANCORE-linux's
comments on ~300 submissions; precedents checked by hand. Cody's calls: all
of the below.

- [x] W1 (low) A jump during a pending decision still toasts: `seen()`
  leaves `pending` (reproduced in node). Fixed: `Model.jumpSeen` drops it
  too. Node test (fails on the old code).
- [x] W2 (low) A failed snapshot leaves `statusDuringSnap` for the next one
  (a state flips back). Fixed: cleared when a snapshot starts. Herdr suite:
  a held snapshot that fails, a change during it, one after it; no flip back
  (fails 2/2 without the fix).
- [x] M1 (Medium, Locus #16774) `launchCommand`: a command from the synced
  settings file, run on a click. Removed (an old key is kept, unused);
  the helper's custom-launch code too. Settings and widget tests.
- [x] M2 (#15342) Prototype keys: a Herdr session named `constructor` throws
  in `onScreenOf`; `__proto__` in the settings file's unknown keys; a usage
  file `__proto__.json`. Fixed: `Model.own`, `Model.usageFileId`,
  `Settings.put`. Node tests.
- [x] M3 (#16728) `usageAgents` values starting with `-` reach the updater's
  argv. Must start with a letter or digit. Settings test.
- [x] M4 (#16850) `timeout -k` on every helper (one ignoring SIGTERM kept
  `snapProc.running` for good). Not testable offscreen without a
  SIGTERM-ignoring stand-in; no mutant.
- [x] M5 (#16770) `spikes/a3b-live/live.sh` falls back to `/tmp`. The spike
  scripts went; their RESULTS.md stay (the scripts are in git history).
- [x] M6 (Medium, #16792) Agent text in argv: toasts (title, request) and the
  jump (title, workspace). Toasts go through `overherd-jump notify` (D-Bus
  via PyGObject, Omarchy's own hints), text in the environment (readable
  only by the user); the jump takes title and label from its environment.
  Jump suite: `notify` against a stand-in notification server on a private
  bus (hints as Omarchy's); widget suite: every helper run's arguments are
  only subcommands and ids.
- [x] M7 (Medium, #16930, #16929) Whole files read into the shell before a
  size or type check. A file is read only when a folder model lists it (a
  regular file: no FIFO, no folder) with 1 byte to a cap (measured: Qt's
  model skips FIFOs, sees an in-place append and an atomic replace; a link
  to a device shows size 0). Codex's growing index and models cache: capped
  helper reads. Herdr's snapshot and session list: a 16 MB cap, failing
  closed (#16116). Built as `src/FileGate.qml`: Qt lists no FIFO, but never
  re-lists on a write in place, so the gate watches each listed file and
  lists again on a write; readers read on its `settledFiles`; answers settle
  for 250 ms (Qt rebuilds the rows when any file in the folder changes); a
  new name's size counts only from a second listing (a file listed while
  being written; a race the tests can't force); `expect()` after our own
  save. Qt can't list a folder named with "%2F": Grok's session files go
  through a capped `head`. `tests/filegate.test.sh` (FIFO, link to a
  device, over the cap, created empty then written, grown in place, other
  files saved in the folder) and widget checks (a 70 KB settings file, a
  FIFO named like it).
- [x] M8 (#16870) A Codex row is known by its window title alone: before a
  Codex toast or a jump to it, the helper checks a `codex` process runs in
  that window's terminal (decision time only, Cody), in the same helper
  run. Jump suite (a copy of sleep named codex under a stand-in terminal).
- Kept, explained in the submission: the usage updater on `auto` (the cited
  precedents were about sending data to AI providers); Herdr's socket lines
  uncapped (Herdr's own local API, rule 8).
- Accepted: a window closed during a lookup can come back into the kept
  answer until the next one; Herdr's shown tab isn't frozen with a decision's
  view; `jump pid` doesn't recheck the process start time (a reused pid in
  the seconds after an exit).

## Release review, round 2 (2026-12-06/08): the reviewer's newest rules

Transom's session found the reviewer arguing against FileGate's shape; a
fresh "predict the reviewer" agent over their comments to 2026-12-07
confirmed it and found more (precedents checked by hand). Cody's calls
(2026-12-08): all of the below.

- [x] X1 (Medium, #16912, #16472, #15104) FileGate checks a listing, then
  reads the file unbounded. Replace with bounded helper reads
  (`bin/overherd-read`: a regular-file check, a non-blocking capped read,
  per-file and total caps, the bytes read are what's parsed), one run at a
  time per source, batched (Claude's session files, usage records), a
  failed read keeping the last good result. The settings save becomes
  asynchronous: read, apply the queued changes, write once, read back.
  FileGate goes. Also the manifest and `where`'s output (#17159 totals).
  Built: `bin/overherd-read` (codes 0/3/4/5/6/7, `--tail`), `BoundedRead.qml`,
  `TailRead.qml`; tests/read.test.sh, tests/static.test.sh (no FileView
  loads a file), widget checks (a 70 KB settings file, a FIFO as it).
- [x] X2 (Medium, #15528, #17307) A "needs you" toast shows the request
  (the command an agent wants to run) by default, kept in Omarchy's
  history. Toasts say the kind of wait; a setting, "Show what agents ask in
  notifications" (off), brings the text back. The panel keeps showing it.
  Built (`notifyRequests`); node and widget checks.
- [x] X3 (Medium, #16241) The deadline inside the Herdr pipelines: move
  `timeout` outside (`timeout ... bash -c 'cmd | head -c'`), Grok's read
  loop under one deadline, helper output used only on success.
- [x] X4 (Medium, #16425) Herdr's socket lines reach SplitParser uncapped:
  cap the line length (over it: drop the connection, back off).
- [x] X5 (Medium, #17219, #16241) The detached jump and notify runs have no
  deadline or limit: a Process each under `timeout -k`, one at a time
  (jumps coalesce to the latest, toasts queue with a cap).
- [x] X6 (lows) Settings read back after a save (#15104); an agent marked
  seen only after its jump succeeds (#17056); a failed read keeps the last
  good state, not "gone" (#16243). Not done (Cody, 2026-12-08): a short id
  in the toast click instead of the agent key. It lived only in memory, so a
  toast in Omarchy's history stopped jumping after any reload; the key is
  ids only (a Herdr session name at most).
- [x] X7 `marketplace.md` (omarchy-plugin skill) gets the new patterns
  (dotfiles 31af7a5); go-public's publish step turns on GitHub private
  vulnerability reporting (#17312): do it when Overherd goes public.
- [ ] X8 Re-measure the cost (the rig and live): Claude's session files are
  now read by a short process per change (a few per agent turn). Update
  README Resources.
- [ ] X9 Re-shoot the toast (and the GIF's toast frame): the default toast
  no longer shows the request.

## Decisions (don't reopen)

- **Build our own** rather than adopt or fork (the agent-status review of
  67 plugins, 2026-12-02). Ideas borrowed and credited; no code taken (Herd
  included).
- **One widget for agents and usage.** The bar icon is the product:
  removing it turns Overherd off, notifications included. Usage bars are
  compact (limits only); full detail stays in Omarchy's Agents panel.
- **Sources:** Herdr's socket events (read-only), Claude's session files,
  Grok's registry and event logs, Codex by window title. No hooks, no
  agent settings edits, no Herdr writes, no credentials, no listeners
  (CLAUDE.md rules 1-9). Overherd never needs Earmark.
- **Ids** `io.github.cwilliams5.overherd`, IPC
  `io.github.cwilliams5.overherd.control`, settings
  `~/.config/omarchy/overherd.json`, log prefix `overherd:`. MIT, copyright
  Cody Williams. Ships on the Omarchy plugin marketplace.
- **Keys:** Overherd offers commands; users bind them (README shows the
  `bindings.lua` line). It never writes keybindings.
- **Lean (Cody, 2026-12-04):** no quiet-in-Herdr toggle (README: turn off
  Herdr's pop-ups); no "inside Herdr by process" (README: install Herdr's
  Claude integration); no Codex ownership check. The window lookup
  (`overherd-jump where`) runs only when a decision needs it, never on
  window events, focus changes or a timer, with one exception Cody
  approved: a window opening while a Herdr agent is marked finished and its
  session had no Herdr window in the kept answer.
- **Seen = in view:** a *visible* window counts, not only the focused one
  (Herdr tiled beside an editor or on a second monitor); `seenWhen`
  Visible (default) or Focused. No idle or away detection and no lookup when
  an unknown window comes into view ("an audience of one": add only if
  users ask).
- **Toasts:** one "finished" toast per agent until it's seen (an agent woken
  by background jobs finishes again and again); needs-you toasts always go
  out, except one per Codex row until seen (any window can pose as Codex).
  Not transient: they wait in Omarchy's history for a user away from the
  machine; a stale click only focuses something.
- **Background cost:** transcripts are read for row details only while a
  panel is open (on opening, then per state change), never on a timer;
  never add file-reading timers. "Read agent transcripts" is the one off
  switch for every transcript read.
- **Names:** "Use Herdr names" off by default; a Claude outside Herdr always
  keeps its own title (its folder says little).
- **The bar slot** widens from one to two icon widths while a count shows
  (Cody, 2026-12-05: Omarchy's power widget does the same).
- **What ships:** `branding/alternatives/` and `spikes/` stay in the repo,
  as in Kumiko and Locus; the spike scripts run only by hand.

## Accepted findings (weighed, not fixed)

Rare or by design; a review that finds one again needs a new reason.

- An agent in a background tab of a visible terminal window counts as in
  view (telling tabs apart needs window titles, unreliable). README limit.
- An editor's built-in terminal decides "in view" while the editor is in
  front. README limit.
- Windows tabbed in a Hyprland group count as visible (knowing needs a
  Hyprland query per decision).
- A locked screen counts as in view (no away detection).
- The finished marks and "waiting since" live in the service: a plugin
  reload or shell restart forgets them (a restart is a "seen"). A
  life-socket reconnect forgets the session's marks too (needs
  `events_lost` or a crash; the next finish marks it again), and a
  disconnect forgets transitions from the gap.
- A Herdr client detached inside a terminal that stays open counts as
  Herdr's window until the next decision's lookup.
- The window-open lookup looks only at marked agents, not told-only ones (a
  told-only Herdr agent with Herdr closed would make every window opened
  meanwhile run a lookup).
- A jump that lands nowhere still counts as seen.
- A toast from before a Herdr restart can name a new agent with the same
  pane id.
- Without Herdr's Claude integration every Herdr Claude shows twice.
  README.
- Omarchy's Agents widget on another plugin's bar (Transom) isn't seen, so
  two usage updaters run. README: `refreshUsage: never`. Overherd's updater
  doesn't carry the built-in's per-provider off switches (README:
  `usageAgents`).
- A failed settings write with an empty re-read, or a deleted settings file,
  falls back to the defaults (deleting it is a reset).
- `overherd-jump where` briefly misreads `herdr --session x <command>` as a
  client, and a session named `server`.
- A stale socket left by a crashed Herdr server is retried at the backoff
  cap (a journal line a minute).
- Codex's rollout day folder: unconfirmed whether Codex uses local time or
  UTC.
- An agent Earmark suspends has no live process, so Herdr (and Overherd)
  stop listing it (unverified live).
- Not testable offscreen (no windows there, or racy): the Codex title-watch
  gate, the editor-in-place save guard, `shell.json` read from HOME,
  status-socket recovery timings, backoff against a flapping server, middle
  click, the cursor reset; five low mutants (m3, m25, m27, m29, m40).

## Measured cost (the README quotes these)

- **Rig** (`tests/measure.sh`, sealed, 16 Herdr agents + 2 Claude sessions
  outside Herdr, exact counts by wrappers; 2026-12-04, after round 3):
  idle, panel closed 5 min: 1 process (Omarchy's usage updater, its first
  run 20 s after start), 0.00 s CPU; panel open: 0 processes; 24 real status
  changes in 2 min: 1 window lookup (the one finish in Herdr's shown tab;
  background tabs need none), 0 snapshots, 7 toasts, 0.06-0.08 s CPU.
- **Live** (the maintainer's shell, a read-only 50 Hz /proc sample of its
  children, so processes under ~20 ms can be missed), 2026-12-05 on the
  1.0.0 build (8f72bd3 + version), 10 min, 9 agents, normal work: 3
  Overherd processes (1 window lookup, 1 Herdr snapshot, 1 usage update
  `--limits-only`) against 455 from the other plugins on that bar; the
  whole shell 1.58 % CPU (every plugin). Sampler:
  `tests/live-sample.py <shell pid> 600` (read-only).

## Testing

Spikes and tests use throwaway Herdr sessions and scratch Claude sessions in
scratch folders, never the user's live sessions. Never close or focus the
user's real tabs from a test. Offscreen tests are sealed (CLAUDE.md,
Working on it); no GUI windows on unseen workspaces.
