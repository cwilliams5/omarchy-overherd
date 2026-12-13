#!/bin/bash
# D2: what Overherd costs while nothing happens, and per change. The real
# Service.qml and BarWidget.qml, offscreen and sealed (tests/sealed.sh: a
# private D-Bus that starts nothing, scratch HOME and XDG, no display),
# against a THROWAWAY Herdr server with 16 agents and two Claude sessions
# outside Herdr. Not part of tests/run (it takes minutes).
#
#   tests/measure.sh [idle seconds (300)] [churn seconds (120)] [open seconds (60)]
#
# Counts every process Overherd starts: logging wrappers first on PATH for
# herdr, tail and timeout, stand-ins for Omarchy's commands, and a 20 Hz
# sample of the test Quickshell's children (for anything else). CPU is the
# test Quickshell's own (utime + stime), so it includes Quickshell itself.
set -u
IDLE=${1:-300} CHURN=${2:-120} OPEN=${3:-60}
ROOT=$(cd "$(dirname "$0")/.." && pwd)
source "$ROOT/tests/sealed.sh"
D=$(mktemp -d -t ovh-m.XXXXXX)
H=$D/home
mkdir -p -m 700 "$D/run"
mkdir -p "$D/repo" "$D/cfg/Ui" "$D/bin" "$H/.config/omarchy" "$H/.local/state/omarchy/agents/usage" "$H/.local/share" "$H/.cache" "$H/.claude/sessions" "$H/.claude/projects/-home-u-proj"
cp -r "$ROOT/src" "$ROOT/bin" "$ROOT/icon.svg" "$D/repo/"
SPAWNS=$D/spawns.txt; : > "$SPAWNS"
SOCK=$H/.config/herdr/herdr.sock
PIDS=() SPID="" QPID="" SAMPLER=""
cleanup() {
  [ -n "$SAMPLER" ] && kill "$SAMPLER" 2>/dev/null
  [ -n "$QPID" ] && kill "$QPID" 2>/dev/null
  [ -S "$SOCK" ] && E "$REAL_HERDR" server stop >/dev/null 2>&1
  [ -n "$SPID" ] && kill "$SPID" 2>/dev/null
  for p in "${PIDS[@]}"; do kill "$p" 2>/dev/null; done
  wait 2>/dev/null
  sealed_bus_stop
  rm -rf "$D"
}
trap cleanup EXIT
sealed_bus_start "$ROOT/tests/nested-bus.conf" || exit 1
REAL_HERDR=$(command -v herdr)
ENVV=(env)
for v in $(compgen -e | grep -E '^(HERDR_.*|HYPRLAND_INSTANCE_SIGNATURE|WAYLAND_DISPLAY|DISPLAY|QT_QPA_PLATFORMTHEME|TMUX|TMUX_PANE|CLAUDE_CONFIG_DIR|GROK_HOME|CODEX_HOME)$'); do ENVV+=(-u "$v"); done
ENVV+=(DBUS_SESSION_BUS_ADDRESS="$SEALED_BUS" HOME="$H" XDG_CONFIG_HOME="$H/.config" XDG_STATE_HOME="$H/.local/state" XDG_DATA_HOME="$H/.local/share"
       XDG_CACHE_HOME="$H/.cache" XDG_RUNTIME_DIR="$D/run" PATH="$D/bin:$PATH")   # its own runtime folder: the click salt lands there
E() { "${ENVV[@]}" "$@"; }

