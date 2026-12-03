# Spikes A3b + A5, live with the maintainer (2026-12-02)

Run on the real desktop with the maintainer watching, using a throwaway
Herdr server and its own client window (app id `org.omarchy.overherd-test`);
the maintainer's real Herdr was touched only for test B (focus back to the
session running the test, at his invitation). Scripts: `live.sh` (steps),
`wait-and-jump.sh` (waits for the user to leave a workspace, then jumps).

## Results: all passed

- **No client open (A3b launch):** `agent focus bravo`, then launch a client
  with `omarchy-launch-tui --app-id=... <herdr command>`: the window opened on
  the current workspace, focused, showing bravo.
- **Client open, same workspace:** `agent focus alpha` switched the open
  client's view at once (its window title followed).
- **Cross-workspace (A):** with the user on another workspace (Main, in a
  browser), focusing the client window's address made Hyprland switch to the
  window's workspace and focus it, showing the agent.
- **Across Herdr spaces and sessions (B):** with the user's real Herdr on a
  different space's pane, `herdr agent focus <this pane>` plus focusing the
  real Herdr window brought the user back to that exact session.
- **Notification click (A5):** `omarchy-notification-send --app-name Overherd
  -u normal "<headline>" "<body>" --exec <program> <args...>`; the click ran
  the program (the jump) within a second.

## Facts learned

- **Focus a window** the way Omarchy's `omarchy-launch-or-focus` does:
  `hyprctl dispatch "hl.dsp.focus({ window = \"address:<addr>\" })"`, falling
  back to `hyprctl dispatch focuswindow address:<addr>`. Hyprland switches
  workspace by itself.
- **`omarchy-launch-tui` stays attached until the terminal exits** (it
  `exec`s `setsid uwsm-app ...`): launch it detached (`setsid -f ... &`), or a
  caller waiting on it hangs.
- **Herdr's default window title is `<hostname>: <workspace label>`;** a user
  config can change it (e.g. `Herdr: <workspace>`). Don't recognise the
  client window by title; use the process tree, and for a single-instance
  terminal owning several windows, compare titles with the focused Herdr
  workspace label.
- **Identify a client by its process,** not its window: a `herdr` process
  without `server` in its arguments; the window is its nearest ancestor that
  owns a Hyprland window.
- **`omarchy-notification-send` order:** options, headline, description,
  then `--exec` with the program and its arguments as separate words, last.
  It also supports `--action <label> <program> [words...]` buttons and
  `--transient` (kept out of history).
