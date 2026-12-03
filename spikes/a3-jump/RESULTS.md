# Spike A3: the jump chain (2026-12-02)

## Herdr half: done (`./run.sh`, a throwaway server, a client in a private tmux)

- **`done` needs no client:** an agent that goes from `working` to `idle`
  while not focused becomes `done`, with no client attached at all.
- **`agent focus <pane>` works with no client attached:** Herdr's focused
  workspace and pane move to it, and a `done` agent becomes `idle` (seen).
  The reply includes the agent record.
- **A client that attaches afterwards lands on that agent:** the focus held
  after a client attached. So "focus, then open a client if none is open"
  lands on the right agent.
- A fresh config shows Herdr's first-run onboarding box in the client; a
  real user's config won't.

## Window half: lookup verified read-only; the dispatch is still to test

- Read-only on a live desktop: walking up from a `herdr` client process
  (`/proc/<pid>/stat` parent ids) reaches the terminal process that owns its
  Hyprland window (`hyprctl clients -j` `pid`). Here: `herdr <- ghostty`,
  one window, class `TUI.tile`, title `Herdr: <workspace>`.
- **Single-instance terminals** (Ghostty with `--gtk-single-instance=true`)
  can own several windows with one pid: pick the window whose title starts
  with `Herdr:` (Herdr sets it), not just the first window of that pid.
- **Not yet tested:** dispatching focus to that window (Hyprland switches
  workspace), launching a client when none is open (Omarchy's TUI launcher),
  and focusing a plain terminal's window from a Claude pid. These touch the
  compositor: test them in a nested Hyprland or live with the maintainer,
  never silently on the live desktop.
