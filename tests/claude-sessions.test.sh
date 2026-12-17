#!/bin/bash
# ClaudeSessions.qml on a scratch Claude folder, offscreen. `sleep` processes
# stand in for Claude (real pids and start times, so the /proc check is real).
# Sealed (tests/sealed.sh): its Quickshell runs on a private D-Bus that starts
# nothing, with a scratch HOME and XDG folders, no display and no GTK platform
# theme; the suite checks its own seals.
set -u
ROOT=$(cd "$(dirname "$0")/.." && pwd)
source "$ROOT/tests/sealed.sh"            # read the real bus before anything changes
D=$(mktemp -d -t ovh-cs.XXXXXX)
CD=$D/claude; mkdir -p "$CD/sessions" "$CD/projects" "$D/cfg"
SH=$D/home; mkdir -p "$SH/.config" "$SH/.local/state" "$SH/.local/share" "$SH/.cache"
cp "$ROOT/src/ClaudeSessions.qml" "$ROOT/src/BoundedRead.qml" "$ROOT/src/TailRead.qml" "$ROOT/src/Run.qml" "$ROOT/src/Model.js" "$ROOT/tests/claude/shell.qml" "$D/cfg/"
mkdir -p "$D/bin"; cp "$ROOT/bin/overherd-read" "$D/bin/"   # BoundedRead and TailRead find it at ../bin
LOG=$D/qs.log
FAILS=0
PIDS=()
QPID=""
cleanup() {
  [ -n "$QPID" ] && kill "$QPID" 2>/dev/null
  for p in "${PIDS[@]}"; do kill "$p" 2>/dev/null; done
  wait 2>/dev/null
  sealed_bus_stop
  if [ "$FAILS" = 0 ]; then rm -rf "$D"; else echo "kept: $D"; fi
}
trap cleanup EXIT
sealed_bus_start "$ROOT/tests/nested-bus.conf" || { echo "FAIL no private bus"; FAILS=1; exit 1; }
# A stand-in "Claude" process. Started in this shell (never inside $(...),
# which would wait on its output and lose the pid for cleanup).
fake() { sleep 600 > /dev/null 2>&1 < /dev/null & FAKE=$!; PIDS+=("$FAKE"); }
pstart() { awk '{sub(/.*\) /, ""); print $20}' /proc/$1/stat; }
uuid() { cat /proc/sys/kernel/random/uuid; }
write_session() { # write_session <pid> <status> [waitingFor] [procStart] [sessionId] [cwd]
  local pid=$1 st=$2 wf=${3:-} ps=${4:-$(pstart $1)} sid=${5:-$(uuid)} cwd=${6:-/home/u/proj}
  python3 -I -c '
import json,sys
pid,st,wf,ps,sid,cwd,out=sys.argv[1:8]
d={"pid":int(pid),"sessionId":sid,"cwd":cwd,"name":"proj-1","status":st,"kind":"interactive","procStart":ps,"statusUpdatedAt":1796270969950}
if wf: d["waitingFor"]=wf; d["statusUpdatedAt"]+=1
open(out,"w").write(json.dumps(d))' "$pid" "$st" "$wf" "$ps" "$sid" "$cwd" "$CD/sessions/$pid.json"
}
last_state() { grep -o 'STATE {.*}' "$LOG" | tail -1 | sed 's/^STATE //'; }
expect() {
  local secs=$1 what=$2 cond=$3 i
  for ((i = 0; i < secs * 10; i++)); do
    if python3 -I -c "import json,sys; s=json.loads(sys.argv[1]); ss=s['sessions']; rq=s['requests']; sys.exit(0 if ($cond) else 1)" "$(last_state)" 2>/dev/null; then
      echo "PASS $what"; return 0; fi
    sleep 0.1
  done
  echo "FAIL $what (last: $(last_state))"; FAILS=$((FAILS + 1))
}

