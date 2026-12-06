#!/bin/bash
# A hidden, sealed nested Hyprland for the README's media (media/make/rig.sh
# starts it): the omarchy-plugin skill's template (testing.md, "Sealing a
# test"), with the bus config the test suites use (tests/nested-bus.conf)
# and every HERDR_* variable dropped from what `run` starts (this may run
# inside Herdr, whose variables would point `herdr` at the real server).
#
# It draws to two virtual monitors nobody sees, from a host window on a
# hidden special workspace that never takes focus. Sealed four ways, so
# nothing in it reaches the real session:
#   1. its own D-Bus, which starts nothing (nested-bus.conf: no service folders)
#   2. its own HOME and XDG folders ($state/home), fresh at every start
#   3. `nested.sh run` hands the same bus and home to what the test starts
#      from outside (a Quickshell, a listener); start refuses without them
#   4. stop ends only this rig's processes: by recorded PID, then by the
#      scratch HOME in /proc/<pid>/environ; never by name or display
# (Why: unsealed copies of the first version crashed the Hyprland portal 41
# times, stopped the real document portal and killed the real accessibility
# bus. Learned from mitschabaude/omarchy-alt-tab's tests/hidden-desktop.sh,
# then Latch, Kumiko and the dotfiles type-ahead test.)
#
#   nested.sh start          start it (NESTED_MODE=1920x1080, NESTED_SCALE=1;
#                            NESTED_EXTRA_LUA=<file> appended to its config)
#   nested.sh run CMD...     run CMD with its sealed environment
#   nested.sh eval LUA       run Lua in it (hyprctl repl) and print the result
#   nested.sh window TITLE WORKSPACE [floating]   open a test window, wait for it
#   nested.sh check          print every broken seal (nothing = sealed)
#   nested.sh pids           list what stop would end (dry run)
#   nested.sh stop           stop it and everything of its own
#
# NESTED_NAME=<name> runs a separate one (its own state and workspace), so a
# mutation run doesn't stop a normal run's desktop. Run suites that share a
# name one at a time: each starts by stopping the last.
set -euo pipefail

name=${NESTED_NAME:-overherd-media}
here=$(cd "$(dirname "$0")" && pwd)
state=$XDG_RUNTIME_DIR/$name
home=$state/home
conf=$here/../../tests/nested-bus.conf

run() { (for v in $(compgen -e | grep -E '^(HERDR_.*|TMUX|TMUX_PANE|CLAUDE_CONFIG_DIR|GROK_HOME|CODEX_HOME|QT_QPA_PLATFORMTHEME|DISPLAY)$'); do unset "$v"; done
           source "$state/env" && "$@"); }
envof() { { tr '\0' '\n' < "/proc/$1/environ"; } 2>/dev/null | sed -n "s/^$2=//p"; }

