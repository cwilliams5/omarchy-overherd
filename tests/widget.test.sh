#!/bin/bash
# The real Service.qml and BarWidget.qml together, offscreen, against a
# THROWAWAY Herdr server and a scratch Claude folder. Nothing reaches the
# desktop or the user's files:
# - Qt's offscreen platform; Omarchy's KeyboardPanel (a layer-shell window)
#   swapped for a stub that builds the panel's content in place; every other
#   Ui component is Omarchy's own.
# - HOME and every XDG folder point into a scratch folder; every HERDR_*
#   variable is unset (this may run inside Herdr), so the real `herdr` only
#   ever sees the scratch server.
# - Sealed (tests/sealed.sh): everything it starts runs on a private D-Bus
#   that can start nothing, with no display and no GTK platform theme (which
#   would reach the real compositor or Xwayland). The suite checks its own
#   seals at the end.
# - Logging stand-ins first on PATH for hyprctl, notifications, launchers and
#   Omarchy's usage updater.
set -u
ROOT=$(cd "$(dirname "$0")/.." && pwd)
source "$ROOT/tests/sealed.sh"            # read the real bus before anything changes
D=$(mktemp -d -t ovh-w.XXXXXX)
H=$D/home
mkdir -p -m 700 "$D/run"
mkdir -p "$D/repo" "$D/cfg/Ui" "$D/bin" "$H/.config/omarchy" "$H/.local/state/omarchy/agents/usage" "$H/.local/share" "$H/.cache" "$H/.claude/sessions" "$H/.claude/projects/-home-u-proj"
cp -r "$ROOT/src" "$ROOT/bin" "$ROOT/icon.svg" "$D/repo/"
# The helper, wrapped: every run's arguments go to $ARGVS (agent text must
# never be among them); `notify` is logged to $CALLS as one line from its
# environment instead of reaching a notification server (tests/jump.test.sh
# tests the real send); everything else runs the real helper.
ARGVS=$D/argvs.txt; : > "$ARGVS"
NOTES=$D/notes.txt; : > "$NOTES"          # every toast, kept (CALLS is emptied along the way)
mv "$D/repo/bin/overherd-jump" "$D/repo/bin/overherd-jump.real"
# The files on disk one version ahead of the running code (an update the
# shell hasn't restarted for).
python3 -I -c 'import json,sys; m=json.load(open(sys.argv[1])); m["version"]="9.9.9"; json.dump(m, open(sys.argv[2],"w"))' "$ROOT/manifest.json" "$D/repo/manifest.json"
CALLS=$D/calls.txt; : > "$CALLS"
LOG=$D/qs.log
SOCK=$H/.config/herdr/herdr.sock
WSOCK=$H/.config/herdr/sessions/work/herdr.sock
FAILS=0
PIDS=() SPID="" QPID=""

cleanup() {
  [ -n "$QPID" ] && kill "$QPID" 2>/dev/null
  [ -S "$SOCK" ] && E herdr server stop >/dev/null 2>&1
  [ -S "$WSOCK" ] && E herdr --session work server stop >/dev/null 2>&1
  [ -n "$SPID" ] && kill "$SPID" 2>/dev/null
  for p in "${PIDS[@]}"; do kill "$p" 2>/dev/null; done
  wait 2>/dev/null
  sealed_bus_stop
  if [ "$FAILS" = 0 ]; then rm -rf "$D"; else echo "kept: $D"; fi
}
trap cleanup EXIT
sealed_bus_start "$ROOT/tests/nested-bus.conf" || { echo "FAIL no private bus"; FAILS=1; exit 1; }

# The scratch environment, as a command prefix. Background programs start as
# "${ENVV[@]}" prog ... & (a plain command, so $! is the program itself; a
# function run with & would make $! the subshell around it).
ENVV=(env)
for v in $(compgen -e | grep -E '^(HERDR_.*|HYPRLAND_INSTANCE_SIGNATURE|WAYLAND_DISPLAY|DISPLAY|QT_QPA_PLATFORMTHEME|TMUX|TMUX_PANE|CLAUDE_CONFIG_DIR|GROK_HOME|CODEX_HOME)$'); do ENVV+=(-u "$v"); done
ENVV+=(DBUS_SESSION_BUS_ADDRESS="$SEALED_BUS" HOME="$H" XDG_CONFIG_HOME="$H/.config" XDG_STATE_HOME="$H/.local/state" XDG_DATA_HOME="$H/.local/share"
       XDG_CACHE_HOME="$H/.cache" XDG_RUNTIME_DIR="$D/run" PATH="$D/bin:$PATH")   # its own runtime folder: the click salt lands there
E() { "${ENVV[@]}" "$@"; }   # run with the scratch environment
pass() { echo "PASS $1"; }
fail() { echo "FAIL $1"; FAILS=$((FAILS + 1)); }
ipc() { E QT_QPA_PLATFORM=offscreen qs ipc -p "$D/cfg" --any-display call -- "$@" 2>/dev/null; }
# eventually <n> <description> <shell condition>: up to n*10 tries, 0.1 s
# apart. Each try's own time comes on top (an IPC call, python), so on a busy
# machine it runs well past n seconds: never use it to prove a deadline.
eventually() {
  local i
  for ((i = 0; i < $1 * 10; i++)); do eval "$3" && { pass "$2"; return 0; }; sleep 0.1; done
  fail "$2"; return 1
}

