#!/bin/bash
# bin/overherd-jump with stand-in hyprctl / herdr / launchers (each logs its
# argv). Fake Herdr clients are real processes named "herdr" (a copy of cat
# reading a pipe that never closes) under a scratch HOME, so the /proc walk
# is real and the user's own Herdr client (another HOME) is never matched.
set -u
ROOT=$(cd "$(dirname "$0")/.." && pwd)
D=$(mktemp -d -t ovh-jump.XXXXXX)
mkdir -p "$D/bin" "$D/fake" "$D/home"
CALLS=$D/calls.log
FIX=$D/clients.json
FAILS=0
PIDS=()
cleanup() {
  for p in "${PIDS[@]}"; do pkill -P "$p" 2>/dev/null; kill "$p" 2>/dev/null; done
  wait 2>/dev/null
  if [ "$FAILS" = 0 ]; then rm -rf "$D"; else echo "kept: $D"; fi
}
trap cleanup EXIT

cat > "$D/bin/hyprctl" <<'EOF'
#!/bin/bash
if [ "$1" = clients ]; then [ "${OVH_HYPR_FAIL:-}" = 1 ] && exit 1; cat "$OVH_FIX"; exit 0; fi
echo "hyprctl $*" >> "$OVH_CALLS"
if [ "$1" = dispatch ] && [ "${OVH_OLD_HYPR:-}" = 1 ] && [[ "$2" == hl.dsp* ]]; then echo "error: unknown"; exit 0; fi
echo ok
EOF
cat > "$D/bin/herdr" <<'EOF'
#!/bin/bash
echo "herdr $* SOCK=${HERDR_SOCKET_PATH:-}" >> "$OVH_CALLS"
[ -n "${HERDR_SESSION:-}${HERDR_PANE_ID:-}${HERDR_TAB_ID:-}" ] && echo "herdr-env-leak" >> "$OVH_CALLS"
echo '{"result":{}}'
EOF
for l in omarchy-launch-terminal-herdr omarchy-launch-tui myterm; do
  printf '#!/bin/bash\necho "%s $*" >> "$OVH_CALLS"\n' "$l" > "$D/bin/$l"
done
chmod +x "$D/bin/"*
cp /usr/bin/cat "$D/fake/herdr"

# A "terminal" (bash) whose child is a fake Herdr client; prints the terminal's pid.
term_with_client() { # term_with_client <HERDR_SESSION value or "">
  # No inherited HERDR_SOCKET_PATH (this test may run inside Herdr): Herdr
  # ranks it above HERDR_SESSION, so a leaked one makes every fake a
  # default-session client.
  env -u HERDR_SOCKET_PATH -u HERDR_PANE_ID -u HERDR_TAB_ID -u HERDR_WORKSPACE_ID \
    HOME=$D/home HERDR_SESSION="$1" bash -c "sleep 600 | '$D/fake/herdr'" > /dev/null 2>&1 &
  TERM_PID=$!; PIDS+=("$TERM_PID")
  for ((i = 0; i < 50; i++)); do pgrep -P "$TERM_PID" -x herdr > /dev/null && return; sleep 0.05; done
}
# The helper runs sealed: no display, no Hyprland socket, a session bus and
# runtime folder that lead nowhere. Only the stand-ins answer, so a command
# without one fails here instead of reaching the desktop.
mkdir -p "$D/run"
J() { env -u HERDR_SOCKET_PATH -u HERDR_SESSION -u HERDR_PANE_ID -u WAYLAND_DISPLAY -u HYPRLAND_INSTANCE_SIGNATURE -u DISPLAY -u QT_QPA_PLATFORMTHEME \
    DBUS_SESSION_BUS_ADDRESS="unix:path=$D/run/no-bus" XDG_RUNTIME_DIR="$D/run" HOME="$D/home" PATH="$D/bin:$PATH" OVH_CALLS="$CALLS" OVH_FIX="$FIX" "$@" "$ROOT/bin/overherd-jump" "${ARGS[@]}"; }
