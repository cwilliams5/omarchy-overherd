# Overherd: development plan

Written 2026-12-02 after naming and setup. It's the source of truth for what's
left: a session that starts cold reads CLAUDE.md, then this, and carries on
from the first unchecked item. Tick items and add what you learn as you go;
once a phase is done, trim it to what's still open (history is in git).

## Goal

Ready to release means: on a stock Omarchy 4.5 with Herdr, the bar icon
shows how many agents need you and which are working, within a second of a
change, with no polling and no helper running per tick; one click lands on
the agent (Herdr open, closed or elsewhere; Claude outside Herdr too);
notifications are clickable and never doubled; the compact usage bars match
the built-in widget; the strict review is clean.

## Decisions already made (don't re-litigate)

- Build our own rather than adopt or fork a plugin (the review, 2026-12-02).
  Herd's code (MIT) may seed parts; credit it.
- One widget for sessions and usage. Usage bars are compact (limits and
  pace only); full detail stays in the built-in Agents panel.
- Sources: Herdr socket events (read-only) + Claude's
  `~/.claude/sessions/*.json`. No hooks, no settings.json edits, no Herdr
  writes, no credentials, no listeners (CLAUDE.md rules 1-9).
- The widget is the product (removing it turns Overherd off). Settings in
  `~/.config/omarchy/overherd.json`.
- Ids: `io.github.cwilliams5.overherd`, IPC target
  `io.github.cwilliams5.overherd.control`, log prefix `overherd:`.
- Keys: Overherd offers commands; users bind them (README shows the
  `bindings.lua` line). It never writes keybindings.
- Ships on the Omarchy plugin marketplace.
- Licence: MIT, copyright Cody Williams (Cody, 2026-12-04; `LICENSE`).
- "On screen" counts a *visible* window, not only the focused one (Cody,
  2026-12-04, round 3 fit F2): a Herdr tiled beside an editor or on a
  second monitor shows its tab, as Herdr itself counts it seen.

## Phases

### A. Spikes: prove the platform facts (each in a throwaway, nothing installed)

