# Overherd: what's left

What's still open, the decisions not to reopen, and the review findings
already weighed and accepted. Everything built is described in `CLAUDE.md`
("How it works"); how it got there is in the git history (each strict
review round's commit lists what it found and fixed: `git log --grep
'Strict review'`; finding ids like `U2` in code comments are from those
commits). The review reports themselves are kept outside the repo.

## Status (2026-12-16)

Built and in daily use on the maintainer's bar since 2026-12-02, in place of
Omarchy's Agents widget. Live tests with Cody passed: the jump (Herdr open,
closed, across workspaces and sessions), toasts and their clicks, Grok,
Codex and Claude outside Herdr; on Omarchy 4.6.1 (2026-12-12) the settings
view, the bar count, a toast click (an opaque handle), the jump with Herdr
closed and toasts under fullscreen. Strict review done in five rounds; the
fifth found no critical or high. Then four release-review rounds against
the marketplace reviewer (below). Mutation set 153, all killed on 4.6.1
(the full run killed 148; m13 survived on a check that `eventually` timed,
now counted). README and release notes approved by Cody (2026-12-12).
Public; 1.0.1 listed and verified on the marketplace (2026-12-15, #18161).
1.0.2, 1.0.3 and 1.0.4 released for its [Verify] (#18670); 1.0.5 answers
the third Medium there (1.0.4 covered the second, Tracery's Medium on the same day and a sweep of the reviewer's newer rules). Mutation set 220.

## Open

- Listed on the Omarchy plugin marketplace: #18161 closed 2026-12-15,
  "Published and verified" at 1.0.1 (7415ad7, after the review's one Medium
  was fixed). Any push shows "Update unverified" on the listing until the
  next "[Verify]" request (ship-update skill): batch changes, and keep docs-
  only commits local until then.
- [Verify] #18670 open (2026-12-15): a Medium on 1.0.2 (answered by
  1.0.3), one on 1.0.3 (answered by 1.0.4), one on 1.0.4 (answered by
  1.0.5). Reply within 7 days of a
  new comment, or the request closes; watch the repo's Security tab too.
  Once `approved-and-verified`: the status here and in CLAUDE.md, committed
  locally and held for the next release.

## Release review (go-public stage 3, 2026-12-05 to 12-08)

Two rounds against the marketplace's reviewer (HANCORE-linux): a fresh
correctness reviewer, and "predict the reviewer" agents over their comments,
precedents checked by hand. Cody's calls: fix all. Each commit lists every
finding with its precedent.

- Round 1, a5e45c3 (W1-W2, M1-M8): no agent text in argv (toasts over
  D-Bus by `overherd-jump notify`), `launchCommand` removed, prototype keys
  (`Model.own`), `usageAgents` never like an option, `timeout -k` on every
  helper, a Codex toast or jump only if a `codex` process runs in that
  window, Herdr's output capped. Its file gate (`src/FileGate.qml`, a
  folder listing before each read) went in round 2.
- Round 2, 36e038c (X1-X7): every file through `bin/overherd-read`
  (`BoundedRead.qml`, `TailRead.qml`; the settings save reads, applies,
  writes once, reads back), "needs you" toasts generic by default
  (`notifyRequests`, off), deadlines around whole pipelines, Herdr's socket
  lines capped at 1 MB, jumps and toasts as bounded Processes, seen only
  after a jump lands. `marketplace.md` in the omarchy-plugin skill has the
  patterns (dotfiles 31af7a5).

- Round 3, 2026-12-10, before tagging 1.0.0: the reviewer's comments
  from 12-07 to 12-10 (one new rule that applies, #17591) and Omarchy
  4.6.1's source (4.6 shipped 12-05; the reviewer tests on it). A toast's
  click carries an opaque handle, a salted hash of the agent key (Cody's
  call; the salt from `overherd-jump salt`, private, in the runtime
  folder). 4.6: the jump opens Herdr with `omarchy-launch-tui` (4.6's
  `omarchy-launch-terminal-herdr` focuses any Herdr window, another
  session's too), the bar slot doubles only where the button doesn't widen
  itself, the launch drops `MALLOC_CONF`; README notes (fullscreen holds
  notifications back, account switching only offered, Herdr's integration
  added by Omarchy's agent installer). Not run on 4.6 yet.

- Round 4, 2026-12-12, on Omarchy 4.6.1 (Cody updated; all suites run on
  it): the reviewer's comments 12-10..12-13. A settings save that would be
  over the read cap written out is refused, the file kept (#17761); the
  helper's commands read as output arrives, 4 MB at most (#17984, #17822);
  a Herdr session list that isn't a list changes nothing (#17762); no
  shell.json, or one that can't tell, counts as Omarchy's default bar (the
  Agents widget on it: no second updater on a guess); the README no longer
  says "sends nothing anywhere" (the updater, #18103) and the Usage bars
  setting says what runs. On 4.6 the bar-width check follows 4.6's button.
  Not changed, explained: folder listings (#15734, #18001 are periodic
  scans of folders that grow; Overherd's list on change, an entry per live
  session), `/proc/<pid>/stat` loaded by a FileView (a kernel line).

- Marketplace review of 1.0.0 (#18161, 2026-12-13), a Medium: with
  Omarchy's Agents widget off the bar, Overherd ran Omarchy's usage updater
  (authenticated calls to every provider) by default, including providers
  switched off in that widget. 1.0.1 (Cody's go): Refresh usage is opt-in
  (`refreshUsage` "never" by default, a switch in the panel), and the
  updater skips the widget's switched-off providers (`--except`, from its
  bar or plugin entry in shell.json, ids checked). This reverses the
  earlier "kept, explained" call on `auto`.

- 1.0.2 (2026-12-15), before its [Verify]: the reviewer's rules since
  12-13 (a sweep, precedents opened by hand; Cody's call: fix all first).
  File names off every command line (#18045 on an already listed plugin):
  `bin/overherd-read` is a Python reader taking them in its environment,
  checking before opening (a FIFO is never opened) and the opened
  descriptor, NULs counted as `\001` (the old bash reader let a file with
  NULs past the cap as "whole", handed over by Tracery's session), a
  SHA-256 per read. The settings save is an atomic exchange
  (`bin/overherd-write`, Transom 0.3.1's write-swap): never a
  check-then-replace (#18192, #18251, #18281, #18462). Codex's rollout by a
  bounded `--find` (#18178), not a listing of the day folder. Found while
  testing: a Qt rebuild of the sessions folder dropped each session for a
  moment (marks, title and details lost: a second "finished" toast), and
  a file caught mid-rewrite read as "none"; both keep the last good state
  now. Reproduced before each fix.

- 1.0.3 (2026-12-16), the [Verify] of 1.0.2 (#18670), a Medium: the save
  was bound to the read's bytes only, so a link re-pointed between the
  read and the write to an identical file had that file overwritten. The
  read now carries the identity of the file it read, and the writer checks
  it before and after the exchange. Transom 0.3.1 has the same write-swap
  (handoff: `~/Work/!scratch/testfixes/4.6 fixes/transom.md`).

- 1.0.4 (2026-12-16), the reviewer's next Medium on #18670 (on 1.0.3):
  the writer refused a re-pointed link with the same exit as an edit of
  the same file, so the service read the new file and replayed the click
  onto it. The writer now says "another file" apart (exit 10, `moved`:
  re-pointed, replaced, removed, made where none was read, its folder's
  link re-pointed too, since every link on the way is resolved), never
  retried; the service binds every click to the file the settings shown
  came from (`diskFile`), so its own reads can't hand a click to another
  file either (before the write, and on the one retry of an in-place
  edit); "kept" isn't retried; a read-back that doesn't match drops the
  clicks queued behind it. Found while fixing it: with the folder a link
  re-pointed during the save, 1.0.3 said the disk couldn't swap files and
  left its temporary file behind. Each case shown failing on 68539d5
  first (tests/write.test.sh, tests/widget.test.sh).
  Then, before re-targeting (Cody: "be thorough"), three more passes:
  - Tracery's [Verify] #18687 got a Medium the same day (a displaced
    version deleted when its backup move fails: an editor still writing
    into it loses that write). Overherd deleted it after every clean swap:
    now kept beside the file (Cody's call, 2026-12-16: beside it, not a
    private folder), one at a time, a late write into it kept for good
    and said (exit 11).
  - A sweep of the reviewer's comments 12-15..12-16 (341 comments, report
    outside the repo): a failed window lookup read as "no window" in the
    jump (a second Herdr window), a command's output used before its exit
    (the snapshot, the window lookup), "Show what a waiting agent asks" off
    kept requests already read, no cap on Herdr sessions (64), `/proc` read
    whole in the helper, a double click launching Herdr twice (Cody: fix),
    a program that can't start leaving callers waiting (Cody: fix; Run.qml).
  - A fresh adversarial review of the save path: the read back took a copy
    of the file it made for the save (clicks queued meanwhile went into
    the copy); a missing file carried no identity (a folder link re-pointed
    after the panel found none: made in the other folder); a retry that
    ended early used up the next save's; nothing was read as safe before
    the first read (a failed one ran on the full defaults, never retried);
    a lone surrogate made every save fail in QV4; a reader's answer could
    be taken by a read started a tick after its exit (TailRead handed back
    an empty tail); a save dropped keys the file set at their default; the
    file's mode was reset to 0600.

- 1.0.5 (2026-12-16), the reviewer's Medium on 1.0.4 (#18670): the next
  save's cleanup of the previous kept version unlinked it after a digest
  check at one instant (an editor still writing into it lost its save).
  Now nothing is deleted from the swap on: every version the name no
  longer holds stays as `.overherd.json.kept-<time>-<random>`, the one a
  refused swap put back included, for the user to remove (Cody: by hand,
  the README says how; no cleanup code). The `.late-` handling (exit 11,
  its notification) went with it. A static check allows only the two
  deletions of the temporary file before a swap.

To explain in the submission's notes: Claude's
sessions folder and the usage folder listed by Qt's folder model (names
only; at most 200 / 64 files, read through the bounded read); a toast's
click carries an opaque handle (#17591), its salt a private file in the
runtime folder; the live sources need no setup (Herdr is a base package from
4.6, Claude's session files need no hook): Herdr's integration only joins a
Herdr agent with its session (Omarchy's agent installer adds it from 4.6).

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
  Claude integration). (A Codex ownership check, dropped here, came back
  in the release review for the marketplace, at decision time only: M8.)
  The window lookup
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
  machine; a stale click only focuses something. A "needs you" toast says
  the kind of wait, not the request, unless `notifyRequests` is on. A
  click carries a salted hash of the agent key, not the key (#17591) and not
  an in-memory short id: a toast in the history must still jump after a
  reload (Cody, 2026-12-08, 2026-12-10).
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
- A window closed during a lookup can come back into the kept answer until
  the next one; Herdr's shown tab isn't frozen with a decision's view.
- `jump pid` doesn't recheck the process start time (a reused pid in the
  seconds after an exit).
- A toast from before a Herdr restart can name a new agent with the same
  pane id.
- Without Herdr's Claude integration every Herdr Claude shows twice.
  README.
- Omarchy's Agents widget on another plugin's bar (Transom) isn't seen, so
  two usage updaters run. README: `refreshUsage: never`. Overherd's updater
  doesn't carry the built-in's per-provider off switches (README:
  `usageAgents`).
- A failed settings write with an empty re-read, or a deleted settings file,
  falls back to the defaults (deleting it is a reset). A click made just as
  it's deleted (or replaced, or a link re-pointed) isn't saved: the panel
  says so and shows the file as it is (1.0.4).
- A settings file that was missing is made in the folder the read found
  it missing from (checked by identity); a folder link re-pointed in the
  instant before it's made leaves it there, and the read back says the
  file isn't the one shown.
- A real folder (not a link) renamed or replaced during the milliseconds of
  a save: the result can be misreported, and the save's temporary file (its
  own new text) is left in the folder that moved.
- Device and inode numbers can be reused after a delete on ext4 (not btrfs):
  a file deleted and another made with the same bytes and inode between a
  read and a save would pass as the file read.
- The swap back after a refused swap exchanges with whatever is at the name
  then: a third program's save in that instant goes to a `.conflict-` file
  (kept, said), and a link it put there would come back a plain file.
- A save breaks hard links to the settings file (any atomic replace does);
  owner and ACLs aren't copied (the mode is).
- Clicks go on top of another program's in-place save the panel hadn't
  shown yet (the one retry, the reviewer's own "retryable content
  conflict"); a key both changed: the click wins.
- Not testable offscreen: a click before the first settings read (refused),
  a status change in the tick between a snapshot's exit and its use (kept
  over it), a window lookup asked in that tick (waits), a late request read
  finishing after its switch went off (dropped).
- `overherd-jump where` briefly misreads `herdr --session x <command>` as a
  client, and a session named `server`.
- A stale socket left by a crashed Herdr server is retried at the backoff
  cap (a journal line a minute).
- Codex's rollout day folder: unconfirmed whether Codex uses local time or
  UTC.
- An agent Earmark suspends has no live process, so Herdr (and Overherd)
  stop listing it (unverified live).
- The widget suite's finished-toast counts ("one finished toast until it's
  seen", "transcripts off ... finished all the same") failed together once,
  in a mutation run's baseline (2026-12-13), and passed in every run before
  and since: a race under load, not yet pinned down.
- A settings read still out when the writer answers is discarded
  (`staleRead`: it may have caught the save's own text mid-exchange). The
  suite can't force that race: a forced slow read and a slow exchange
  ended right with the guard removed too, so the check was dropped; its
  mutant was caught once by the outside-save check, not reliably.
- Not testable offscreen (no windows there, or racy): the Codex title-watch
  gate, the editor-in-place save guard, `shell.json` read from HOME,
  status-socket recovery timings, backoff against a flapping server, middle
  click, the cursor reset; five low mutants (m3, m25, m27, m29, m40).

## Measured cost (the README quotes these)

- **Rig** (`tests/measure.sh`, sealed, 16 Herdr agents + 2 Claude sessions
  outside Herdr, exact counts by wrappers; 2026-12-16, 1.0.2 on Omarchy
  4.6.1): idle, panel closed or open: 0 processes, 0.00 s CPU (Omarchy's
  usage updater only with Refresh usage on); 24 real Herdr status changes
  in 2 min: 1 window lookup, 0 snapshots, 7 toasts, the shell 0.15 s CPU +
  0.38 s in its processes; a Claude session's state changed 12 times in
  1 min: 20 bounded reads (Python since 1.0.2, ~30 ms of CPU each, against
  ~7 ms for the old bash reader), 6 window lookups (one per finish), the
  shell 0.12 s + 1.6 s in its processes; the panel opening: 8 spawns in
  5 s. (The same Herdr phase cost a third of that CPU on 2026-12-12: some
  of the difference is the machine on the day.)
- **Live** (the maintainer's shell, a read-only 50 Hz /proc sample of its
  children, so processes under ~20 ms can be missed: the bounded reads
  are): 2026-12-08 on d6f8d73 (release review round 2), 10 min, 7 agents,
  a quiet stretch (no Claude session changed state): 2 Overherd processes
  (a notification, a usage update `--limits-only`) against 361 from the
  other plugins on that bar; the whole shell 2.55 % CPU (every plugin). On
  2026-12-05 (8f72bd3, 9 agents, normal work): 3 (a window lookup, a Herdr
  snapshot, a usage update) against 455. Sampler: `tests/live-sample.py
  <shell pid> 600` (read-only).

## Testing

Spikes and tests use throwaway Herdr sessions and scratch Claude sessions in
scratch folders, never the user's live sessions. Never close or focus the
user's real tabs from a test. Offscreen tests are sealed (CLAUDE.md,
Working on it); no GUI windows on unseen workspaces.