# ---- Omarchy's UI kit, with the layer-shell panel stubbed
ln -s /usr/share/omarchy/shell/Commons "$D/cfg/Commons"
for f in /usr/share/omarchy/shell/Ui/*; do [ "$(basename "$f")" = KeyboardPanel.qml ] || ln -s "$f" "$D/cfg/Ui/"; done
[ -e "${XDG_CONFIG_HOME:-$HOME/.config}/omarchy/current" ] && ln -s "$(readlink -f "${XDG_CONFIG_HOME:-$HOME/.config}/omarchy/current")" "$H/.config/omarchy/current"
cat > "$D/cfg/Ui/KeyboardPanel.qml" <<'EOF'
import QtQuick
// Test stand-in for Omarchy's KeyboardPanel: its content built at once, never a window.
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
  width: contentWidth
  height: 2000
  Loader { id: loader; sourceComponent: root.content; width: root.contentWidth; height: 2000 }
}
EOF

# ---- stand-ins
for c in omarchy-notification-send omarchy-agent-usage-update omarchy-launch-terminal-herdr omarchy-launch-tui; do
  printf '#!/bin/sh\necho "%s $*" >> "%s"\n' "$c" "$CALLS" > "$D/bin/$c"
done
cat > "$D/repo/bin/overherd-jump" <<WRAP
#!/bin/sh
printf '%s\n' "\$*" >> "$ARGVS"
if [ "\$1" = notify ]; then
  echo "notify image=\$OVERHERD_IMAGE click=\$OVERHERD_CLICK codex=\$OVERHERD_CODEX_WINDOW head=\$OVERHERD_HEAD body=\$OVERHERD_BODY" | tee -a "$NOTES" >> "$CALLS"
  exit 0
fi
exec python3 -I "$D/repo/bin/overherd-jump.real" "\$@"
WRAP
chmod +x "$D/repo/bin/overherd-jump"
# One window, owned by this script: the terminal the stand-in Claude and Grok
# (its children) run in, as `overherd-jump where` and the jump find it.
# While $D/twowin exists, that terminal has a second window showing the
# outside Claude's title (a single-instance terminal).
printf '#!/bin/sh\nif [ "$1" = clients ] && [ -f "%s/nowins" ]; then echo "[]"; exit 0; fi\nif [ "$1" = clients ]; then if [ -f "%s/twowin" ]; then echo "[{\\"address\\":\\"0xbeef\\",\\"pid\\":%s,\\"title\\":\\"an editor\\",\\"focusHistoryID\\":1},{\\"address\\":\\"0xbee2\\",\\"pid\\":%s,\\"title\\":\\"✳ Fix the hello file\\",\\"focusHistoryID\\":5}]"; else echo "[{\\"address\\":\\"0xbeef\\",\\"pid\\":%s,\\"title\\":\\"an editor\\",\\"focusHistoryID\\":1}]"; fi; exit 0; fi\necho "hyprctl $*" >> "%s"\necho ok\n' "$D" "$D" "$$" "$$" "$$" "$CALLS" > "$D/bin/hyprctl"
# timeout: logged (it runs `overherd-jump where` and Herdr snapshots), then the real one.
WHERES=$D/timeouts.txt; : > "$WHERES"
# While $D/slowwhere exists, `where` answers 2.5 s late (a loaded machine).
# While $D/liewhere exists, the next `where` answers in full and then fails
# (exit 1): its answer must not be used.
# While $D/okfalsewhere exists, the next `where` says it failed but exits 0
# (its answer must still not be used).
# While $D/failwhere exists, the next `where` fails the way the helper does
# when hyprctl fails (and the flag goes).
printf '#!/bin/sh\necho "timeout $*" >> "%s"\ncase "$*" in *" where"*) [ -f "%s/slowwhere" ] && sleep 2.5; if [ -f "%s/liewhere" ]; then rm -f "%s/liewhere"; /usr/bin/timeout "$@"; exit 1; fi; if [ -f "%s/okfalsewhere" ]; then rm -f "%s/okfalsewhere"; echo "{\\"ok\\": false, \\"error\\": \\"hyprctl failed\\"}"; exit 0; fi; if [ -f "%s/failwhere" ]; then rm -f "%s/failwhere"; echo "{\\"ok\\": false, \\"error\\": \\"hyprctl failed\\"}"; exit 1; fi ;; esac\nexec /usr/bin/timeout "$@"\n' "$WHERES" "$D" "$D" "$D" "$D" "$D" "$D" "$D" > "$D/bin/timeout"
# omarchy-shell: a toast's click asks the service to jump; this one sends it
# to the test's own shell (the test runs a toast's click itself).
printf '#!/bin/sh\necho "omarchy-shell $*" >> "%s"\n[ "$1" = -q ] && shift\nexec env QT_QPA_PLATFORM=offscreen qs ipc -p "%s" --any-display call -- "$@"\n' "$CALLS" "$D/cfg" > "$D/bin/omarchy-shell"
# tail: every transcript read is logged, then the real tail runs.
TAILS=$D/tails.txt; : > "$TAILS"
printf '#!/bin/sh\necho "tail $*" >> "%s"\nexec /usr/bin/tail "$@"\n' "$TAILS" > "$D/bin/tail"
# The reader's tail reads, logged as "tail -c <bytes> -- <file>" (the file
# comes in its environment, never its arguments), then the real one.
mv "$D/repo/bin/overherd-read" "$D/repo/bin/overherd-read.real"
# Reads of the settings file alone (the settings reader's), logged to $SREADS.
SREADS=$D/settings-reads.txt; : > "$SREADS"
# While $D/fail-settings-read exists, the next settings read fails, 2 s late (and the flag goes).
printf '#!/bin/sh\n[ "$1" = --tail ] && [ -f "$OVERHERD_FILE" ] && echo "tail -c $2 -- $OVERHERD_FILE" >> "%s"\n[ "$OVERHERD_FILES" = "%s" ] && echo read >> "%s"\n[ "$OVERHERD_FILES" = "%s" ] && [ -e "%s/fail-settings-read" ] && { rm -f "%s/fail-settings-read"; sleep 2; exit 1; }\nexec python3 -I "%s" "$@"\n' "$TAILS" "$H/.config/omarchy/overherd.json" "$SREADS" "$H/.config/omarchy/overherd.json" "$D" "$D" "$D/repo/bin/overherd-read.real" > "$D/repo/bin/overherd-read"
chmod +x "$D/repo/bin/overherd-read"
# The settings writer, with stand-ins for other programs acting between
# Overherd's read and its write, each once, while its flag file exists:
# edit-during-save (another program's save, in place), repoint-during-save
# (the settings link re-pointed to the file the flag names), slow-save (a
# second's wait first, so a click can queue behind it), edit-after-save
# (the file edited once the write is done: the read-back won't match),
# answer-once (the writer not run: the exit code in the flag file answered),
# copy-after-save (the file replaced by an identical copy once the write is
# done: the read back finds the bytes, in another file), break-during-save
# (another program's in-place save that leaves the file broken).
# Every run is logged to $WRITES.
WRITES=$D/writes.txt; : > "$WRITES"
mv "$D/repo/bin/overherd-write" "$D/repo/bin/overherd-write.real"
cat > "$D/repo/bin/overherd-write" <<WRAP
#!/bin/sh
echo write >> "$WRITES"
if [ -e "$D/answer-once" ]; then c=\$(cat "$D/answer-once"); rm -f "$D/answer-once"; cat > /dev/null; exit "\$c"; fi
[ -e "$D/slow-save" ] && { rm -f "$D/slow-save"; sleep 1; }
if [ -e "$D/edit-during-save" ]; then
  rm -f "$D/edit-during-save"
  python3 -I -c 'import json,sys; p=sys.argv[1]; d=json.load(open(p)); d["outside"]=True; open(p,"w").write(json.dumps(d))' "\$1"
fi
if [ -e "$D/break-during-save" ]; then
  rm -f "$D/break-during-save"; printf '{broken' > "\$1"
fi
if [ -e "$D/copy-after-save" ]; then
  rm -f "$D/copy-after-save"
  "$D/repo/bin/overherd-write.real" "\$@"; c=\$?
  cp -p "\$1" "\$1.copy" && mv -f "\$1.copy" "\$1"
  exit \$c
fi
if [ -e "$D/repoint-during-save" ]; then
  t=\$(cat "$D/repoint-during-save"); rm -f "$D/repoint-during-save"; ln -sfn "\$t" "\$1"
fi
if [ -e "$D/edit-after-save" ]; then
  rm -f "$D/edit-after-save"
  "$D/repo/bin/overherd-write.real" "\$@"; c=\$?
  python3 -I -c 'import json,sys; p=sys.argv[1]; d=json.load(open(p)); d["outside2"]=True; open(p,"w").write(json.dumps(d))' "\$1"
  exit \$c
fi
"$D/repo/bin/overherd-write.real" "\$@"; c=\$?
echo "exit \$c \$(date +%T.%N | cut -c1-12)" >> "$WRITES"
exit \$c
WRAP
chmod +x "$D/repo/bin/overherd-write"
chmod +x "$D/bin/"*

# ---- Omarchy's bar without its Agents widget, and a usage record
echo '{"bar":{"layout":{"right":[{"id":"io.github.cwilliams5.overherd"}]}},"plugins":[]}' > "$H/.config/omarchy/shell.json"
echo '{"schemaVersion":1,"ready":true,"name":"Claude","limitsStale":false,"limits":[{"label":"Weekly (7-day)","percent":0.42,"resetsAt":"2099-01-01T00:00:00Z"},{"label":"Fable Weekly","percent":0.2,"resetsAt":"2099-01-01T00:00:00Z"}]}' \
  > "$H/.local/state/omarchy/agents/usage/claude.json"

# ---- a Claude session outside Herdr, waiting on a permission prompt
sleep 600 > /dev/null 2>&1 < /dev/null & CPID=$!; PIDS+=("$CPID")
SID=$(cat /proc/sys/kernel/random/uuid)
PS=$(awk '{sub(/.*\) /, ""); print $20}' /proc/$CPID/stat)
printf '%s\n' '{"type":"ai-title","aiTitle":"Fix the hello file","sessionId":"x"}' "{\"type\":\"assistant\",\"effort\":\"xhigh\",\"message\":{\"model\":\"claude-opus-5-5\",\"usage\":{\"input_tokens\":5,\"cache_read_input_tokens\":12000},\"content\":[{\"type\":\"tool_use\",\"id\":\"t1\",\"name\":\"Bash\",\"input\":{\"command\":\"touch hello.txt\"}}]}}" > "$H/.claude/projects/-home-u-proj/$SID.jsonl"
echo "{\"pid\":$CPID,\"sessionId\":\"$SID\",\"cwd\":\"/home/u/proj\",\"name\":\"proj-1\",\"status\":\"waiting\",\"waitingFor\":\"permission prompt\",\"kind\":\"interactive\",\"procStart\":\"$PS\",\"statusUpdatedAt\":1}" > "$H/.claude/sessions/$CPID.json"

# ---- a Grok session outside Herdr (its registry, event log and summary)
sleep 600 > /dev/null 2>&1 < /dev/null & GPID=$!; PIDS+=("$GPID")
GSID=01a23eca-1971-7ee3-babd-e63162e8d0ba
GDIR="$H/.grok/sessions/%2Fhome%2Fu%2Fgproj/$GSID"; mkdir -p "$GDIR"
printf '%s\n' '{"type":"turn_started"}' '{"type":"turn_ended","outcome":"completed"}' > "$GDIR/events.jsonl"
echo '{"generated_title":"Grok scratch task","current_model_id":"grok-4.7"}' > "$GDIR/summary.json"
echo "[{\"session_id\":\"$GSID\",\"pid\":$GPID,\"pid_start\":$(awk '{sub(/.*\) /, ""); print $20}' /proc/$GPID/stat),\"cwd\":\"/home/u/gproj\",\"opened_at\":\"x\"}]" > "$H/.grok/active_sessions.json"

# ---- the shell: the real service and widget, a fake bar, a test IPC target
cat > "$D/cfg/shell.qml" <<EOF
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
    property color foreground: "white"
    property color barForeground: "white"
    property color background: "black"
    property color urgent: "red"
    property bool foregroundAnimationEnabled: false
    property string fontFamily: "sans"
    property bool vertical: false
    property string position: "top"
    property int barSize: 26
    property var shell: fakeShell
    function hideTooltip(item) {}
    function showTooltip(item, text) {}
  }
  Loader { id: wl; sourceComponent: Component { O.BarWidget { bar: fakeBar } } }
  property int publishCount: 0              // times the service published a new agent list
  Connections { target: svc; function onAgentsChanged() { publishCount++ } }
  // The bar button (it has a slotSize): on Omarchy 4.5 the slot doubles for
  // the count; from 4.6 the button adds its label's own room (labelExtent),
  // and the slot mustn't double on top of that.
  function barButton(item) {
    if (!item) return null
    if (item.slotSize !== undefined && item.labelText !== undefined) return item
    var ch = item.children || []
    for (var i = 0; i < ch.length; i++) { var r = barButton(ch[i]); if (r) return r }
    return null
  }
  function findIn(item, name) {
    if (!item) return null
    if (item.objectName === name) return item
    var ch = item.children || []
    for (var i = 0; i < ch.length; i++) { var r = findIn(ch[i], name); if (r) return r }
    return null
  }
  IpcHandler {
    target: "test"
    function label(): string { return wl.item ? wl.item.barLabel : "(no widget)" }
    function open(): string { wl.item.open(); return "ok" }
    function close(): string { wl.item.close(); return "ok" }
    function rows(): string { return JSON.stringify(wl.item.rows.map(function(r) { return r.status + "|" + wl.item.name(r) + "|" + wl.item.subtitle(r) + "|" + wl.item.trailing(r) + "|" + r.workspace })) }
    function view(): string { return wl.item.view }
    function pressKey(t: string): string { wl.item.panelKeys.textKey(t, 0); return wl.item.view }
    function pressEscape(): string { wl.item.panelKeys.closeRequested(); return wl.item.view + "/" + wl.item.opened }
    function setDetails(v: string): string { return svc.saveSetting("details", v) ? "saved" : "refused" }
    function tapRow(i: int): string { wl.item.jumpTo(wl.item.rows[i].key); return "ok" }
    function jumpKey(key: string): string { wl.item.jumpTo(key); return "ok" }
    function toggle(key: string): string { return svc.saveSetting(key, svc.setting(key) !== true) ? "saved" : "refused" }
    function usage(): string { return JSON.stringify(svc.usage) }
    function settingsError(): string { return svc.settingsError }
    function saveError(): string { return svc.saveError }
    function runUpdater(): string { return String(svc.runUpdater) }
    // Offscreen there's no Hyprland: the windows in view, set by the test.
    function setScreen(json: string): string { svc.screenOverride = json === "" ? null : JSON.parse(json); svc.windowEvent("workspacev2", ""); return "ok" }
    function setScreenQuiet(json: string): string { svc.screenOverride = json === "" ? null : JSON.parse(json); return "ok" }
    function windowEvent(name: string, data: string): string { svc.windowEvent(name, data); return "ok" }
    function usageEvery(): string { return String(svc.usageEvery) }
    function diskEmpty(): string { return String(svc.diskText === "" && svc.settingsError === "") }
    function opened(): string { return String(wl.item.opened) }
    function tokens(key: string): string { var a = svc.find(key); return a ? JSON.stringify(a.tokens || {}) : "(none)" }
    function barFits(): string {
      var b = barButton(wl.item), w = wl.item.implicitWidth, slot = Style.bar.iconSlot
      if (!b || wl.item.barLabel === "") return "no label"
      if (b.labelExtent === undefined) return String(w >= 2 * slot)
      return String(b.labelExtent > 0 && w >= slot + b.labelExtent && w < 2 * slot + b.labelExtent)
    }
    function setSetting(key: string, value: string): string { return svc.saveSetting(key, value) ? "saved" : "refused" }
    function updateUsage(): string { svc.updateUsage(); return "ok" }
    function panelsOpen(): string { return String(svc.panelsOpen) }
    function dropWidget(): string { wl.active = false; return String(svc.panelsOpen) }
    function restoreWidget(): string { wl.active = true; return wl.item ? "ok" : "none" }
    function published(): string { return String(publishCount) }
    function remerge(): string { svc.merge(); return "ok" }
    function cursorKey(): string { return wl.item.cursorKey }
    function rowKeys(): string { return JSON.stringify(wl.item.rows.map(function(r) { return r.key })) }
    function settingsCursor(): string { return String(wl.item.settingsCursor) + "/" + (wl.item.settingKeys[wl.item.settingsCursor] || "") }
    function move(dy: int): string { wl.item.panelKeys.moveRequested(0, dy); return "ok" }
    function moveX(dx: int): string { wl.item.panelKeys.moveRequested(dx, 0); return "ok" }
    function enter(): string { wl.item.panelKeys.activateRequested(0); return "ok" }
    function clickToggle(key: string): string { var t = findIn(wl.item.panelKeys, "toggle-" + key); if (!t) return "none"; t.clicked(); return "ok" }
    function setting(key: string): string { return JSON.stringify(svc.setting(key)) }
    function clickId(key: string): string { return svc.clickHandle(key) }
    function watchSettings(on: string): string { svc.watchSettings = on === "true"; return "ok" }
    function saveTwo(): string { return (svc.saveSetting("notifyBlocked", false) && svc.saveSetting("showWorking", false)) ? "saved" : "refused" }
  }
}
EOF

mkdir -p "$H/.config/herdr/sessions"    # Herdr used before (named sessions too: its folders exist), its server not started yet
# Refresh usage on from the start (it's off by default), so the updater's
# start-up delay has something to delay.
echo '{"refreshUsage": "auto"}' > "$H/.config/omarchy/overherd.json"
touch "$D/fail-settings-read"                  # the first settings read fails (a loaded machine at login)
"${ENVV[@]}" QT_QPA_PLATFORM=offscreen qs -p "$D/cfg" >> "$LOG" 2>&1 &
QPID=$!
# The first settings read still out (it fails, 2 s late): nothing read yet,
# so the safe defaults, not the full ones. (Asked as soon as the shell answers.)
for ((i = 0; i < 100; i++)); do [ -n "$(ipc test setting readTranscripts)" ] && break; sleep 0.05; done
EARLY=$([ -e "$D/fail-settings-read" ] && echo "$(ipc test setting readTranscripts),$(ipc test setting notifyBlocked)")
# Wait until the service is up and has asked Herdr once (no server yet).
for ((i = 0; i < 100; i++)); do ipc io.github.cwilliams5.overherd.control state | grep -q '"herdrLive":false' && break; sleep 0.1; done
if [ -n "$EARLY" ]; then
  [ "$EARLY" = false,false ] && pass "the settings read still out: the safe defaults (no transcripts read, no notifications)" || fail "before any read landed: readTranscripts,notifyBlocked = $EARLY"
else echo "  (the shell came up after its first settings read had failed: the check before it lands didn't run)"; fi
sleep 1
[ "$(grep -c '^omarchy-agent-usage-update' "$CALLS")" = 0 ] && pass "the usage updater's first run waits (a burst of plugin reloads starts one)" || fail "the usage updater ran at start"
[ ! -e "$D/fail-settings-read" ] && pass "(the first settings read failed)" || fail "(the first settings read never ran: the checks below prove nothing)"
[ "$(ipc test setting readTranscripts),$(ipc test setting notifyBlocked)" = false,false ] && pass "settings not read yet (the read failed): the safe defaults, no transcripts read, no notifications" || fail "before a good read: readTranscripts $(ipc test setting readTranscripts), notifyBlocked $(ipc test setting notifyBlocked)"
eventually 10 "...read again shortly after: the file's settings" '[ "$(ipc test setting refreshUsage)" = "\"auto\"" ] && [ -z "$(ipc test settingsError)" ]'
grep -q "settings not saved" "$NOTES" && fail "a first read that failed once was notified as a problem" || pass "...and not notified as a problem"

# ---- a throwaway Herdr server, started after the shell (as at login, where
# Omarchy starts the shell before `herdr server`): the service must find it
# without a panel being opened. One agent blocked, one working.
"${ENVV[@]}" herdr server >> "$D/server.log" 2>&1 &
SPID=$!
for ((i = 0; i < 100; i++)); do [ -S "$SOCK" ] && break; sleep 0.1; done
E herdr workspace create --cwd "$H" --label alpha >/dev/null
P1=$(E herdr pane list | python3 -I -c 'import json,sys; print(json.load(sys.stdin)["result"]["panes"][0]["pane_id"])')
E herdr pane report-agent --source test --agent claude --state blocked "$P1" >/dev/null
E herdr workspace create --cwd "$H" --label bravo >/dev/null
P2=$(E herdr pane list | python3 -I -c 'import json,sys; print(json.load(sys.stdin)["result"]["panes"][1]["pane_id"])')
E herdr pane report-agent --source test --agent codex --state working "$P2" >/dev/null

E herdr pane report-metadata "$P1" --source earmark-test --token "earmark_model=Opus 5.5" --token earmark_effort=xh --token earmark_ctx_1=43% >/dev/null   # ids before options (Herdr 0.9.5)


state() { ipc io.github.cwilliams5.overherd.control state; }
# Delete the settings file and wait until the service has read that (a click
# before then is refused: it looks like an editor saving in place).
rmsettings() { rm -f "$H/.config/omarchy/overherd.json"; for ((i = 0; i < 50; i++)); do [ "$(ipc test diskEmpty)" = true ] && return; sleep 0.1; done; }
eventually 15 "the service sees the Herdr agents and the outside Claude session" \
  '[ "$(state | python3 -I -c "import json,sys; c=json.load(sys.stdin)[\"counts\"]; print(c[\"needs\"], c[\"working\"])" 2>/dev/null)" = "2 1" ]'
grok_row() { state | python3 -I -c "import json,sys; a=[x for x in json.load(sys.stdin)['agents'] if x['key'].startswith('grok/')]; print(a[0]['status'] + '|' + a[0]['name'] if a else '(none)')"; }
eventually 10 "a Grok outside Herdr is its own row: idle, by its own title" '[ "$(grok_row)" = "idle|Grok scratch task" ]'
# Grok's registry caught mid-rewrite (half written): not "no Grok open".
cp "$H/.grok/active_sessions.json" "$D/registry.keep"
printf '[{"session_id": ' > "$H/.grok/active_sessions.json"; sleep 1.5
[ "$(grok_row)" = "idle|Grok scratch task" ] && pass "Grok's registry caught half written: its sessions stay" || fail "a half-written registry: $(grok_row)"
cp "$D/registry.keep" "$H/.grok/active_sessions.json"
eventually 5 "the bar counts the 2 that need you" '[ "$(ipc test label)" = "2" ]'
[ "$(ipc test barFits)" = true ] && pass "...in a slot wide enough for the mark and the count, no wider (Omarchy 4.6 sizes it)" || fail "the bar slot doesn't fit the count: $(ipc test barFits)"
eventually 15 "an update the shell hasn't restarted for: one notice to restart it" 'grep -q "^notify .*head=Overherd updated body=Version 9.9.9 is installed: run omarchy restart shell" "$CALLS"'
sleep 1; [ "$(grep -c "Overherd updated" "$CALLS")" = 1 ] && pass "...just one" || fail "update notices: $(grep -c "Overherd updated" "$CALLS")"

agent_status() { state | python3 -I -c "import json,sys; a=[x for x in json.load(sys.stdin)['agents'] if x['key']==sys.argv[1]]; print(a[0]['status'] if a else '(none)')" "$1"; }
# Herdr finishes its active tab's agent as idle when no client is attached
# (it counts the active tab as seen): Overherd derives "finished, not seen".
E herdr pane report-agent --source test --agent claude --state working "$P1" >/dev/null
eventually 5 "(the focused pane's agent works)" '[ "$(agent_status "default/$P1")" = working ]'
E herdr pane report-agent --source test --agent claude --state idle "$P1" >/dev/null
eventually 5 "Herdr's active-tab agent finishing with no client attached: finished, not seen" '[ "$(agent_status "default/$P1")" = done ]'
eventually 3 "...with a finished toast, its click a jump through the service (an opaque handle, not the key)" 'grep -q "^notify .*click=$(ipc test clickId "default/$P1") .*head=.*finished" "$CALLS"' \
  && [[ $(ipc test clickId "default/$P1") =~ ^[0-9a-f]{24}$ ]] || fail "(the click handle: $(ipc test clickId "default/$P1"))"
E herdr pane report-agent --source test --agent claude --state blocked "$P1" >/dev/null
eventually 5 "(back to waiting)" '[ "$(agent_status "default/$P1")" = blocked ]'


details_reads() { grep -c -- "-c 131072" "$TAILS"; }
request_reads() { grep -- "-c 262144" "$TAILS" | grep -c -- "$SID.jsonl"; }   # the outside session's own transcript
eventually 5 "panel closed: the waiting session's request is read once (256 KB tail)" '[ "$(request_reads)" = 1 ]'
[ "$(details_reads)" = 0 ] && pass "panel closed: no transcript read for row details" || fail "details read with the panel closed: $(details_reads)"
ipc test open >/dev/null
sleep 1
[ "$(request_reads)" = 1 ] && pass "a panel opening (which rechecks every session) doesn't read the same wait's request again" || fail "request read again on a recheck: $(request_reads)"
ROWS=$(ipc test rows)
if python3 -I -c "import json,sys; r=json.loads(sys.argv[1]); s=[x.split('|')[0] for x in r]; sys.exit(0 if s[:2]==['blocked','blocked'] and s[2]=='working' and any('Run: touch hello.txt' in x for x in r) else 1)" "$ROWS"; then
  pass "the panel lists NEEDS YOU first, with the waiting request"; else fail "panel rows: $ROWS"; fi

detail_of() { ipc test rows | python3 -I -c "import json,sys; r=json.load(sys.stdin); m=[x.split('|')[3] for x in r if sys.argv[1] in x]; print(m[0] if m else '(no row)')" "$1"; }
eventually 5 "row details: Earmark's tokens on the Herdr agent" '[ "$(detail_of alpha)" = "Opus 5.5 · xh · 43%" ]'
eventually 5 "row details: read from the transcript for the Claude outside Herdr (tokens, not %)" '[ "$(detail_of "touch hello")" = "Opus 5.5 · xhigh · 12k" ]'
ipc test setDetails earmark >/dev/null
eventually 3 "earmark mode: Earmark's still shown, no transcript details" '[ "$(detail_of alpha)" = "Opus 5.5 · xh · 43%" ] && [ "$(detail_of "touch hello")" = "" ]'
ipc test setDetails off >/dev/null
eventually 3 "off: no details at all" '[ "$(detail_of alpha)" = "" ]'
ipc test setDetails transcripts >/dev/null
rmsettings

name_of() { ipc test rows | python3 -I -c "import json,sys; r=json.load(sys.stdin); m=[x.split('|')[1]+'|'+x.split('|')[2] for x in r if sys.argv[1] in x]; print(m[0] if m else '(no row)')" "$1"; }
eventually 5 "outside Herdr: the row takes Claude's own title from the transcript, its folder under it" '[ "$(name_of "touch hello")" = "Fix the hello file|Run: touch hello.txt" ]'
ipc test toggle herdrNames >/dev/null
eventually 3 "Herdr names on: a Herdr agent is named by its workspace and tab" 'case "$(name_of alpha)" in "alpha · "*"|Needs you"|"alpha|Needs you") true ;; *) false ;; esac'
[ "$(name_of "touch hello")" = "Fix the hello file|Run: touch hello.txt" ] && pass "...and the Claude outside Herdr keeps its own title" || fail "outside Herdr with Herdr names: $(name_of "touch hello")"
ipc test toggle herdrNames >/dev/null
for ((i = 0; i < 30; i++)); do grep -q herdrNames "$H/.config/omarchy/overherd.json" 2>/dev/null || break; sleep 0.1; done   # the write lands first
rmsettings
# Read Claude transcripts off: nothing read at all, and what was read is dropped.
ipc test toggle readTranscripts >/dev/null
eventually 3 "transcripts off: the outside row falls back to its folder and the wait's kind" '[ "$(name_of "proj · outside")" = "proj · outside Herdr|Permission prompt" ]'
T0=$(grep -c . "$TAILS")
ipc test close >/dev/null; sleep 0.3; ipc test open >/dev/null
python3 -I -c 'import json,sys; p=sys.argv[1]; d=json.load(open(p)); d["statusUpdatedAt"]+=1; open(p,"w").write(json.dumps(d))' "$H/.claude/sessions/$CPID.json"   # a fresh wait
sleep 2
[ "$(grep -c . "$TAILS")" = "$T0" ] && pass "...a panel opening and a fresh wait read no transcript" || fail "transcripts off, but $(( $(grep -c . "$TAILS") - T0 )) tail reads"
ipc test toggle readTranscripts >/dev/null
for ((i = 0; i < 30; i++)); do grep -q readTranscripts "$H/.config/omarchy/overherd.json" 2>/dev/null || break; sleep 0.1; done
rmsettings
eventually 5 "transcripts back on: read again (title and request)" '[ "$(name_of "touch hello")" = "Fix the hello file|Run: touch hello.txt" ]'

[ "$(ipc test pressKey g)" = settings ] && pass "g opens the settings view" || fail "g: $(ipc test view)"
[ "$(ipc test pressEscape)" = "agents/true" ] && pass "Esc in settings goes back to the list, panel still open" || fail "Esc from settings"
set_status() { python3 -I -c 'import json,sys; p=sys.argv[1]; d=json.load(open(p)); d["status"]=sys.argv[2]; d.pop("waitingFor",None); d["statusUpdatedAt"]+=1; open(p,"w").write(json.dumps(d))' "$H/.claude/sessions/$CPID.json" "$1"; }
ipc test close >/dev/null; sleep 0.5
N0=$(details_reads); set_status busy; sleep 2
[ "$(details_reads)" = "$N0" ] && pass "panel closed: a state change reads no transcript" || fail "panel closed: $(( $(details_reads) - N0 )) transcript reads on a state change"
ipc test open >/dev/null; sleep 1; N1=$(details_reads); set_status idle
eventually 5 "panel open: a state change re-reads that one session's details" '[ "$(details_reads)" = $((N1 + 1)) ]'
# Busy -> idle outside Herdr, while not on screen: finished, not seen.
status_of() { ipc test rows | python3 -I -c "import json,sys; r=json.load(sys.stdin); m=[x.split('|')[0] for x in r if sys.argv[1] in x]; print(m[0] if m else '(no row)')" "$1"; }
eventually 3 "outside Herdr: busy -> idle while not on screen counts as finished, not seen" '[ "$(status_of "proj · outside")" = done ]'
eventually 3 "...with a clickable notification that jumps to it" 'grep -q "^notify .*click=$(ipc test clickId "claude/$SID") .*head=Fix the hello file finished" "$CALLS"'
ROWS=$(ipc test rows); DIDX=$(python3 -I -c "import json,sys; r=json.loads(sys.argv[1]); print([i for i,x in enumerate(r) if 'proj · outside' in x and x.startswith('done')][0])" "$ROWS" 2>/dev/null)
[ -n "$DIDX" ] && ipc test tapRow "$DIDX" >/dev/null
claude_status() { state | python3 -I -c "import json,sys; a=[x for x in json.load(sys.stdin)['agents'] if x['key'].startswith('claude/')]; print(a[0]['status'] if a else '(none)')"; }
eventually 3 "...jumping to it marks it seen (idle again, folded away)" '[ "$(claude_status)" = idle ]'
eventually 3 "...and focuses its terminal window" 'grep -q "^hyprctl dispatch .*0xbeef" "$CALLS"'
# A session file caught while Claude rewrites it (truncated, then written):
# the agent stays as it was (it once vanished, losing its marks: a second
# "finished" toast).
S0=$(claude_status); cp "$H/.claude/sessions/$CPID.json" "$D/session.keep"
printf '{"pid": ' > "$H/.claude/sessions/$CPID.json"; sleep 1.5
[ "$(claude_status)" = "$S0" ] && [ "$S0" != "(none)" ] && pass "a session file caught half written: the agent stays as it was ($S0)" || fail "a half-written session file: $(claude_status), was $S0"
cp "$D/session.keep" "$H/.claude/sessions/$CPID.json"
eventually 3 "(its file whole again)" '[ "$(claude_status)" = "$S0" ]'
# The window lookup runs when a decision needs it, once per decision.
sleep 0.5
W0=$(grep -c " where" "$WHERES"); F0=$(grep -c "finished" "$CALLS")
set_status busy; sleep 1; set_status idle
eventually 5 "(it finishes again)" '[ "$(claude_status)" = done ]'
sleep 2
W1=$(grep -c " where" "$WHERES")
[ $((W1 - W0)) -ge 1 ] && [ $((W1 - W0)) -le 2 ] && pass "a finish looks the windows up once ($((W1 - W0)) lookups)" || fail "a finish made $((W1 - W0)) window lookups"
# No window of its own (tmux, zellij): can't tell, so it's dropped once the
# lookup answers; the windows are looked up once for it, not on every merge.
( setsid sleep 601 > /dev/null 2>&1 < /dev/null & echo $! > "$D/nowin.pid" ); NPID=$(cat "$D/nowin.pid"); PIDS+=("$NPID")
NSID=$(cat /proc/sys/kernel/random/uuid)
nowin() { echo "{\"pid\":$NPID,\"sessionId\":\"$NSID\",\"cwd\":\"/home/u/tmuxed\",\"name\":\"t-1\",\"nameSource\":\"derived\",\"status\":\"$1\",\"kind\":\"interactive\",\"procStart\":\"$(awk '{sub(/.*\) /, ""); print $20}' /proc/$NPID/stat)\",\"statusUpdatedAt\":$2}" > "$H/.claude/sessions/$NPID.json"; }
nowin busy 1; eventually 5 "(an agent with no window of its own works)" '[ "$(agent_status "claude/$NSID")" = working ]'
sleep 0.5; W0=$(grep -c " where" "$WHERES")
nowin idle 2; sleep 3
W1=$(grep -c " where" "$WHERES")
[ "$(agent_status "claude/$NSID")" = idle ] && [ $((W1 - W0)) -le 2 ] && pass "no window of its own: not guessed finished, windows looked up once ($((W1 - W0)))" || fail "no-window agent: $(agent_status "claude/$NSID"), $((W1 - W0)) lookups"
rm -f "$H/.claude/sessions/$NPID.json"; kill "$NPID" 2>/dev/null
# Woken again and finishing again, never seen in between: no second toast.
set_status busy; sleep 1; set_status idle
eventually 5 "(and again, unseen)" '[ "$(claude_status)" = done ]'
sleep 1
[ "$(grep -c "finished" "$CALLS")" = $((F0 + 1)) ] && pass "one finished toast until it's seen (woken and finishing again: no repeat)" || fail "finished toasts: $(( $(grep -c finished "$CALLS") - F0 ))"
ROWS=$(ipc test rows); DIDX=$(python3 -I -c "import json,sys; r=json.loads(sys.argv[1]); print([i for i,x in enumerate(r) if 'proj · outside' in x and x.startswith('done')][0])" "$ROWS" 2>/dev/null)
# A jump that can't land (no window at all) doesn't mark it seen (release
# review X6, #17056: the record changes after the command succeeds).
touch "$D/nowins"
[ -n "$DIDX" ] && ipc test tapRow "$DIDX" >/dev/null
sleep 2.5
[ "$(claude_status)" = done ] && pass "a jump that can't land doesn't count as seen" || fail "seen after a failed jump: $(claude_status)"
rm -f "$D/nowins"
ROWS=$(ipc test rows); DIDX=$(python3 -I -c "import json,sys; r=json.loads(sys.argv[1]); print([i for i,x in enumerate(r) if 'proj · outside' in x and x.startswith('done')][0])" "$ROWS" 2>/dev/null)
[ -n "$DIDX" ] && ipc test tapRow "$DIDX" >/dev/null
eventually 3 "(seen: jumped to)" '[ "$(claude_status)" = idle ]'
set_status busy; sleep 1; set_status idle
eventually 5 "seen, then finishing again: toasted again" '[ "$(grep -c "finished" "$CALLS")" = $((F0 + 2)) ]'
ROWS=$(ipc test rows); DIDX=$(python3 -I -c "import json,sys; r=json.loads(sys.argv[1]); print([i for i,x in enumerate(r) if 'proj · outside' in x and x.startswith('done')][0])" "$ROWS" 2>/dev/null)
[ -n "$DIDX" ] && ipc test tapRow "$DIDX" >/dev/null
eventually 3 "(seen again)" '[ "$(claude_status)" = idle ]'
# Transcripts off, its title unknown: its window is still known by the process
# tree (overherd-jump where), and it isn't the active one, so finished holds.
# (No window of its own, or several unnamed ones, is "can't tell": the node
# tests cover those.)
ipc test toggle readTranscripts >/dev/null
for ((i = 0; i < 30; i++)); do grep -q readTranscripts "$H/.config/omarchy/overherd.json" 2>/dev/null && break; sleep 0.1; done
F0=$(grep -c "finished" "$CALLS")
set_status busy; sleep 1; set_status idle
eventually 5 "transcripts off: its own window isn't in front, so it's finished all the same (window by process, not title)" \
  '[ "$(claude_status)" = done ] && [ "$(grep -c "finished" "$CALLS")" = $((F0 + 1)) ]'
ipc test toggle readTranscripts >/dev/null
for ((i = 0; i < 30; i++)); do grep -q readTranscripts "$H/.config/omarchy/overherd.json" 2>/dev/null || break; sleep 0.1; done
rmsettings
# Seen by looking at it, not only by a click (the active and visible windows
# set by the test; the agent's terminal window is 0xbeef).
claude_title() { state | python3 -I -c "import json,sys; a=[x for x in json.load(sys.stdin)['agents'] if x['key'].startswith('claude/')]; print(a[0]['title'] if a else '(none)')"; }
ipc test open >/dev/null
eventually 3 "(the panel opening reads the outside session's title again)" '[ "$(claude_title)" = "Fix the hello file" ]'
ipc test close >/dev/null; sleep 0.3
AWAY='{"windows":[{"address":"0xfeed","active":true,"shown":true},{"address":"0xbeef","shown":false}]}'
LOOK='{"windows":[{"address":"0xbeef","active":true,"shown":true}]}'
BESIDE='{"windows":[{"address":"0xfeed","active":true,"shown":true},{"address":"0xbeef","shown":true}]}'
ipc test setScreen "$LOOK" >/dev/null           # its last toast seen first (one finished toast until seen)
eventually 3 "(looked at)" '[ "$(claude_status)" = idle ]'
ipc test setScreen "$AWAY" >/dev/null
set_status busy; sleep 0.5
[ "$(claude_status)" = working ] || fail "(not working: $(claude_status))"
F0=$(grep -c "finished" "$CALLS"); T0=$(details_reads); TL0=$(grep -c . "$TAILS")
set_status idle
eventually 5 "finished while the user looks elsewhere: finished, toasted" '[ "$(claude_status)" = done ] && [ "$(grep -c finished "$CALLS")" = $((F0 + 1)) ]'
sleep 4
ipc test setScreen "$LOOK" >/dev/null
eventually 3 "looking at its window 4 s later (Alt+Tab, not through Overherd) counts as seen" '[ "$(claude_status)" = idle ]'
ipc test setScreen "$AWAY" >/dev/null
set_status busy; sleep 1; set_status idle
eventually 5 "...so its next finish toasts again" '[ "$(claude_status)" = done ] && [ "$(grep -c finished "$CALLS")" = $((F0 + 2)) ]'
[ "$(details_reads)" = "$T0" ] && pass "panel closed, its title known: a finish reads no transcript" || fail "a finish read $(( $(details_reads) - T0 )) transcript tails, title known: $(tail -n +$((TL0 + 1)) "$TAILS" | tr '\n' ' ')"
ipc test setScreen "$BESIDE" >/dev/null
eventually 3 "its window visible beside the focused one (seen when visible, the default): seen" '[ "$(claude_status)" = idle ]'
set_status busy; sleep 1; set_status idle; sleep 2
[ "$(claude_status)" = idle ] && [ "$(grep -c finished "$CALLS")" = $((F0 + 2)) ] && pass "...finishing in plain view: no mark, no toast" || fail "visible finish: $(claude_status), $(( $(grep -c finished "$CALLS") - F0 )) toasts"
[ "$(ipc test setSetting seenWhen focused)" = saved ] || fail "seenWhen refused"
set_status busy; sleep 1; set_status idle
eventually 5 "seen when focused: visible but not focused doesn't count (finished, toasted)" '[ "$(claude_status)" = done ] && [ "$(grep -c finished "$CALLS")" = $((F0 + 3)) ]'
ipc test setScreen "$AWAY" >/dev/null
for ((i = 0; i < 30; i++)); do grep -q seenWhen "$H/.config/omarchy/overherd.json" 2>/dev/null && break; sleep 0.1; done
rmsettings
eventually 3 "(back to seen when visible, still finished: its window isn't in view)" '[ "$(claude_status)" = done ]'
sleep 4
CLICK="omarchy-shell -q io.github.cwilliams5.overherd.control jump $(grep "^notify .*head=Fix the hello file finished" "$CALLS" | tail -1 | sed 's/.* click=\([^ ]*\) .*/\1/')"
H0=$(grep -c "^hyprctl dispatch" "$CALLS")
CLICKOUT=$(E $CLICK 2>&1)
eventually 3 "a finished toast clicked 4 s later clears the mark (its click is the service's jump)" '[ "$(claude_status)" = idle ]'
eventually 3 "...and lands on its window" '[ "$(grep -c "^hyprctl dispatch" "$CALLS")" -gt "$H0" ]' || echo "  (the click: $CLICK: $CLICKOUT)"
[ "$(ipc test clickId "claude/$SID")" != "$(printf %s "claude/$SID" | md5sum | cut -c1-24)" ] && pass "a handle is salted (not the bare hash of its key, which anyone could compute)" || fail "an unsalted click handle"
[ "$(ipc io.github.cwilliams5.overherd.control jump 0123456789abcdef01234567)" = "no such agent" ] && pass "a click whose handle no agent has: nothing" || fail "an unknown handle jumped"
[ "$(ipc io.github.cwilliams5.overherd.control jump "claude/$SID")" = ok ] && pass "an older notification's click (the key itself) still jumps" || fail "a key click refused"
touch "$D/slowwhere"
set_status busy; sleep 1; set_status idle
eventually 7 "the window lookup answering 2.5 s late: the finish still counts (marked, toasted)" '[ "$(claude_status)" = done ] && [ "$(grep -c finished "$CALLS")" = $((F0 + 4)) ]'
rm -f "$D/slowwhere"
ipc test setScreen "" >/dev/null
set_status waiting; sleep 0.2
python3 -I -c 'import json,sys; p=sys.argv[1]; d=json.load(open(p)); d["waitingFor"]="permission prompt"; d["statusUpdatedAt"]+=1; open(p,"w").write(json.dumps(d))' "$H/.claude/sessions/$CPID.json"

