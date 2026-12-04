# Sourceable helpers for a sealed test (omarchy-plugin skill, testing.md,
# "Sealing a test"): a private D-Bus that starts nothing, for an offscreen
# harness with no nested desktop, and the checks a suite runs on its own
# seals. Copy this file and ../nested-bus.conf into the project's tests/.
#
#   source "$here/sealed.sh"
#   sealed_bus_start "$here/nested-bus.conf" || exit 1   # SEALED_BUS, SEALED_BUS_PID
#   trap '...; kill "$qs_pid" 2>/dev/null; sealed_bus_stop' EXIT
#   env -u WAYLAND_DISPLAY -u DISPLAY -u HYPRLAND_INSTANCE_SIGNATURE -u QT_QPA_PLATFORMTHEME \
#     DBUS_SESSION_BUS_ADDRESS="$SEALED_BUS" HOME="$home" \
#     XDG_CONFIG_HOME="$home/.config" XDG_STATE_HOME="$home/.local/state" \
#     XDG_DATA_HOME="$home/.local/share" XDG_CACHE_HOME="$home/.cache" \
#     QT_QPA_PLATFORM=offscreen qs -p "$cfg" > "$log" 2>&1 &
#   qs_pid=$!
#   ipc() { qs ipc -p "$cfg" --any-display call -- "$@"; }
#   ...
#   check "the test's Quickshell is sealed" "" "$(sealed_problems "$qs_pid" "$home" "$SEALED_BUS")"
#
# sealed_problems prints one line per broken seal and nothing when all hold,
# so a suite's check compares it with "". Pass "" as the bus for an `env -i`
# harness with its own XDG_RUNTIME_DIR and no bus at all.
#
# Tested 2026-12-03 on Omarchy 4.5 / Quickshell 0.3 (isolation check clean):
# an offscreen Quickshell runs on this bus, and `qs ipc` still reaches it
# (its IPC is a socket under $XDG_RUNTIME_DIR/quickshell, not D-Bus). Two
# traps found doing it:
# - Unset QT_QPA_PLATFORMTHEME: Cody's is gtk3, which starts GTK even
#   offscreen; with no display GTK exits ("cannot open display"), and with
#   the real WAYLAND_DISPLAY it connects to the real compositor.
# - `qs ipc` matches instances by display: with WAYLAND_DISPLAY unset in the
#   test's Quickshell, call it with --any-display (the -p path still scopes
#   it to the test's own instance).

# The session bus the test was started on: what "the real bus" means below.
SEALED_REAL_BUS=${SEALED_REAL_BUS:-${DBUS_SESSION_BUS_ADDRESS:-unix:path=${XDG_RUNTIME_DIR:-/run/user/$(id -u)}/bus}}
SEALED_REAL_RUNTIME=${SEALED_REAL_RUNTIME:-${XDG_RUNTIME_DIR:-/run/user/$(id -u)}}
SEALED_REAL_DISPLAY=${SEALED_REAL_DISPLAY:-${WAYLAND_DISPLAY:-}}

# sealed_bus_start CONF: a bare dbus-daemon with CONF (no service folders).
# Stopped by its PID (sealed_bus_stop), never by name.
sealed_bus_start() {
  local conf=${1:?nested-bus.conf}
  [[ -r $conf ]] || { echo "sealed_bus_start: no $conf" >&2; return 1; }
  if grep -q -E '<(servicedir|standard_session_servicedirs|includedir)' "$conf"; then
    echo "sealed_bus_start: $conf lists service folders; refusing" >&2; return 1
  fi
  SEALED_BUS='' SEALED_BUS_PID=''
  { read -r SEALED_BUS; read -r SEALED_BUS_PID; } < <(dbus-daemon --config-file="$conf" --fork --print-address=1 --print-pid=1)
  if [[ -z $SEALED_BUS || -z $SEALED_BUS_PID || $SEALED_BUS == "$SEALED_REAL_BUS" ]]; then
    echo "sealed_bus_start: no private bus" >&2; return 1
  fi
}

sealed_bus_stop() {
  [[ -n ${SEALED_BUS_PID:-} ]] && kill "$SEALED_BUS_PID" 2>/dev/null
  SEALED_BUS_PID=''
}

# sealed_activatable ADDR: the names the bus at ADDR could start, on one
# line. A sealed bus answers exactly: string "org.freedesktop.DBus".
# Activates nothing. A call that fails prints FAILED (a pipe with
# `|| echo FAILED` at its end would print nothing: the || sees only grep).
sealed_activatable() {
  local r
  r=$(timeout 5 dbus-send --bus="$1" --print-reply --dest=org.freedesktop.DBus /org/freedesktop/DBus org.freedesktop.DBus.ListActivatableNames 2>/dev/null) || { echo FAILED; return; }
  grep -o 'string "[^"]*"' <<< "$r" | tr '\n' ' ' | sed 's/ $//'
}

# sealed_env PID NAME: one variable from a running process's environment.
sealed_env() { { tr '\0' '\n' < "/proc/$1/environ"; } 2>/dev/null | sed -n "s/^$2=//p"; }

# sealed_problems PID HOME [BUS]: every broken seal of process PID, one per
# line; nothing when all four hold.
sealed_problems() {
  local pid=$1 home=$2 bus=${3:-} v runtime
  if [[ ! -r /proc/$pid/environ ]]; then echo "process $pid is gone"; return; fi
  v=$(sealed_env "$pid" DBUS_SESSION_BUS_ADDRESS)
  runtime=$(sealed_env "$pid" XDG_RUNTIME_DIR)
  if [[ -n $bus ]]; then
    [[ $v == "$bus" ]] || echo "bus is [$v], not the private one"
    [[ $(sealed_activatable "$bus") == 'string "org.freedesktop.DBus"' ]] || echo "the private bus can start services: $(sealed_activatable "$bus")"
  else
    [[ -z $v ]] || echo "has a bus address [$v] where none was meant"
    [[ -n $runtime && $runtime != "$SEALED_REAL_RUNTIME" ]] || echo "no bus address but the real runtime folder: libdbus falls back to $SEALED_REAL_RUNTIME/bus"
    [[ -z $runtime || ! -e $runtime/bus ]] || echo "its runtime folder has a bus socket: $runtime/bus"
  fi
  [[ -z $v || $v != "$SEALED_REAL_BUS" ]] || echo "on the REAL session bus"
  [[ $(sealed_env "$pid" HOME) == "$home" ]] || echo "HOME is [$(sealed_env "$pid" HOME)], not $home"
  local x
  for x in XDG_CONFIG_HOME XDG_STATE_HOME XDG_DATA_HOME XDG_CACHE_HOME; do
    v=$(sealed_env "$pid" "$x")
    [[ -z $v || $v == "$home"/* ]] || echo "$x is [$v], outside $home"
  done
  v=$(sealed_env "$pid" WAYLAND_DISPLAY)
  # SEALED_ALLOW_REAL_DISPLAY=1 for a harness that needs the real compositor
  # on purpose (an IdleMonitor test); everything else must not reach it.
  if [[ -n $v && -n $SEALED_REAL_DISPLAY && -z ${SEALED_ALLOW_REAL_DISPLAY:-} ]]; then
    if [[ $v == "$SEALED_REAL_RUNTIME/$SEALED_REAL_DISPLAY" || ( $v == "$SEALED_REAL_DISPLAY" && ${runtime:-$SEALED_REAL_RUNTIME} == "$SEALED_REAL_RUNTIME" ) ]]; then
      echo "WAYLAND_DISPLAY is the real desktop's ($v)"
    fi
  fi
  return 0
}
