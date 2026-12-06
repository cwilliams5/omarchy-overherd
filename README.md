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

<!-- media/hero.png: the bar icon with "2" lit, the panel open: NEEDS YOU
(one blocked on a permission, one finished and unseen), WORKING, IDLE folded,
compact usage bars at the bottom. -->

Overherd sits in the bar and listens. When an agent stops to ask a question,
asks for a permission, or finishes while you're elsewhere, the icon shows it;
click the agent and you're there. (Overherd: it overhears your agents, and
it keeps watch over the herd.)

> In development. Not released yet.

## What you get

<!-- One bullet per feature, each with what it does for you. Fill in as
features land. Candidates from the plan: -->

- **A glance that works from anywhere.** <!-- needs-you count, working
  count, Herdr closed or open -->
- **One click to the agent.** <!-- focuses it in Herdr and raises or opens
  Herdr's window; focuses a plain terminal's window -->
- **Notifications you can click,** only when you can't already see the
  agent. <!-- never doubled across monitors; "see" = its window visible on any
  monitor, or only focused (setting); clicking one counts as seeing it -->
- **Claude, Codex and Grok, in Herdr or out of it.** <!-- Codex outside Herdr by its window title; Grok by its own session registry -->
- **Your limits at a glance.** <!-- compact usage bars from Omarchy's own
  records -->
- **A key for "take me to whoever needs me most".** <!-- you bind it -->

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
  (apart from Omarchy's usage updater every 15 minutes, when Omarchy's own
  Agents widget isn't on your bar to run it).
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
  Agents widget already keeps; when that widget isn't on your bar, Overherd
  runs Omarchy's own updater on the widget's schedule.
- **They see half the picture.** Monitors that read Herdr can't see a Claude
  session in a plain terminal. Monitors that use Claude hooks can't jump
  into Herdr, because Herdr's agents have no window of their own. Herdr's
  own pop-ups and sounds need its window: close it and they stop.
  **Overherd watches both, and works with Herdr's window closed.**
- **Many don't fit Omarchy 4.5.** Plenty draw black text on Qt 6.12; two
  popular ones send notifications in a form Omarchy 4.5 rejects, so they
  never appear. <!-- Overherd: tested on 4.5 / Qt 6.12; versions in
  Resources -->

<!-- Keep this section factual and unnamed: patterns, not plugins. Each
claim is backed in the review (kept outside the repo). Re-check the numbers
before release. -->

## Install

<!-- omarchy plugin add ... ; where the icon goes; what it needs (Herdr
optional? Claude optional?) -->

## Keys

Overherd never binds keys itself. To jump to the agent that needs you most,
add a line like this to `~/.config/hypr/bindings.lua`:

```lua
o.bind("SUPER + ALT + A", "Overherd: go to the agent that needs me", "omarchy-shell io.github.cwilliams5.overherd.control focusUrgent")
```

## Settings

<!-- ~/.config/omarchy/overherd.json: what each setting does, its default.
Notifications on/off per kind, sources, usage bars. -->

## Resources

<!-- Measured (docs/PLAN.md D2, a sealed rig with 16 Herdr agents and 2
Claude sessions outside Herdr): nothing changing, panel closed or open:
0 processes and 0.00 s CPU, apart from Omarchy's usage updater (15 min,
only when its own widget isn't on the bar). 24 status changes in 2 minutes:
one window lookup (a finish in the tab Herdr shows; background tabs need
none), no snapshots, 0.05 s of the shell's CPU plus 0.04 s in the lookup.
Opening the panel: a Herdr snapshot per session, and for each Claude session
whose numbers don't come from Earmark one transcript tail (two short
processes: timeout and tail). Live, 10 minutes with 9
agents (a read-only 50 Hz sample, so processes under ~20 ms can be missed;
the code before round 3, re-measure at release): 2 Overherd processes
against about 315 from the other plugins. Overherd
runs inside the shell's own process (no memory of its own to report).
"Tested with" versions. -->

## Privacy and security

<!-- What it reads, always (state, not transcripts): Herdr's socket,
~/.claude/sessions, Grok's active_sessions.json and event logs, Codex's
window titles and thread index, /proc (which window an agent runs in, via
overherd-jump where, including /proc/<pid>/environ of herdr processes to
tell your own Herdr clients apart), Omarchy's usage records. With "Read agent
transcripts" on: the ends of Claude transcripts, Codex rollouts and Grok
session files, never on a timer. Never: hooks, agent settings, credentials
(its own code), listeners, writes to Herdr. Say plainly: with Omarchy's
Agents widget off the bar, Overherd runs Omarchy's usage updater on that
widget's cadence (every 15 min; 3 near an account switch with several
accounts), which reads each provider's stored
sign-in, calls its API and can switch accounts, as the widget does;
"refreshUsage": "never" turns it off. Toasts: plain text (anything that
Omarchy would render as markup or a link is defanged with lookalike characters),
kept in Omarchy's history like any toast. Logs: nothing beyond Quickshell's
own warnings. -->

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
<!-- Install should lead with this: on a stock setup it's the difference
between one row per agent and two. Also there: usageAgents to limit which
providers Omarchy's updater asks (the built-in widget's per-provider off
switches don't carry over once it's off the bar). -->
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
  gets a row; its toast only jumps to that window.
- **A crashed agent shows until you open the panel.** Overherd doesn't poll,
  so a Claude or Grok killed without cleaning up is noticed when the panel
  opens.
- **Agent folders set only in a shell's startup file aren't seen.**
  `CLAUDE_CONFIG_DIR`, `GROK_HOME` and `CODEX_HOME` are read from the
  desktop session's environment. An agent installed after Overherd started
  is seen after the next shell restart.
- **A click runs `hyprctl dispatch`,** which clears `hyprctl configerrors`.
- **Omarchy's Agents widget on another bar isn't seen.** Overherd checks
  Omarchy's own bar layout; with that widget on another plugin's bar
  (Transom, say), set `"refreshUsage": "never"` so its updater runs once.
- **Herdr started for the very first time after the shell** (its folder
  didn't exist yet) is found when the panel next opens. Every later start,
  including at login, is found at once.

## Built on

<!-- From CLAUDE.md's Credits: Herdr's socket API, Omarchy's Agents usage
records, Herd (MIT) if its code is used, and the ideas borrowed. -->

## License

MIT. See [LICENSE](LICENSE).