- [x] A1 Quickshell `Socket` to Herdr's socket, no helper: works; idle is
  zero lines and no measurable CPU. Protocol facts and the B1 design
  consequences are in `spikes/a1-socket/RESULTS.md`. Not reproduced:
  `events_lost` (handle per Herdr's docs).
- [x] A2 Claude's session files live: `busy` / `waiting` (`permission
  prompt` or `input needed`) / `idle`, written only on change, deleted on
  exit; `waitingFor` is a category, not the question
  (`spikes/a2-claude-sessions/RESULTS.md`). Still to check in B2:
  stale-file detection by pid + `procStart`; `CLAUDE_CONFIG_DIR`.
- [x] A2b Decided (Cody): show the request itself. Read only the tail of
  that one session's transcript (its last `tool_use`), bounded, only while
  it waits; kept local, shown as plain text.
- [x] A3 (Herdr half) `agent.focus` with no client works, marks `done`
  seen, and a client attaching later lands on it; the window lookup through
  the process tree verified read-only (`spikes/a3-jump/RESULTS.md`).
- [x] A3b Window half, live with Cody: launch when none is open, raise
  across workspaces, and back across Herdr spaces and sessions all work
  (`spikes/a3b-live/RESULTS.md`). Plain-terminal Claude: same mechanism
  (process tree to window), tested in B with a real one.
- [x] A4 Usage records: format, varying labels, cadence; nothing runs the
  updater without the built-in widget (`spikes/a4-usage/RESULTS.md`).
- [x] A5 Notifications: a real toast's click ran the jump (live, with Cody).
- [x] A6 Decided (Cody): write fresh, borrow ideas; no Herd code.

### B. Core

Layout (code in `src/`, the repo root is the plugin folder, manifest at the
root):

```
manifest.json         kinds service + bar-widget; entryPoints src/Service.qml, src/BarWidget.qml
src/Model.js          pure logic, unit-tested in node (tests/model.test.js):
                      event-name normalising, id checks, snapshot -> agents,
                      status events, Claude session parsing (+ /proc stale
                      check), the Herdr/Claude join by session id, urgency
                      order and counts, the pending request from a
                      transcript tail, usage bars from a record
src/HerdrSession.qml  one Herdr session: life + agents sockets, a fresh
                      socket per snapshot, backoff (A1's design)
src/ClaudeSessions.qml the sessions folder (FolderListModel) + one watched
                      FileView per file; /proc/<pid>/stat for staleness;
                      transcript tail (bounded `tail -c`) only while waiting
src/Service.qml       one instance: Herdr session discovery, the merged
                      model, notifications, usage, settings, IPC .control
src/BarWidget.qml     the icon + counts and the panel (NEEDS YOU / WORKING /
                      IDLE rows, usage bars, the settings view); IPC bare id
bin/overherd-jump     python3 -I helper run on a click or a toast: agent
                      focus (CLI, per session), find the client window
                      through /proc + hyprctl, focus it or launch a client;
                      for Claude outside Herdr, focus its terminal window
```

Facts for B2 (checked 2026-12-02): `procStart` = field 22 of
`/proc/<pid>/stat`; a transcript is at
`~/.claude/projects/<cwd with every non-alphanumeric char as "-">/<sessionId>.jsonl`;
the pending request is the last `assistant` record's `message.content[]`
`tool_use` (`name`, `input`: Bash `command`/`description`, AskUserQuestion
`questions[].question`) with no `tool_result` after it.

Platform traps to design around (omarchy-plugin `platform.md`): never set a
`Socket`'s `connected = false` inside its `error` handler (segfaults the
shell; use `Qt.callLater`); a widget exists once per bar (shared work in the
service); `ScriptModel` for lists, never a JS array model; no native text
inputs; `Commons.Color`; a file change in any plugin reloads every
service (teardown must be idempotent and cheap).

- [x] B1 Service (one instance): Herdr session discovery, per session the
  three roles from A1 (`life`, `agents` rebuilt on pane-set change, a fresh
  connection per snapshot), backoff reset only after a stable connection,
  a rejected `agents` subscription triggers a snapshot (not a retry),
  reconcile on (re)subscribe and on `events_lost`.
- [x] B2 Claude source: watch the sessions folder, parse safely (bounded,
  untrusted), drop stale entries (pid + `procStart`), join with Herdr's
  agents by session id (Herdr's `agent_session`), and for a waiting session
  read the request from its transcript's tail (bounded, on demand).
- [x] B3 Model: one list of agents with state (blocked, done-unseen,
  working, idle), location, title, waiting text, model/context tokens if
  present; urgency order. No "suspended" state: an agent Earmark suspends
  has no live process, so Herdr (and Overherd) stop listing it (unverified
  live).
- [x] B4 Bar widget: the needs-you count (the working count when nobody
  waits); plain text everywhere; `Commons.Color`. (The usage ring planned
  here wasn't built: the panel's bars cover it.)
- [x] B5 Panel: NEEDS YOU / WORKING / IDLE (folded) rows; click to jump.
- [x] B6 Settings file per the `omarchy-plugin` skill's rules.
- [x] B7 IPC: `focusUrgent` (jump to the most urgent agent) and a panel
  toggle, for users to bind.

### C. Notifications and usage

- [x] C1 Notifications: on blocked / done transitions after a start-up
  baseline; only when not on screen; one sender; click jumps; settings to
  turn each kind off.
- [x] C2 Usage bars: whatever limits each record lists (labels vary; a
  model-scoped allowance on the same clock is a tick), stale marked;
  only `ready` records with limits; hide on unknown `schemaVersion`.

### D. Quality
 (No pace mark: not built.)
- [x] D1 Offscreen widget and service tests (the `omarchy-plugin` skill's
  `testing.md`), stand-in `herdr` socket and session files.
- [x] D2 Idle cost measured (2026-12-03). Rig (`tests/measure.sh`, sealed,
  16 Herdr agents + 2 Claude outside Herdr, exact counts by wrappers): idle,
  panel closed 5 min or open 1 min: 0 processes, 0.00 s CPU; a status change
  every 5 s: 0 processes per change (3 = "finished" notifications), 0.01 s
  CPU in 2 min. Live (the maintainer's shell, 10 min, read-only /proc sample
  at 50 Hz, so processes under ~20 ms can be missed): Overherd 3 processes
  (a title read at the end of a test turn, one Herdr snapshot after a Herdr
  change, the 15-minute usage refresh), against 386 from the other plugins
  on that bar.
  Re-measured 2026-12-04 after round 3, rig fixed (T11: every churn report
  a real change; one agent in the tab Herdr shows): idle, panel closed
  5 min: 1 process (Omarchy's usage updater, its first run 20 s after
  start), 0.00 s CPU; panel open: 0 processes; 24 real status changes in
  2 min: 1 window lookup (the one finish in Herdr's shown tab; background
  tabs need none), 0 snapshots, 7 toasts, 0.06-0.08 s CPU. Live (S7, before
  round 3, 10 min, ~12 agents): 15 Overherd processes (5 lookups, 7
  snapshots, 2 updater runs, 1 session list) against 970 from the other
  plugins on that bar. Round 4's fit reviewer, live, 10 min, 9 agents (the
  installed shell still ran the code before round 3): 2 Overherd processes
  against about 315.
- [ ] D3 Strict review (the `strict-review` skill) until clean; mutation
  checks. Round 1 fixed 2026-12-03 (49c0f21, 6938ae3): mutation kill rate
  19 of 31 before, 44 of 44 after (`node tests/mutate.js`; one equivalent
  mutant dropped). Weight: code +393 / -110 lines, the service +6 state
  fields (`whereInfo`/`whereAt`/`whereAgain`: the process-tree facts no
  existing field could carry; `herdrSockets`: stopped sessions to watch;
  `saveError`: a failed write apart from a broken file; `lastAgentsText`:
  skip republishing an unchanged list); removed the title guesses and the
  service's second transcript gates. Next: round 2 with fresh reviewers. Round 1 (2026-12-03, reports `~/Work/overherd-review/overherd-review1-{safety,fit}.md`)
  below, verified by me (H1 reproduced on a throwaway server: the active
  tab's agent finishes as `idle` with no client; H3: Omarchy's autostart
  starts the shell before `herdr server`). Mutation kill rate before fixes:
  19 of 31 meaningful (fit reviewer).

#### Round 1 findings

The "on screen" and "inside Herdr" findings share one cause (titles used to
guess windows); one rule replaces them: **an agent is on screen when the
window the jump would focus is the active window (and, in Herdr, it's the
focused pane); an agent is inside Herdr when its process runs under a Herdr
server.** `overherd-jump where` answers both (read-only, the jump's own
process-tree code), run on window open/close, on a new agent session and at
an outside agent's turn end.

- [x] R1 (high) Started before Herdr's server (login: autostart order),
  never connects until a panel opens; same after a relist while the server
  is down or a named session restarts (safety H3, fit F1.1).
- [x] R2 (high) Herdr reports `idle`, not `done`, for the active tab's
  agent finishing with no client attached: no count, no toast in "prompt,
  close Herdr, wait" (safety H1, reproduced). Fix: derived finished-unseen
  for Herdr agents too, with the on-screen rule.
- [x] R3 -> README (Cody, lean call: install Herdr's Claude integration) (high at release) Claude/Grok joined to Herdr agents by session id
  only; without Herdr's official integration (not installed by Omarchy) a
  second "outside Herdr" row: doubled count and toasts, false finished
  (safety H2). Fix: inside Herdr by process ancestry.
- [x] R4 (the doubled-toast part -> README, Cody's lean call; quietInHerdr removed) (medium) On screen for Herdr agents wrong both ways: focus only from
  snapshots (no focus events), window title substring of any app (safety
  M2, fit F2); toasts doubled with Herdr's own while its window is in front
  (fit F3, safety L11). Fix: the rule; focus events take a snapshot; no
  desktop toast for a session whose Herdr window is active.
- [x] R5 (medium) Claude/Grok outside Herdr in tmux / zellij / an IDE
  terminal: title never matches, confident "not on screen", false finished
  every turn (safety M4). Fix: the rule (no owning window = can't tell).
- [x] R6 (medium, security) Toast body rendered as markup (live links from
  an agent's question); a headline starting `--opt=` read as an option
  (safety M5, fit L2). Fix: escape & < > in the body; never start a
  headline or body with "-".
- [x] R7 ACCEPTED (Cody, 2026-12-03: away from the PC, toasts should wait in Omarchy's history; a stale click only focuses something) (medium) Toasts not transient: restored after every shell restart,
  24 h of history with stale click targets (fit F4, safety L10).
- [x] R8 (medium, cost) A Grok inside Herdr also watched by GrokSessions
  (a tail every 2 s while it works, thrown away) (fit F5).
- [x] R9 (medium, rare) A status event during an in-flight snapshot is
  overwritten by the older snapshot (safety M1). Fix: snapAgain.
- [x] R10 -> README (Cody, lean call: a window titled like Codex is listed as Codex) (medium, security-flavoured) Any window's title can make a Codex
  row and toast (safety M3). Fix: only windows owned by a process with a
  `codex` descendant (`overherd-jump where`).
- [x] R11 (medium) Crashed agents linger: Claude until a panel opens, Grok
  until its registry changes (safety M6, fit L6). Fix: recheck Grok too;
  README says a crash shows until the panel opens.
- [x] R12 (low) Herdr server down: its last agents and count stay (fit
  F1.2, safety L1). Fix: drop a session's agents when it disconnects.
- [x] R13 (low) Retries forever at 8 s (journal noise), no backoff on a
  rejected agents subscription (fit F1.3, safety L7). Fix: backoff to 60 s;
  backoff on reject; reconnect at once when the socket file reappears.
- [x] R14 (medium honesty) The usage updater Overherd runs (23 collectors,
  network, stored sign-ins, every 15 min) vs "never touches credentials" /
  "does nothing"; `usageAgents` not passed; `omarchy.agents` matched as
  text (fit F6, safety L4). Fix: pass the agent list, parse the bar layout,
  say it plainly.
- [x] R15 (low) The keyboard cursor is a row index; reorders move it (fit L1).
- [x] R16 (low) Instantiator over a JS array for Herdr sessions (fit L3,
  safety L2).
- [x] R17 (low) Non-interactive Claude sessions (bg, daemon) not filtered,
  though a comment says so (safety L3).
- [x] R18 (low) Settings writer: "" re-read as "no file"; a failed write's
  error never clears (fit L5, safety L5).
- [x] R19 (low, cost) Every focus/title change re-merges and reassigns;
  Codex scan runs with no Codex installed (fit L4).
- [x] R20 (low) ClaudeSessions' FileViews log every gone pid (fit L9).
- [x] R21 (low) `detailsWanted` defined twice; notifications and IPC state
  name agents with Claude's details only (fit design).
- [x] R22 (claims) README stale (Codex/Grok "through Herdr", Keys TODO);
  rule 5/8 overstated; caption "Off: none are read" (Grok's event log and
  Codex's thread index are state, read regardless); "only transcript read
  with the panel closed"; B3 "suspended"; PLAN "never a JS array model",
  `src/Panel.qml`; Model.js "not an interactive session"; D2's panel-open
  window starts 2 s late; CLAUDE.md's "no personal details" line (go-public
  scrub). Known limits to add: tmux/zellij/IDE terminals for Claude and
  Grok, agent homes set only in a shell rc, crashed sessions, agents
  installed after Overherd starts (their folder isn't watched until a
  restart), the jump's `hyprctl dispatch` clearing `hyprctl configerrors`.
- [x] R23 (tests) Survivors and false confidence: on-screen never exercised
  (no Hyprland); notify switches; safe start-up in the service; usage
  "auto" with the built-in on the bar; PlainText unchecked; CodexWindows
  uncovered; server-down agents; backoff; the crash test touches the file
  after the kill; herdr-session accepts done or idle. Add
  `tests/mutate.js` + `tests/mutations.json`.
#### Round 2 findings (2026-12-04, `overherd-review2-{safety,fit}.md`), and Cody's lean call

Cody (2026-12-04): drop the quiet-in-Herdr toggle and the double-alert
work (a README note: Herdr's own pop-ups show while its window is in
front); drop "inside Herdr by process" (a README note: install Herdr's
Claude integration); drop the Codex ownership check; the helper runs only
when a decision needs it, never on window events. Keep #1 (Herdr's active
tab finishing with no client) and #2 (an agent's own window decides "on
screen"). And: one "finished" toast per agent until it's been seen (a
session woken by background jobs toasted on every wake).

- [x] S1 (medium, cost) The Codex check re-asked `where` every ~365 ms
  forever for any Codex-shaped title not owned by codex (safety H1, fit
  F1). Gone with the ownership check.
- [x] S2 (medium, cost) Can't-tell decisions asked `where` ~30 times in
  10 s per turn end (safety M3, fit F2). Fix: ask once per new decision.
- [x] S3 (medium, security) Omarchy's renderer decodes entities before it
  renders (up to three passes) and links bare URLs, so `&lt;` escaping
  gives live links back (safety M1, verified). Fix: defang (lookalike
  characters for < > &, a word joiner in `://`); test through Omarchy's own
  Markup.js. Also a body that is exactly an option (safety L1).
- [x] S4 (medium) A single-instance terminal: every window of the Herdr
  client's terminal counted as Herdr's (Omarchy's own launcher puts Herdr in
  the shared Ghostty process) (safety M2). Fix: among a client's terminal's
  windows, Herdr's is the one titled with the focused workspace (as the
  jump picks).
- [x] S5 (medium) Herdr counts its whole active tab as seen; Overherd only
  the focused pane: a split pane's agent marked finished while watched
  (safety M4). Fix: the focused tab (`focused_tab_id`).
- [x] S6 (medium, honesty) An editor's built-in terminal decides "on screen"
  while the editor is in front, not "can't tell" (safety M5): README says so.
- [x] S7 measured (2026-12-04, live after the restart,
  10 min, ~12 agents, Cody working; 50 Hz /proc sample of the shell's
  children, so sub-20 ms processes can be missed): Overherd 15 processes
  (1.5/min): 5 `overherd-jump where` (decisions), 7 `herdr api snapshot`
  (lifecycle events and decisions), 2 usage updater `--limits-only` (near a
  limit: the 3-min cadence), 1 `herdr session list`. The other plugins on
  that bar: 970 (551 of them `omarchy-shell media status`). Whole shell CPU
  7.1 % (every plugin; not attributable). Next: put these in D2 and the
  README, and add `where`/decisions to `tests/measure.sh` if possible.
  (medium, honesty) D2 measured before `where`; `measure.sh` can't
  see window events or pending decisions; `overherd-jump` says it runs only
  on a click (fit F3). Fix: re-measure live after the lean change; words.
  Written into D2 (round 3). The 3-min updater runs were T13 (fixed: single account stays at 15 min).
- [x] S8 (low, cost) Every Herdr tab or workspace switch spawned a snapshot
  (fit F4). Fix: focus is read at decision time (a snapshot only when Herdr's
  window is the one in front), not on every switch.
- [x] S9 (low) A failed settings write: the next same click says saved and
  writes nothing (fit F5). Fix: reset the writer before retrying; tested.
- [x] S10 (low) The usage updater ran in full mode though only limits are
  shown; `herdr session list` and `where` had no timeout (fit F6-F9). Fix:
  `--limits-only`; `timeout 5`.
- [x] S11 (low) `herdr --session x server` taken for a client (safety L4).
- [x] S12 (claims/dead code) Round 1 ticks not fully done (the caption,
  measure.sh's panel-open window, "the one gate"); dead `onScreen`,
  `row`/`offset`, `lastError` (fit).
- [x] S13 (tests) No test of `where`, the pending path, keyboard
  navigation, the settings-write retry (fit, safety). 25 mutants run node
  only (fine: their code is in Model.js).
- [x] S14 One "finished" toast per agent until it's seen (Cody).
- Round 2 result (08e0cca + tests): mutation 51 of 51 (two survivors
  killed by new checks: a recheck re-reading a wait's request; a no-window
  agent asking for the windows on every merge). Weight: code shrank (the
  toggle, ancestry, Codex ownership, window-event triggers and focus-event
  snapshots gone; `told` and `pendingToasts` added for the one-toast rule
  and decision-time toasts). S7 (live cost of `where`) waits on a shell
  restart.
#### Round 3 findings (2026-12-04, `~/Work/overherd-review/overherd-review3-{safety,fit}.md`)

Harnesses in `~/Work/overherd-review/round3-harness/` (README.txt). Verified
by me where marked: T1 re-run on the current code (`seen.test.sh`: looking
at A's window 4 s and 10 s later leaves it done; its second finish sends no
toast; also 2 title tails for 2 finishes, T14).

**The "seen" area: third round running (round 1 redesigned it, round 2
slimmed it, round 3's high is here). The skill says stop patching: the
redesign below waits on Cody before it's built.**
- [x] T1 (high) "Seen" only counts within 3 s of a `where` lookup: an agent
  you go back to by Alt-Tab, a click on its window or Herdr's key stays done,
  and `told` never clears, so its later "finished" toasts stop (fit F1,
  safety H1). Verified (above).
  Fixed (31ad609): `Model.step`; seen any time later from the kept windows. Widget: looked at 4 s later, idle; its next finish toasts.
- [x] T2 (high, with T1) A toast click runs `bin/overherd-jump` directly
  (`--exec`), never `Service.jump()`, so it isn't a "seen" (safety H1).
  Verified by reading (Service.qml `notify` / `jump`).
  Fixed: the click is the service's IPC jump. Widget: a toast's click run 4 s later clears the mark and focuses the window.
- [x] T3 (medium) "On screen" means focused, not visible: Herdr tiled
  beside the browser or on a second monitor gets toasts and marks Herdr
  itself counts as seen (fit F2). Cody: visible counts (2026-12-04), and
  maybe a setting Focused | Visible.
  Fixed: `seenWhen` visible (default) / focused. Widget tests both.
- [x] T4 (medium) A `where` slower than ~1.5 s drops the finish: no mark, no
  toast (safety M2; the reviewer's suite flaked on it under load). Read.
  Fixed: a finish waits for a lookup that started after it (up to 10 s). Widget: `where` 2.5 s late, still marked and toasted.
- [x] T5 (medium) A failing `hyprctl` makes `where` answer ok with empty
  window lists, read as a confident "Herdr not in front" (safety M4).
  Verified by reading (`clients()` returns `[]`).
  Fixed: `where` answers not-ok; the service keeps its last answer. Jump suite.
- [x] T6 (medium) Shared terminal: the workspace label as a substring of any
  sibling window's title counts as Herdr's window (safety M5; `pick()` in
  the jump too). Read; not reachable on this machine (Herdr's terminal has
  its own process).
  Fixed: Herdr's own title (`<host>: <workspace>`), in Model and in the jump's `pick`. Node and jump suites.
- [x] T7 (low) Facts reused for 3 s can carry Herdr's old tab (safety L6).
  Gone: the shown tab comes from `tab.focused` events.
- [x] T8 (low) Herdr's own `done` still runs `where` (and a snapshot), though
  the answer can't change the decision (fit F7).
  Fixed: a Herdr agent in a tab Herdr isn't showing needs no lookup (`needsWindows`).
- [x] T9 (low) A life-socket reconnect forgets the session's finished marks
  (safety L8).
  Accepted: needs `events_lost` or a crash; the next finish marks it again.
- [x] D1 (design) "Seen" decided twice by different rules (`deriveDone` and
  the `told` block); two waiting queues, three constants (fit D1).
  Fixed: one `Model.step`, one waiting queue (`pending`), one wait limit.

The redesign (Cody's go, 2026-12-04). The rule, in one sentence: **an
agent is seen when its window is in view (in Herdr: and its tab is the one
Herdr shows); seeing clears "finished" and "told" together, in one place.**
- In view, from Quickshell's Hyprland data (no process): setting `seenWhen`,
  `visible` (default; matches Herdr's own "seen") = the active window, or a
  window on a workspace shown on its monitor with no fullscreen window over
  it; `focused` = the active window only (Cody's idea).
- An agent's windows: the map from `where`, kept between lookups. Marking a
  finish still looks it up (Cody's lean call). Clearing uses the kept map: a
  terminal's window address doesn't change while it's open, and a stale map
  can only miss windows. A finish waits for the lookup's own answer (T4); a
  failed lookup falls back to the kept map; no map = drop.
- Herdr's shown tab from `tab.focused` events (Herdr sends one, with the tab
  id, on every tab, workspace or pane focus change; free). Replaces the
  snapshot at decision time (`refreshShownFocus`, `focusFresh`; T7, T8).
- One `seen(key)`, run when the active window, a workspace, Herdr's tab or
  the kept map changes, on a jump, and on Herdr's own done turning idle.
  Replaces the `told` block and `jumped`; one "waiting for facts" queue (D1).
- A toast's click goes through the service: `--exec omarchy-shell -q
  io.github.cwilliams5.overherd.control jump <key>` (T2). An agent that's
  gone by then: the click does nothing.
- Not built (Cody: an audience of one, add only if users ask): an idle
  check (walking away with an agent in view leaves no toast, in either
  mode); a lookup when an unknown window comes into view.
- Accepted: a window opened after the last lookup (Herdr closed, an agent
  finished, Herdr reopened) isn't in the kept map until the next lookup
  (any agent's finish), so that agent's mark clears late and at most one
  "finished" toast is skipped. Needs Herdr closed and reopened in between.

Round 3 result (31ad609, 1bbf2a2, 5abd01f): mutation set 82 of 82 killed
(16 rewritten for the new code, 31 added). Weight of the redesign
(31ad609): code +383 / -226; Service.qml net +8 lines. State: removed
`whereAt`, `freshMs`, `jumped`, `pendingDone`, `pendingToasts` and
HerdrSession's `snapAt`; added `whereOk`, `whereStarted`, `whereLooked`
(the kept map and "a lookup started after it"), `pending` (one queue for
both kinds of decision), ClaudeSessions' `stateSeen` (T16: a delegate is
rebuilt, so its own record can't carry it), the `seenWhen` setting and the
test seam `screenOverride`.

**Outside that area (fix now):**
- [x] T10 (medium) A Codex-shaped title flipping blocked/working sends a
  toast per flip, with a page-chosen headline (safety M3). Read. Fix: one
  needs-you toast per Codex row until its window has been active.
  Fixed: one needs-you toast per Codex row until seen. Node.
- [x] T11 (medium) `measure.sh`'s churn makes 3 real changes (parity), and
  D2's "0 processes per change" predates `where` (fit F3). Verified.
  Fixed (1bbf2a2 + the shown-pane pick): numbers in D2.
- [x] T12 (medium) README: "on a window a Codex process runs in" is false
  (fit F4, safety). Verified.
  Fixed in the README (uncommitted, for Cody's review).
- [x] T13 (low) The usage updater goes to 3 min near a limit for a single
  account; the built-in does only with 2+ accounts (fit F5). Verified
  against `agents/Main.qml:128-149`.
  Fixed: the built-in's rule (`Model.nearAccountSwitch`). Node.
- [x] T14 (low) A 128 KB title tail on every finish of a Claude outside
  Herdr, title known or not (fit F6). Verified.
  Fixed: read only when the title is unknown. Widget counts the tails.
- [x] T15 (low) CodexWindows recomputes on every window's title change once
  Codex has run (fit F8, safety nit).
  Fixed (1bbf2a2): only Codex-shaped windows trigger a collect; the timer starts, never restarts. Not testable offscreen (no windows).
- [x] T16 (low) A Claude session starting or exiting rebuilds every
  ClaudeSessions delegate; with a panel open, every tail is read again (fit
  F9).
  Fixed: each session's last-seen state kept on ClaudeSessions. Widget: a session starting with the panel open reads only its own transcript.
- [x] T17 (low) A pane-set change takes two snapshots; the header says one
  (fit F10).
  Fixed: the header says so.
- [x] T18 (low) Settings keys named like `constructor` count as known (fit
  F11). Verified (`k in DEFAULTS`).
  Fixed: own keys only (`known`), on read and on save. Node.
- [x] T19 (low) A deleted usage record keeps its bars until a restart (fit
  F12).
  Fixed: a destroyed record's delegate clears its bars. Widget.
- [x] T20 (low) A remote Herdr client (`--remote`) counts as the local
  default session's (fit F13).
  Fixed: `--remote` / `--machine` clients aren't local. Jump suite.
- [x] T21 (low, at release prep) After an update the old QML runs against the new helper,
  silently (fit F14): a version handshake or a "restart the shell" notice.
  Moved to Release prep.
- [x] T22 (low) The snapshot's shape and protocol aren't checked: a
  reshaped Herdr reads as "No agents running" (fit F15).
  Fixed: no agents list = a failed snapshot (the last agents stay).
- [x] T23 (low) Herdr agents' titles in toasts come from the last snapshot
  (fit F16): README line.
  README line added (uncommitted).
- [x] T24 (low) Two settings saved in one tick lose the first (fit F17;
  reviewer 3 of 3).
  Fixed: `blockWrites` on the saver. Widget saves two in one go.
- [x] T25 (low) After a Herdr crash and restart, status events wait out the
  old backoff (safety L7).
  Fixed: `retryNow` resets and reconnects the status socket too.
- [x] T26 (low) A broken settings file at start-up turns both toasts off and
  doesn't say so (safety L9).
  Fixed: the notice says notifications are off and no transcripts are read.
- [x] T27 (low) Reload bursts can start several usage updaters (safety L10).
  Fixed: the first run waits 20 s.
- [x] Nits: `launchCommand` can pass Omarchy's 4096-character word limit;
  `slice(0, 24)` can split a surrogate pair; Claude's `shell` status maps to
  idle (document it); dead `focused` field and `updated` signal; stale
  comments (10 s wait, "about 2 minutes", "markup escaped"); the plugin ships
  `branding/alternatives/` and `spikes/` (about 5 MB); "Herdr isn't
  connected" shown to non-Herdr users; the `i` key shown nowhere; README
  Known limits should name Grok's integration too; "Why another?"
  overstates (fit D2-D6).
  Done (31ad609, 1bbf2a2): launch command capped, whole characters, `shell` documented, dead fields and signal gone, stale comments, Herdr text only for Herdr users, README Grok line and "Why another?" corrected. Moved to release prep: what ships, the `i` key.
- [x] Tests: the fit reviewer's 20 surviving mutants
  (`round3-harness/my-mutations.json`) into `tests/mutations.json` with
  tests that kill them (keyboard and toggles, R14/R19/S2/S10 cost paths, the
  toast fallback, the jump's own HERDR_* stripping); the widget harness's
  XDG_CONFIG_HOME = HOME/.config hides the shell.json path; CodexWindows
  never instantiates in any suite; widget/measure don't unset GROK_HOME /
  CODEX_HOME.
  Done (1bbf2a2): tests and 13 mutants for the survivors that still apply (updater flags, panel-count leak, republish, Grok skip wiring, named session later, both views' keys, toggle click, the jump's HERDR_* stripping); the widget harness unsets GROK_HOME / CODEX_HOME. Not testable offscreen, accepted: the Codex title-watch gate and T15 (no windows offscreen), the editor-in-place save guard (racy), shell.json read from HOME (the harness's XDG folder is HOME's; low).

- Accepted: a Herdr client detached inside a terminal that stays open still
  counts as Herdr's window until the next decision's lookup (safety L2); a
  disconnect forgets transitions from the gap (safety L3).

- Accepted: the finished-unseen set lives in the service, lost on a plugin
  reload or shell restart (safety L8: a restart is a "seen"); a stale socket
  left by a crashed server retries at the backoff cap (journal line per
  minute).

#### Round 4 findings (2026-12-04, `~/Work/overherd-review/overherd-review4-{safety,fit}.md`)

No critical. Shipped mutation set 82 of 82; the fit reviewer's own: 6 of 27
killed (survivors listed in its appendix). Fix unless marked accepted.
- [x] U1 (high) A Claude in Herdr that switches session (`/clear`,
  `/resume`) shows twice until a lifecycle event: Claude rewrites its state
  file with the new id at once, Herdr's `report_agent_session` sends no event
  (safety H1, reproduced on a throwaway server). The phantom row takes the
  wait and a toast whose click lands nowhere. Fix: a Claude or Grok session
  id no Herdr row has asks the live Herdr sessions for one snapshot, and one
  retry 2 s later (once per id).
  Fixed (ba64daf, `askAboutSessions`). Widget: a joined Herdr Claude's file and Herdr's report (as its hook sends a /clear) move to a new id: still one row.
- [x] U2 (medium) The accepted "Herdr reopened" gap is wider than PLAN said:
  background Herdr agents never look up, so a mark from "Herdr closed" and
  its `told` can stick until the agent works again, and its later finished
  toasts are skipped (safety C1, fit M1, both reproduced). Cody's call
  (2026-12-04): one lookup when a window opens while a Herdr agent is marked
  and its session had no Herdr window in the kept map (1.5 s after the open,
  for Herdr's client to attach).
  Fixed (`windowOpened`, 1.5 s after the open). Widget: a fake Herdr client appears, the window opens: looked up, seen.
- [x] U3 (medium) Two Herdr windows on one session can show different tabs;
  Overherd tracks one shown tab, so an agent finishing in the other window's
  tab is marked and toasted (safety M1, from Herdr's docs). Fix: Herdr
  finishes as idle only what some client shows, so a Herdr agent finishing
  idle outside the tracked tab isn't marked.
  Fixed (`Model.step`). Node.
- [x] U4 (low) A window address in the kept map reused by a new window counts
  as seen (safety L1, reproduced). Fix: a closed window leaves the kept map.
  Fixed (`forgetWindow` on closewindow). Widget: the closed address in front: not seen.
- [x] U5 (low) A settings click whose text equals the saver's last write
  after an outside edit says "saved" and writes nothing (safety L2,
  reproduced). Fix: point the saver at the path afresh before every write.
  Fixed. Widget: off, an outside edit back on, off again: written.
- [x] U6 (low) A failed lookup decides pending finishes from the old map
  (safety L3); a not-ok answer's handling in the service is untested (fit
  m14). Fix: a failed lookup doesn't count; retry once.
  Fixed (`whereAnswered`, `whereRetried`). Widget: a lookup failing once for a new session: still marked.
- [x] U7 (low) `whereLooked` can take a newer lookup's start (safety L4).
  Fix: capture it at exit.
  Fixed (start captured in `onExited`). No test (one event-loop turn).
- [x] U8 (low) Transcript and event tails have no time limit (safety L5).
  Fix: `timeout 5`.
  Fixed. No test (needs a FIFO or a hung filesystem).
- [x] U9 (low) Usage bars keep a limit's value after its reset for up to
  15 min; the built-in shows 0 (fit L1). Fix: a past `resetsAt` is 0, and
  one timer to the next reset re-draws.
  Fixed (`usageBars(record, now)`, one timer to the next reset). Node.
- [x] U10 (low) The bar's count spills out of its one-icon slot (fit L2,
  measured). Fix: widen the slot while a label shows, as Omarchy's power
  widget does.
  Fixed. Widget: the slot is two icon slots wide with a count.
- [x] U11 (low) The usage folder created after start is never noticed (fit
  L3). Fix: look again after Overherd's own updater run finds none.
  Fixed (after Overherd's own updater run). No test (needs a fresh start with no folder).
- [x] U12 (medium, tests) Core rules survive one-line mutants (fit M2: m1,
  m2, m6, m8, m13, m14, m15, m16) and fixes ticked without a failing test
  (fit L7: T22, T27, T13's wiring, the panel-open snapshot, Grok reads); the
  jump suite keeps the real display and bus (fit L6). Fix: tests and mutants
  for each that a suite can reach.
  Done: node (m1, m2, m6, m8, m38, U3, U9), widget (m13, m14, m15, m16, m41, T27's delay, T13's wiring, the panel-open snapshot, U1-U6, U10), Herdr suite (m22, m23), jump suite sealed + m28. Not reached: m3, m25, m27, m29, m40 (low; accepted).
- [x] U13 (medium, honesty) CLAUDE.md and PLAN describe a usage ring, a dim
  working count beside the needs-you count, and "pace": none exist (fit M3).
  Cost figures leave out the processes' CPU and the panel's opening; the
  README draft drops S7's caveats and counts the whole test shell's memory.
  "Never writes to Herdr" (a click runs `herdr agent focus`); "a stale map
  can only miss windows" (U4); "one place" (Service.seen also clears).
  Fix: the words, and measure.sh reports children's CPU and the opening.
  Fixed in CLAUDE.md, PLAN B4/C2, Settings.js, the README drafts; measure.sh reports its processes' CPU and times the opening.
- Accepted: a failed write with an empty re-read, and a deleted settings
  file, fall back to the defaults (safety L6: rare; deleting it is a reset);
  `is_client` misreads `herdr --session x <command>` (brief) and a session
  named `server` (safety L7); a jump that lands nowhere still counts as seen
  (nit); windows tabbed in a group count as visible (fit L4: knowing needs a
  Hyprland IPC refresh per decision); needs-you toasts have no limit outside
  Codex rows (fit L5: Cody's "needs-you always tells"); a toast from before a
  Herdr restart can name a new agent with the same pane id (safety C4);
  Overherd's updater doesn't carry the built-in's per-provider off switches
  (fit C6: README, use `usageAgents`); the fit reviewer's m3 (Codex day
  folder by time zone: unconfirmed which Codex uses).
- Costs of decided calls, stated (not reopened): a locked screen counts as
  "in view" (no away detection); a plugin reload forgets marks; without
  Herdr's integration every Herdr Claude shows twice (README).

#### Round 5 findings (2026-12-04, `~/Work/overherd-review/overherd-review5-{safety,fit}.md`)

No critical, no high: by the skill's stop rule the loop ends after these.
Shipped mutation set 106 of 106; the fit reviewer's own 16 of 32 (all 12 in
Model.js killed; survivors in service wiring, listed in its report).
- [x] V1 (medium) A fullscreen or maximized agent window counts as covered by
  itself, so on the monitor you're not using it's "not visible": false
  finished marks and toasts (both reviewers; Hyprland's maximize is a
  fullscreen mode). Fix: the window that is fullscreen or maximized
  (Quickshell's Wayland toplevel state, no process) isn't covered; a
  minimized one isn't shown.
  Fixed (68363be, `Model.windowRecord`). Node.
- [x] V2 (medium) An agent in a background tab of a visible terminal window
  counts as in view (safety M2). Accepted: telling tabs apart needs window
  titles, which round 1 dropped as unreliable; it doesn't touch Herdr.
  README limit.
  Accepted; README limit added.
- [x] V3 (low) A finish is judged by what's in view when the lookup answers,
  not when it finished (safety L1, reproduced). Fix: a decision keeps what
  was in view at its event.
  Fixed (a pending decision keeps `visible` from its event). Node.
- [x] V4 (low) A snapshot that read Herdr before a status event, landing after
  it, flips the status back for a moment: a second needs-you toast (safety
  L2). Fix: status events during a snapshot are laid over its result.
  Fixed (`statusDuringSnap`). Herdr suite: no published state flips back.
- [x] V5 (low) The window-open lookup looks only at marked agents, not
  told-only ones (safety L3). Accepted: a told-only Herdr agent with Herdr
  closed (woken by background jobs) would make every window opened while
  Herdr stays closed run a lookup.
  Accepted (reason above).
- [x] V6 (low) The update notice repeats on every plugin reload until the
  shell restarts (both). Fix: once per shell run (state kept in Registry.js,
  which a reload keeps).
  Fixed (`Registry.firstUpdateNotice`). Not testable without reloads.
- [x] V7 (low) Omarchy's usage updater runs with no time limit (safety L5).
  Fix: `timeout`.
  Fixed (`timeout 300`).
- [x] V8 (medium, honesty) The settings caption "Off: none are read" is false
  (fit): Grok's event logs (its state) and Codex's thread index are read
  with transcripts off. Fix: say what's read either way.
  Fixed (the caption names what's still read).
- [x] V9 (low) Omarchy's Agents widget on another bar (Transom) isn't seen,
  so two updaters run (fit). Accepted: README (`refreshUsage: never`).
  Accepted; README limit added.
- [x] V10 (low) Every panel open reads a transcript tail per Claude session,
  even where Earmark's exact numbers win (fit: ~34 processes at 16
  sessions). Fix: skip sessions whose Herdr row has Earmark's numbers.
  Fixed (`detailsSkip`). Widget: no tail for an Earmark-covered session on opening.
- [x] V11 (low) The bar slot jumps between one and two icon widths as the
  count comes and goes (fit). Cody's call (Omarchy's power widget does the
  same on its toggle).
  Cody (2026-12-05): keep it.
- [x] V12 (low) A plugin reload resets "waiting since" (fit). Accepted (as the
  marks: C3).
  Accepted.
- [x] V13 (low, tests) The widget suite flaked once in 8 under load: a click
  right after the settings file is deleted is refused (the in-place save
  guard). Fix: the suite waits for the reload.
  Fixed (`rmsettings` waits for the service to read the deletion).
- [x] V14 (honesty) Claims: README's live "2 vs 315" isn't in PLAN; "about 6
  processes" per panel open; "logs read as fixed-size tails" (Codex's index
  is size-capped, read whole); a stale "a stale map can only miss windows"
  comment; "two popular plugins"; README limits missing terminal tabs and
  the Herdr-window title rule.
  Fixed in CLAUDE.md, README, PLAN D2.
- [x] V15 (tests) Gaps worth closing from the fit reviewer's survivors: a Grok
  outside Herdr finishing, the updater off with usage bars off, the
  showWorking setting, the panel closing after a jump. The rest accepted
  (status-socket recovery timings, backoff against a flapping server, middle
  click, the cursor reset: low).
  Done: widget checks for a Grok outside Herdr finishing, the updater off with the bars off, the panel closing after a jump.
- Round 5 result (68363be): 10 of 10 new and retargeted mutants killed; the
  set is 113, all killed. The review loop ends (no critical or high).
- Weight (fit): Model.js has settled; Service.qml grew 471 -> 683 lines and
  22 -> 38 properties over rounds 1-4, the window lookup alone 7 fields and 3
  timers. Done (Cody's OK, 2026-12-05): `src/Windows.qml` holds the lookup,
  its kept answer, what's in view and Hyprland's events (127 lines); the
  service keeps the two decisions that need agents (`viewChanged`,
  `windowOpened`) and is 602 lines. No behaviour change: every suite green,
  the moved mutants retargeted and re-run.

### E. Live use

- [ ] E1 Installed on Cody's machine (2026-12-02, dotfiles 14c43f8), used
  for a few days, tuned. Round 1 of his feedback (2026-12-03), built: our
  mark on the bar (was a stock radar glyph) and in the panel header; the
  settings behind a gear (`g`) in their own view; the brand tile on
  notifications; Claude sessions outside Herdr titled by Claude's own
  title (`ai-title` in the transcript), not its derived name (`work-e0`); a
  "Use Herdr names" setting (default off; on names Herdr agents
  "Workspace · Tab" with model / effort / context under them, while agents
  outside Herdr keep their title). Cody confirmed the mark, the panel and
  the names live; a toast with the tile is still to be seen.

### Known gaps (decide before release)

Findings from live tests outside Herdr (2026-12-03: Grok 1.0.100, Codex
0.173 in a private tmux with every HERDR_* unset, so Herdr's own hooks did
nothing; one short session each is left in their histories):
- **Grok** has a live registry: `$GROK_HOME/active_sessions.json`, a list
  of `{session_id, pid, pid_start (= /proc stat field 22), cwd,
  opened_at}`, entry removed on exit. State streams to
  `sessions/<cwd, URL-encoded>/<id>/events.jsonl`: `turn_started` /
  `phase_changed` = working, `permission_requested` with no
  `permission_resolved` after it = blocked, `turn_ended` (outcome
  completed / cancelled) = idle. Title: `summary.json`
  (`generated_title`); model, effort: `summary.json` +
  `prompt_context.json` (`system_prompt_label`, e.g. "Grok 4.7"); exact
  context: `signals.json` (`contextTokensUsed / contextWindowTokens`);
  the pending command: the last `tool_call` in `updates.jsonl`
  (`rawInput.command`). Liveness, state, title and request without hooks.
- **Codex** has no live registry: its TUI starts an app-server daemon that
  holds an flock on `thread-writer-locks/<thread>.lock` and keeps running
  (and holding it) after the TUI exits, so lock files can't tell an open
  session. The rollout (`sessions/YYYY/MM/DD/rollout-<ts>-<thread>.jsonl`)
  has `task_started` / `task_complete` / `turn_aborted` but no record of an
  approval wait. Its terminal title has all three states: `<folder>`
  (fresh), `<braille spinner> <thread name> | <folder>` (working),
  `[ . ] Action Required | <thread name> | <folder>` (blocked),
  `<thread name> | <folder>` (idle). Outside Herdr that title is the
  terminal window's title, which Hyprland pushes as events; thread names
  are in `session_index.jsonl`.
- **Claude outside Herdr, "done":** Claude puts its own title in the
  terminal title, so "on screen" = the focused window's title contains the
  session's title (known when transcripts are read).

- [x] Codex and Grok outside Herdr (Cody: all four, 2026-12-03): built
  (GrokSessions, CodexWindows), offscreen-tested; live test pending.
  Caveat in the README: Codex outside Herdr needs a terminal that passes
  its title to the window (not inside tmux / zellij).
- [x] Codex / Grok row details from their own files: built (exact %).
- [x] "Finished, not seen" outside Herdr: built (Model.deriveDone); never
  guessed without a title (a side note, 2026-12-03); README says it needs
  Read agent transcripts on.
- [x] Live test with Cody (2026-12-03, after a shell restart): Grok and
  Codex outside Herdr in real terminal windows (needs-you with the request,
  working, idle, toasts, jump), and Claude outside Herdr finished-unseen
  (toast while elsewhere, cleared by clicking it). All passed.
### Findings fixed

- [x] Status race (2026-12-03): a status change between the snapshot that
  found a pane and its status subscription going live was lost until the
  agent's next change (it made "a status change arrives as an event" fail
  about one run in two). Confirmed in the code: the `agents` subscription's
  `subscription_started` was ignored. Now it takes one snapshot. Regression
  check: the gap widened to 1.5 s by a test-only `subscribeDelay`; with the
  fix removed on a scratch copy it fails every time.

- [x] Transcript reads had no single off switch (a side note, 2026-12-03):
  outside-Herdr titles were read in Earmark / Off details mode too. Now
  "Read Claude transcripts" (default on) gates every read; the details
  caption says what each mode reads. README must state it at release.

- [x] Test isolation (low; the 2026-12-03 test-rig audit): the three QML
  suites ran Quickshell on the user's real session bus, and
  `claude-sessions.test.sh` used the real HOME and XDG folders. Now sealed
  (CLAUDE.md, Working on it) and each suite asserts its seals; a planted
  "drop the private bus" on a scratch copy failed the check. Found doing it:
  the widget and Herdr-session suites started Quickshell through a shell
  function, so `$!` (and the idle-CPU checks) measured a sleeping subshell;
  they now measure Quickshell itself (0 ticks idle). Isolation check over
  `tests/run`: clean.

### Release prep (go-public)

- [x] What ships: the repo is the plugin folder, so every install gets
  `branding/alternatives/` (about 5 MB of rejected logos) and `spikes/`
  (`spikes/a3b-live/live.sh` drives a real desktop). Remove or move them
  before release (round 3, fit D4). Accepted (2026-12-04): Cody's released
  plugins (Kumiko, Locus) keep `branding/alternatives/` in the repo too; the
  spike scripts run only by hand.
- [x] T21: after `omarchy plugin update`, the old QML runs against the new
  helper until a shell restart. A version handshake or a "restart the shell
  to finish" notice, from the second release on. Done: `Model.VERSION`
  (compiled in) against manifest.json on disk; one notice 10 s later (a
  reload burst sends one). Node: the two match; widget: one notice.
- [x] The `i` key (fold idle agents) is shown nowhere (fit D5). Done (8fb2416, Cody's call): the IDLE header's tooltip names it.
- [ ] README written from the skeleton ("Why another?" kept factual)
- [ ] CLAUDE.md current: status, rules, platform facts, Credits
- [ ] Then run the `go-public` skill

## Testing

Spikes and tests use throwaway Herdr sessions and scratch Claude sessions in
scratch folders, never the user's live sessions. Never close or focus the
user's real tabs from a test. Offscreen tests follow the `omarchy-plugin`
skill's `testing.md` (no GUI windows on unseen workspaces).

## Log

- 2026-12-02: named, branded and set up after the agent-status review
  (`~/Work/agent-review/REPORT.md`).
- 2026-12-02: A1 done: Herdr's socket from QML directly works; one request
  or one subscription per connection; agent status needs per-pane
  subscriptions; idle cost zero.
- 2026-12-02: A2 done: Claude's session file states seen live; waitingFor is
  only a category.
- 2026-12-02: A3 Herdr half and A4 done (focus without a client sticks;
  usage labels vary). Waiting on Cody: A2b (show the question?), and a
  joint compositor test for A3b + A5.
- 2026-12-02: Cody's calls: show the waiting request (transcript tail),
  write fresh. A3b + A5 live with Cody: launch, cross-workspace raise, back
  across Herdr spaces/sessions, toast click all pass. Phase A done.
- 2026-12-02: phases B, C and D1 built: Model.js, Settings.js, HerdrSession,
  ClaudeSessions, Service, BarWidget, bin/overherd-jump, manifest; 6 suites
  pass (tests/run), zero CPU at idle in every offscreen suite.
- 2026-12-02: installed on Cody's machine for his live test (in place of
  Omarchy's Agents widget, which is only off the bar). First fixes from the
  live machine: snapshots through `herdr api snapshot` (no journal warning
  per Herdr event), no snapshot on workspace.updated, no start-up connect
  before the path is set, and a `details` setting (off / earmark /
  transcripts, Cody's call) so model and context work without Earmark.
  Then (Cody: "are we going nuts reading transcripts?"): details are read
  only while a panel is open, once on opening and per state change, never on
  a timer; the request tail is 256 KB; widget.test.sh logs every tail.
  Measured tail -c on an 86 MB transcript: 4.6 ms (seeks). Shell restarted
  22:34, live at 3f0796f, 6 agents seen. Next: Cody's live feedback, then
  D2/D3, then go-public.
- 2026-12-03: Cody's first live feedback built (E1 round 1). His
  feedback: the bar showed a generic icon; our mark was missing from the
  panel; settings crowded the panel; toasts had no icon; generated titles of
  sessions he didn't recognise; a Claude outside Herdr titled `work-e0`.
  Offscreen renders checked (mark at 16-80 px, the bar beside the old
  glyph, both panel views). Widget save checks made to wait for
  Quickshell's write (they read the file too early). Then, after his live
  look: "Use generated names" (default on) became "Use Herdr names"
  (default off), his call: turning titles off everywhere cost the sessions
  outside Herdr their only useful name. The omarchy-plugin skill now makes
  the QML mark a plan item (dotfiles 6d48f08).
- 2026-12-03/04: D3 strict review rounds 1-2 fixed and deployed (08e0cca):
  on screen = the window the jump would focus; Cody's lean call (no quiet
  toggle, no process ancestry, no Codex ownership; helper only at decision
  time); one finished toast until seen; toast text defanged; 51/51 mutants.
  S7 live: 15 Overherd processes in 10 min. Round 3 collected (one high on
  "seen"), not acted on.
- 2026-12-04/05: strict review rounds 3-5 fixed and closed (round 5: no
  critical or high): one "seen" rule (`Model.step`, `seenWhen`), the window
  lookup kept and moved into `src/Windows.qml`, Cody's window-open lookup,
  /clear in Herdr, fullscreen/maximized windows, toast clicks through the
  service, the update notice, the IDLE tooltip, MIT licence. Mutation set
  113 of 113. Installed at 8f72bd3; live after a shell restart. README edits
  wait for Cody's review. Next: E1 live use, then go-public.

