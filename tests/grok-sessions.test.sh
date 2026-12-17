#!/bin/bash
# GrokSessions.qml on a scratch Grok folder, offscreen and sealed
# (tests/sealed.sh). A `sleep` process stands in for Grok (a real pid and
# start time, so the /proc check is real); the files have the shapes Grok
# 1.0.100 wrote live (CLAUDE.md, platform facts). Prints PASS/FAIL per check.
set -u
ROOT=$(cd "$(dirname "$0")/.." && pwd)
source "$ROOT/tests/sealed.sh"            # read the real bus before anything changes
D=$(mktemp -d -t ovh-gs.XXXXXX)
GD=$D/grok; mkdir -p "$GD" "$D/cfg"
SH=$D/home; mkdir -p "$SH/.config" "$SH/.local/state" "$SH/.local/share" "$SH/.cache"
cp "$ROOT/src/GrokSessions.qml" "$ROOT/src/BoundedRead.qml" "$ROOT/src/TailRead.qml" "$ROOT/src/Run.qml" "$ROOT/src/Model.js" "$ROOT/tests/grok/shell.qml" "$D/cfg/"
LOG=$D/qs.log
TAILS=$D/tails.txt; : > "$TAILS"
mkdir -p "$D/bin"; cp "$ROOT/bin/overherd-read" "$D/bin/overherd-read.real"   # BoundedRead and TailRead find it at ../bin
# Its tail reads logged as "tail -c <bytes> -- <file>" (the file comes in its
# environment, never its arguments), then the real one.
printf '#!/bin/sh\n[ "$1" = --tail ] && [ -f "$OVERHERD_FILE" ] && echo "tail -c $2 -- $OVERHERD_FILE" >> "%s"\nexec python3 -I "%s" "$@"\n' "$TAILS" "$D/bin/overherd-read.real" > "$D/bin/overherd-read"; chmod +x "$D/bin/overherd-read"
FAILS=0 PIDS=() QPID=""
cleanup() {
  [ -n "$QPID" ] && kill "$QPID" 2>/dev/null
  for p in "${PIDS[@]}"; do kill "$p" 2>/dev/null; done
  wait 2>/dev/null
  sealed_bus_stop
  if [ "$FAILS" = 0 ]; then rm -rf "$D"; else echo "kept: $D"; fi
}
trap cleanup EXIT
sealed_bus_start "$ROOT/tests/nested-bus.conf" || { echo "FAIL no private bus"; FAILS=1; exit 1; }
QENV=(env -u WAYLAND_DISPLAY -u DISPLAY -u HYPRLAND_INSTANCE_SIGNATURE -u QT_QPA_PLATFORMTHEME -u GROK_HOME
      DBUS_SESSION_BUS_ADDRESS="$SEALED_BUS" HOME="$SH" XDG_CONFIG_HOME="$SH/.config" XDG_STATE_HOME="$SH/.local/state"
      XDG_DATA_HOME="$SH/.local/share" XDG_CACHE_HOME="$SH/.cache" PATH="$D/bin:$PATH")
ipc() { "${QENV[@]}" QT_QPA_PLATFORM=offscreen qs ipc -p "$D/cfg" --any-display call test "$@" >/dev/null 2>&1; }
last_state() { grep -o 'STATE {.*}' "$LOG" | tail -1 | sed 's/^STATE //'; }
expect() { # expect <seconds> <description> <python condition on ss (sessions), ti (titles), rq (requests)>
  local secs=$1 what=$2 cond=$3 i
  for ((i = 0; i < secs * 10; i++)); do
    if python3 -I -c "import json,sys; s=json.loads(sys.argv[1]); ss=s['sessions']; ti=s['titles']; rq=s['requests']; sys.exit(0 if ($cond) else 1)" "$(last_state)" 2>/dev/null; then
      echo "PASS $what"; return 0; fi
    sleep 0.1
  done
  echo "FAIL $what (last: $(last_state))"; FAILS=$((FAILS + 1))
}

fake() { sleep 600 > /dev/null 2>&1 < /dev/null & FAKE=$!; PIDS+=("$FAKE"); }
pstart() { awk '{sub(/.*\) /, ""); print $20}' /proc/$1/stat; }
CWD=/home/u/my-proj
SID=01a23eca-1971-7ee3-babd-e63162e8d0ba
SDIR=$GD/sessions/$(python3 -I -c 'import sys, urllib.parse; print(urllib.parse.quote(sys.argv[1], safe=""))' "$CWD")/$SID
mkdir -p "$SDIR"
ev() { printf '%s\n' "$@" >> "$SDIR/events.jsonl"; }
registry() { # registry [<pid> <pid_start> <session id>]...: Grok's list, written whole (temp + rename)
  python3 -I -c '
import json, os, sys
path, cwd, a = sys.argv[1], sys.argv[2], sys.argv[3:]
out = [{"session_id": a[i + 2], "pid": int(a[i]), "pid_start": int(a[i + 1]), "cwd": cwd, "opened_at": "x"} for i in range(0, len(a), 3)]
open(path + ".tmp", "w").write(json.dumps(out, indent=2)); os.replace(path + ".tmp", path)' "$GD/active_sessions.json" "$CWD" "$@"
}

fake; A=$FAKE; fake; B=$FAKE
ev '{"type":"turn_started"}' '{"type":"phase_changed","phase":"streaming_text"}' '{"type":"turn_ended","outcome":"completed"}'
echo '{"generated_title":"Create hello.txt via touch command","current_model_id":"grok-4.7","reasoning_effort":"high"}' > "$SDIR/summary.json"
echo '{"system_prompt_label":"Grok 4.7"}' > "$SDIR/prompt_context.json"
echo '{"contextTokensUsed":20203,"contextWindowTokens":256000}' > "$SDIR/signals.json"
registry "$A" "$(pstart $A)" "$SID" "$B" 999999999 01a23eca-0000-7000-8000-000000000000   # B: wrong start time (stale)

