<h1 align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="branding/herdscope/lockup-dark.svg">
    <img alt="Overherd" src="branding/herdscope/lockup-light.svg" width="360">
  </picture>
</h1>

**Which of your coding agents need you, from the [Omarchy](https://omarchy.org)
bar:** a count of the agents waiting on you, the ones still working, and one
click to land on the right one, whether it runs in Herdr or in a plain
terminal, and whether Herdr's window is open, closed or on another workspace.

<p align="center">
  <img src="media/hero.png" alt="Overherd's bar icon showing 2, with its panel open: two agents under NEEDS YOU (one asking to run a command, one finished), three under WORKING, each with its model, effort and context %, the idle ones folded, and usage bars at the bottom" width="720">
</p>

Overherd sits in the bar and listens. When an agent stops to ask a question,
asks for a permission, or finishes while you're elsewhere, the icon shows it;
click the agent and you're there. (Overherd: it overhears your agents, and
it keeps watch over the herd.)

<p align="center">
  <img src="media/jump.gif" alt="Working in an editor; an agent asks to run a command, so a notification appears and the bar's count goes to 2; the panel opens with that agent first; Enter, and Herdr opens beside the editor on that agent's question" width="720">
</p>

## What you get

- **A count you can read from anywhere.** The icon shows how many agents
  need you: waiting on a question or a permission, or finished while you
  were elsewhere and not looked at yet. With nobody waiting, it shows how
  many are working. Herdr's window can be open, closed or on another
  workspace.
- **One click to the agent.** Click a row and Overherd focuses that agent
  in Herdr and raises Herdr's window, or opens one if none is open. An
  agent in a plain terminal gets its terminal window focused. Middle-click
  the icon to go straight to the most urgent one.
- **What it wants, before you switch.** A waiting agent's row shows the
  command it asks to run or the question it asks, where it runs (Herdr's
  workspace and tab, or its folder) and, when known, its model and how much
  of its context it has used.