# ---- Omarchy's UI kit, the layer-shell panel stubbed (as tests/widget.test.sh)
ln -s /usr/share/omarchy/shell/Commons "$D/cfg/Commons"
for f in /usr/share/omarchy/shell/Ui/*; do [ "$(basename "$f")" = KeyboardPanel.qml ] || ln -s "$f" "$D/cfg/Ui/"; done
cat > "$D/cfg/Ui/KeyboardPanel.qml" <<'QML'
import QtQuick
Item {
  id: root
  required property Item anchorItem
  property var owner: null
  property QtObject bar: null
  property bool open: false
  property Item focusTarget: null
  property int contentWidth: 400
  property int contentHeight: 700
  property Component content: null
  readonly property Item loadedContent: loader.item
  readonly property real loadedContentHeight: loader.item ? loader.item.implicitHeight : 0
  function fittedContentWidth(w) { return w }
  function fittedContentHeight(h, max) { return Math.min(h, max) }
  width: contentWidth; height: 2000
  Loader { id: loader; sourceComponent: root.content; width: root.contentWidth; height: 2000 }
}
QML

# ---- wrappers that log, then run the real command; stand-ins for Omarchy's
for c in herdr tail head timeout; do
  printf '#!/bin/sh\necho "$(date +%%s.%%N) %s $*" >> "%s"\nexec %s "$@"\n' "$c" "$SPAWNS" "$(command -v $c)" > "$D/bin/$c"
done
for c in omarchy-notification-send omarchy-agent-usage-update omarchy-launch-terminal-herdr omarchy-launch-tui; do
  printf '#!/bin/sh\necho "$(date +%%s.%%N) %s $*" >> "%s"\n' "$c" "$SPAWNS" > "$D/bin/$c"
done
# The helper: logged; `notify` (a toast) stops there, the rest runs for real.
mv "$D/repo/bin/overherd-jump" "$D/repo/bin/overherd-jump.real"
printf '#!/bin/sh\necho "$(date +%%s.%%N) overherd-jump $*" >> "%s"\n[ "$1" = notify ] && exit 0\nexec python3 -I "%s" "$@"\n' "$SPAWNS" "$D/repo/bin/overherd-jump.real" > "$D/repo/bin/overherd-jump"
chmod +x "$D/repo/bin/overherd-jump"
# hyprctl: no windows (an empty list, as Hyprland answers; empty output is a failure)
printf '#!/bin/sh\necho "$(date +%%s.%%N) hyprctl $*" >> "%s"\n[ "$1" = clients ] && echo "[]"\n' "$SPAWNS" > "$D/bin/hyprctl"
chmod +x "$D/bin/"*
echo '{"bar":{"layout":{"right":[{"id":"io.github.cwilliams5.overherd"}]}},"plugins":[]}' > "$H/.config/omarchy/shell.json"
echo '{"schemaVersion":1,"ready":true,"name":"Claude","limitsStale":false,"limits":[{"label":"Weekly (7-day)","percent":0.42,"resetsAt":"2099-01-01T00:00:00Z"}]}' > "$H/.local/state/omarchy/agents/usage/claude.json"

# ---- a throwaway Herdr server with 16 agents: 3 blocked, 6 working, 7 idle
"${ENVV[@]}" "$REAL_HERDR" server >> "$D/server.log" 2>&1 &
SPID=$!
for ((i = 0; i < 100; i++)); do [ -S "$SOCK" ] && break; sleep 0.1; done
H_() { E "$REAL_HERDR" "$@"; }
for ((w = 1; w <= 16; w++)); do H_ workspace create --cwd "$H" --label "ws$w" >/dev/null; done
mapfile -t PANES < <(H_ pane list | python3 -I -c 'import json,sys; [print(p["pane_id"]) for p in json.load(sys.stdin)["result"]["panes"]]')
for ((i = 0; i < 16; i++)); do
  st=idle; ((i < 3)) && st=blocked; ((i >= 3 && i < 9)) && st=working
  H_ pane report-agent --source test --agent claude --state "$st" "${PANES[$i]}" >/dev/null
done
H_ pane report-metadata "${PANES[0]}" --source earmark-test --token "earmark_model=Opus 5.5" --token earmark_effort=xh --token earmark_ctx_1=43% >/dev/null

# ---- two Claude sessions outside Herdr (one waiting, one idle)
CPIDS=()
for st in waiting idle; do
  sleep 3600 > /dev/null 2>&1 < /dev/null & cp=$!; PIDS+=("$cp"); CPIDS+=("$cp")
  sid=$(cat /proc/sys/kernel/random/uuid); ps=$(awk '{sub(/.*\) /, ""); print $20}' /proc/$cp/stat)
  printf '%s\n' '{"type":"ai-title","aiTitle":"A session","sessionId":"x"}' '{"type":"assistant","effort":"xhigh","message":{"model":"claude-opus-5-5","usage":{"input_tokens":5,"cache_read_input_tokens":12000},"content":[{"type":"tool_use","id":"t1","name":"Bash","input":{"command":"ls"}}]}}' > "$H/.claude/projects/-home-u-proj/$sid.jsonl"
  echo "{\"pid\":$cp,\"sessionId\":\"$sid\",\"cwd\":\"/home/u/proj\",\"name\":\"proj-1\",\"nameSource\":\"derived\",\"status\":\"$st\",\"waitingFor\":\"permission prompt\",\"kind\":\"interactive\",\"procStart\":\"$ps\",\"statusUpdatedAt\":1}" > "$H/.claude/sessions/$cp.json"
done

cat > "$D/cfg/shell.qml" <<QML
import QtQuick
import Quickshell
import Quickshell.Io
import qs.Commons
import "file://$D/repo/src" as O
ShellRoot {
  O.Service { id: svc }
  QtObject { id: fakeShell; function serviceFor(id) { return id === "io.github.cwilliams5.overherd" ? svc : null } }
  QtObject {
    id: fakeBar
    property color foreground: "white"; property color barForeground: "white"; property color background: "black"
    property color urgent: "red"; property bool foregroundAnimationEnabled: false; property string fontFamily: "sans"
    property bool vertical: false; property string position: "top"; property int barSize: 26; property var shell: fakeShell
    function hideTooltip(item) {} function showTooltip(item, text) {}
  }
  Loader { id: wl; sourceComponent: Component { O.BarWidget { bar: fakeBar } } }
  IpcHandler {
    target: "m"
    function total(): string { return String(svc.counts.total) }
    function open(): string { wl.item.open(); return "ok" }
    function close(): string { wl.item.close(); return "ok" }
  }
}
QML
"${ENVV[@]}" QT_QPA_PLATFORM=offscreen qs -p "$D/cfg" > "$D/qs.log" 2>&1 &
QPID=$!
ipc() { E QT_QPA_PLATFORM=offscreen qs ipc -p "$D/cfg" --any-display call m "$@" 2>/dev/null; }
for ((i = 0; i < 150; i++)); do [ "$(ipc total)" = 18 ] && break; sleep 0.2; done
[ "$(ipc total)" = 18 ] || { echo "the service never saw all 18 agents ($(ipc total))"; exit 1; }
SEALS=$(sealed_problems "$QPID" "$H" "$SEALED_BUS"); [ -z "$SEALS" ] || { echo "not sealed: $SEALS"; exit 1; }

# Children of the test Quickshell, sampled at 20 Hz: anything not behind a wrapper.
( declare -A seen; while kill -0 "$QPID" 2>/dev/null; do
    for c in $(cat /proc/$QPID/task/*/children 2>/dev/null); do
      [ -n "${seen[$c]:-}" ] && continue; seen[$c]=1
      echo "$(date +%s.%N) child $({ tr '\0' ' ' < /proc/$c/cmdline; } 2>/dev/null | cut -c1-80)" >> "$D/children.txt"
    done; sleep 0.05; done ) &