eventually 5 "usage bars come from Omarchy's record (fraction, tick on the same clock)" \
  '[ "$(ipc test usage | python3 -I -c "import json,sys; u=json.load(sys.stdin); b=u[0][\"bars\"][0]; print(u[0][\"agent\"], b[\"percent\"], len(b[\"ticks\"]))" 2>/dev/null)" = "claude 0.42 1" ]'
rmsettings
[ "$(ipc test runUpdater)" = false ] && pass "Refresh usage is off by default: no updater though Omarchy's widget isn't on the bar (#18161)" || fail "the usage updater runs without being switched on"
ipc test setSetting refreshUsage auto >/dev/null
eventually 3 "(Refresh usage switched on)" '[ "$(ipc test setting refreshUsage)" = "\"auto\"" ]'
eventually 25 "Omarchy's usage updater runs (its widget isn't on the bar), its first run 20 s after being switched on" 'grep -q "^omarchy-agent-usage-update" "$CALLS"'
echo '{"bar":{"layout":{"right":[{"id":"omarchy.agents"},{"id":"io.github.cwilliams5.overherd"}]}},"plugins":[]}' > "$H/.config/omarchy/shell.json"
eventually 5 "...and doesn't once Omarchy's own Agents widget is on the bar (it runs it)" '[ "$(ipc test runUpdater)" = false ]'
echo '{"bar":{"layout":{"right":[{"id":"io.github.cwilliams5.overherd"}]}},"plugins":[],"disabledPlugins":["omarchy.agents"]}' > "$H/.config/omarchy/shell.json"
eventually 5 "...named elsewhere (not on the bar) doesn't count" '[ "$(ipc test runUpdater)" = true ]'
echo '{broken' > "$H/.config/omarchy/shell.json"
eventually 5 "a shell.json that can't tell (broken): no updater of its own (Omarchy's default bar has the widget)" '[ "$(ipc test runUpdater)" = false ]'
echo '{"bar":{"layout":{"right":[{"id":"io.github.cwilliams5.overherd"}]}},"plugins":[],"disabledPlugins":["omarchy.agents"]}' > "$H/.config/omarchy/shell.json"
eventually 5 "(a bar without it again: the updater runs)" '[ "$(ipc test runUpdater)" = true ]'
mv "$H/.config/omarchy/shell.json" "$D/shell.json.away"
eventually 5 "...and none with shell.json gone" '[ "$(ipc test runUpdater)" = false ]'
mv "$D/shell.json.away" "$H/.config/omarchy/shell.json"
eventually 5 "(back: the updater runs)" '[ "$(ipc test runUpdater)" = true ]'
# The providers switched off in Omarchy's Agents widget (its plugin entry,
# the widget off the bar) are skipped, as the widget skips them; an
# option-like name never reaches the command line.
cp "$H/.config/omarchy/shell.json" "$D/shell.json.keep"
echo '{"bar":{"layout":{"right":[{"id":"io.github.cwilliams5.overherd"}]}},"plugins":[{"id":"omarchy.agents","providers":{"codex":{"enabled":false},"claude":{"enabled":true},"--force":{"enabled":false}}}]}' > "$H/.config/omarchy/shell.json"
sleep 1; ipc test updateUsage >/dev/null
eventually 3 "the updater skips providers switched off in Omarchy's Agents widget (--except)" 'grep -qx "omarchy-agent-usage-update --limits-only --except codex" "$CALLS"'
grep -q -- '--except --force\|--except -' "$CALLS" && fail "an option-like provider name reached the updater" || pass "...and no option-like name reaches it"
cp "$D/shell.json.keep" "$H/.config/omarchy/shell.json"
# A record caught mid-rewrite (half written): the bars it had stay.
cp "$H/.local/state/omarchy/agents/usage/claude.json" "$D/usage.keep"
printf '{"schemaVersion": 1, "limi' > "$H/.local/state/omarchy/agents/usage/claude.json"; sleep 1.5
usage_claude() { ipc test usage | python3 -I -c "import json,sys; u=[x for x in json.load(sys.stdin) if x['agent']=='claude']; print(u[0]['bars'][0]['percent'] if u else 'none')" 2>/dev/null; }
[ "$(usage_claude)" = 0.42 ] && pass "a usage record caught half written: its bars stay" || fail "a half-written usage record: $(ipc test usage)"
cp "$D/usage.keep" "$H/.local/state/omarchy/agents/usage/claude.json"
# Qt rebuilds every row when anything in the folder changes: a record whose
# re-read then fails keeps its bars (it's still listed).
chmod 000 "$H/.local/state/omarchy/agents/usage/claude.json"
echo '{"schemaVersion":1}' > "$H/.local/state/omarchy/agents/usage/other.json"; sleep 2
usage_claude() { ipc test usage | python3 -I -c "import json,sys; u=[x for x in json.load(sys.stdin) if x['agent']=='claude']; print(u[0]['bars'][0]['percent'] if u else 'none')" 2>/dev/null; }
[ "$(usage_claude)" = 0.42 ] && pass "another record saved in the folder: the bars stay though a re-read fails" || fail "usage after a folder change with a failing read: $(ipc test usage)"
rm -f "$H/.local/state/omarchy/agents/usage/other.json"
chmod 644 "$H/.local/state/omarchy/agents/usage/claude.json"
mv "$H/.local/state/omarchy/agents/usage/claude.json" "$D/claude-usage.json"
eventually 5 "a usage record deleted: its bars go" '[ "$(ipc test usage)" = "[]" ]'
mv "$D/claude-usage.json" "$H/.local/state/omarchy/agents/usage/claude.json"