"${QENV[@]}" OVERHERD_TEST_GROK="$GD" OVERHERD_TEST_READ="$D/bin/overherd-read" QT_QPA_PLATFORM=offscreen qs -p "$D/cfg" >> "$LOG" 2>&1 &
QPID=$!
expect 10 "a live Grok session appears, idle, with its title; a stale entry doesn't" "ss == ['$A=idle'] and ti == ['Create hello.txt via touch command']"

N0=$(grep -c events.jsonl "$TAILS")
ev '{"type":"turn_started"}' '{"type":"phase_changed","phase":"waiting_for_model"}'
expect 5 "a turn starting: working" "ss == ['$A=working']"

# Writing continuously (a streaming reply): read at most every 2 s, not per line.
N1=$(grep -c events.jsonl "$TAILS")
for i in $(seq 1 40); do ev '{"type":"phase_changed","phase":"streaming_text"}'; sleep 0.1; done
N2=$(grep -c events.jsonl "$TAILS")
[ $((N2 - N1)) -le 3 ] && echo "PASS 4 s of continuous writing: $((N2 - N1)) reads (at most one per 2 s)" || { echo "FAIL $((N2 - N1)) reads in 4 s of writing"; FAILS=$((FAILS + 1)); }

printf '%s\n' '{"method":"session/update","params":{"sessionId":"x","update":{"sessionUpdate":"tool_call","title":"run_terminal_command","rawInput":{"command":"rm -f ../outside.txt"}}}}' >> "$SDIR/updates.jsonl"
ev '{"type":"phase_changed","phase":"permission_prompt"}' '{"type":"permission_requested","tool_name":"run_terminal_command"}'
expect 5 "a permission asked: blocked, with the command" "ss == ['$A=blocked'] and rq == ['Run: rm -f ../outside.txt']"

ev '{"type":"permission_resolved","decision":"deny"}' '{"type":"turn_ended","outcome":"cancelled"}'
expect 5 "the turn ended: idle, the request dropped" "ss == ['$A=idle'] and rq == []"

ipc setRead false
expect 5 "transcripts off: no title or request" "ss == ['$A=idle'] and ti == []"
T0=$(grep -c . "$TAILS")
ev '{"type":"turn_started"}' '{"type":"permission_requested","tool_name":"x"}'
expect 5 "...the state still comes (its event log isn't a transcript)" "ss == ['$A=blocked'] and rq == []"
[ "$(grep -c updates.jsonl "$TAILS")" = 1 ] && echo "PASS ...and the request wasn't read" || { echo "FAIL request read with transcripts off"; FAILS=$((FAILS + 1)); }
ipc setRead true

ipc setDetails true
for ((i = 0; i < 50; i++)); do grep -q 'DETAILS {"01a23eca' "$LOG" && break; sleep 0.1; done
grep -q '"model":"Grok 4.7","effort":"high","percent":"8%"' "$LOG" && echo "PASS details: Grok's label, effort, exact context" || { echo "FAIL details ($(grep DETAILS "$LOG" | tail -1))"; FAILS=$((FAILS + 1)); }
ipc setDetails false

# A Grok Herdr reports (by its session id) is Herdr's row: not watched at all.
ipc skip "$SID"
expect 5 "a Grok inside Herdr isn't tracked here" "ss == []"
E0=$(grep -c events.jsonl "$TAILS")
ev '{"type":"turn_started"}' '{"type":"phase_changed","phase":"streaming_text"}'; sleep 3
[ "$(grep -c events.jsonl "$TAILS")" = "$E0" ] && echo "PASS ...its event log isn't read" || { echo "FAIL a Grok inside Herdr had its event log read"; FAILS=$((FAILS + 1)); }
ipc skip ""
expect 5 "...and back when it isn't" "len(ss) == 1"

# Killed with its registry untouched: drops when the panel opens.
kill "$A"; wait "$A" 2>/dev/null
ipc recheck
expect 5 "a Grok killed (registry untouched) drops when the panel opens" "ss == []"
registry
expect 5 "Grok exits (its entry removed): gone" "ss == []"

L0=$(grep -c . "$LOG"); C0=$(awk '{print $14+$15}' /proc/$QPID/stat); sleep 8
L1=$(grep -c . "$LOG"); C1=$(awk '{print $14+$15}' /proc/$QPID/stat)
if [ "$L0" = "$L1" ] && [ $((C1 - C0)) -le 2 ]; then echo "PASS idle: no lines, $((C1 - C0)) cpu ticks in 8 s"; else echo "FAIL idle: $((L1 - L0)) lines, $((C1 - C0)) ticks"; FAILS=$((FAILS + 1)); fi

SEALS=$(sealed_problems "$QPID" "$SH" "$SEALED_BUS")
if [ -z "$SEALS" ]; then echo "PASS sealed: the test's Quickshell is on the private bus (which starts nothing), scratch HOME and XDG, no real display"
else echo "FAIL seals: $SEALS"; FAILS=$((FAILS + 1)); fi
if grep -E 'ReferenceError|TypeError|is not defined|Cannot assign|Unable to assign|Failed to load|unavailable|Required property' "$LOG" | head -3 | grep -q .; then
  echo "FAIL QML errors:"; grep -E 'ReferenceError|TypeError|is not defined|Cannot assign|Unable to assign|Failed to load|unavailable|Required property' "$LOG" | head -3; FAILS=$((FAILS + 1))
else echo "PASS no QML errors"; fi
echo "grok-sessions: $FAILS failed"
exit $FAILS
