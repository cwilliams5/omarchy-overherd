#!/bin/bash
# HerdrSession.qml against a THROWAWAY Herdr server (scratch HOME, every
# HERDR_* / XDG_*_HOME variable unset), offscreen. Prints PASS/FAIL per check.
# Sealed (tests/sealed.sh): a private D-Bus that starts nothing, no display,
# no GTK platform theme; the suite checks its own seals.
set -u
ROOT=$(cd "$(dirname "$0")/.." && pwd)
source "$ROOT/tests/sealed.sh"            # read the real bus before anything changes
D=$(mktemp -d -t ovh-hs.XXXXXX)
ET=$D/home; mkdir -p "$ET" "$D/cfg"
cp "$ROOT/src/HerdrSession.qml" "$ROOT/src/Run.qml" "$ROOT/src/Model.js" "$ROOT/tests/herdr/shell.qml" "$D/cfg/"
SOCK=$ET/.config/herdr/herdr.sock
LOG=$D/qs.log
FAILS=0
SPID="" QPID=""
cleanup() {
  [ -n "$QPID" ] && kill "$QPID" 2>/dev/null
  [ -S "$SOCK" ] && H server stop >/dev/null 2>&1
  [ -n "$SPID" ] && kill "$SPID" 2>/dev/null
  wait 2>/dev/null
  sealed_bus_stop
  if [ "$FAILS" = 0 ]; then rm -rf "$D"; else echo "kept: $D"; fi
}
trap cleanup EXIT
sealed_bus_start "$ROOT/tests/nested-bus.conf" || { echo "FAIL no private bus"; FAILS=1; exit 1; }
# The scratch environment, as a command prefix. Background programs start as
# "${CLEANV[@]}" prog ... & so $! is the program itself.
CLEANV=(env)
for v in $(compgen -e | grep -E '^(HERDR_.*|XDG_(CONFIG|STATE|DATA|CACHE)_HOME|HYPRLAND_INSTANCE_SIGNATURE|WAYLAND_DISPLAY|DISPLAY|QT_QPA_PLATFORMTHEME|TMUX|TMUX_PANE)$'); do CLEANV+=(-u "$v"); done
# A `herdr` first on PATH that runs the real one, holding a snapshot's reply
# for 1.5 s while $D/hold exists (a snapshot that read Herdr before a change).
mkdir -p "$D/bin"; REAL_HERDR=$(command -v herdr)
# While $D/badsnap exists, a snapshot has a shape this version doesn't know.
# $D/holdbad: one snapshot held 1.5 s, then answered in that unknown shape
# (a failed snapshot), touching $D/snapstart as it starts and $D/snapdone as
# it answers.
printf '#!/bin/sh\nif [ "$1" = api ] && [ "$2" = snapshot ] && [ -f "%s/failsnap" ]; then exec "%s/failsnap.sh" "$@"; fi\nif [ "$1" = api ] && [ "$2" = snapshot ] && [ -f "%s/holdbad" ]; then touch "%s/snapstart"; sleep 1.5; rm -f "%s/holdbad"; touch "%s/snapdone"; echo "{\\"result\\":{\\"snapshot\\":{\\"version\\":99}}}"; exit 0; fi\nif [ "$1" = api ] && [ "$2" = snapshot ] && [ -f "%s/badsnap" ]; then echo "{\\"result\\":{\\"snapshot\\":{\\"version\\":99}}}"; exit 0; fi\nif [ "$1" = api ] && [ "$2" = snapshot ] && [ -f "%s/hold" ]; then out=$("%s" "$@"); sleep 1.5; printf "%%s\\n" "$out"; exit 0; fi\nexec "%s" "$@"\n' "$D" "$D" "$D" "$D" "$D" "$D" "$D" "$D" "$REAL_HERDR" "$REAL_HERDR" > "$D/bin/herdr"
# While $D/failsnap exists, a snapshot prints a whole reply (the workspace
# alpha renamed faked) and then fails: exit 1, touching $D/failsnap-ran.
cat > "$D/failsnap.sh" <<FS
#!/bin/sh
touch "$D/failsnap-ran"
"$REAL_HERDR" "\$@" | sed 's/"alpha"/"faked"/g'
exit 1
FS
chmod +x "$D/failsnap.sh"
chmod +x "$D/bin/herdr"
CLEANV+=(DBUS_SESSION_BUS_ADDRESS="$SEALED_BUS" HOME="$ET" PATH="$D/bin:$PATH")
clean() { "${CLEANV[@]}" "$@"; }
H() { clean herdr "$@"; }
start_server() {
  "${CLEANV[@]}" herdr server >> "$D/server.log" 2>&1 &
  SPID=$!
  for ((i = 0; i < 100; i++)); do [ -S "$SOCK" ] && return 0; sleep 0.1; done
  return 1
}
last_state() { grep -o 'STATE {.*}' "$LOG" | tail -1 | sed 's/^STATE //'; }
expect() { # expect <seconds> <description> <python condition on s (the last state)>
  local secs=$1 what=$2 cond=$3 i
  for ((i = 0; i < secs * 10; i++)); do
    if python3 -I -c "import json,sys; s=json.loads(sys.argv[1]); a=s['agents']; sys.exit(0 if ($cond) else 1)" "$(last_state)" 2>/dev/null; then
      echo "PASS $what"; return 0; fi
    sleep 0.1
  done
  echo "FAIL $what (last: $(last_state))"; FAILS=$((FAILS + 1))
}
pane_of() { H pane list | python3 -I -c 'import json,sys; ps=json.load(sys.stdin)["result"]["panes"]; print(ps[int(sys.argv[1])]["pane_id"])' "$1"; }