- **The real context %, with [Earmark](https://github.com/cwilliams5/herdr-earmark).**
  Codex and Grok keep how full their context is in their own files, so
  their rows can show it (`Grok 4.7 · high · 31%`). Claude Code shows that
  number only in its own status line, so on its own Overherd can show a
  Claude's tokens in use (`Opus 5.5 · xhigh · 76k`), not the percentage.
  Add Earmark, a Herdr plugin that reads Claude's status line live and puts
  model, effort and context on Herdr's agent rows, and every agent in Herdr
  shows its real percentage (`Opus 5.5 · xhigh · 41%`), with no transcript
  read for it. Earmark also files closed sessions under their workspace to
  reopen with one key, suspends idle agents to free memory, and keeps a note
  for each workspace. Overherd works without it.
- **Notifications you can click, only when you can't already see the
  agent.** One per change, never one per monitor. A click lands you on the
  agent and counts as seeing it. An agent that keeps finishing in the
  background tells you once, until you've looked. Like any Omarchy
  notification, they wait in its history while you're away, so a "needs
  you" one says what kind of wait it is and where the agent runs, not the
  command it asks to run (that can hold a secret); the panel shows it, and a
  setting puts it in notifications too.

  <img src="media/toast.png" alt="An Overherd notification with its logo: an agent needs you, a permission prompt, and where it runs" width="480">

- **Claude Code, Codex and Grok, in Herdr or not.** Inside Herdr, every
  agent Herdr tracks. Outside it: Claude Code from its own session files,
  Grok from its own list of open sessions, Codex from its terminal
  window's title.
- **Your limits at a glance.** Compact usage bars under the list, from the
  same records Omarchy's Agents widget shows. Hover one for the exact
  percentage and when it resets.
- **Keyboard all the way.** Arrows and Enter in the panel, `g` for the
  settings, `i` to fold the idle agents, and a command to bind for "take me
  to whoever needs me most" ([Keys](#keys)).

## Why another?

The marketplace already has dozens of agent and Herdr plugins. Before
writing this one, we read the code of 67 of them (December 2026). None did
the whole job, and most had problems you can't see from a screenshot:

- **They keep checking.** Most re-read agent state on a timer, every 1.5 to
  5 seconds, forever, some starting 45 to 60 processes each time; one
  restarted about 80 processes a second whenever Herdr's server was down.
  On a laptop that's battery. **Overherd doesn't poll.** Herdr pushes every
  state change to it, and Claude Code rewrites a small state file only when
  its state changes. With nothing happening, Overherd starts nothing
  (apart from Omarchy's usage updater every 15 minutes, if you switch on
  Refresh usage while Omarchy's own Agents widget isn't on your bar).
- **They install hooks into Claude Code.** Several add hooks to
  `~/.claude/settings.json` that point into the plugin's own folder: delete
  the plugin without its uninstaller and every Claude session breaks, in
  ways that erase prompts or deny permissions. Others run a hook on every
  tool call in every session. **Overherd installs no hooks and never edits
  any agent's settings.** It reads the state Claude Code already writes for
  itself.
- **Some touch things they shouldn't.** One refreshes Claude's sign-in
  token itself and rewrites its credentials file while Claude is running;
  one pairs a phone that can then type into any agent over the network.
  **Overherd's own code never touches credentials, opens no network port,
  and writes nothing to Herdr; a click only moves Herdr's focus to the
  agent.** Its usage bars read the records Omarchy's own
  Agents widget already keeps; with that widget off your bar, Overherd
  runs Omarchy's own updater on the widget's schedule, only if you switch
  that on.
- **They see half the picture.** Monitors that read Herdr can't see a Claude
  session in a plain terminal. Monitors that use Claude hooks can't jump
  into Herdr, because Herdr's agents have no window of their own. Herdr's
  own pop-ups and sounds need its window: close it and they stop.
  **Overherd watches both, and works with Herdr's window closed.**
- **Many don't fit Omarchy 4.5.** Plenty draw black text on Qt 6.12; two
  popular ones send notifications in a form Omarchy 4.5 rejects, so they
  never appear. **Overherd is built on Omarchy 4.5 and tested on 4.5 and
  4.6** ([Resources](#resources) has the versions).

## Install

```bash
omarchy plugin add https://github.com/cwilliams5/omarchy-overherd --enable
```

When it asks where on the bar to put it, keep **right** (the default) or
pick any section. Click the icon for the panel; the gear (or `g`) opens the
settings.

**Using Claude Code, Codex or Grok inside Herdr?** Herdr's integration for
each should be installed. From Omarchy 4.6, an agent that Omarchy installs
for you gets it then; for one you installed yourself, or before 4.6:

```bash
herdr integration install claude
herdr integration install codex
herdr integration install grok
```

That's Herdr's own hook, which Herdr adds to that agent's settings and keeps
up to date (Overherd itself adds none). It lets
Herdr report each agent's session id, which is how Overherd knows a Herdr
agent and a Claude or Grok session are the same one (without it each shows
twice), and how it finds a Codex's or Grok's own files for its model and
context use.

**Omarchy's own Agents widget** can stay on the bar: Overherd then leaves
the usage updates to it. Or turn it off (`omarchy plugin disable
omarchy.agents`) and switch on **Refresh usage** in Overherd's settings:
Overherd then keeps the usage bars fresh by running Omarchy's own updater
on that widget's schedule (off by default: it asks each provider with your
stored sign-in). Providers switched off in that widget are skipped, as the
widget skips them; `usageAgents` ([Settings](#settings)) narrows it
further. Its full detail (accounts, sign-in, history) is one
`omarchy plugin enable omarchy.agents` away.

**Dependencies:** none beyond Omarchy 4.5 or later (Herdr, Python 3 and Quickshell
ship with it), and whichever of Claude Code, Codex and Grok you use. Only
for development: `node`.

**What it changes:** only its own settings file,
`~/.config/omarchy/overherd.json`, written when you change a setting in its
panel (swapped in for the file in one step, and only if nothing else saved
it since Overherd read it: another program's save is never written over;
in the rare case that two others save at that same moment, the version in
between is kept beside it as a `.conflict-` file; and only into the file
the panel showed: if a dotfile manager re-points its link, or the file is
replaced, made or removed in the meantime, the change isn't saved and the
panel shows the file as it is now). Overherd never deletes a version of
it: each one a save replaces stays beside it as a hidden
`.overherd.json.kept-<date>-<time>-…` file (beside the link's target, for a
link), so an editor that still had it open loses nothing. Remove them when
you like: `rm ~/.config/omarchy/.overherd.json.kept-*`. The file keeps its
mode. And one private file of
random bytes,
`$XDG_RUNTIME_DIR/overherd/click-salt`, which keeps its notifications'
clicks from naming your sessions (gone at reboot). It never edits any agent's settings or hooks, Herdr's config, your
Hyprland config or `shell.json`. While it runs, a click moves Herdr's focus
to the agent and focuses a window, notifications go to Omarchy's
notification center like any app's, and, with Refresh usage on and
Omarchy's Agents widget off, Omarchy's usage updater refreshes Omarchy's
usage records, as that widget would (on Omarchy 4.5 it can also switch accounts: see
[Privacy and security](#privacy-and-security)).

## Uninstall

```bash
omarchy plugin remove io.github.cwilliams5.overherd
```

Then, to forget your settings: `rm ~/.config/omarchy/overherd.json`. If you
turned Omarchy's Agents widget off, `omarchy plugin enable omarchy.agents`
brings it back. Herdr's integrations belong to Herdr; keep them, or remove
them with `herdr integration uninstall claude` (and `codex`, `grok`).

## Keys

Overherd never binds keys itself. To jump to the agent that needs you most,
add a line like this to `~/.config/hypr/bindings.lua`:

```lua
o.bind("SUPER + ALT + A", "Overherd: go to the agent that needs me", "omarchy-shell io.github.cwilliams5.overherd.control focusUrgent")
```

## Resources

Nothing polls. Herdr and Claude Code push their changes, so with nothing
happening Overherd starts no process and uses no CPU. Measured:

- **Live,** on a bar with 7 agents, a quiet 10 minutes (the shell's child
  processes sampled 50 times a second, so anything under about 20 ms can
  be missed): **2 Overherd processes** (one notification, one usage
  update), against 361 from the other plugins on that bar. What each agent
  change costs is counted exactly in the rig, below.
- **In a test rig** with 16 Herdr agents and 2 Claude sessions outside
  Herdr, every process counted: idle for 5 minutes, panel closed or open,
  no process of its own (Omarchy's usage updater once, with Refresh usage
  on and its widget off the bar) and 0.00 s of CPU. 24 Herdr status changes in 2
  minutes: one window lookup (a finish in the tab Herdr shows; background
  tabs need none), no Herdr snapshots, 0.15 s of the shell's CPU plus
  0.38 s in the short processes it started (seven notifications, the
  lookup). A Claude session changing state 12 times in a minute (its
  session file rewritten each time, as Claude does when a turn starts and
  ends): each change read once or twice through the bounded read (a short
  Python process, about 30 ms of CPU), each finish one window lookup;
  0.12 s of the shell's CPU plus 1.6 s in those processes.
- **Opening the panel:** one Herdr snapshot per session, and one short
  transcript read per Claude session whose numbers don't come from Earmark
  (two short processes each: `timeout` and the bounded read).
- Overherd runs inside the shell's own process: it has no memory of its own
  to report.

**Tested with** Omarchy 4.6.1 (Hyprland 0.57.2, Qt 6.12.1) and 4.5.0
(Hyprland 0.56.2, Qt 6.12.0), Lua config, Quickshell 0.3.2, Herdr 0.9.5,
Claude Code 2.1.346, Codex 0.173 and Grok 1.0.100, on a HiDPI laptop at 2x.

## Privacy and security

Overherd opens no network port, and its own code sends nothing anywhere.
The one thing that can reach the network is Omarchy's own usage updater,
which Overherd runs only if you switch on Refresh usage (off by default),
and only while Omarchy's Agents widget is off your bar (see below).

- **Always read** (the agents' state, not what they say): Herdr's socket
  (events and snapshots), Claude Code's session files
  (`~/.claude/sessions`), Grok's list of open sessions and its sessions'
  event logs, Codex's window titles and its thread index, Omarchy's usage
  records. To tell which window an agent is in, `bin/overherd-jump where`
  walks `/proc` (process names, command lines, and the environment of
  `herdr` processes, to tell your Herdr clients apart from another
  user's), only when a decision needs it.
- **How files are read:** never loaded whole into the shell. Every file
  goes through `bin/overherd-read` under a timeout: a regular file only
  (a FIFO, a device or a folder is refused without being opened, and a
  file is opened non-blocking and checked again once open), at most a cap
  per file (64 KB for the settings, 256 KB for most agent files) and a
  total per batch; what Overherd parses is exactly what that read
  returned. Its file names reach it in its environment, never its
  arguments: a transcript's path names the agent's working folder, and
  other accounts can read a process's arguments. A file caught while
  another program rewrites it keeps what was last read. Files that grow with use (transcripts, event
  logs, Codex's thread index) are read only as fixed-size ends. Herdr's
  answers are capped at 16 MB and its socket lines at 1 MB.
- **Read with "Read agent transcripts" on** (the default): the end of an
  agent's own files (Claude's transcript, Codex's rollout, Grok's session
  files) for the request it's waiting on, its title, and its model and
  context use. Fixed-size tails, read when an agent starts waiting, when one
  outside Herdr finishes, and while the panel is open; never on a timer.
  Turn it off and nothing of what agents say is read.
- **Never:** hooks, agent settings, credentials, network listeners, writes
  to Herdr (a click only moves Herdr's focus).
- **Omarchy's usage updater:** only with **Refresh usage** switched on
  (off by default), and only with Omarchy's Agents widget off your bar
  (your `shell.json` shows a bar without it; with no `shell.json`, or one
  it can't read, it counts as there, as on Omarchy's default bar), Overherd
  runs Omarchy's own `omarchy-agent-usage-update` on that widget's schedule
  (every 15 minutes; every 3 near an account switch when you have several
  accounts). Like the widget, it reads each provider's stored sign-in,
  asks the provider for your limits; on Omarchy 4.5 it can also switch
  accounts near a limit (from 4.6 it offers the switch in a notification).
  Providers switched off in that widget are skipped (`--except`), as the
  widget skips them.
- **Notifications** are plain text: anything Omarchy would show as markup
  or a link is defanged with lookalike characters. By default a "needs you"
  one never contains what the agent asks (see the setting). `bin/overherd-jump
  notify` sends them to the notification server over D-Bus, as
  `omarchy-notification-send` would, but with the agent's title and request
  passed in its environment: a process's arguments are readable by every
  account on the machine, its environment only by yours. The same goes for
  the jump's titles and workspace names. A notification's click carries an
  opaque handle (a hash salted with the private file above), not your
  session's name or id. They stay in Omarchy's history like any other
  notification.
- **Logs:** nothing beyond Quickshell's own warnings.

## Known limits

- **Codex outside Herdr is found by its terminal title.** Codex keeps no
  list of open sessions, so Overherd recognises a Codex window by the title
  Codex gives it ("Action Required" when it waits on you). That needs a
  terminal that passes the program's
  title to its window, as most do. A Codex running inside tmux or zellij
  outside Herdr isn't seen. Inside Herdr, Codex is covered like any agent.
- **"Seen" means its window is in view, not that you looked.** An agent
  counts as seen while its window is visible (on a workspace showing on any
  monitor), or, with the setting on Focused, only while it's the window you're
  using. Overherd can't tell whether you're at the computer: an agent that
  finishes in view while you're away gets no toast and no "finished" mark.
- **A terminal's tabs look like one window.** An agent in a background tab
  of a visible terminal window counts as in view; Overherd can't see which
  tab a terminal shows. (Herdr's own tabs are told apart.)
- **"Finished, not seen" outside Herdr needs the agent's own terminal
  window.** In tmux or zellij outside Herdr Overherd can't tell which window
  shows the session, so it doesn't mark it finished rather than guess. In an
  editor's built-in terminal, the editor's window counts. In a terminal that
  keeps several windows in one process, it picks the session's window by
  the session's own title, which needs Read agent transcripts on, and
  Herdr's window by Herdr's own title (`<host>: <workspace>`, its default
  `ui.window_title`).
- **Herdr's own pop-ups show too while Herdr's window is in front.** Herdr
  pops up its own notices inside its window; Overherd's desktop toasts come
  either way (they wait in Omarchy's history if you're away). If you'd
  rather have only Overherd's, turn Herdr's off in its config
  (`ui.toast.delivery = "off"`).
- **Claude and Grok in Herdr need Herdr's integration for them**
  (`herdr integration install claude`, and the same for `grok`), so Herdr
  reports each session's id and Overherd can match the two. Without it, a
  Claude or Grok running in Herdr shows twice.
- **A Herdr agent's title in a toast can be a few turns old.** Herdr doesn't
  push title changes, so Overherd uses the title from its last read of
  Herdr (any change to Herdr's workspaces, tabs or panes, or opening the
  panel, refreshes it).
- **A window titled like Codex is listed as Codex.** Overherd can't ask
  Codex which windows are its own, so any window with Codex's title format
  gets a row. A notification or a jump for it happens only when a `codex`
  process runs in that window's terminal.
- **A crashed agent shows until you open the panel.** Overherd doesn't poll,
  so a Claude or Grok killed without cleaning up is noticed when the panel
  opens.
- **Agent folders set only in a shell's startup file aren't seen.**
  `CLAUDE_CONFIG_DIR`, `GROK_HOME` and `CODEX_HOME` are read from the
  desktop session's environment. An agent installed after Overherd started
  is seen after the next shell restart. For the same reason, a second
  account's Claude or Grok outside Herdr may not be seen: Omarchy's account
  switching can run it with its own folder. In Herdr it shows like any agent,
  and a second account's Codex is found by its window's title.
- **A click runs `hyprctl dispatch`,** which clears `hyprctl configerrors`.
- **Omarchy's Agents widget on another bar isn't seen.** Overherd checks
  Omarchy's own bar layout; with that widget on another plugin's bar
  (Transom, say), leave Refresh usage off so its updater runs once.
- **From Omarchy 4.6, a fullscreen window holds notifications back:** they
  go straight to Omarchy's history, still clickable, like any app's (only
  urgent alarms get through).
- **Herdr started for the very first time after the shell** (its folder
  didn't exist yet) is found when the panel next opens. Every later start,
  including at login, is found at once.

## Built on

- [Herdr](https://github.com/herdrdev/herdr) (Apache-2.0): its socket API
  and event stream are what Overherd reads.
- [Omarchy](https://omarchy.org)'s built-in Agents widget: the usage records
  and the updater that writes them.
- [Transom](https://github.com/cwilliams5/omarchy-transom) (MIT, the same
  author): the settings writer, swapping a file in only if it's unchanged.
- Ideas, no code, from the plugins read before writing this one:
  [Herd](https://github.com/cgranier/omarchy-herd) (strict id checks, a
  NEEDS YOU section, one notification sender across monitors),
  [omaherdr](https://github.com/njpatel/omaherdr) (an event-driven Herdr
  helper), [omarchy-herdr](https://github.com/Majkelll/omarchy-herdr)
  (finding Herdr's window through the process tree),
  [omarchy-herdr-dot](https://github.com/drewdunne/omarchy-herdr-dot) (an
  agent counts as seen once in view),
  [Udder](https://github.com/stappmus/Udder) (notify only when Herdr isn't
  showing it), [Signpost](https://github.com/TammyX44/Signpost) (the alert
  recipe),
  [omarchy-claude-sessions](https://github.com/Edward-Kulyk/omarchy-claude-sessions)
  (watching Claude's session files without polling),
  [omarchy-claude-pulse](https://github.com/iammhador/omarchy-claude-pulse)
  and [omarchy-clawdius](https://github.com/cybercivizen/omarchy-clawdius)
  (reading Claude's session registry),
  [omarchy-everything](https://github.com/brianblakely/omarchy-everything)
  (the jump chain) and
  [omarchy-agent-watcher](https://github.com/5d0tal1gat0r/omarchy-agent-watcher)
  (its waiting / done / seen model).

---

## Panel keys and commands

The panel: arrows move, Enter jumps to the agent (or toggles a setting),
`g` switches between the agents and the settings, `i` folds or unfolds the
idle agents, Esc goes back or closes. On the bar icon, a middle-click jumps
to the most urgent agent.

Commands to bind (see [Keys](#keys) for a `bindings.lua` line):

| Command | Does |
|---|---|
| `omarchy-shell io.github.cwilliams5.overherd.control focusUrgent` | Jump to the agent that needs you most: one waiting on you before one that finished, the longest waiting first |
| `omarchy-shell io.github.cwilliams5.overherd toggle` | Open or close the panel |
| `omarchy-shell io.github.cwilliams5.overherd.control refresh` | Look at every source again (never needed in normal use) |
| `omarchy-shell io.github.cwilliams5.overherd.control state` | The current agents as JSON, read-only |

## Settings

In the panel behind the gear, or by hand in
`~/.config/omarchy/overherd.json` (hand-editable, so dotfile managers can
track it). The file holds only what differs from the defaults. A broken file
is never saved over: Overherd says so in the panel and, at start-up, runs on
safe defaults with notifications and transcript reads off until it's fixed.

<p align="center">
  <img src="media/settings.png" alt="Overherd's settings view: rows, agent transcripts and notifications" width="420">
</p>

| In the panel | Key | Default | What |
|---|---|---|---|
| Use Herdr names | `herdrNames` | `false` | Name Herdr agents by workspace and tab instead of their own title, with model and context under it. Agents outside Herdr keep their title. |
| Off / Earmark / Transcripts | `details` | `"transcripts"` | What rows show under the name: `"off"`, `"earmark"` (only what [Earmark](https://github.com/cwilliams5/herdr-earmark) reports in Herdr) or `"transcripts"` (Earmark's when it reports, else read from each agent's own files while the panel is open). |
| Read agent transcripts | `readTranscripts` | `true` | The one switch for every read of what agents say (requests, titles, details). Off: rows fall back to folder names and the kind of wait. |
| Show what a waiting agent asks | `showRequests` | `true` | Show the command or question a waiting agent asks. |
| When an agent needs you | `notifyBlocked` | `true` | A notification when an agent starts waiting on you. |
| When an agent finishes | `notifyDone` | `true` | A notification when an agent finishes while you can't see it. |
| With what the agent asks | `notifyRequests` | `false` | Put the command or question itself in a "needs you" notification. Off, it says only the kind of wait (permission, a question) and where. Notifications stay in Omarchy's history. |
| Visible / Focused | `seenWhen` | `"visible"` | When an agent counts as seen: `"visible"` (its window is on a workspace shown on any monitor) or `"focused"` (only the window you're using). Seen agents get no notification and aren't marked finished. |
| Usage bars | `showUsage` | `true` | The compact usage bars under the list. |
| | `usageAgents` | `[]` | Which agents' usage to show and refresh, e.g. `["claude"]`; empty: every one with limits. |
| Refresh usage | `refreshUsage` | `"never"` | Run Omarchy's usage updater, which asks each provider for your limits with its stored sign-in: `"never"` (off), `"auto"` (on: only while Omarchy's Agents widget isn't on the bar) or `"always"`. Providers switched off in that widget are skipped. |
| | `showWorking` | `true` | With nobody waiting, the icon shows how many agents are working. |

## How it works

- **Herdr:** one long-lived connection per running Herdr session for its
  lifecycle events and one for its agents' status changes, both pushed by
  Herdr. A snapshot (one short `herdr api snapshot`) only after a change to
  workspaces, tabs or panes, or when the panel opens. Reconnects back off up
  to a minute.
- **Outside Herdr:** Claude Code rewrites a small state file per session
  when its state changes; Grok keeps a list of open sessions and an event
  log per session; Codex puts its state in its window's title, which
  Hyprland announces. Overherd watches those files and Hyprland's events.
- **Seen:** an agent counts as seen when a window the jump would land on is
  in view (and, in Herdr, its tab is the one Herdr shows). Which windows are
  an agent's comes from the jump's own `/proc` walk, run only when a
  decision needs it: an agent finished, or a notification is due.
- **The jump:** `bin/overherd-jump` asks Herdr to focus the agent
  (`herdr agent focus`), then focuses the window of a Herdr client attached
  to that session, or opens one; outside Herdr it focuses the agent's
  terminal window.

## Developing

`tests/run` runs every suite (a few minutes): node tests for the pure logic
(`tests/model.test.js`, `tests/settings.test.js`) and offscreen suites that
run the real service and widget in Quickshell against throwaway Herdr
servers, scratch homes and stand-in commands, on a private D-Bus, never your
desktop or your Herdr sessions. `node tests/mutate.js` plants known bugs and
checks a suite catches each one (`tests/mutations.json`). `CLAUDE.md` has the
design rules and the platform facts they rest on.

## License

MIT. See [LICENSE](LICENSE).