fake; A=$FAKE; fake; B=$FAKE
SID_A=$(uuid)
write_session "$A" busy "" "" "$SID_A"
write_session "$B" busy "" "999999999"            # recorded start time is wrong: stale
echo '{not json' > "$CD/sessions/123.json"

QENV=(env -u WAYLAND_DISPLAY -u DISPLAY -u HYPRLAND_INSTANCE_SIGNATURE -u QT_QPA_PLATFORMTHEME -u CLAUDE_CONFIG_DIR
  DBUS_SESSION_BUS_ADDRESS="$SEALED_BUS" HOME="$SH" XDG_CONFIG_HOME="$SH/.config" XDG_STATE_HOME="$SH/.local/state"
  XDG_DATA_HOME="$SH/.local/share" XDG_CACHE_HOME="$SH/.cache")
"${QENV[@]}" OVERHERD_TEST_CLAUDE="$CD" OVERHERD_TEST_READ="$D/bin/overherd-read" QT_QPA_PLATFORM=offscreen qs -p "$D/cfg" >> "$LOG" 2>&1 &
QPID=$!
expect 10 "a live session appears; stale and broken files don't" "ss == ['$A=busy']"

mkdir -p "$CD/projects/-home-u-proj"
python3 -I -c '
import json,sys
out=sys.argv[1]
lines=["{\"cut", json.dumps({"type":"assistant","message":{"content":[{"type":"tool_use","id":"t1","name":"Bash","input":{"command":"touch hello.txt"}}]}})]
open(out,"w").write("\n".join(lines)+"\n")' "$CD/projects/-home-u-proj/$SID_A.jsonl"
write_session "$A" waiting "permission prompt" "" "$SID_A"
expect 5 "waiting, with the request from the transcript" "ss == ['$A=waiting/permission prompt'] and rq == ['Run: touch hello.txt']"

write_session "$A" idle "" "" "$SID_A"
expect 5 "back to idle; the request is dropped" "ss == ['$A=idle'] and rq == []"

fake; C=$FAKE; write_session "$C" busy
expect 5 "a new session file appears" "sorted(ss) == sorted(['$A=idle', '$C=busy'])"

rm -f "$CD/sessions/$A.json"
expect 5 "a deleted file disappears" "ss == ['$C=busy']"

# A crash leaves its file untouched: it shows until a panel opens (recheck).
kill "$C"; wait "$C" 2>/dev/null
"${QENV[@]}" QT_QPA_PLATFORM=offscreen qs ipc -p "$D/cfg" --any-display call test recheck >/dev/null 2>&1
expect 5 "a session whose process died (file untouched) drops when the panel opens" "ss == []"

L0=$(grep -c . "$LOG"); C0=$(awk '{print $14+$15}' /proc/$QPID/stat); sleep 10
L1=$(grep -c . "$LOG"); C1=$(awk '{print $14+$15}' /proc/$QPID/stat)
if [ "$L0" = "$L1" ] && [ $((C1 - C0)) -le 2 ]; then echo "PASS idle: no lines, $((C1 - C0)) cpu ticks in 10 s"; else echo "FAIL idle: $((L1 - L0)) lines, $((C1 - C0)) ticks"; FAILS=$((FAILS + 1)); fi

SEALS=$(sealed_problems "$QPID" "$SH" "$SEALED_BUS")
if [ -z "$SEALS" ]; then echo "PASS sealed: the test's Quickshell is on the private bus (which starts nothing), scratch HOME and XDG, no real display"
else echo "FAIL seals: $SEALS"; FAILS=$((FAILS + 1)); fi

if grep -E 'ReferenceError|TypeError|is not defined|Cannot assign|Unable to assign|Failed to load|unavailable|Required property' "$LOG" | head -3 | grep -q .; then
  echo "FAIL QML errors:"; grep -E 'ReferenceError|TypeError|is not defined|Cannot assign|Unable to assign|Failed to load|unavailable|Required property' "$LOG" | head -3; FAILS=$((FAILS + 1))
else echo "PASS no QML errors"; fi
echo "claude-sessions: $FAILS failed"
exit $FAILS