start_server || { echo "FAIL server never started"; exit 1; }
H workspace create --cwd "$ET" --label alpha >/dev/null
P1=$(pane_of 0)
H pane report-agent --source test --agent claude --state working "$P1" >/dev/null

"${CLEANV[@]}" OVERHERD_TEST_SOCK="$SOCK" QT_QPA_PLATFORM=offscreen qs -p "$D/cfg" >> "$LOG" 2>&1 &
QPID=$!
expect 10 "first snapshot finds the agent" "s['live'] and a == ['$P1=working@alpha']"

H pane report-agent --source test --agent claude --state blocked "$P1" >/dev/null
expect 5 "a status change arrives as an event" "a == ['$P1=blocked@alpha']"
SNAPS=$(last_state | python3 -I -c 'import json,sys; print(json.load(sys.stdin)["snapshots"])')

H workspace create --cwd "$ET" --label bravo >/dev/null
P2=$(pane_of 1)
H pane report-agent --source test --agent codex --state working "$P2" >/dev/null
expect 5 "a pane that becomes an agent is found" "sorted(a) == sorted(['$P1=blocked@alpha', '$P2=working@bravo'])"
H pane report-agent --source test --agent codex --state idle "$P2" >/dev/null
expect 5 "the new agent's status changes arrive (resubscribed)" "'$P2=done@bravo' in a or '$P2=idle@bravo' in a"

H pane close "$P2" >/dev/null 2>&1
expect 5 "a closed agent pane disappears" "a == ['$P1=blocked@alpha']"

sleep 1.5   # let the change settle: the resubscription it caused takes one follow-up snapshot
L0=$(grep -c . "$LOG"); C0=$(awk '{print $14+$15}' /proc/$QPID/stat)
sleep 15
L1=$(grep -c . "$LOG"); C1=$(awk '{print $14+$15}' /proc/$QPID/stat)
if [ "$L0" = "$L1" ] && [ $((C1 - C0)) -le 2 ]; then echo "PASS idle: no lines and $((C1 - C0)) cpu ticks in 15 s"; else echo "FAIL idle: $((L1 - L0)) lines, $((C1 - C0)) cpu ticks in 15 s"; FAILS=$((FAILS + 1)); fi

