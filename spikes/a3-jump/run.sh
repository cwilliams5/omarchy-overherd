#!/bin/bash
# Spike A3 (Herdr half): with NO client attached, does agent.focus stick, so
# a client that attaches afterwards lands on that agent? Does focusing mark a
# `done` agent as seen? A throwaway Herdr server in a scratch HOME (every
# HERDR_* / XDG_*_HOME variable unset), a client in a private tmux server.
# Nothing touches the user's Herdr or the desktop.
set -u
D=$(mktemp -d -t overherd-a3.XXXXXX)
echo "scratch: $D"
ET=$D/home; mkdir -p "$ET"
SOCK="$ET/.config/herdr/herdr.sock"
T="tmux -L overherd-a3 -f /dev/null"

clean() {
  local unset_args=() v
  for v in $(compgen -e | grep -E '^(HERDR_.*|XDG_(CONFIG|STATE|DATA|CACHE)_HOME|HYPRLAND_INSTANCE_SIGNATURE|WAYLAND_DISPLAY|TMUX|TMUX_PANE)$'); do unset_args+=(-u "$v"); done
  env "${unset_args[@]}" HOME="$ET" TERM=xterm-256color "$@"
}
H() { clean herdr "$@"; }
SPID=""
cleanup() {
  $T kill-server 2>/dev/null
  if [ -S "$SOCK" ]; then H server stop >/dev/null 2>&1; fi
  [ -n "$SPID" ] && kill "$SPID" 2>/dev/null
  wait 2>/dev/null
}
trap cleanup EXIT

snap() { # snap <label>: focus and agent states from a snapshot
  H api snapshot | python3 -I -c '
import json,sys
s=json.load(sys.stdin)["result"]["snapshot"]
ags=", ".join("%s=%s%s" % (a["pane_id"], a["agent_status"], "*" if a.get("focused") else "") for a in s["agents"])
print("focused ws=%s pane=%s | agents: %s" % (s.get("focused_workspace_id"), s.get("focused_pane_id"), ags))' | sed "s/^/$(date +%T) [$1] /"
}

clean herdr server >> "$D/server.log" 2>&1 &
SPID=$!
for ((i = 0; i < 100; i++)); do [ -S "$SOCK" ] && break; sleep 0.1; done
H session list --json | grep -o '"socket_path":"[^"]*"' | head -2

H workspace create --cwd "$ET" --label alpha >/dev/null
H workspace create --cwd "$ET" --label bravo >/dev/null
PANES=$(H pane list | python3 -I -c 'import json,sys; d=json.load(sys.stdin)["result"]["panes"]; print(" ".join(p["pane_id"] for p in d))')
echo "panes: $PANES"
PA=$(echo "$PANES" | awk '{print $1}'); PB=$(echo "$PANES" | awk '{print $2}')
H pane report-agent --source spike --agent claude --state idle "$PA" >/dev/null
H pane report-agent --source spike --agent claude --state working "$PB" >/dev/null
snap "two agents, no client"
H pane report-agent --source spike --agent claude --state idle "$PB" >/dev/null; sleep 0.5
snap "bravo finished, no client (done?)"

H agent focus "$PB" > "$D/focus.json" 2>&1; echo "agent focus $PB -> $(head -c 200 "$D/focus.json")"
sleep 0.5
snap "after agent.focus bravo, no client"

H agent focus "$PA" >/dev/null 2>&1; sleep 0.3
snap "after agent.focus alpha, no client"
H agent focus "$PB" >/dev/null 2>&1; sleep 0.3
snap "after agent.focus bravo again"

$T new-session -d -s c -x 140 -y 36 "$(declare -f clean); ET='$ET'; clean herdr; sleep 30"
sleep 3
snap "after a client attached"
echo "--- client screen (first lines):"
$T capture-pane -p -t c | grep -v '^\s*$' | head -12 | cut -c1-140