# "Show what a waiting agent asks" switched off: the requests already read
# go too (rows, and toasts with "With what the agent asks"); on again, read
# again.
eventually 3 "(a waiting agent's request shows)" '[[ "$(ipc test rows)" == *"touch hello"* ]]'
[ "$(ipc test toggle showRequests)" = saved ] || fail "toggle showRequests refused"
eventually 3 "switching off showing requests drops those already read" '[[ "$(ipc test rows)" != *"touch hello"* ]]' \
  || echo "  (rows: $(ipc test rows))"
[ "$(ipc test toggle showRequests)" = saved ] || fail "toggle showRequests refused"
eventually 5 "...and switched on again, it's read again" '[[ "$(ipc test rows)" == *"touch hello"* ]]'

# Which row is the Herdr agent? (Rows reorder as states change: read them now.)
ROWS=$(ipc test rows)
IDX=$(python3 -I -c "import json,sys; r=json.loads(sys.argv[1]); print([i for i,x in enumerate(r) if 'touch hello' in x][0])" "$ROWS")
HIDX=$(python3 -I -c "import json,sys; r=json.loads(sys.argv[1]); print([i for i,x in enumerate(r) if x.startswith('blocked') and 'touch hello' not in x][0])" "$ROWS")
ipc test tapRow "$HIDX" >/dev/null
eventually 5 "jumping to a Herdr agent with no client open launches Omarchy's Herdr" 'grep -qx "omarchy-launch-tui herdr" "$CALLS"'
FOCUSED=$(E herdr api snapshot | python3 -I -c 'import json,sys; print(json.load(sys.stdin)["result"]["snapshot"]["focused_pane_id"])')
[ "$FOCUSED" = "$P1" ] && pass "...after focusing that agent in its Herdr session" || fail "Herdr focus is $FOCUSED, wanted $P1"
# A double click there (the second before the new window has attached): one
# Herdr window launched, not two; 3 s later, a jump launches again.
sleep 3.2; : > "$CALLS"
ipc test tapRow "$HIDX" >/dev/null; ipc test tapRow "$HIDX" >/dev/null
sleep 2
[ "$(grep -cx "omarchy-launch-tui herdr" "$CALLS")" = 1 ] && pass "a double click on a Herdr agent with no window open launches Herdr once" || fail "a double click launched Herdr $(grep -cx "omarchy-launch-tui herdr" "$CALLS") times"
sleep 1.5; ipc test tapRow "$HIDX" >/dev/null
eventually 3 "...and a jump 3 s later launches again (no window came)" '[ "$(grep -cx "omarchy-launch-tui herdr" "$CALLS")" = 2 ]'