NOISE=$(grep -c "Socket error" "$LOG")
if [ "$NOISE" = 0 ]; then echo "PASS no socket warnings in normal operation (journal stays quiet)"; else echo "FAIL $NOISE socket warnings in normal operation"; FAILS=$((FAILS + 1)); fi

W0=$(grep -c "ServerNotFoundError" "$LOG")
H server stop >/dev/null 2>&1; wait "$SPID" 2>/dev/null; SPID=""
sleep 3
if grep -q 'LIVE false' "$LOG"; then echo "PASS server gone: live false"; else echo "FAIL server gone: still live"; FAILS=$((FAILS + 1)); fi
expect 3 "server gone: its agents go with it (no stale needs-you)" "a == []"
sleep 5
W1=$(grep -c "ServerNotFoundError" "$LOG")
[ $((W1 - W0)) -le 16 ] && echo "PASS server down 8 s: $((W1 - W0)) reconnect attempts logged (backing off)" || { echo "FAIL server down 8 s: $((W1 - W0)) reconnect attempts (no backoff)"; FAILS=$((FAILS + 1)); }
RESTARTS=$(grep -c . "$LOG")
start_server
H pane report-agent --source test --agent claude --state working "$(pane_of 0)" >/dev/null 2>&1
expect 20 "after a server restart it reconnects and re-reads" "s['live'] and any(x.endswith('=working@alpha') for x in a)"

# A status change between the snapshot that found a pane and its status
# subscription going live sends no event to us: the snapshot taken when the
# subscription starts must catch it. The gap is widened to 1.5 s to hit it
# every time (it's milliseconds in real use).
clean QT_QPA_PLATFORM=offscreen qs ipc -p "$D/cfg" --any-display call test setSubscribeDelay 1500 >/dev/null 2>&1
H workspace create --cwd "$ET" --label charlie >/dev/null
P3=$(H pane list | python3 -I -c 'import json,sys; ps=json.load(sys.stdin)["result"]["panes"]; print([p["pane_id"] for p in ps if p["workspace_id"]!=ps[0]["workspace_id"]][-1])')
H pane report-agent --source test --agent claude --state working "$P3" >/dev/null
expect 5 "a new agent in the gap is found" "'$P3=working@charlie' in a"
H pane report-agent --source test --agent claude --state blocked "$P3" >/dev/null
expect 6 "a status change before its subscription starts isn't lost" "'$P3=blocked@charlie' in a"
clean QT_QPA_PLATFORM=offscreen qs ipc -p "$D/cfg" --any-display call test setSubscribeDelay 0 >/dev/null 2>&1

# A status change while a snapshot is out reading Herdr: the older snapshot
# must not put the old status back.
PNOW=$(pane_of 0)
H pane report-agent --source test --agent claude --state working "$PNOW" >/dev/null
expect 5 "(the agent works)" "any(x.startswith('$PNOW=working') for x in a)"
SN=$(last_state | python3 -I -c 'import json,sys; print(json.load(sys.stdin)["snapshots"])')
touch "$D/hold"
H workspace create --cwd "$ET" --label delta >/dev/null      # a lifecycle event: a snapshot, its reply held
sleep 0.6                                                    # it has read Herdr (still working) and holds
rm -f "$D/hold"                                              # (later snapshots answer at once)
LB=$(grep -c . "$LOG")
H pane report-agent --source test --agent claude --state blocked "$PNOW" >/dev/null
expect 8 "a status change during a snapshot isn't undone by it (once every snapshot is in)" \
  "s['snapshots'] >= $SN + 2 and any(x.startswith('$PNOW=blocked') for x in a)"
if tail -n +$((LB + 1)) "$LOG" | grep -o 'STATE {.*}' | sed 's/^STATE //' | python3 -I -c '
import json, sys
p = sys.argv[1]; seen = False
for line in sys.stdin:
    a = json.loads(line)["agents"]
    if any(x.startswith(p + "=blocked") for x in a): seen = True
    elif seen and any(x.startswith(p + "=working") for x in a): sys.exit(1)
