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
- [ ] A2b Ask Cody: show the waiting question itself (read the tail of that
  session's transcript, on demand, only while it waits)? Default if no
  answer: category only.
- [ ] A3 Jump chain: `agent.focus` + raising the client window found
  through the process tree; with no client, launching one (does it land on
  the focused pane?); a non-Herdr Claude window found from its pid.
- [ ] A4 Usage: read the records; who runs `omarchy-agent-usage-update`
  when the built-in widget isn't on the bar; cadence and cost.
- [ ] A5 Notifications: `omarchy-notification-send` with `--exec` last, the
  click runs the jump; suppressed when the agent is on screen.
- [ ] A6 Decide what (if anything) to take from Herd, now that A1-A5 show
  what's needed. Record it in Credits.

### B. Core

- [ ] B1 Service (one instance): Herdr session discovery, per session the
  three roles from A1 (`life`, `agents` rebuilt on pane-set change, a fresh
  connection per snapshot), backoff reset only after a stable connection,
  a rejected `agents` subscription triggers a snapshot (not a retry),
  reconcile on (re)subscribe and on `events_lost`.
- [ ] B2 Claude source: watch the sessions folder, parse safely (bounded,
  untrusted), drop stale entries, skip sessions Herdr already reports (match
  by pid).
- [ ] B3 Model: one list of agents with state (blocked, done-unseen,
  working, idle, suspended), location, title, waiting text, model/context
  tokens if present; urgency order.
- [ ] B4 Bar widget: needs-you count, working count dim, optional usage
  ring; plain text everywhere; `Commons.Color`.
- [ ] B5 Panel: NEEDS YOU / WORKING / IDLE (folded) rows; click to jump.
- [ ] B6 Settings file per the `omarchy-plugin` skill's rules.
- [ ] B7 IPC: `focusUrgent` (jump to the most urgent agent) and a panel
  toggle, for users to bind.

### C. Notifications and usage

- [ ] C1 Notifications: on blocked / done transitions after a start-up
  baseline; only when not on screen; one sender; click jumps; settings to
  turn each kind off.
- [ ] C2 Usage bars: Claude 5 h / week with pace; other agents' rows when
  their records have limits; hide on unknown `schemaVersion`.

### D. Quality

- [ ] D1 Offscreen widget and service tests (the `omarchy-plugin` skill's
  `testing.md`), stand-in `herdr` socket and session files.
- [ ] D2 Idle cost measured: zero spawns per minute with nothing changing;
  CPU with 15+ agents.
- [ ] D3 Strict review (the `strict-review` skill) until clean; mutation
  checks.

### E. Live use

- [ ] E1 Installed on Cody's machine (dotfiles plugin list), used for a
  few days, tuned.

### Release prep (go-public)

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
  only a category. Next: A3 (jump chain).