: > "$CALLS"
E herdr pane report-agent --source test --agent codex --state blocked "$P2" >/dev/null
eventually 5 "a newly blocked agent sends one clickable notification" \
  'grep -q "^notify .*click=$(ipc test clickId "default/$P2") .*head=.* needs you" "$CALLS"'
grep -q "^notify image=$D/repo/icon.svg " "$CALLS" && pass "...with Overherd's tile as its picture" || fail "notification image: $(grep '^notify' "$CALLS")"
[ "$(grep -c '^notify' "$CALLS")" = 1 ] && pass "...exactly one" || fail "notifications: $(grep -c '^notify' "$CALLS")"
grep -q '^omarchy-notification-send' "$CALLS" && fail "a notification went through omarchy-notification-send (its text in argv)" || pass "...sent by the helper, not omarchy-notification-send (whose arguments carry the text)"

# (Quickshell writes the file after the call returns: wait for it.)
[ "$(ipc test toggle notifyDone)" = saved ] || fail "toggle notifyDone refused"
eventually 3 "a toggle saves to ~/.config/omarchy/overherd.json" 'grep -q "\"notifyDone\": false" "$H/.config/omarchy/overherd.json" 2>/dev/null'
echo '{"notifyDone": false, "myNote": "kept"}' > "$H/.config/omarchy/overherd.json"
sleep 1
[ "$(ipc test toggle notifyBlocked)" = saved ] || fail "toggle notifyBlocked refused"
eventually 3 "a hand edit is picked up and unknown keys survive a save" \
  'python3 -I -c "import json,sys; d=json.load(open(sys.argv[1])); sys.exit(0 if d.get(\"myNote\")==\"kept\" and d.get(\"notifyBlocked\") is False else 1)" "$H/.config/omarchy/overherd.json" 2>/dev/null'
: > "$CALLS"
echo '{broken' > "$H/.config/omarchy/overherd.json"
eventually 5 "a broken settings file pauses saving" '[ -n "$(ipc test settingsError)" ]'
[ "$(ipc test toggle notifyDone)" = refused ] && grep -q '{broken' "$H/.config/omarchy/overherd.json" && pass "...a click saves nothing over it" || fail "saved over a broken file"
eventually 3 "...and says so once" '[ "$(grep -c "settings not saved" "$CALLS")" = 1 ]'
# Two settings saved in one go: the second save re-reads the file, so the
# first write must have landed (it once rebuilt from the old text and lost it).
echo '{}' > "$H/.config/omarchy/overherd.json"; sleep 1
[ "$(ipc test saveTwo)" = saved ] || fail "saveTwo refused"
eventually 3 "two settings saved in one go: both kept" \
  'python3 -I -c "import json,sys; d=json.load(open(sys.argv[1])); sys.exit(0 if d.get(\"notifyBlocked\") is False and d.get(\"showWorking\") is False else 1)" "$H/.config/omarchy/overherd.json" 2>/dev/null'
# Another program saving between Overherd's read and its write: its save is
# never written over (bin/overherd-write refuses), and the click goes on top
# of it (read again, once).
echo '{}' > "$H/.config/omarchy/overherd.json"; sleep 1
touch "$D/edit-during-save"
ipc test toggle notifyDone >/dev/null
eventually 5 "another program's save between the read and the write: kept, and the click on top of it" \
  'python3 -I -c "import json,sys; d=json.load(open(sys.argv[1])); sys.exit(0 if d.get(\"outside\") is True and d.get(\"notifyDone\") is False else 1)" "$H/.config/omarchy/overherd.json" 2>/dev/null' \
  || echo "  (file: $(cat "$H/.config/omarchy/overherd.json"); save error: $(ipc test saveError))"
[ ! -e "$D/edit-during-save" ] && pass "(the outside save really landed in between)" || fail "(the stand-in never ran: the check above proves nothing)"
# After a save swapped the file (a new file in its place), an edit by hand
# is still seen: the watch follows the name, not the old file.
sleep 1; echo '{"notifyDone": true, "outside": true}' > "$H/.config/omarchy/overherd.json"
eventually 5 "an edit by hand after Overherd's own save is seen (the watch follows the swapped file)" '[ "$(ipc test setting notifyDone)" = true ]'
# A compact file under the read cap that would grow past it written out
# pretty (#17761): the click is refused, the file kept byte for byte.
python3 -I -c 'import json,sys; open(sys.argv[1],"w").write(json.dumps({"keep": [1] * 25000}, separators=(",", ":")))' "$H/.config/omarchy/overherd.json"
sleep 1; SUM0=$(md5sum < "$H/.config/omarchy/overherd.json")
ipc test toggle notifyDone >/dev/null
eventually 3 "a save that would be over the read cap written out: not saved, and says why" '[[ "$(ipc test saveError)" == *"over 64 KB"* ]]'
[ "$(md5sum < "$H/.config/omarchy/overherd.json")" = "$SUM0" ] && pass "...the file that works is kept as it was" || fail "a save past the cap replaced the file ($(stat -c %s "$H/.config/omarchy/overherd.json") bytes)"
eventually 3 "...and the setting shows what's on disk" '[ "$(ipc test setting notifyDone)" = true ]'
# A save is confirmed by its own read-back, not only by the file watch (which
# also sees the write): with the watch off, one click, then the next, both on disk.
echo '{}' > "$H/.config/omarchy/overherd.json"; sleep 1
ipc test watchSettings false >/dev/null
ipc test toggle notifyDone >/dev/null
eventually 3 "(the first click on disk)" 'grep -q "\"notifyDone\": false" "$H/.config/omarchy/overherd.json" 2>/dev/null'
ipc test toggle notifyDone >/dev/null
eventually 3 "a save is read back by itself: the next click is written too (no file watch; back at its default, it stays written)" 'grep -q "\"notifyDone\": true" "$H/.config/omarchy/overherd.json" 2>/dev/null'
ipc test watchSettings true >/dev/null
# A write that fails (the folder read-only), then succeeds: the next click saves.
echo '{}' > "$H/.config/omarchy/overherd.json"; sleep 1
chmod a-w "$H/.config/omarchy"
ipc test toggle notifyDone >/dev/null
eventually 3 "a failed write is reported" '[ -n "$(ipc test saveError)" ]'
chmod u+w "$H/.config/omarchy"
ipc test toggle notifyDone >/dev/null
eventually 3 "...and the next click saves for real" 'grep -q "\"notifyDone\": false" "$H/.config/omarchy/overherd.json" 2>/dev/null'
# A click is saved only into the file the panel showed when it was made
# (#18670, 1.0.4). The settings file as a link (a dotfile manager's), and
# the file watch off, so the panel keeps showing the file read before (as it
# does in the moment before a watch fires).
mkdir -p "$D/dot"; S=$H/.config/omarchy/overherd.json
showing() { rm -f "$S"; printf '%s\n' "$2" > "$D/dot/$1"; ln -s "$D/dot/$1" "$S"; sleep 1; ipc test watchSettings false >/dev/null; : > "$WRITES"; : > "$SREADS"; }
# The writer finds the link re-pointed (to a file with the same bytes): that
# result isn't retried, so the click never reaches the new file.
printf '{}\n' > "$D/dot/b.json"; showing a.json '{}'
echo "$D/dot/b.json" > "$D/repoint-during-save"
ipc test toggle notifyDone >/dev/null
eventually 3 "a settings link re-pointed between the read and the write: not saved, and says why" '[[ "$(ipc test saveError)" == *"isn"*"t the one shown"* ]]' \
  || echo "  (save error: $(ipc test saveError); b.json: $(cat "$D/dot/b.json"))"
[ ! -e "$D/repoint-during-save" ] && pass "(the link really was re-pointed in between)" || fail "(the stand-in never ran: the checks here prove nothing)"
[ "$(cat "$D/dot/a.json"),$(cat "$D/dot/b.json")" = '{},{}' ] && pass "...neither file written: the click isn't replayed onto the new one" || fail "a: $(cat "$D/dot/a.json"), b: $(cat "$D/dot/b.json")"
sleep 0.5
[ "$(grep -c "^write$" "$WRITES"),$(wc -l < "$SREADS")" = 1,2 ] && pass "...the writer run once, the file read twice (the save's read, then what's there now): no retry" || fail "writes $(grep -c "^write$" "$WRITES"), settings reads $(wc -l < "$SREADS")"
eventually 3 "...and the panel shows the new file's settings" '[ "$(ipc test setting notifyDone)" = true ]'
ipc test toggle notifyDone >/dev/null
eventually 3 "...the next click is the user's choice: saved into the new file" 'grep -q "\"notifyDone\": false" "$D/dot/b.json"'
ipc test watchSettings true >/dev/null
# Re-pointed before the save's own read: the save reads the new file, which
# isn't the one the panel showed.
printf '{}\n' > "$D/dot/b.json"; showing a.json '{}'
ln -sfn "$D/dot/b.json" "$S"
ipc test toggle notifyDone >/dev/null
eventually 3 "a settings link re-pointed after the panel read it, before the save's read: not saved, and says why" '[[ "$(ipc test saveError)" == *"isn"*"t the one shown"* ]]'
[ "$(cat "$D/dot/a.json"),$(cat "$D/dot/b.json"),$(grep -c "^write$" "$WRITES")" = '{},{},0' ] && pass "...neither file written, the writer never run" || fail "a: $(cat "$D/dot/a.json"), b: $(cat "$D/dot/b.json"), writes: $(grep -c "^write$" "$WRITES")"
ipc test watchSettings true >/dev/null
# The file the panel showed removed before the save's read: no new file made
# with the click (a dotfile manager about to put its link back).
showing a.json '{"myNote": "x"}'
rm -f "$S"
ipc test toggle notifyDone >/dev/null
eventually 3 "the settings file removed after the panel read it: not saved, and says why" '[[ "$(ipc test saveError)" == *"isn"*"t the one shown"* ]]'
[ ! -e "$S" ] && [ ! -L "$S" ] && pass "...no new file made with the click" || fail "a file was made: $(cat "$S" 2>&1)"
ipc test watchSettings true >/dev/null
# A file made where the panel showed none: the click isn't put into it.
rm -f "$S"; sleep 1; ipc test watchSettings false >/dev/null; : > "$WRITES"
echo '{"myNote": "y"}' > "$S"
ipc test toggle notifyDone >/dev/null
eventually 3 "a settings file made after the panel found none: not saved, and says why" '[[ "$(ipc test saveError)" == *"isn"*"t the one shown"* ]]'
[ "$(cat "$S"),$(grep -c "^write$" "$WRITES")" = '{"myNote": "y"},0' ] && pass "...the new file left as it is" || fail "file: $(cat "$S"), writes: $(grep -c "^write$" "$WRITES")"
ipc test watchSettings true >/dev/null
# A save whose read-back doesn't match (edited the moment it was written):
# a click made while it was out goes with it, never written later unseen.
rm -f "$S"; echo '{}' > "$S"; sleep 1; ipc test watchSettings false >/dev/null
touch "$D/slow-save" "$D/edit-after-save"
ipc test toggle notifyDone >/dev/null; sleep 0.3
ipc test toggle showWorking >/dev/null
eventually 5 "a save that can't be confirmed (edited as it was written) says so" '[ "$(ipc test saveError)" = "the save couldn'"'"'t be confirmed" ]' \
  || echo "  (save error: $(ipc test saveError); file: $(cat "$S"))"