SAMPLER=$!
sleep 3   # start-up settles (snapshots, usage updater's first run)

ticks() { awk '{print $14 + $15}' /proc/$QPID/stat; }
cticks() { awk '{print $16 + $17}' /proc/$QPID/stat; }   # the processes it started and waited for (detached toasts aren't)
rss() { awk '/VmRSS/ {print $2}' /proc/$QPID/status; }
count() { awk -v a="$1" -v b="$2" '$1 >= a && $1 < b' "$SPAWNS" | wc -l; }
kids() { [ -f "$D/children.txt" ] && awk -v a="$1" -v b="$2" '$1 >= a && $1 < b' "$D/children.txt" | wc -l || echo 0; }
HZ=$(getconf CLK_TCK)
phase() { # phase <name> <seconds> <t0> <ticks0> [<child ticks0>]
  local t1 c1 k1; t1=$(date +%s.%N); c1=$(ticks); k1=$(cticks)
  python3 -I -c "
import sys
name,secs,t0,t1,c0,c1,hz,n,k,rss,k0,k1=sys.argv[1:13]
secs=float(t1)-float(t0); cpu=(int(c1)-int(c0))/int(hz); kcpu=(int(k1)-int(k0 or k1))/int(hz)
print(f'{name:<34} {secs:6.0f} s  spawns {int(n):4d} ({int(n)/secs*60:5.2f}/min, children seen {int(k)})  cpu {cpu:6.2f} s ({cpu/secs*100:5.3f} %) + its processes {kcpu:5.2f} s  rss {int(rss)//1024} MB (the whole test shell)')
" "$1" "$2" "$3" "$t1" "$4" "$c1" "$HZ" "$(count "$3" "$t1")" "$(kids "$3" "$t1")" "$(rss)" "${5:-}" "$k1"
}