# Every process of this user whose HOME is the scratch home, but never this
# script or the shell that called it (a caller that sourced the env file has
# that HOME too).
scratch_pids() {
  local f p skip=" $$ ${BASHPID:-$$} " a=$$
  while [[ -n $a && $a != 1 && $a != 0 ]]; do
    skip+="$a "
    a=$(sed 's/.*) //' "/proc/$a/stat" 2>/dev/null | cut -d' ' -f2 || true)
  done
  # /proc/<pid>/environ is readable only for the user's own processes.
  for f in $(grep -lsxzF "HOME=$home" /proc/[0-9]*/environ 2>/dev/null || true); do
    p=${f#/proc/}; p=${p%/environ}
    [[ $skip == *" $p "* ]] && continue
    kill -0 "$p" 2>/dev/null && echo "$p"
  done
  return 0
}

start() {
  if [[ -f $state/env ]]; then echo "already running (nested.sh stop)" >&2; exit 1; fi
  [[ -r $conf ]] || { echo "no $conf: copy nested-bus.conf from the omarchy-plugin skill" >&2; exit 1; }
  if grep -q -E '<(servicedir|standard_session_servicedirs|standard_system_servicedirs|includedir|include)\b' "$conf"; then
    echo "$conf lists service folders: refusing (never widen it)" >&2; exit 1
  fi
  # Starting is a dispatch on the desktop's Hyprland, and any dispatch
  # empties its list of config errors: don't hide someone's errors.
  if [[ -z ${NESTED_ALLOW_CLEARING_ERRORS:-} && -n $(hyprctl -j configerrors 2>/dev/null | jq -r '.[]' 2>/dev/null | tr -d '[:space:]') ]]; then
    echo "the desktop's Hyprland has config errors (hyprctl configerrors); starting would empty that list." >&2
    echo "Fix them first, or set NESTED_ALLOW_CLEARING_ERRORS=1." >&2
    exit 1
  fi
  mkdir -p "$state"
  rm -rf -- "${state:?}/home"
  # All four XDG folders: Cody's environment sets them, so HOME alone would
  # leave the real ones in place.
  mkdir -p "$home/.config" "$home/.local/state" "$home/.local/share" "$home/.cache"
  : "${NESTED_MODE:=1920x1080}" "${NESTED_SCALE:=1}"
  cat > "$state/hyprland.lua" <<EOF
hl.config({
  misc = { disable_hyprland_logo = true, disable_splash_rendering = true,
    on_focus_under_fullscreen = 1, focus_on_activate = true }, -- the last two as Omarchy sets them
  ecosystem = { no_update_news = true, no_donation_nag = true },
  animations = { enabled = false },
  -- The red error bar can freeze Hyprland 0.56.2 under load (hyprgraphics
  -- 0.5.1); errors still show in hyprctl configerrors.
  debug = { suppress_errors = true },
})
hl.monitor({ output = "WAYLAND-1", disabled = true })
hl.monitor({ output = "TEST-A", mode = "$NESTED_MODE", position = "0x0", scale = $NESTED_SCALE })
hl.monitor({ output = "TEST-B", mode = "$NESTED_MODE", position = "$(( ${NESTED_MODE%%x*} / NESTED_SCALE ))x0", scale = $NESTED_SCALE })
hl.workspace_rule({ workspace = "1", monitor = "TEST-A" })
hl.workspace_rule({ workspace = "2", monitor = "TEST-B" })
EOF
  [[ -n ${NESTED_EXTRA_LUA:-} ]] && cat "$NESTED_EXTRA_LUA" >> "$state/hyprland.lua"
  local host_focus instance="" i p
  host_focus=$(hyprctl activewindow -j | jq -r '.address // ""')
  # HYPRLAND_NO_SD_VARS: Hyprland pushes WAYLAND_DISPLAY and its instance
  # into the user's systemd environment (over systemd's socket, not D-Bus)
  # unless it has no session; this makes sure it never does.
  hyprctl dispatch "hl.dsp.exec_cmd(\"env -u HYPRLAND_INSTANCE_SIGNATURE HYPRLAND_NO_SD_VARS=1 HOME=$home XDG_CONFIG_HOME=$home/.config XDG_STATE_HOME=$home/.local/state XDG_DATA_HOME=$home/.local/share XDG_CACHE_HOME=$home/.cache dbus-run-session --config-file=$conf -- Hyprland --config $state/hyprland.lua > $state/hyprland.log 2>&1\", { workspace = \"special:$name silent\", no_initial_focus = true })" >/dev/null
  # Ours is the instance whose command line has our config (not "the one
  # that's new": a parallel run's would be new too).
  for _ in $(seq 150); do
    while read -r i; do
      p=${i##* }
      tr '\0' ' ' < "/proc/$p/cmdline" 2>/dev/null | grep -qF -- "--config $state/hyprland.lua" && { instance=$i; break; }
    done < <(hyprctl instances -j | jq -r '.[] | "\(.instance) \(.wl_socket) \(.pid)"')
    [[ -n $instance ]] && break
    sleep 0.1
  done
  [[ -n $instance ]] || { echo "nested Hyprland did not start; see $state/hyprland.log" >&2; exit 1; }
  local signature socket pid bus
  read -r signature socket pid <<< "$instance"
  # Seal 3: what `run` starts gets the nested Hyprland's own bus and the
  # scratch home. No private bus, or a home that isn't ours: refuse.
  bus=$(envof "$pid" DBUS_SESSION_BUS_ADDRESS)
  if [[ -z $bus || $bus == "${DBUS_SESSION_BUS_ADDRESS:-}" || $(envof "$pid" HOME) != "$home" ]]; then
    echo "nested Hyprland isn't sealed (bus [$bus], HOME [$(envof "$pid" HOME)]); stopping it" >&2
    kill "$pid" 2>/dev/null; exit 1
  fi
  {
    printf 'export HYPRLAND_INSTANCE_SIGNATURE=%q WAYLAND_DISPLAY=%q DBUS_SESSION_BUS_ADDRESS=%q\n' "$signature" "$socket" "$bus"
    printf 'export HOME=%q XDG_CONFIG_HOME=%q XDG_STATE_HOME=%q XDG_DATA_HOME=%q XDG_CACHE_HOME=%q\n' \
      "$home" "$home/.config" "$home/.local/state" "$home/.local/share" "$home/.cache"
    printf 'export HYPRLAND_NO_SD_VARS=1\n'
    printf 'NESTED_PID=%q NESTED_HOME=%q NESTED_BUS=%q\n' "$pid" "$home" "$bus"
  } > "$state/env"
  for _ in $(seq 50); do run hyprctl monitors >/dev/null 2>&1 && break; sleep 0.1; done
  run hyprctl output create headless TEST-A >/dev/null
  run hyprctl output create headless TEST-B >/dev/null
  sleep 0.3
  if [[ $(hyprctl activewindow -j | jq -r '.address // ""') != "$host_focus" ]]; then
    echo "warning: host focus moved" >&2
  fi
  echo "started (pid $pid, $socket)"
}

window() { # window TITLE WORKSPACE [floating]
  local title=$1 ws=$2 float=${3:-}
  local rules="workspace = \"$ws\""
  [[ $float == floating ]] && rules="$rules, float = true"
  run hyprctl dispatch "hl.dsp.exec_cmd(\"foot --app-id test-$title --title $title -e sh -c 'sleep 36000'\", { $rules })" >/dev/null
  for _ in $(seq 80); do
    run hyprctl clients -j | jq -e --arg t "$title" 'any(.title == $t)' >/dev/null && return 0
    sleep 0.1
  done
  echo "window $title did not open" >&2; return 1
}

# Every broken seal of the running rig, one per line; nothing = sealed.
check() {
  [[ -f $state/env ]] || { echo "not running"; return 0; }
  local pid bus names
  pid=$(source "$state/env"; echo "$NESTED_PID")
  bus=$(source "$state/env"; echo "$NESTED_BUS")
  [[ $(envof "$pid" HOME) == "$home" ]] || echo "nested Hyprland's HOME isn't $home"
  [[ -n $bus && $bus != "${DBUS_SESSION_BUS_ADDRESS:-}" ]] || echo "no private bus"
  [[ $(run sh -c 'echo "$DBUS_SESSION_BUS_ADDRESS"') == "$bus" ]] || echo "run doesn't carry the private bus"
  [[ $(run sh -c 'echo "$HOME $XDG_CONFIG_HOME $XDG_DATA_HOME"') == "$home $home/.config $home/.local/share" ]] || echo "run doesn't carry the scratch home"
  names=$(timeout 5 dbus-send --bus="$bus" --print-reply --dest=org.freedesktop.DBus /org/freedesktop/DBus org.freedesktop.DBus.ListActivatableNames 2>/dev/null) || { echo "the private bus doesn't answer"; return 0; }
  names=$(grep -o 'string "[^"]*"' <<< "$names" | tr '\n' ' ' | sed 's/ $//')
  [[ $names == 'string "org.freedesktop.DBus"' ]] || echo "the private bus can start services: $names"
  return 0
}

pids() {
  local p
  for p in $(scratch_pids); do echo "$p $(tr '\0' ' ' < "/proc/$p/cmdline" 2>/dev/null | cut -c1-100)"; done
}

stop() {
  local sig=""
  if [[ -f $state/env ]]; then
    local pid a
    pid=$(source "$state/env"; echo "$NESTED_PID")
    sig=$(source "$state/env"; echo "$HYPRLAND_INSTANCE_SIGNATURE")
    # Close every window first: Hyprland 0.56.2 segfaults on exit while a
    # window group is still open.
    for a in $(run hyprctl clients -j 2>/dev/null | jq -r '.[].address'); do
      run hyprctl dispatch "hl.dsp.window.close({ window = \"address:$a\" })" >/dev/null 2>&1
    done
    for _ in $(seq 30); do [[ $(run hyprctl clients -j 2>/dev/null | jq length) == 0 ]] && break; sleep 0.1; done
    run hyprctl dispatch 'hl.dsp.exit()' >/dev/null 2>&1 || true
    for _ in $(seq 30); do kill -0 "$pid" 2>/dev/null || break; sleep 0.1; done
    # Only if that PID is still ours (a stale env file and a reused PID
    # would otherwise hit something else).
    [[ $(envof "$pid" HOME) == "$home" ]] && kill "$pid" 2>/dev/null
    rm -f "$state/env"
  fi
  # Anything of its own left behind (a Quickshell started with `run`, its
  # bus once Hyprland is gone): by the scratch HOME, never by name.
  local p left
  for _ in $(seq 20); do left=$(scratch_pids); [[ -z $left ]] && break; sleep 0.1; done
  for p in $left; do kill "$p" 2>/dev/null || true; done
  sleep 0.3
  for p in $(scratch_pids); do kill -KILL "$p" 2>/dev/null || true; done
  # Its Hyprland instance folder (a log and a dead socket) in the shared
  # runtime folder: only this rig's, never the desktop's, once it's gone.
  # Left behind, one piles up per run (570 found on 2026-12-04).
  if [[ $sig =~ ^[A-Za-z0-9_]+$ && $sig != "${HYPRLAND_INSTANCE_SIGNATURE:-}" && -z $(scratch_pids) ]]; then
    rm -rf -- "${XDG_RUNTIME_DIR:?}/hypr/${sig:?}"
  fi
  echo "stopped"
}

case ${1:-} in
  start) start ;;
  stop) stop ;;
  run) shift; run "$@" ;;
  eval) shift; run hyprctl repl "$*" ;;
  window) shift; window "$@" ;;
  check) check ;;
  pids) pids ;;
  *) sed -n 2,31p "$0"; exit 2 ;;
esac