eventually 3 "(the panel shows what's on disk)" '[ "$(ipc test setting showWorking)" = true ]'
ipc test toggle notifyBlocked >/dev/null
eventually 3 "(the next click saved)" 'grep -q "\"notifyBlocked\": false" "$S"'
grep -q showWorking "$S" && fail "a click queued behind a save that couldn't be confirmed was written later, unseen: $(cat "$S")" || pass "...the click queued behind it isn't written later, unseen"
ipc test watchSettings true >/dev/null
# Two other programs' saves meeting this one (the writer kept a version
# beside the file: 9): said once, and never retried.
rm -f "$S"; echo '{}' > "$S"; sleep 1; : > "$WRITES"; : > "$CALLS"
echo 9 > "$D/answer-once"
ipc test toggle notifyDone >/dev/null
eventually 3 "other programs saving at the same moment (a version kept beside it): not saved, and says why" '[ "$(ipc test saveError)" = "other programs saved it at the same moment: not saved" ]'
eventually 3 "...said once as a notification" '[ "$(grep -c "kept a copy" "$CALLS")" = 1 ]'
sleep 0.5
[ "$(grep -c "^write$" "$WRITES"),$(cat "$S")" = '1,{}' ] && pass "...and not retried: the writer run once, the file as it was" || fail "writes $(grep -c "^write$" "$WRITES"), file $(cat "$S")"
# The read back finds the bytes written, but in a copy (the file replaced
# by an identical one since): the save landed, but the click queued behind
# it was made on the file the name no longer leads to, so it goes.
rm -f "$S"; echo '{}' > "$S"; sleep 1; ipc test watchSettings false >/dev/null
touch "$D/slow-save" "$D/copy-after-save"
ipc test toggle notifyDone >/dev/null; sleep 0.3
ipc test toggle showWorking >/dev/null
eventually 5 "a save read back from a copy of the file it made: says the file isn't the one shown" '[[ "$(ipc test saveError)" == *"isn"*"t the one shown"* ]]' \
  || echo "  (save error: $(ipc test saveError); file: $(cat "$S"))"
[ ! -e "$D/copy-after-save" ] && grep -q '"notifyDone": false' "$S" && pass "(the save landed, then the file was replaced by a copy)" || fail "(the stand-in never ran: the check below proves nothing)"
sleep 0.5; grep -q showWorking "$S" && fail "the click queued behind it went into the copy: $(cat "$S")" || pass "...the click queued behind it isn't written into the copy"
[ "$(ipc test toggle notifyBlocked)" = saved ] || fail "toggle notifyBlocked refused"
eventually 3 "(the next click saved)" 'grep -q "\"notifyBlocked\": false" "$S"'
grep -q showWorking "$S" && fail "...the dropped click was written with the next one: $(cat "$S")" || pass "...nor later, with the next click"
ipc test watchSettings true >/dev/null
# Read missing, its folder a link (a dotfile manager linking the whole
# folder) re-pointed before the save to a folder without it either: the
# click isn't made in the other folder.
rm -f "$S"; sleep 1
mv "$H/.config/omarchy" "$D/omA"; mkdir "$D/omB"; cp -a "$D/omA/." "$D/omB/"; ln -s "$D/omA" "$H/.config/omarchy"
ipc test watchSettings false >/dev/null; : > "$WRITES"
ln -sfn "$D/omB" "$H/.config/omarchy"
ipc test toggle notifyDone >/dev/null
eventually 3 "read missing, its folder link re-pointed before the save: not saved, and says why" '[[ "$(ipc test saveError)" == *"isn"*"t the one shown"* ]]' \
  || echo "  (save error: $(ipc test saveError))"
[ ! -e "$D/omA/overherd.json" ] && [ ! -e "$D/omB/overherd.json" ] && [ "$(grep -c "^write$" "$WRITES")" = 0 ] && pass "...no file made in either folder" || fail "a file was made: A $(cat "$D/omA/overherd.json" 2>&1), B $(cat "$D/omB/overherd.json" 2>&1)"
rm "$H/.config/omarchy"; rm -rf "$D/omB"; mv "$D/omA" "$H/.config/omarchy"
ipc test watchSettings true >/dev/null
# A retry that ended early (another program's in-place save left the file
# broken) doesn't use up the next save's one retry.
rm -f "$S"; echo '{}' > "$S"; sleep 1; ipc test watchSettings false >/dev/null
touch "$D/break-during-save"
ipc test toggle notifyDone >/dev/null
eventually 3 "(the retry found the file broken: saving paused)" '[ -n "$(ipc test settingsError)" ]'
ipc test watchSettings true >/dev/null; echo '{}' > "$S"
eventually 3 "(fixed by hand: saving again)" '[ -z "$(ipc test settingsError)" ]'
sleep 0.5; ipc test watchSettings false >/dev/null
touch "$D/edit-during-save"
[ "$(ipc test toggle notifyDone)" = saved ] || fail "toggle notifyDone refused"
eventually 5 "...the next save's in-place conflict is still retried: the other program's save kept, the click on top" \
  'python3 -I -c "import json,sys; d=json.load(open(sys.argv[1])); sys.exit(0 if d.get(\"outside\") is True and d.get(\"notifyDone\") is False else 1)" "$S" 2>/dev/null' \
  || echo "  (file: $(cat "$S"); save error: $(ipc test saveError))"
ipc test watchSettings true >/dev/null
# A lone surrogate in the file (an escape QV4 writes back raw, and Qt's
# UTF-8 drops): still saved, the bytes written the bytes counted.
rm -f "$S"; printf '{"odd": "\\ud800"}\n' > "$S"; sleep 1
[ "$(ipc test toggle notifyDone)" = saved ] || fail "toggle notifyDone refused"
eventually 3 "a file holding a lone surrogate saves (written as its escape)" 'grep -q "\"notifyDone\": false" "$S" && grep -q "\\\\ud800" "$S"' \
  || echo "  (file: $(cat "$S"); save error: $(ipc test saveError))"