echo "Overherd idle cost: 16 Herdr agents + 2 Claude outside Herdr, sealed offscreen rig"
t0=$(date +%s.%N); c0=$(ticks); k0=$(cticks); sleep "$IDLE"; phase "idle, panel closed" "$IDLE" "$t0" "$c0" "$k0"
# Every report flips that pane's state, so each one is a real change: six
# agents in background workspaces (Herdr's own done: no lookup needed) and
# the last one, in the workspace Herdr shows (its finishes look the windows up).
FP=$(H_ api snapshot | python3 -I -c 'import json,sys; print(json.load(sys.stdin)["result"]["snapshot"]["focused_pane_id"])')
SHOWN=15; for ((i = 0; i < 16; i++)); do [ "${PANES[$i]}" = "$FP" ] && SHOWN=$i; done
declare -A cur; for i in 3 4 5 6 7 8; do cur[$i]=working; done; cur[$SHOWN]=${cur[$SHOWN]:-idle}
ROT=(3 4 5 6 7 8 $SHOWN)
t0=$(date +%s.%N); c0=$(ticks); k0=$(cticks); n=0
end=$(( $(date +%s) + CHURN ))
while [ "$(date +%s)" -lt "$end" ]; do
  i=${ROT[$((n % 7))]}; st=$([ "${cur[$i]}" = working ] && echo idle || echo working); cur[$i]=$st
  H_ pane report-agent --source test --agent claude --state "$st" "${PANES[$i]}" >/dev/null; n=$((n + 1)); sleep 5
done
t1=$(date +%s.%N)
phase "a status change every 5 s ($n)" "$CHURN" "$t0" "$c0" "$k0"
inwin() { awk -v a="$t0" -v b="$t1" '$1 >= a && $1 < b' "$SPAWNS"; }
# Counted from the wrappers' own lines (field 2 is the program), never from a
# command line that only mentions it (the timeout around a pipeline).
runs() { inwin | awk -v w="$*" '{ $1 = ""; sub(/^ /, "") } index($0, w) == 1' | wc -l; }
echo "  per change ($n real changes): $(runs overherd-jump where) window lookups, $(runs herdr api snapshot) snapshots, $(runs overherd-jump notify) toasts"
# A Claude session's own state changing (Claude rewrites its session file on
# each change: busy, then idle at the end of a turn), as the idle one outside
# Herdr. Each change is read through the bounded read.
sleep 3
CF=$H/.claude/sessions/${CPIDS[1]}.json
t0=$(date +%s.%N); c0=$(ticks); k0=$(cticks); n=0
end=$(( $(date +%s) + CHURN / 2 ))
while [ "$(date +%s)" -lt "$end" ]; do
  st=$([ $((n % 2)) = 0 ] && echo busy || echo idle)
  python3 -I -c 'import json,sys; p=sys.argv[1]; d=json.load(open(p)); d["status"]=sys.argv[2]; d["statusUpdatedAt"]+=1; open(p,"w").write(json.dumps(d))' "$CF" "$st"
  n=$((n + 1)); sleep 5
done
t1=$(date +%s.%N)
phase "a Claude session's state every 5 s ($n)" "$((CHURN / 2))" "$t0" "$c0" "$k0"
echo "  per change ($n real changes): $(inwin | grep -c '^[^ ]* timeout .*overherd-read [0-9]') bounded reads, $(inwin | grep -c '^[^ ]* timeout .*overherd-read --tail') tails, $(runs overherd-jump where) window lookups, $(runs overherd-jump notify) toasts"
sleep 3
t0=$(date +%s.%N); c0=$(ticks); k0=$(cticks)
ipc open >/dev/null; sleep 5; phase "the panel opening (first 5 s)" 5 "$t0" "$c0" "$k0"
t0=$(date +%s.%N); c0=$(ticks); k0=$(cticks); sleep "$OPEN"; phase "idle, panel open" "$OPEN" "$t0" "$c0" "$k0"
ipc close >/dev/null
echo "--- what was started in the whole run (start-up included), most often first:"
awk '{ $1=""; sub(/^ /, ""); print }' "$SPAWNS" | sed -E 's/[0-9a-f-]{36}/<id>/g; s/w[0-9A-Za-z]+:p[0-9A-Za-z]+/<pane>/g; s|/[^ ]*/|…/|g' | sort | uniq -c | sort -rn | head -12
