#!/bin/bash
# bin/overherd-jump with stand-in hyprctl / herdr / launchers (each logs its
# argv). Fake Herdr clients are real processes named "herdr" (a copy of cat
# reading a pipe that never closes) under a scratch HOME, so the /proc walk
# is real and the user's own Herdr client (another HOME) is never matched; a
# fake Codex is a copy of sleep named "codex". `notify` talks to a stand-in
# notification server (tests/notify-server.py) on a private D-Bus.
set -u
ROOT=$(cd "$(dirname "$0")/.." && pwd)
source "$ROOT/tests/sealed.sh"
D=$(mktemp -d -t ovh-jump.XXXXXX)
mkdir -p "$D/bin" "$D/fake" "$D/home"
CALLS=$D/calls.log
FIX=$D/clients.json
FAILS=0
PIDS=()
cleanup() {
  for p in "${PIDS[@]}"; do pkill -P "$p" 2>/dev/null; kill "$p" 2>/dev/null; done
  wait 2>/dev/null
  sealed_bus_stop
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
for l in omarchy-launch-terminal-herdr omarchy-launch-tui; do
  printf '#!/bin/bash\necho "%s $*" >> "$OVH_CALLS"\nenv | grep -E "^((OVERHERD|HERDR)_|MALLOC_CONF=)" | sed "s/^/launch-env /" >> "$OVH_CALLS"\n' "$l" > "$D/bin/$l"
done
chmod +x "$D/bin/"*
cp /usr/bin/cat "$D/fake/herdr"
cp /usr/bin/sleep "$D/fake/codex"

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

ARGS=(herdr w1:p1); go OVERHERD_SOCKET="$SOCK" OVERHERD_LABEL=alpha
check "default session: agent focus on that socket, then its client window" \
  "r.get('action')=='focused' and r.get('window')=='0xa1' and 'herdr agent focus w1:p1 SOCK=$SOCK' in c and any('address:0xa1' in x for x in c)"

echo "[{\"address\":\"0xa1\",\"pid\":$T1,\"title\":\"Herdr: alpha\",\"focusHistoryID\":5},
 {\"address\":\"0xa2\",\"pid\":$T1,\"title\":\"notes\",\"focusHistoryID\":1}]" > "$FIX"
ARGS=(herdr w1:p1); go OVERHERD_SOCKET="$SOCK" OVERHERD_LABEL=alpha
check "single-instance terminal: the window naming the workspace" "r.get('window')=='0xa1'"
ARGS=(herdr w1:p1); go OVERHERD_SOCKET="$SOCK"
check "single-instance terminal, no label: the most recently used window" "r.get('window')=='0xa2'"

ARGS=(herdr w3:p1); go OVERHERD_SOCKET="$WORK" OVERHERD_LABEL=beta
check "named session without a client: launch one for that session" \
  "r.get('action')=='launched' and 'herdr agent focus w3:p1 SOCK=$WORK' in c and any(x=='omarchy-launch-tui herdr --session work' for x in c)"
ARGS=(herdr w3:p1); go OVERHERD_SOCKET="$WORK" OVERHERD_LABEL=beta OVERHERD_NO_LAUNCH=1
check "...asked again moments later (OVERHERD_NO_LAUNCH): the agent focused, nothing launched (its window is on its way)" \
  "r.get('ok') is True and r.get('action')=='starting' and 'herdr agent focus w3:p1 SOCK=$WORK' in c and not any(x.startswith('omarchy-launch') for x in c)"

term_with_client "work"; TW=$TERM_PID
echo "[{\"address\":\"0xc1\",\"pid\":$TW,\"title\":\"x: beta\",\"focusHistoryID\":2},{\"address\":\"0xa1\",\"pid\":$T1,\"title\":\"Herdr: alpha\",\"focusHistoryID\":5}]" > "$FIX"
ARGS=(herdr w3:p1); go OVERHERD_SOCKET="$WORK" OVERHERD_LABEL=beta
check "named session with a client: that session's window, not the default's" "r.get('window')=='0xc1'"
ARGS=(herdr w3:p1); go OVERHERD_SOCKET="$WORK" OVERHERD_LABEL=beta OVH_HYPR_FAIL=1
check "hyprctl failing during a Herdr jump: not-ok, and no second Herdr window opened (a failed lookup isn't 'no window')" \
  "r.get('ok') is False and r.get('error')=='hyprctl failed' and not any(x.startswith('omarchy-launch') for x in c)"

pkill -P "$T1"; kill "$T1"; wait "$T1" 2>/dev/null
ARGS=(herdr w1:p1); go OVERHERD_SOCKET="$SOCK" MALLOC_CONF=background_thread:true
check "no client open: a new window by Omarchy's TUI launcher (not 4.6's launch-or-focus, which can raise another session's window)" "r.get('action')=='launched' and any(x=='omarchy-launch-tui herdr' for x in c)"
check "...and the terminal it opens gets none of the helper's OVERHERD_* or HERDR_* variables, nor the shell's MALLOC_CONF" "not any(x.startswith('launch-env') for x in c)"

ARGS=(herdr w1:p1); go OVERHERD_SOCKET="$SOCK" HERDR_SESSION=leak HERDR_PANE_ID=w9:p9 HERDR_TAB_ID=w9:t9
check "the caller's HERDR_* (a jump run from inside Herdr) never reach herdr: only the socket it was given" \
  "'herdr agent focus w1:p1 SOCK=$SOCK' in c and not any('herdr-env-leak' in x for x in c)"
ARGS=(herdr 'w1:p1;rm'); go OVERHERD_SOCKET="$SOCK"
check "a bad pane id is refused and nothing runs" "r.get('ok') is False and c==[]"
ARGS=(herdr w1:p1); go OVERHERD_SOCKET=relative/herdr.sock
check "a relative socket path is refused" "r.get('ok') is False and c==[]"
ARGS=(herdr w1:p1); go OVERHERD_SOCKET="$SOCK" OVERHERD_LABEL=$'alpha\nx'
check "a label with a control character is refused" "r.get('ok') is False and c==[]"
ARGS=(herdr "$SOCK" w1:p1 alpha); go
check "the old form (socket and label as arguments) is refused: agent text never goes in argv" "r.get('ok') is not True and c==[]"

echo "[{\"address\":\"0xb1\",\"pid\":$T2,\"title\":\"✳ work-65\",\"focusHistoryID\":7},{\"address\":\"0xZZ; rm -rf x\",\"pid\":$T2,\"title\":\"evil\",\"focusHistoryID\":0}]" > "$FIX"
ARGS=(pid "$S2"); go
check "Claude outside Herdr: its terminal's window; a malformed address is ignored" \
  "r.get('window')=='0xb1' and not any('rm -rf' in x for x in c)"
ARGS=(pid "1; reboot"); go
check "a bad pid is refused" "r.get('ok') is False and c==[]"
ARGS=(pid "$S2"); go OVH_HYPR_FAIL=1
check "hyprctl failing: said as that, not as 'no window'" "r.get('ok') is False and r.get('error')=='hyprctl failed'"

ARGS=(pid "$S2"); go OVH_OLD_HYPR=1
check "an older Hyprland: falls back to focuswindow" "r.get('ok') is True and any(x=='hyprctl dispatch focuswindow address:0xb1' for x in c)"

# One terminal process, two windows (a single-instance terminal): the label
# (the agent's own title) picks the window that shows it, not the latest.
echo "[{\"address\":\"0xb1\",\"pid\":$T2,\"title\":\"✳ Other work\",\"focusHistoryID\":1},{\"address\":\"0xb2\",\"pid\":$T2,\"title\":\"✳ Quickshell SIGSEGV crash\",\"focusHistoryID\":5}]" > "$FIX"
ARGS=(pid "$S2"); go OVERHERD_TITLE="Quickshell SIGSEGV crash"
check "Claude or Grok outside Herdr: of one terminal's windows, the one showing its title" "r.get('window')=='0xb2'"
ARGS=(pid "$S2"); go
check "...without a title, the latest used" "r.get('window')=='0xb1'"
ARGS=(window 0xb2); go
check "a window no codex runs in (its title can be set by any program): not focused" "r.get('ok') is False and not any('dispatch' in x for x in c)"
# A terminal with a codex in it (a copy of sleep named codex, under bash).
bash -c "'$D/fake/codex' 600; :" > /dev/null 2>&1 & T8=$!; PIDS+=("$T8")
for ((i = 0; i < 50; i++)); do pgrep -P "$T8" -x codex > /dev/null && break; sleep 0.05; done
echo "[{\"address\":\"0xb2\",\"pid\":$T2,\"title\":\"[ . ] Action Required | fake | x\",\"focusHistoryID\":5},{\"address\":\"0xc8\",\"pid\":$T8,\"title\":\"[ . ] Action Required | t | y\",\"focusHistoryID\":3}]" > "$FIX"
ARGS=(window 0xc8); go
check "Codex outside Herdr: its own window, by address, a codex running in it" "r.get('ok') is True and any('address:0xc8' in x for x in c)"
ARGS=(window '0xb2; rm -rf x'); go
check "a malformed window address is refused and nothing runs" "r.get('ok') is False and c==[]"
ARGS=(window 0xdead); go
check "a window that isn't there: nothing focused" "r.get('ok') is False and not any('dispatch' in x for x in c)"
ARGS=(window 0xc8); go OVH_HYPR_FAIL=1
check "...hyprctl failing: said as that, not as 'no window'" "r.get('ok') is False and r.get('error')=='hyprctl failed' and not any('dispatch' in x for x in c)"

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
# A window list past the helper's cap (titles are any program's): read as it
# arrives, the command stopped, not-ok; nothing buffered whole.
BIG=$D/big-clients.json; python3 -I -c 'import json,sys; open(sys.argv[1],"w").write(json.dumps([{"address":"0x%x" % i,"pid":1,"title":"t" * 2000,"focusHistoryID":i} for i in range(2300)]))' "$BIG"
ARGS=(where "$S2"); go OVH_FIX="$BIG"
check "where: a window list over the cap (4 MB) is not-ok, not a list" "r.get('ok') is False and 'clients' not in r and $(stat -c %s "$BIG") > 4194304"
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
ARGS=(herdr w1:p1); go OVERHERD_SOCKET="$SOCK" OVERHERD_LABEL=alpha
check "single-instance terminal: Herdr's own title, not a shell that mentions the workspace" "r.get('window')=='0xa1'"

# notify: to a stand-in notification server on a private bus, as Omarchy's
# own sender would call it, the text from the environment.
NLOG=$D/notify.log
echo "[{\"address\":\"0xb2\",\"pid\":$T2,\"title\":\"[ . ] Action Required | fake | x\",\"focusHistoryID\":5},{\"address\":\"0xc8\",\"pid\":$T8,\"title\":\"[ . ] Action Required | t | y\",\"focusHistoryID\":3}]" > "$FIX"
if sealed_bus_start "$ROOT/tests/nested-bus.conf"; then
  env -u DISPLAY -u WAYLAND_DISPLAY DBUS_SESSION_BUS_ADDRESS="$SEALED_BUS" python3 -I "$ROOT/tests/notify-server.py" "$NLOG" > /dev/null 2>&1 & NS=$!; PIDS+=("$NS")
  for ((i = 0; i < 50; i++)); do [ -e "$NLOG.ready" ] && break; sleep 0.1; done
  N() { : > "$CALLS"; rm -f "$NLOG"; RESULT=$(env -u HERDR_SOCKET_PATH -u WAYLAND_DISPLAY -u HYPRLAND_INSTANCE_SIGNATURE -u DISPLAY \
      DBUS_SESSION_BUS_ADDRESS="$SEALED_BUS" HOME="$D/home" PATH="$D/bin:$PATH" OVH_CALLS="$CALLS" OVH_FIX="$FIX" "$@" "$ROOT/bin/overherd-jump" notify 2>/dev/null | tail -1); }
  sent() { python3 -I -c "import json,os,sys; L=[json.loads(x) for x in open(sys.argv[1])] if os.path.exists(sys.argv[1]) else []; n=L[-1] if L else {}; sys.exit(0 if ($1) else 1)" "$NLOG"; }
  ncheck() { if sent "$2"; then echo "PASS $1"; else echo "FAIL $1 (result: $RESULT; sent: $(cat "$NLOG" 2>/dev/null))"; FAILS=$((FAILS + 1)); fi; }
  N OVERHERD_HEAD="Fix it needs you" OVERHERD_BODY="Run: export TOKEN=s3cret && make" OVERHERD_IMAGE="$ROOT/icon.svg" OVERHERD_CLICK="0123456789abcdef01234567"
  ncheck "notify: the title and request reach the server (from the environment)" "len(L)==1 and n['app']=='Overherd' and n['summary']=='Fix it needs you' and n['body']=='Run: export TOKEN=s3cret && make'"
  ncheck "...with Omarchy's hints: urgency normal, Overherd's picture, the click as an argument list" "n['hints']=={'urgency': 1, 'image-path': '$ROOT/icon.svg', 'omarchy-exec-argv': json.dumps(['omarchy-shell', '-q', 'io.github.cwilliams5.overherd.control', 'jump', '0123456789abcdef01234567'])} and n['timeout']==-1 and n['icon']=='' and n['replaces']==0"
  N OVERHERD_HEAD="Overherd updated" OVERHERD_BODY="Version 9 is installed."
  ncheck "notify without a click: no click hint" "len(L)==1 and 'omarchy-exec-argv' not in n['hints'] and 'image-path' not in n['hints']"
  N OVERHERD_HEAD="x" OVERHERD_BODY="y" OVERHERD_CLICK="default/w1:p1; rm -rf ~"
  ncheck "notify: a malformed click is refused, nothing sent" "L==[]"
  N OVERHERD_HEAD="x" OVERHERD_BODY="y" OVERHERD_CLICK="default/w1:p1"
  ncheck "notify: a click that is an agent's key, not an opaque handle, is refused (#17591)" "L==[]"
  N OVERHERD_HEAD="" OVERHERD_BODY="y"
  ncheck "notify: no headline, nothing sent" "L==[]"
  N OVERHERD_HEAD="Fake needs you" OVERHERD_BODY="y" OVERHERD_CLICK="0123456789abcdef01234567" OVERHERD_CODEX_WINDOW=0xb2
  ncheck "notify for a Codex row whose window runs no codex (a title any program can set): nothing sent" "L==[]"
  N OVERHERD_HEAD="Thread needs you" OVERHERD_BODY="y" OVERHERD_CLICK="0123456789abcdef01234567" OVERHERD_CODEX_WINDOW=0xc8
  ncheck "notify for a Codex row with a codex in its window: sent" "len(L)==1 and n['summary']=='Thread needs you'"
  N OVERHERD_HEAD="x" OVERHERD_BODY="y" OVERHERD_CODEX_WINDOW="0xc8;x"
  ncheck "notify: a malformed Codex window is refused" "L==[]"
  kill "$NS" 2>/dev/null; wait "$NS" 2>/dev/null
else
  echo "FAIL no private bus for the notify checks"; FAILS=$((FAILS + 1))
fi

# salt: the private salt of the click handles, made once, in the runtime folder.
ARGS=(salt); go
check "salt: 32 hex digits, made on first use" "r.get('ok') and len(r.get('salt',''))==32"
S1=$(python3 -I -c 'import json,sys; print(json.loads(sys.argv[1]).get("salt",""))' "$RESULT")
[ "$(stat -c %a "$D/run/overherd")" = 700 ] && [ "$(stat -c %a "$D/run/overherd/click-salt")" = 600 ] \
  && echo "PASS salt: the folder 0700, the file 0600" || { echo "FAIL salt modes: $(stat -c '%a %n' "$D/run/overherd" "$D/run/overherd/click-salt")"; FAILS=$((FAILS + 1)); }
go; check "salt: the same one next time (a toast in the history still resolves)" "r.get('salt')=='$S1'"
chmod 640 "$D/run/overherd/click-salt"; go
check "salt: one others can read is refused" "r.get('ok') is False and 'salt' not in r"
rm -f "$D/run/overherd/click-salt"; ln -s "$D/home/elsewhere" "$D/run/overherd/click-salt"; go
check "salt: a link in its place is refused" "r.get('ok') is False"
[ -e "$D/home/elsewhere" ] && { echo "FAIL salt: written through a link"; FAILS=$((FAILS + 1)); } || echo "PASS salt: ...and nothing is written where it points"
rm -f "$D/run/overherd/click-salt"; : > "$D/run/overherd/click-salt"; chmod 600 "$D/run/overherd/click-salt"; go
check "salt: an empty one (a write cut short) is made again" "r.get('ok') and len(r.get('salt',''))==32 and r.get('salt')!='$S1'"
chmod 755 "$D/run/overherd"; go
check "salt: a folder others can read is refused" "r.get('ok') is False"
chmod 700 "$D/run/overherd"
ARGS=(salt); go XDG_RUNTIME_DIR=
check "salt: no runtime folder, no salt" "r.get('ok') is False"

echo "jump: $FAILS failed"
exit $FAILS