' "$PNOW"; then echo "PASS ...and never flips back for a moment (a second needs-you toast)"; else echo "FAIL the old snapshot flipped the status back before the next one"; FAILS=$((FAILS + 1)); fi

# A snapshot run that fails after printing a whole reply: its output is
# never used (only a clean exit's is), and the next clean one is.
LB=$(grep -c . "$LOG"); rm -f "$D/failsnap-ran"
SN=$(last_state | python3 -I -c 'import json,sys; print(json.load(sys.stdin)["snapshots"])')
touch "$D/failsnap"
H workspace create --cwd "$ET" --label epsilon >/dev/null    # a lifecycle event: a snapshot (and its retries) fail
for ((i = 0; i < 50; i++)); do [ -e "$D/failsnap-ran" ] && break; sleep 0.1; done
sleep 1.5
rm -f "$D/failsnap"
[ -e "$D/failsnap-ran" ] && echo "PASS (a snapshot ran and failed after printing)" || { echo "FAIL (no failing snapshot ran: the check below proves nothing)"; FAILS=$((FAILS + 1)); }
if tail -n +$((LB + 1)) "$LOG" | grep -q '@faked'; then echo "FAIL a snapshot whose run failed was used"; FAILS=$((FAILS + 1)); else echo "PASS a snapshot whose run failed after printing isn't used"; fi
H workspace create --cwd "$ET" --label zeta >/dev/null
expect 8 "...and the next clean snapshot is" "s['snapshots'] > $SN and not any('@faked' in x for x in a)"

# Which tab Herdr shows comes from its tab.focused events, with no snapshot
# (a snapshot per tab switch was the cost).
WSID=$(H pane list | python3 -I -c 'import json,sys,os; ps=json.load(sys.stdin)["result"]["panes"]; print([p for p in ps if p["pane_id"]==sys.argv[1]][0]["workspace_id"])' "$PNOW")
H tab create --workspace "$WSID" --label second >/dev/null
TABS=$(H tab list --workspace "$WSID" 2>/dev/null || H tab list)
T1=$(printf '%s' "$TABS" | python3 -I -c 'import json,sys; t=[x for x in json.load(sys.stdin)["result"]["tabs"] if x["workspace_id"]==sys.argv[1]]; print(t[0]["tab_id"])' "$WSID")
T2=$(printf '%s' "$TABS" | python3 -I -c 'import json,sys; t=[x for x in json.load(sys.stdin)["result"]["tabs"] if x["workspace_id"]==sys.argv[1]]; print(t[-1]["tab_id"])' "$WSID")
PT=$(H pane list | python3 -I -c 'import json,sys; ps=json.load(sys.stdin)["result"]["panes"]; print([p["pane_id"] for p in ps if p["tab_id"]==sys.argv[1]][0])' "$T2")
H pane report-agent --source test --agent claude --state working "$PT" >/dev/null
expect 5 "(an agent in a second tab)" "any(x.startswith('$PT=working') for x in a)"
H tab focus "$T1" >/dev/null
expect 5 "(Herdr shows the first tab)" "'$PT' not in s['shown'] and '$PNOW' in s['shown']"
snaps() { last_state | python3 -I -c 'import json,sys; print(json.load(sys.stdin)["snapshots"])'; }
SN=$(snaps)                                                  # wait until every snapshot from the new tab and agent is in
for ((i = 0; i < 10; i++)); do sleep 3; N=$(snaps); [ "$N" = "$SN" ] && break; SN=$N; done
H tab focus "$T2" >/dev/null
expect 5 "a tab switch moves 'shown' from Herdr's tab.focused event, no snapshot" "'$PT' in s['shown'] and '$PNOW' not in s['shown'] and s['snapshots'] == $SN"
H tab focus "$T1" >/dev/null
expect 5 "...and back" "'$PNOW' in s['shown'] and '$PT' not in s['shown'] and s['snapshots'] == $SN"
# A tab switch while a snapshot is out reading Herdr: the older snapshot
# must not put the old tab back.
SN=$(snaps)
touch "$D/hold"
H tab rename "$T1" renamed >/dev/null                        # a lifecycle event: a snapshot, its reply held
sleep 0.6
rm -f "$D/hold"
H tab focus "$T2" >/dev/null
expect 8 "a tab switch during a snapshot isn't undone by it (once every snapshot is in)" \
  "s['snapshots'] >= $SN + 2 and '$PT' in s['shown'] and '$PNOW' not in s['shown']"
