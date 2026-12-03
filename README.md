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
- **Notifications you can click,** only when the agent isn't already on
  screen. <!-- never doubled across monitors -->
- **Claude in or out of Herdr.** <!-- Codex and Grok through Herdr -->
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
  its state changes. With nothing happening, Overherd does nothing.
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
  **Overherd never touches credentials, opens no network port, and never
  writes to Herdr.** Its usage bars read the records Omarchy's own Agents
  widget already keeps.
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
-- TODO: the real command once it exists
o.bind("SUPER + ALT + A", "Overherd: go to the agent that needs me", "omarchy-shell io.github.cwilliams5.overherd.control focusUrgent")
```

## Settings

<!-- ~/.config/omarchy/overherd.json: what each setting does, its default.
Notifications on/off per kind, sources, usage bars. -->

## Resources

<!-- Measured: spawns per minute with nothing changing (target 0), CPU with
15+ agents, memory. "Tested with" versions. -->

## Privacy and security

<!-- What it reads (Herdr's socket, ~/.claude/sessions, Omarchy's usage
records), what it never does (hooks, settings, credentials, listeners,
writes to Herdr), what it shows (agent titles and questions as plain text),
what it logs. -->

## Known limits

<!-- e.g. Claude outside Herdr: no "finished but unseen" (Claude doesn't
record it); Codex/Grok outside Herdr not covered yet. -->

## Built on

<!-- From CLAUDE.md's Credits: Herdr's socket API, Omarchy's Agents usage
records, Herd (MIT) if its code is used, and the ideas borrowed. -->

## License

<!-- Chosen at release. -->
