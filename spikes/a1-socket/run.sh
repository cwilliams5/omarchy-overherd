#!/bin/bash
# Spike A1 harness. Starts a THROWAWAY Herdr server in a scratch HOME (every
# HERDR_* and XDG_*_HOME variable unset, so nothing can reach the user's real
# Herdr), runs shell.qml offscreen against it, drives agent-state changes, a
# large snapshot and a server restart, then prints what the QML saw.
set -u
HERE=$(cd "$(dirname "$0")" && pwd)
D=$(mktemp -d -t overherd-a1.XXXXXX)
echo "scratch: $D"
ET=$D/home
mkdir -p "$ET" "$D/cfg"
cp "$HERE/shell.qml" "$D/cfg/shell.qml"
SOCK="$ET/.config/herdr/herdr.sock"
LOG="$D/qs.log"

clean() {
  local unset_args=()
  local v
  for v in $(compgen -e | grep -E '^(HERDR_.*|XDG_(CONFIG|STATE|DATA|CACHE)_HOME|HYPRLAND_INSTANCE_SIGNATURE|WAYLAND_DISPLAY)$'); do
    unset_args+=(-u "$v")
  done
  env "${unset_args[@]}" HOME="$ET" "$@"
}
H() { clean herdr "$@"; }
mark() { echo "=== MARK $(date +%T.%N | cut -c1-12) $*" >> "$LOG"; }
waitfor() { # waitfor <seconds> <grep pattern> <file>
  local i
  for ((i = 0; i < $1 * 10; i++)); do grep -q -- "$2" "$3" 2>/dev/null && return 0; sleep 0.1; done
  return 1
}

start_server() {
  clean herdr server >> "$D/server.log" 2>&1 &
  SPID=$!
  local i
  for ((i = 0; i < 100; i++)); do [ -S "$SOCK" ] && return 0; sleep 0.1; done
  echo "server socket never appeared"; return 1
}

QPID=""
SPID=""
cleanup() {
  [ -n "$QPID" ] && kill "$QPID" 2>/dev/null
  if [ -S "$SOCK" ]; then H server stop >/dev/null 2>&1; fi
  [ -n "$SPID" ] && kill "$SPID" 2>/dev/null
  wait 2>/dev/null
}
trap cleanup EXIT

start_server || exit 1
echo "--- the scratch server (must point inside $D):"
H session list --json | head -c 400; echo

H workspace create --cwd "$ET" --label spike > "$D/ws.json"
P1=$(H pane list | python3 -I -c 'import json,sys; d=json.load(sys.stdin); r=d.get("result",d); ps=r.get("panes",r); print(ps[0]["pane_id"])')
echo "agent pane: $P1"
H pane report-agent --source spike --agent claude --state working "$P1" >/dev/null

: > "$LOG"
clean OVERHERD_SPIKE_SOCK="$SOCK" QT_QPA_PLATFORM=offscreen qs -p "$D/cfg" >> "$LOG" 2>&1 &
QPID=$!
waitfor 10 'SPIKE agents len=' "$LOG" || echo "!! agents subscription never acknowledged"
waitfor 5 'SPIKE life len=' "$LOG" || echo "!! life subscription never acknowledged"
sleep 1
mark "report blocked"; H pane report-agent --source spike --agent claude --state blocked --message "Allow edit to Panel.qml?" "$P1" >/dev/null; sleep 1
mark "report idle";    H pane report-agent --source spike --agent claude --state idle "$P1" >/dev/null; sleep 1
mark "new tab";        H tab create --label t2 >/dev/null; sleep 1
mark "second workspace (plain pane)"; H workspace create --cwd "$ET" --label second >/dev/null; sleep 1
P2=$(H pane list | python3 -I -c 'import json,sys; d=json.load(sys.stdin); r=d.get("result",d); ps=r.get("panes",r); print(ps[-1]["pane_id"])')
mark "pane $P2 becomes an agent (report working)"; H pane report-agent --source spike --agent codex --state working "$P2" >/dev/null; sleep 1
mark "pane $P2 blocked"; H pane report-agent --source spike --agent codex --state blocked "$P2" >/dev/null; sleep 1
C0=$(ps -o cputime= -p "$QPID" | tr -d " "); mark "idle period 30 s (expect no lines)"; sleep 30; C1=$(ps -o cputime= -p "$QPID" | tr -d " "); RSS=$(ps -o rss= -p "$QPID" | tr -d " ")
mark "60 workspaces (big snapshot)"
for i in $(seq 1 60); do H workspace create --cwd "$ET" --label "bulk-$i-$(printf 'x%.0s' $(seq 1 40))" >/dev/null; done
sleep 3
mark "server stop";    H server stop >/dev/null 2>&1; wait "$SPID" 2>/dev/null; SPID=""; sleep 4
mark "server start";   start_server; sleep 6
mark "end"

echo "--- what the QML saw:"
grep -E 'SPIKE|=== MARK' "$LOG" | sed -E 's/^.*(SPIKE|=== MARK)/\1/' | cut -c1-260
echo "--- QML errors:"
grep -E 'ReferenceError|TypeError|is not defined|Cannot assign|Unable to assign|unavailable|Failed to load|ERROR' "$LOG" | head
echo "--- qs cpu time before/after the 30 s idle window: $C0 -> $C1; rss ${RSS} KB"
echo "--- lines during the idle window: $(awk '/idle period/{f=1;next} /60 workspaces/{f=0} f' "$LOG" | grep -c SPIKE)"
echo "--- snapshot sizes: $(grep -o 'SPIKE snap len=[0-9]*' "$LOG" | sed 's/.*len=//' | sort -n | tail -1) bytes max"