# A snapshot this version doesn't understand keeps the agents it knew.
N0=$(last_state | python3 -I -c 'import json,sys; print(len(json.load(sys.stdin)["agents"]))')
touch "$D/badsnap"
H tab rename "$T1" again >/dev/null; sleep 2
NB=$(last_state | python3 -I -c 'import json,sys; print(len(json.load(sys.stdin)["agents"]))')
rm -f "$D/badsnap"
[ "$NB" = "$N0" ] && [ "$N0" -gt 0 ] && echo "PASS a snapshot without an agents list keeps the agents known (not \"no agents\")" || { echo "FAIL a reshaped snapshot: $N0 agents, then $NB"; FAILS=$((FAILS + 1)); }

# A status change kept over a snapshot that then fails must not be laid over
# a later one (release review W2): Herdr says working, so working it stays.
H pane report-agent --source test --agent claude --state working "$PNOW" >/dev/null
expect 5 "(the agent works again)" "any(x.startswith('$PNOW=working') for x in a)"
SN=$(snaps)
rm -f "$D/snapdone" "$D/snapstart"; touch "$D/holdbad"
H tab rename "$T1" third >/dev/null                          # a lifecycle event: a snapshot, held, then failing
for ((i = 0; i < 100; i++)); do [ -e "$D/snapstart" ] && break; sleep 0.05; done
sleep 0.2
H pane report-agent --source test --agent claude --state blocked "$PNOW" >/dev/null   # kept over that snapshot's result
for ((i = 0; i < 50; i++)); do [ -e "$D/snapdone" ] && break; sleep 0.05; done
sleep 0.25                                                   # its failure is in; the retry waits 0.5 s
H pane report-agent --source test --agent claude --state working "$PNOW" >/dev/null   # no snapshot out: applied as is
LW=$(grep -c . "$LOG")
expect 8 "(every snapshot in, Herdr says working)" "s['snapshots'] >= $SN + 2 and any(x.startswith('$PNOW=working') for x in a)"
sleep 1.5
if tail -n +$((LW + 1)) "$LOG" | grep -o 'STATE {.*}' | sed 's/^STATE //' | python3 -I -c '
import json, sys
p = sys.argv[1]
for line in sys.stdin:
    if any(x.startswith(p + "=blocked") for x in json.loads(line)["agents"]): sys.exit(1)
' "$PNOW"; then echo "PASS a failed snapshot's kept status isn't laid over a later one (no flip back to blocked)"
else echo "FAIL a stale status from the failed snapshot came back for a moment"; FAILS=$((FAILS + 1)); fi

for who in "Quickshell:$QPID" "Herdr server:$SPID"; do
  SEALS=$(sealed_problems "${who#*:}" "$ET" "$SEALED_BUS")
  if [ -z "$SEALS" ]; then echo "PASS sealed: the test's ${who%%:*} is on the private bus (which starts nothing), scratch HOME, no real display"
  else echo "FAIL ${who%%:*} seals: $SEALS"; FAILS=$((FAILS + 1)); fi
done

if grep -E 'ReferenceError|TypeError|is not defined|Cannot assign|Unable to assign|Failed to load|unavailable' "$LOG" | head -3 | grep -q .; then
  echo "FAIL QML errors:"; grep -E 'ReferenceError|TypeError|is not defined|Cannot assign|Unable to assign|Failed to load|unavailable' "$LOG" | head -3; FAILS=$((FAILS + 1))
else echo "PASS no QML errors"; fi
echo "herdr-session: $FAILS failed"
exit $FAILS