# The version a save replaced is kept beside the file, and no later save
# deletes it: a write that lands in it (an editor that had it open) stays.
O=$H/.config/omarchy
rm -f "$S" "$O"/.overherd.json.kept-*; echo '{"start": 1}' > "$S"; sleep 1; ipc test watchSettings false >/dev/null; : > "$WRITES"
[ "$(ipc test toggle notifyDone)" = saved ] || fail "toggle notifyDone refused"
kept_with() { local f; for f in "$O"/.overherd.json.kept-*; do [ -f "$f" ] && [ "$(cat "$f")" = "$1" ] && echo "$f"; done; }
eventually 3 "a save keeps the version it replaced beside the file (hidden)" '[ -n "$(kept_with "{\"start\": 1}")" ]' || echo "  (writer runs: $(paste -sd' ' "$WRITES"); kept: $(ls -a "$O" | grep kept | paste -sd' '))"
K1=$(kept_with '{"start": 1}' | head -1); [ -n "$K1" ] && printf '{"late": true}\n' >> "$K1"
[ "$(ipc test toggle notifyDone)" = saved ] || fail "toggle notifyDone refused"
eventually 3 "(the next save in)" 'grep -q "\"notifyDone\": true" "$S"'
[ "$(ipc test toggle notifyDone)" = saved ] || fail "toggle notifyDone refused"
eventually 3 "(and the next)" 'grep -q "\"notifyDone\": false" "$S"'
# (The third save's file is in place a moment before its writer has moved
# the one it replaced aside: wait for the writer to finish.)
for ((i = 0; i < 50; i++)); do [ "$(grep -c '^exit ' "$WRITES")" -ge 3 ] && break; sleep 0.1; done
[ -n "$K1" ] && [ -f "$K1" ] && grep -q late "$K1" && [ "$(ls "$O"/.overherd.json.kept-* | wc -l)" -ge 3 ] && pass "...later saves delete none: the first, with what was written into it later, and one per save" || fail "kept versions: $(for f in "$O"/.overherd.json.kept-*; do printf '%s=[%s] ' "${f##*/}" "$(tr '\n' ' ' < "$f")"; done); K1=[${K1##*/}]; writer runs: $(paste -sd' ' "$WRITES")"
[ -z "$(ipc test saveError)" ] && pass "...and the saves themselves went in" || fail "save error: $(ipc test saveError)"
ipc test watchSettings true >/dev/null
rm -f "$S" "$D/slow-save" "$D/edit-after-save" "$D/answer-once" "$D/copy-after-save" "$D/break-during-save" "$H/.config/omarchy"/.overherd.json.kept-*; rm -rf "$D/dot"


# ---- what earlier rounds fixed, and the panel's keys
rmsettings
echo '{"usageAgents": ["claude"]}' > "$H/.config/omarchy/overherd.json"
eventually 3 "(usage narrowed to Claude)" '[ "$(ipc test setting usageAgents)" = "[\"claude\"]" ]'
ipc test updateUsage >/dev/null
eventually 3 "Omarchy's usage updater runs for limits only, for the agents shown" 'grep -q "^omarchy-agent-usage-update --limits-only claude\$" "$CALLS"'
rmsettings
P0=$(ipc test published); ipc test remerge >/dev/null; ipc test remerge >/dev/null; sleep 0.3
[ "$(ipc test published)" = "$P0" ] && pass "a merge that changes nothing publishes nothing" || fail "unchanged merges published $(( $(ipc test published) - P0 )) times"
# The agents view: arrows move the cursor, Enter jumps to the agent under it.
ipc test open >/dev/null; sleep 0.5
KEYS=$(ipc test rowKeys); K0=$(python3 -I -c "import json,sys; print(json.loads(sys.argv[1])[0])" "$KEYS"); K1=$(python3 -I -c "import json,sys; print(json.loads(sys.argv[1])[1])" "$KEYS")
[ "$(ipc test cursorKey)" = "$K0" ] && pass "the panel opens with the cursor on the first agent" || fail "cursor at open: $(ipc test cursorKey), wanted $K0"
ipc test move 1 >/dev/null
[ "$(ipc test cursorKey)" = "$K1" ] && pass "Down moves the cursor to the next agent" || fail "after Down: $(ipc test cursorKey), wanted $K1"
ipc test move -1 >/dev/null
[ "$(ipc test cursorKey)" = "$K0" ] && pass "...Up back" || fail "after Up: $(ipc test cursorKey)"
J0=$(grep -cE '^(hyprctl dispatch|omarchy-launch)' "$CALLS")
ipc test move 1 >/dev/null; ipc test enter >/dev/null
eventually 3 "Enter on an agent jumps to it" '[ "$(grep -cE "^(hyprctl dispatch|omarchy-launch)" "$CALLS")" -gt "$J0" ]'
[ "$(ipc test opened)" = false ] && pass "...and closes the panel" || fail "the panel stayed open after a jump"
# The settings view: arrows move through the settings, Enter toggles or steps a choice.
ipc test open >/dev/null; sleep 0.3
ipc test pressKey g >/dev/null
ipc test move 1 >/dev/null
[ "$(ipc test settingsCursor)" = "0/herdrNames" ] && pass "settings: Down lands on the first setting" || fail "settings cursor: $(ipc test settingsCursor)"
ipc test enter >/dev/null
eventually 3 "settings: Enter toggles it (saved)" '[ "$(ipc test setting herdrNames)" = true ]'
ipc test enter >/dev/null
eventually 3 "...Enter again turns it back" '[ "$(ipc test setting herdrNames)" = false ]'
for ((i = 0; i < 7; i++)); do ipc test move 1 >/dev/null; done
[ "$(ipc test settingsCursor)" = "7/seenWhen" ] && pass "settings: down to Count as seen" || fail "settings cursor: $(ipc test settingsCursor)"
ipc test moveX 1 >/dev/null
eventually 3 "settings: Right steps a choice (Visible -> Focused)" '[ "$(ipc test setting seenWhen)" = "\"focused\"" ]'
ipc test moveX 1 >/dev/null; sleep 0.5
[ "$(ipc test setting seenWhen)" = '"focused"' ] && pass "...Right at the last choice stays" || fail "Right at the end: $(ipc test setting seenWhen)"
ipc test enter >/dev/null
eventually 3 "...Enter goes round (Focused -> Visible)" '[ "$(ipc test setting seenWhen)" = "\"visible\"" ]'
[ "$(ipc test clickToggle refreshUsage)" = ok ] || fail "no Refresh usage toggle found"
eventually 3 "the panel's Refresh usage switch turns it on (auto)" '[ "$(ipc test setting refreshUsage)" = "\"auto\"" ]'
ipc test clickToggle refreshUsage >/dev/null
eventually 3 "...and off again (never)" '[ "$(ipc test setting refreshUsage)" = "\"never\"" ]'
[ "$(ipc test clickToggle notifyBlocked)" = ok ] || fail "no notifyBlocked toggle found"
eventually 3 "clicking a settings toggle saves the other value" '[ "$(ipc test setting notifyBlocked)" = false ]'
ipc test clickToggle notifyBlocked >/dev/null
eventually 3 "...and back" '[ "$(ipc test setting notifyBlocked)" = true ]'
rmsettings
ipc test pressEscape >/dev/null
# A Claude session starting while the panel is open: only it is read, not
# every session again (its folder's delegates are all rebuilt).
ipc test close >/dev/null; sleep 0.3; ipc test open >/dev/null; sleep 1.5
N2=$(details_reads)
sleep 600 > /dev/null 2>&1 < /dev/null & NEWP=$!; PIDS+=("$NEWP")
NEWSID=$(cat /proc/sys/kernel/random/uuid)
printf '%s\n' '{"type":"ai-title","aiTitle":"Another task","sessionId":"x"}' > "$H/.claude/projects/-home-u-proj/$NEWSID.jsonl"
echo "{\"pid\":$NEWP,\"sessionId\":\"$NEWSID\",\"cwd\":\"/home/u/proj\",\"name\":\"proj-2\",\"status\":\"idle\",\"kind\":\"interactive\",\"procStart\":\"$(awk '{sub(/.*\) /, ""); print $20}' /proc/$NEWP/stat)\",\"statusUpdatedAt\":1}" > "$H/.claude/sessions/$NEWP.json"
eventually 5 "(a new Claude session appears)" '[ "$(agent_status "claude/$NEWSID")" = idle ]'
sleep 1
[ "$(details_reads)" = $((N2 + 1)) ] && pass "a session starting with the panel open reads only its own transcript" || fail "a new session made $(( $(details_reads) - N2 )) transcript reads"
ipc test close >/dev/null
rm -f "$H/.claude/sessions/$NEWP.json"; kill "$NEWP" 2>/dev/null
# A widget destroyed with its panel open leaves no panel counted open (or
# transcripts would be read on every state change from then on).
ipc test open >/dev/null; sleep 0.3
ipc test dropWidget >/dev/null
eventually 3 "a widget removed with its panel open: no panel counted open" '[ "$(ipc test panelsOpen)" = 0 ]'
[ "$(ipc test restoreWidget)" = ok ] || fail "widget not restored"
E herdr workspace create --cwd "$H" --label codexws >/dev/null
P5=$(E herdr pane list | python3 -I -c 'import json,sys; ps=json.load(sys.stdin)["result"]["panes"]; print(ps[-1]["pane_id"])')
E herdr pane report-agent --source test --agent codex --state working "$P5" >/dev/null   # (idle rows fold away)
# A Codex in Herdr, and its own files: its session id (a UUIDv7, as Herdr's Codex
# integration reports it) and its rollout, in a day folder with others: the
# rollout is found by a bounded lookup in the helper, not a folder listing.
CXID=$(python3 -I -c 'import time; h=format(int(time.time()*1000),"012x"); print(h[:8]+"-"+h[8:12]+"-7abc-8def-0123456789ab")')
CXDAY=$(python3 -I -c 'import sys,time; print(time.strftime("%Y/%m/%d", time.localtime(int(sys.argv[1].replace("-","")[:12],16)/1000)))' "$CXID")
mkdir -p "$H/.codex/sessions/$CXDAY"
for i in $(seq 1 30); do : > "$H/.codex/sessions/$CXDAY/rollout-2026-01-01T00-00-$i-other-$i.jsonl"; done
printf '%s\n' '{"type":"turn_context","payload":{"model":"gpt-6-luna","effort":"high"}}' '{"type":"event_msg","payload":{"type":"token_count","info":{"last_token_usage":{"total_tokens":12000},"model_context_window":200000}}}' > "$H/.codex/sessions/$CXDAY/rollout-2026-01-01T00-00-00-$CXID.jsonl"
E herdr pane report-agent-session --source herdr:codex --agent codex --agent-session-id "$CXID" "$P5" >/dev/null   # (kept only from the integration's own source)
ipc test open >/dev/null
eventually 8 "row details: a Codex in Herdr, from its rollout (found by a bounded lookup among that day's)" '[ "$(detail_of codexws)" = "gpt-6-luna · high · 6%" ]' || echo "  (codexws details: $(detail_of codexws))"
ipc test close >/dev/null
# A Grok that Herdr also reports (Herdr's Grok integration: same session id) is Herdr's row only.
E herdr workspace create --cwd "$H" --label grokws >/dev/null
P4=$(E herdr pane list | python3 -I -c 'import json,sys; ps=json.load(sys.stdin)["result"]["panes"]; print(ps[-1]["pane_id"])')
E herdr pane report-agent --source test --agent grok --state idle "$P4" >/dev/null
E herdr pane report-agent-session --source herdr:grok --agent grok --agent-session-id "$GSID" "$P4" >/dev/null   # (kept only from the integration's own source)
eventually 8 "a Grok Herdr reports by session id is Herdr's row, not a second one" '[ "$(grok_row)" = "(none)" ] && [ "$(agent_status "default/$P4")" = idle ]'
sleep 1; G0=$(grep -c -- "-c 8192 .*$GSID" "$TAILS")
printf '%s\n' '{"type":"turn_started"}' >> "$GDIR/events.jsonl"; sleep 3.5
[ "$(grep -c -- "-c 8192 .*$GSID" "$TAILS")" = "$G0" ] && pass "...and its own event log is no longer read (Herdr's row covers it)" || fail "a Grok Herdr covers still had its event log read"
# A named Herdr session started later is found (its folder appears), no panel opened.
"${ENVV[@]}" herdr --session work server >> "$D/server-work.log" 2>&1 &
PIDS+=("$!")
for ((i = 0; i < 100; i++)); do [ -S "$WSOCK" ] && break; sleep 0.1; done
E herdr --session work workspace create --cwd "$H" --label wsession >/dev/null
P5=$(E herdr --session work pane list | python3 -I -c 'import json,sys; print(json.load(sys.stdin)["result"]["panes"][0]["pane_id"])')
E herdr --session work pane report-agent --source test --agent claude --state blocked "$P5" >/dev/null
eventually 15 "a named Herdr session started later is found and read" '[ "$(agent_status "work/$P5")" = blocked ]'

# ---- round 4
newclaude() { # newclaude <pid> <sid> <status> <stamp>: a Claude session file
  echo "{\"pid\":$1,\"sessionId\":\"$2\",\"cwd\":\"/home/u/proj\",\"name\":\"p\",\"status\":\"$3\",\"kind\":\"interactive\",\"procStart\":\"$(awk '{sub(/.*\) /, ""); print $20}' /proc/$1/stat)\",\"statusUpdatedAt\":$4}" > "$H/.claude/sessions/$1.json"
}
ipc test setScreen "$AWAY" >/dev/null
# A Claude in Herdr that runs /clear: its file takes the new id at once,
# Herdr's report of it sends no event. Still one row.
E herdr workspace create --cwd "$H" --label clearws >/dev/null
P6=$(E herdr pane list | python3 -I -c 'import json,sys; ps=json.load(sys.stdin)["result"]["panes"]; print(ps[-1]["pane_id"])')
sleep 600 > /dev/null 2>&1 < /dev/null & CP6=$!; PIDS+=("$CP6")
SID6=$(cat /proc/sys/kernel/random/uuid); SID7=$(cat /proc/sys/kernel/random/uuid)
E herdr pane report-agent --source test --agent claude --state idle "$P6" >/dev/null
E herdr pane report-agent-session --source herdr:claude --agent claude --seq "$(date +%s%N)" --agent-session-id "$SID6" "$P6" >/dev/null
newclaude "$CP6" "$SID6" idle 1
eventually 8 "(a Claude in Herdr, joined by its session id: one row)" '[ "$(agent_status "default/$P6")" = idle ] && [ "$(agent_status "claude/$SID6")" = "(none)" ]'
sleep 2
newclaude "$CP6" "$SID7" idle 2
E herdr pane report-agent-session --source herdr:claude --agent claude --seq "$(date +%s%N)" --session-start-source clear --agent-session-id "$SID7" "$P6" >/dev/null   # (as Herdr's Claude hook reports a /clear)
sleep 0.5
eventually 4 "after /clear (a new session id, no Herdr event): still one row" '[ "$(agent_status "claude/$SID7")" = "(none)" ] && [ "$(agent_status "default/$P6")" = idle ]' \
  || echo "  (rows: $(ipc io.github.cwilliams5.overherd.control state | python3 -I -c "import json,sys; print([a['key']+'='+a['status'] for a in json.load(sys.stdin)['agents']])"); Herdr has: $(E herdr api snapshot | python3 -I -c "import json,sys; print([(a['pane_id'], (a.get('agent_session') or {}).get('value')) for a in json.load(sys.stdin)['result']['snapshot']['agents']])"); new id $SID7)"
# Its transcript (bin/overherd-read runs tail only on a file that exists, so
# without one the count below could never move): read while Earmark's numbers
# aren't there...
printf '%s\n' "{\"type\":\"assistant\",\"effort\":\"high\",\"message\":{\"model\":\"claude-opus-5-5\",\"usage\":{\"input_tokens\":5,\"cache_read_input_tokens\":3000},\"content\":[{\"type\":\"text\",\"text\":\"done\"}]}}" > "$H/.claude/projects/-home-u-proj/$SID7.jsonl"
T5=$(grep -c -- "-c 131072 .*$SID7" "$TAILS")
ipc test open >/dev/null; sleep 1.5; ipc test close >/dev/null
[ "$(grep -c -- "-c 131072 .*$SID7" "$TAILS")" -gt "$T5" ] && pass "a panel opening reads a Herdr Claude's transcript for its details" || fail "no transcript read for a Herdr Claude's details"
# ...and Earmark's numbers on it win: opening the panel reads no transcript for it.
E herdr pane report-metadata "$P6" --source earmark-test --token "earmark_model=Opus 5.5" --token earmark_ctx_1=40% >/dev/null
ipc test open >/dev/null; sleep 1; ipc test close >/dev/null              # (a snapshot brings Earmark's tokens)
eventually 5 "(Earmark's numbers on that Herdr Claude)" 'ipc test tokens "default/$P6" | grep -q "40%"'
sleep 1; T6=$(grep -c -- "-c 131072 .*$SID7" "$TAILS")
ipc test open >/dev/null; sleep 1.5; ipc test close >/dev/null
[ "$(grep -c -- "-c 131072 .*$SID7" "$TAILS")" = "$T6" ] && pass "a panel opening reads no transcript where Earmark's numbers win" || fail "a transcript read for a session Earmark covers"
rm -f "$H/.claude/sessions/$CP6.json"; kill "$CP6" 2>/dev/null
# A Grok outside Herdr finishing while you're away: finished, not seen, toasted.
# (A second Grok: the first is Herdr's row by now.)
sleep 600 > /dev/null 2>&1 < /dev/null & GPID2=$!; PIDS+=("$GPID2")
GSID2=$(cat /proc/sys/kernel/random/uuid)
GDIR2="$H/.grok/sessions/%2Fhome%2Fu%2Fg2/$GSID2"; mkdir -p "$GDIR2"
printf '%s\n' '{"type":"turn_started"}' '{"type":"turn_ended","outcome":"completed"}' > "$GDIR2/events.jsonl"
echo "[{\"session_id\":\"$GSID\",\"pid\":$GPID,\"pid_start\":$(awk '{sub(/.*\) /, ""); print $20}' /proc/$GPID/stat),\"cwd\":\"/home/u/gproj\",\"opened_at\":\"x\"},{\"session_id\":\"$GSID2\",\"pid\":$GPID2,\"pid_start\":$(awk '{sub(/.*\) /, ""); print $20}' /proc/$GPID2/stat),\"cwd\":\"/home/u/g2\",\"opened_at\":\"x\"}]" > "$H/.grok/active_sessions.json"
ipc test setScreen "$AWAY" >/dev/null
eventually 8 "(a second Grok outside Herdr, idle)" '[ "$(agent_status "grok/$GSID2")" = idle ]'
G0=$(grep -c "finished" "$CALLS")
printf '%s\n' '{"type":"turn_started"}' >> "$GDIR2/events.jsonl"
eventually 8 "(it works)" '[ "$(agent_status "grok/$GSID2")" = working ]'
printf '%s\n' '{"type":"turn_ended","outcome":"completed"}' >> "$GDIR2/events.jsonl"
eventually 10 "a Grok outside Herdr finishing while you're away: finished, toasted" '[ "$(agent_status "grok/$GSID2")" = done ] && [ "$(grep -c finished "$CALLS")" -gt "$G0" ]'
# Usage bars off: Omarchy's updater isn't run either (Refresh usage on, so
# the bars are what stops it).
ipc test setSetting refreshUsage auto >/dev/null
eventually 3 "(Refresh usage on: the updater would run)" '[ "$(ipc test runUpdater)" = true ]'
ipc test toggle showUsage >/dev/null
eventually 3 "usage bars off: the usage updater doesn't run" '[ "$(ipc test runUpdater)" = false ]'
rmsettings
# A closed window leaves the kept answer: its address given to a new window
# isn't the agent's.
ipc test setScreen "$LOOK" >/dev/null; sleep 0.5; ipc test setScreen "$AWAY" >/dev/null
set_status busy; sleep 1; set_status idle
eventually 5 "(the outside Claude finished while away)" '[ "$(agent_status "claude/$SID")" = done ]'
ipc test windowEvent closewindow beef >/dev/null
ipc test setScreen "$LOOK" >/dev/null; sleep 1.5
[ "$(agent_status "claude/$SID")" = done ] && pass "its window closed, the address taken by a new window in front: not seen" || fail "a reused window address counted as seen"
ipc test jumpKey "claude/$SID" >/dev/null
eventually 3 "(jumped to: seen)" '[ "$(agent_status "claude/$SID")" = idle ]'
# The jump passes the agent's title: of one terminal's windows, the one showing it.
touch "$D/twowin"; H1=$(grep -c "^hyprctl dispatch .*0xbee2" "$CALLS")
ipc test jumpKey "claude/$SID" >/dev/null
eventually 3 "a jump to a Claude outside Herdr: of its terminal's windows, the one showing its title" '[ "$(grep -c "^hyprctl dispatch .*0xbee2" "$CALLS")" -gt "$H1" ]' \
  || echo "  (title then: $(claude_title); dispatched: $(grep '^hyprctl dispatch' "$CALLS" | tail -1))"
rm -f "$D/twowin"
# A workspace switch (a Hyprland event, no process) re-decides "seen".
ipc test setScreen "$AWAY" >/dev/null
set_status busy; sleep 1; set_status idle
eventually 5 "(finished while away again)" '[ "$(agent_status "claude/$SID")" = done ]'
ipc test setScreenQuiet "$LOOK" >/dev/null; sleep 1
[ "$(agent_status "claude/$SID")" = done ] || fail "(seen with no event: the check below proves nothing)"
ipc test windowEvent workspacev2 "3,3" >/dev/null
eventually 3 "a workspace switch bringing its window into view: seen" '[ "$(agent_status "claude/$SID")" = idle ]'
# A failed lookup decides nothing: it's tried again (a new session, not in the kept answer).
ipc test setScreen "$AWAY" >/dev/null
sleep 600 > /dev/null 2>&1 < /dev/null & NP=$!; PIDS+=("$NP"); NSIDB=$(cat /proc/sys/kernel/random/uuid)
newclaude "$NP" "$NSIDB" busy 1
eventually 5 "(a new Claude session works)" '[ "$(agent_status "claude/$NSIDB")" = working ]'
sleep 3; touch "$D/failwhere"
newclaude "$NP" "$NSIDB" idle 2
eventually 6 "a lookup that fails is tried again: the finish still counts (marked)" '[ "$(agent_status "claude/$NSIDB")" = done ]'
rm -f "$D/failwhere"
# A lookup that answers and then fails (exit 1): its answer isn't used, so
# it's looked up again.
newclaude "$NP" "$NSIDB" busy 5
eventually 5 "(it works again)" '[ "$(agent_status "claude/$NSIDB")" = working ]'
sleep 3; W0=$(grep -c ' where' "$WHERES"); touch "$D/liewhere"
newclaude "$NP" "$NSIDB" idle 6
eventually 6 "(finished while away: marked)" '[ "$(agent_status "claude/$NSIDB")" = done ]'
[ ! -e "$D/liewhere" ] && pass "(the lookup answered, then failed)" || fail "(no lookup ran: the check below proves nothing)"
[ "$(grep -c ' where' "$WHERES")" -ge $((W0 + 2)) ] && pass "a lookup whose run failed after answering isn't used: looked up again" || fail "a failed run's answer was used ($(( $(grep -c ' where' "$WHERES") - W0 )) lookup)"
# A lookup that says it failed but exits 0: not used either.
newclaude "$NP" "$NSIDB" busy 6.5
eventually 5 "(it works again)" '[ "$(agent_status "claude/$NSIDB")" = working ]'
sleep 3; W0=$(grep -c ' where' "$WHERES"); touch "$D/okfalsewhere"
newclaude "$NP" "$NSIDB" idle 6.6
eventually 6 "(finished while away: marked)" '[ "$(agent_status "claude/$NSIDB")" = done ]'
[ ! -e "$D/okfalsewhere" ] && pass "(the lookup said it failed, exiting 0)" || fail "(no lookup ran: the check below proves nothing)"
[ "$(grep -c ' where' "$WHERES")" -ge $((W0 + 2)) ] && pass "a lookup that says it failed isn't used, whatever its exit: looked up again" || fail "a not-ok answer was used ($(( $(grep -c ' where' "$WHERES") - W0 )) lookup)"
# Two finishes, the second while the first one's lookup is still out: both decided soon.
newclaude "$NP" "$NSIDB" busy 7; set_status busy
eventually 5 "(both work)" '[ "$(agent_status "claude/$NSIDB")" = working ] && [ "$(agent_status "claude/$SID")" = working ]'
touch "$D/slowwhere"
W0=$(grep -c ' where' "$WHERES")
set_status idle
# The second finish only once the first finish's lookup is out (a fixed
# sleep raced: on a busy machine both finishes landed in one lookup).
for ((i = 0; i < 50; i++)); do [ "$(grep -c ' where' "$WHERES")" -gt "$W0" ] && break; sleep 0.1; done
newclaude "$NP" "$NSIDB" idle 8
sleep 0.3
[ "$(grep -c ' where' "$WHERES")" = $((W0 + 1)) ] && pass "(the second finish arrived while the first one's lookup was out)" || fail "(lookups out when the second finish came: $(( $(grep -c ' where' "$WHERES") - W0 )), not 1: the check below proves nothing)"
eventually 8 "a finish during another's slow lookup is decided" '[ "$(agent_status "claude/$NSIDB")" = done ]'
# ...by a lookup of its own, right after the first: counted, not timed
# (`eventually` counts tries, which stretch past the 10 s limit when busy).
[ "$(grep -c ' where' "$WHERES")" -ge $((W0 + 2)) ] && pass "...looked up next, not left to the time limit (a second lookup ran)" || fail "only $(( $(grep -c ' where' "$WHERES") - W0 )) lookup: the second finish waited for the time limit"
rm -f "$D/slowwhere"
rm -f "$H/.claude/sessions/$NP.json"; kill "$NP" 2>/dev/null
# A settings click after an outside edit back to an earlier text still writes.
rmsettings
ipc test toggle notifyDone >/dev/null
eventually 3 "(notifyDone off, written)" 'grep -q "\"notifyDone\": false" "$H/.config/omarchy/overherd.json" 2>/dev/null'
echo '{}' > "$H/.config/omarchy/overherd.json"
eventually 3 "(an outside edit puts it back on)" '[ "$(ipc test setting notifyDone)" = true ]'
ipc test toggle notifyDone >/dev/null
eventually 3 "the same click again writes it (the saver's last text is no reason to skip)" 'grep -q "\"notifyDone\": false" "$H/.config/omarchy/overherd.json" 2>/dev/null'
rmsettings
# The old launchCommand key (a command from a synced file, run on a click)
# does nothing now: a jump with no Herdr window open uses Omarchy's launcher.
echo '{"launchCommand": ["myterm", "herdr"]}' > "$H/.config/omarchy/overherd.json"
sleep 1; [ "$(ipc test setting launchCommand)" != '["myterm","herdr"]' ] && pass "(an old launchCommand in the file: not a setting)" || fail "launchCommand still read as a setting"
ROWS=$(ipc test rows); HIDX=$(python3 -I -c "import json,sys; r=json.loads(sys.argv[1]); print([i for i,x in enumerate(r) if x.endswith('|alpha')][0])" "$ROWS" 2>/dev/null)
[ -n "$HIDX" ] && ipc test tapRow "$HIDX" >/dev/null
eventually 5 "an old launchCommand is ignored: a jump with no Herdr window open uses Omarchy's own launcher" 'grep -qx "omarchy-launch-tui herdr" "$CALLS"'
grep -q '^myterm' "$CALLS" && fail "the old launchCommand ran" || pass "...and never the command from the file"
rmsettings
# The settings file is read only when the folder's listing shows a regular
# file of 1 byte to 64 KB (release review M7).
python3 -I -c 'import json,sys; json.dump({"notifyDone": False, "pad": "x" * 70000}, open(sys.argv[1], "w"))' "$H/.config/omarchy/overherd.json"
eventually 5 "a settings file over 64 KB isn't read: saving paused, and it says why" '[ "$(ipc test settingsError)" = "the file is over 64 KB" ]'
rmsettings
mkfifo "$H/.config/omarchy/overherd.json"
sleep 1.5
[ "$(ipc test settingsError)" = "it isn't a regular file" ] && pass "a FIFO named like the settings file is never opened (the shell would hang reading it): reported, not read" || fail "a FIFO as the settings file: error [$(ipc test settingsError)]"
rm -f "$H/.config/omarchy/overherd.json"
rmsettings
# Herdr reopened by its own key after an agent finished with it closed: the
# window opening looks again, so looking at it clears the mark.
E herdr workspace create --cwd "$H" --label seenws >/dev/null
FP=$(E herdr pane list | python3 -I -c 'import json,sys; ps=json.load(sys.stdin)["result"]["panes"]; print(ps[-1]["pane_id"])')
FT=$(E herdr pane list | python3 -I -c 'import json,sys; ps=json.load(sys.stdin)["result"]["panes"]; print(ps[-1]["tab_id"])')
E herdr tab focus "$FT" >/dev/null
E herdr pane report-agent --source test --agent claude --state working "$FP" >/dev/null
eventually 5 "(the agent in Herdr's shown tab works)" '[ "$(agent_status "default/$FP")" = working ]'
E herdr pane report-agent --source test --agent claude --state idle "$FP" >/dev/null
eventually 6 "(it finishes with no Herdr window open: finished, not seen)" '[ "$(agent_status "default/$FP")" = done ]'
mkdir -p "$D/fake"; cp /usr/bin/cat "$D/fake/herdr"
env -u HERDR_SOCKET_PATH -u HERDR_SESSION -u HERDR_PANE_ID HOME="$H" bash -c "sleep 600 | '$D/fake/herdr'" > /dev/null 2>&1 & FAKEC=$!; PIDS+=("$FAKEC")
ipc test setScreen "$LOOK" >/dev/null; sleep 2
[ "$(agent_status "default/$FP")" = done ] || fail "(seen before any lookup: the check below proves nothing)"
ipc test windowEvent openwindow "beef,1,ghostty,x" >/dev/null
eventually 6 "Herdr's window opening while its shown-tab agent is marked: looked up, seen" '[ "$(agent_status "default/$FP")" = idle ]'
pkill -P "$FAKEC" 2>/dev/null; kill "$FAKEC" 2>/dev/null
ipc test setScreen "" >/dev/null
# The updater's cadence: 15 minutes, 3 only near an account switch with several accounts.
[ "$(ipc test usageEvery)" = 900000 ] && pass "the usage updater every 15 min (one account)" || fail "updater every $(ipc test usageEvery) ms"
echo '{"schemaVersion":1,"ready":true,"name":"Codex","accounts":[{},{}],"limits":[{"label":"Weekly","percent":0.9,"resetsAt":"2099-01-01T00:00:00Z"}]}' > "$H/.local/state/omarchy/agents/usage/codex.json"
eventually 5 "...every 3 min near an account switch (two accounts)" '[ "$(ipc test usageEvery)" = 180000 ]'
rm -f "$H/.local/state/omarchy/agents/usage/codex.json"
# Opening the panel refreshes what only snapshots carry (titles, Earmark's tokens).
sleep 2; S0=$(grep -c " herdr api snapshot" "$WHERES")
ipc test open >/dev/null; sleep 1.5; ipc test close >/dev/null
[ "$(grep -c " herdr api snapshot" "$WHERES")" -gt "$S0" ] && pass "opening the panel takes a fresh Herdr snapshot" || fail "no snapshot on opening the panel"

L0=$(grep -c . "$LOG"); C0=$(awk '{print $14+$15}' /proc/$QPID/stat); sleep 10
L1=$(grep -c . "$LOG"); C1=$(awk '{print $14+$15}' /proc/$QPID/stat)
[ $((C1 - C0)) -le 3 ] && pass "idle: $((C1 - C0)) cpu ticks in 10 s" || fail "idle: $((C1 - C0)) cpu ticks in 10 s"

# Toasts by default (release review X2): never what an agent asks (the
# outside Claude asked to run `touch hello.txt`).
grep -q . "$NOTES" && pass "(toasts were sent: $(grep -c . "$NOTES"))" || fail "no toasts logged"
BADCLICK=$(grep -o ' click=[^ ]*' "$NOTES" | grep -vE '^ click=([0-9a-f]{24})?$' | head -3)
[ -z "$BADCLICK" ] && pass "every toast's click is an opaque handle (or none): no agent key in its arguments" || fail "toast clicks that aren't handles: $BADCLICK"
grep -E '^notify .*touch hello' "$NOTES" 2>/dev/null | head -1 | grep -q . && fail "a default toast showed the request" || pass "no default toast shows what an agent asks"

# Agent text (titles, requests, workspace names) never in a helper's
# arguments, which every account can read: only subcommands and ids.
grep -q '^notify$' "$ARGVS" && grep -q '^herdr ' "$ARGVS" && grep -q '^pid ' "$ARGVS" && pass "(the helper ran: toasts and jumps)" || fail "helper runs: $(sort -u "$ARGVS" | head -5 | tr '\n' '|')"
BAD=$(grep -E 'Fix the hello|touch hello|alpha|bravo|needs you|finished|herdr\.sock' "$ARGVS" | head -3)
[ -z "$BAD" ] && pass "no agent text, workspace name or socket path in any helper's arguments" || fail "agent text in argv: $BAD"
grep -v -E '^(notify|salt|herdr [A-Za-z0-9:_-]+|pid [0-9]+|window 0x[0-9a-fA-F]+|where( [0-9]+)*)$' "$ARGVS" | head -3 | grep -q . && fail "unexpected helper arguments: $(grep -v -E '^(notify|salt|herdr [A-Za-z0-9:_-]+|pid [0-9]+|window 0x[0-9a-fA-F]+|where( [0-9]+)*)$' "$ARGVS" | head -3 | tr '\n' '|')" || pass "...only subcommands, pane ids, pids and window addresses"

[ "$(sealed_env "$QPID" XDG_RUNTIME_DIR)" = "$D/run" ] && [ -s "$D/run/overherd/click-salt" ] \
  && pass "the test shell's runtime folder is its own (the click salt was made there, not in the session's)" \
  || fail "runtime folder: $(sealed_env "$QPID" XDG_RUNTIME_DIR); salt: $(ls "$D/run/overherd" 2>&1)"
# No helper is handed a transcript's, a session's or a rollout's path in its
# arguments (#18045: they name the agent's working folder; arguments are
# readable by every account). Every timeout-run command line is logged.
grep -q 'overherd-read --tail' "$WHERES" && pass "(the reader's tail reads were logged: the check below can see them)" || fail "(no tail read logged: the check below proves nothing)"
BADPATH=$(grep -E '\.jsonl|/\.claude/|/\.grok/|/\.codex/|-home-u-|/home/u/' "$WHERES" | head -3)
[ -z "$BADPATH" ] && pass "no helper is handed a transcript's or a session's path in its arguments (#18045)" || fail "paths in argv: $BADPATH"
SEALS=$(sealed_problems "$QPID" "$H" "$SEALED_BUS")
[ -z "$SEALS" ] && pass "sealed: the test's Quickshell is on the private bus (which starts nothing), scratch HOME and XDG, no real display" || fail "seals: $SEALS"
SEALS=$(sealed_problems "$SPID" "$H" "$SEALED_BUS")
[ -z "$SEALS" ] && pass "sealed: ...and so is the scratch Herdr server" || fail "Herdr server seals: $SEALS"

if grep -E 'ReferenceError|TypeError|is not defined|Cannot assign|Unable to assign|Failed to load|unavailable|Required property|Cannot read' "$LOG" | grep -v 'IPC call' | head -5 | grep -q .; then
  fail "QML errors:"; grep -E 'ReferenceError|TypeError|is not defined|Cannot assign|Unable to assign|Failed to load|unavailable|Required property|Cannot read' "$LOG" | head -5
else pass "no QML errors"; fi
echo "widget: $FAILS failed"
exit $FAILS