check() { # check <description> <python condition on r (result) and c (calls)>
  if python3 -I -c "import json,sys; r=json.loads(sys.argv[1] or '{}'); c=open(sys.argv[2]).read().splitlines() if sys.argv[2] else []; sys.exit(0 if ($2) else 1)" "$RESULT" "$CALLS"; then
    echo "PASS $1"; else echo "FAIL $1 (result: $RESULT; calls: $(tr '\n' '|' < "$CALLS"))"; FAILS=$((FAILS + 1)); fi
}
go() { : > "$CALLS"; RESULT=$(J "$@" 2>/dev/null | tail -1); }

SOCK=$D/home/.config/herdr/herdr.sock
WORK=$D/home/.config/herdr/sessions/work/herdr.sock
term_with_client ""; T1=$TERM_PID
bash -c "sleep 600; :" > /dev/null 2>&1 & T2=$!; PIDS+=("$T2")   # "; :" keeps bash as the parent
for ((i = 0; i < 50; i++)); do S2=$(pgrep -P "$T2" -x sleep) && break; sleep 0.05; done

echo "[{\"address\":\"0xa1\",\"pid\":$T1,\"title\":\"Herdr: alpha\",\"focusHistoryID\":5},
 {\"address\":\"0xb1\",\"pid\":$T2,\"title\":\"✳ work-65\",\"focusHistoryID\":7},
 {\"address\":\"0xZZ; rm -rf x\",\"pid\":$T2,\"title\":\"evil\",\"focusHistoryID\":0}]" > "$FIX"

ARGS=(herdr "$SOCK" w1:p1 alpha); go
check "default session: agent focus on that socket, then its client window" \
  "r.get('action')=='focused' and r.get('window')=='0xa1' and 'herdr agent focus w1:p1 SOCK=$SOCK' in c and any('address:0xa1' in x for x in c)"

echo "[{\"address\":\"0xa1\",\"pid\":$T1,\"title\":\"Herdr: alpha\",\"focusHistoryID\":5},
 {\"address\":\"0xa2\",\"pid\":$T1,\"title\":\"notes\",\"focusHistoryID\":1}]" > "$FIX"
ARGS=(herdr "$SOCK" w1:p1 alpha); go
check "single-instance terminal: the window naming the workspace" "r.get('window')=='0xa1'"
ARGS=(herdr "$SOCK" w1:p1); go
check "single-instance terminal, no label: the most recently used window" "r.get('window')=='0xa2'"

ARGS=(herdr "$WORK" w3:p1 beta); go
check "named session without a client: launch one for that session" \
  "r.get('action')=='launched' and 'herdr agent focus w3:p1 SOCK=$WORK' in c and any(x=='omarchy-launch-tui herdr --session work' for x in c)"

term_with_client "work"; TW=$TERM_PID
echo "[{\"address\":\"0xc1\",\"pid\":$TW,\"title\":\"x: beta\",\"focusHistoryID\":2},{\"address\":\"0xa1\",\"pid\":$T1,\"title\":\"Herdr: alpha\",\"focusHistoryID\":5}]" > "$FIX"
ARGS=(herdr "$WORK" w3:p1 beta); go
check "named session with a client: that session's window, not the default's" "r.get('window')=='0xc1'"

pkill -P "$T1"; kill "$T1"; wait "$T1" 2>/dev/null
ARGS=(herdr "$SOCK" w1:p1); go
check "no client open: Omarchy's own Herdr launcher" "r.get('action')=='launched' and any(x=='omarchy-launch-terminal-herdr ' or x=='omarchy-launch-terminal-herdr' for x in c)"
go OVERHERD_LAUNCH='["myterm","-e","herdr","--session","{session}"]'
check "a custom launch command; --session dropped for the default session" "any(x.strip()=='myterm -e herdr' for x in c)"

ARGS=(herdr "$SOCK" w1:p1); go HERDR_SESSION=leak HERDR_PANE_ID=w9:p9 HERDR_TAB_ID=w9:t9
check "the caller's HERDR_* (a jump run from inside Herdr) never reach herdr: only the socket it was given" \
  "'herdr agent focus w1:p1 SOCK=$SOCK' in c and not any('herdr-env-leak' in x for x in c)"
ARGS=(herdr "$SOCK" 'w1:p1;rm'); go
check "a bad pane id is refused and nothing runs" "r.get('ok') is False and c==[]"
ARGS=(herdr "relative/herdr.sock" w1:p1); go
check "a relative socket path is refused" "r.get('ok') is False and c==[]"

echo "[{\"address\":\"0xb1\",\"pid\":$T2,\"title\":\"✳ work-65\",\"focusHistoryID\":7},{\"address\":\"0xZZ; rm -rf x\",\"pid\":$T2,\"title\":\"evil\",\"focusHistoryID\":0}]" > "$FIX"
ARGS=(pid "$S2"); go
check "Claude outside Herdr: its terminal's window; a malformed address is ignored" \
  "r.get('window')=='0xb1' and not any('rm -rf' in x for x in c)"
ARGS=(pid "1; reboot"); go
check "a bad pid is refused" "r.get('ok') is False and c==[]"

ARGS=(pid "$S2"); go OVH_OLD_HYPR=1
check "an older Hyprland: falls back to focuswindow" "r.get('ok') is True and any(x=='hyprctl dispatch focuswindow address:0xb1' for x in c)"

# One terminal process, two windows (a single-instance terminal): the label
# (the agent's own title) picks the window that shows it, not the latest.
echo "[{\"address\":\"0xb1\",\"pid\":$T2,\"title\":\"✳ Other work\",\"focusHistoryID\":1},{\"address\":\"0xb2\",\"pid\":$T2,\"title\":\"✳ Quickshell SIGSEGV crash\",\"focusHistoryID\":5}]" > "$FIX"
ARGS=(pid "$S2" "Quickshell SIGSEGV crash"); go
check "Claude or Grok outside Herdr: of one terminal's windows, the one showing its title" "r.get('window')=='0xb2'"
ARGS=(pid "$S2"); go
check "...without a title, the latest used" "r.get('window')=='0xb1'"
ARGS=(window 0xb2); go
check "Codex outside Herdr: its own window, by address" "r.get('ok') is True and any('address:0xb2' in x for x in c)"
ARGS=(window '0xb2; rm -rf x'); go
check "a malformed window address is refused and nothing runs" "r.get('ok') is False and c==[]"
ARGS=(window 0xdead); go
check "a window that isn't there: nothing focused" "r.get('ok') is False and not any('dispatch' in x for x in c)"

# where (read-only): Herdr clients' windows by session, an agent's windows.
term_with_client ""; T1=$TERM_PID          # (the first default client was stopped above)
term_with_client "work"; T3=$TERM_PID
env -u HERDR_SOCKET_PATH -u HERDR_PANE_ID HOME=$D/elsewhere HERDR_SESSION="" bash -c "sleep 600 | '$D/fake/herdr'" > /dev/null 2>&1 & T4=$!; PIDS+=("$T4")
env -u HERDR_SOCKET_PATH -u HERDR_PANE_ID HOME=$D/home bash -c "sleep 600 | '$D/fake/herdr' - server" > /dev/null 2>&1 & T5=$!; PIDS+=("$T5")
for ((i = 0; i < 50; i++)); do pgrep -P "$T4" -x herdr > /dev/null && pgrep -P "$T5" -x herdr > /dev/null && break; sleep 0.05; done
echo "[{\"address\":\"0xa1\",\"pid\":$T1,\"title\":\"Herdr: alpha\",\"focusHistoryID\":5},
 {\"address\":\"0xb1\",\"pid\":$T2,\"title\":\"x\",\"focusHistoryID\":7},
 {\"address\":\"0xc1\",\"pid\":$T3,\"title\":\"Herdr: work\",\"focusHistoryID\":2},
 {\"address\":\"0xd1\",\"pid\":$T4,\"title\":\"other user\",\"focusHistoryID\":3},
 {\"address\":\"0xe1\",\"pid\":$T5,\"title\":\"a server\",\"focusHistoryID\":4}]" > "$FIX"
ARGS=(where "$S2"); go
check "where: each session's client windows (another HOME's and a server's left out)" \
  "r.get('ok') is True and r.get('clients')=={'': ['0xa1'], 'work': ['0xc1']}"
check "...and each agent pid's windows (its terminal's)" "r.get('pids')=={'$S2': {'windows': ['0xb1']}}"
check "...read-only: nothing dispatched" "not any('dispatch' in x for x in c)"
ARGS=(where "$S2" "1;reboot"); go
check "where: a bad pid is refused" "r.get('ok') is False"
ARGS=(where "$S2"); go OVH_HYPR_FAIL=1
check "where: hyprctl failing is not-ok, never 'no windows' (the service keeps what it knew)" "r.get('ok') is False and 'clients' not in r"
# A client pointed at a named session by HERDR_SOCKET_PATH (no --session) is that session's.
env -u HERDR_SESSION -u HERDR_PANE_ID HOME=$D/home HERDR_SOCKET_PATH="$WORK" bash -c "sleep 600 | '$D/fake/herdr'" > /dev/null 2>&1 & T7=$!; PIDS+=("$T7")
for ((i = 0; i < 50; i++)); do pgrep -P "$T7" -x herdr > /dev/null && break; sleep 0.05; done
echo "[{\"address\":\"0xa1\",\"pid\":$T1,\"title\":\"Herdr: alpha\",\"focusHistoryID\":5},
 {\"address\":\"0xf7\",\"pid\":$T7,\"title\":\"x: beta\",\"focusHistoryID\":1}]" > "$FIX"
ARGS=(where); go
check "where: a client given a named session's socket (HERDR_SOCKET_PATH) is that session's" "'0xf7' in r.get('clients', {}).get('work', []) and '0xf7' not in r.get('clients', {}).get('', [])"
pkill -P "$T7" 2>/dev/null; kill "$T7" 2>/dev/null
# A client of a remote machine isn't the local default session's.
env -u HERDR_SOCKET_PATH -u HERDR_PANE_ID HOME=$D/home HERDR_SESSION="" bash -c "sleep 600 | '$D/fake/herdr' -- - --remote box" > /dev/null 2>&1 & T6=$!; PIDS+=("$T6")
for ((i = 0; i < 50; i++)); do pgrep -P "$T6" -x herdr > /dev/null && break; sleep 0.05; done
echo "[{\"address\":\"0xa1\",\"pid\":$T1,\"title\":\"Herdr: alpha\",\"focusHistoryID\":5},
 {\"address\":\"0xf1\",\"pid\":$T6,\"title\":\"remote\",\"focusHistoryID\":1}]" > "$FIX"
ARGS=(where); go
check "where: a client of a remote machine (--remote) isn't the local session's" "r.get('clients', {}).get('')==['0xa1']"
# One terminal process, Herdr's window and a shell that only mentions the
# workspace: Herdr's is the one with Herdr's own title ("<host>: <workspace>").
echo "[{\"address\":\"0xa1\",\"pid\":$T1,\"title\":\"Herdr: alpha\",\"focusHistoryID\":5},
 {\"address\":\"0xa3\",\"pid\":$T1,\"title\":\"cody@host: ~/alpha\",\"focusHistoryID\":1}]" > "$FIX"
ARGS=(herdr "$SOCK" w1:p1 alpha); go
check "single-instance terminal: Herdr's own title, not a shell that mentions the workspace" "r.get('window')=='0xa1'"

echo "jump: $FAILS failed"
exit $FAILS
