#!/bin/bash
# BoundedRead, TailRead and Run when a program can't start at all (no
# `timeout` on PATH): Quickshell then sends no exit, so each must end the
# run itself (as failed), never leave its caller waiting for ever (a settings
# save waiting on a read that never answers). Then, with `timeout` there, a
# read asked for the moment one ends: it must not take that one's place
# (its answer handled a tick after its exit). Sealed (tests/sealed.sh): a
# private D-Bus that starts nothing, a scratch HOME and XDG folders, no
# display; the suite checks its own seals.
set -u
ROOT=$(cd "$(dirname "$0")/.." && pwd)
source "$ROOT/tests/sealed.sh"
D=$(mktemp -d -t ovh-runs.XXXXXX)
SH=$D/home; mkdir -p "$SH/.config" "$SH/.local/state" "$SH/.local/share" "$SH/.cache" "$D/cfg" "$D/bin" "$D/emptybin" "$D/okbin"
cp "$ROOT/src/BoundedRead.qml" "$ROOT/src/TailRead.qml" "$ROOT/src/Run.qml" "$ROOT/tests/runs/shell.qml" "$D/cfg/"
ln -s "$(command -v timeout)" "$D/okbin/timeout"
cp "$ROOT/bin/overherd-read" "$D/bin/"
QS=$(command -v qs)
LOG=$D/qs.log
FAILS=0
QPID=""
cleanup() {
  [ -n "$QPID" ] && kill "$QPID" 2>/dev/null
  wait 2>/dev/null
  sealed_bus_stop
  if [ "$FAILS" = 0 ]; then rm -rf "$D"; else echo "kept: $D"; fi
}
trap cleanup EXIT
sealed_bus_start "$ROOT/tests/nested-bus.conf" || { echo "FAIL no private bus"; FAILS=1; exit 1; }
pass() { echo "PASS $1"; }
fail() { echo "FAIL $1"; FAILS=$((FAILS + 1)); }
logged() { local i; for ((i = 0; i < 30; i++)); do grep -q "$1" "$LOG" && return 0; sleep 0.1; done; return 1; }
QENV=(env -u WAYLAND_DISPLAY -u DISPLAY -u HYPRLAND_INSTANCE_SIGNATURE -u QT_QPA_PLATFORMTHEME
  DBUS_SESSION_BUS_ADDRESS="$SEALED_BUS" HOME="$SH" XDG_CONFIG_HOME="$SH/.config" XDG_STATE_HOME="$SH/.local/state"
  XDG_DATA_HOME="$SH/.local/share" XDG_CACHE_HOME="$SH/.cache")
echo '{"x": 1}' > "$D/a.json"; echo '{"y": 1}' > "$D/b.json"
# PATH without `timeout` (nor anything else): every reader's run can't start.
"${QENV[@]}" PATH="$D/emptybin" OVERHERD_TEST_READ="$D/bin/overherd-read" QT_QPA_PLATFORM=offscreen "$QS" -p "$D/cfg" >> "$LOG" 2>&1 &
QPID=$!
ipc() { "${QENV[@]}" QT_QPA_PLATFORM=offscreen "$QS" ipc -p "$D/cfg" --any-display call -- "$@" 2>/dev/null; }
for ((i = 0; i < 50; i++)); do [ "$(ipc test runWorks)" = ok ] && break; sleep 0.1; done
logged "RUN works exited 0" && pass "(a program that starts: its exit comes)" || fail "(the harness's own run never exited: the checks below prove nothing)"
grep -q "RUN works never started" "$LOG" && fail "a run that started was said never to have started" || pass "...and it isn't said never to have started"
ipc test runMissing >/dev/null
logged "RUN missing never started" && pass "Run: a program that can't start is said so" || fail "Run: a program that can't start was never reported"
grep -q "RUN missing exited" "$LOG" && fail "(Quickshell sent an exit for a run that never started: Run isn't needed)" || pass "(Quickshell sends it no exit: hence Run)"
ipc test read "$D/a.json" >/dev/null
logged "BR failed $D/a.json" && pass "BoundedRead: a read whose run can't start fails, not left waiting" || fail "BoundedRead: a read whose run couldn't start never answered"
ipc test readTwo "$D/a.json" "$D/b.json" >/dev/null
logged "BR failed $D/b.json" && pass "...and a read asked for meanwhile still gets its answer" || fail "BoundedRead: the read queued behind it never answered"
ipc test tail "$D/a.json" >/dev/null
logged "TR ended" && pass "TailRead: a tail whose run can't start ends, nothing read" || fail "TailRead: a tail whose run couldn't start never ended"
grep -q "TR done\|BR done" "$LOG" && fail "a run that never started handed something over" || pass "...and nothing is handed over as read"
SEALS=$(sealed_problems "$QPID" "$SH" "$SEALED_BUS")
[ -z "$SEALS" ] && pass "sealed (first run)" || fail "seals: $SEALS"
kill "$QPID"; wait "$QPID" 2>/dev/null
# With `timeout` on PATH: a read asked for the moment one ends.
: > "$LOG"
"${QENV[@]}" PATH="$D/okbin" OVERHERD_TEST_READ="$D/bin/overherd-read" QT_QPA_PLATFORM=offscreen "$QS" -p "$D/cfg" >> "$LOG" 2>&1 &
QPID=$!
for ((i = 0; i < 50; i++)); do [ "$(ipc test runWorks)" = ok ] && break; sleep 0.1; done
ipc test readThen "$D/a.json" "$D/b.json" >/dev/null
logged "BR done $D/b.json" ; L=$(grep '^.*BR ' "$LOG" | sed 's/.*BR /BR /' | paste -sd'|')
[ "$L" = "BR done $D/a.json=0:{\"x\": 1}|BR done $D/b.json=0:{\"y\": 1}" ] && pass "BoundedRead: a read asked for the moment one ends waits its turn: each gets its own answer" || fail "BoundedRead answers: $L"
ipc test tailThen "$D/a.json" "$D/b.json" >/dev/null
logged "TR done {\"y\": 1}"; L=$(grep 'TR done' "$LOG" | sed 's/.*TR /TR /' | paste -sd'|')
[ "$L" = "TR done {\"x\": 1}|TR done {\"y\": 1}" ] && pass "TailRead: the same: each tail its own text" || fail "TailRead answers: $L"
SEALS=$(sealed_problems "$QPID" "$SH" "$SEALED_BUS")
[ -z "$SEALS" ] && pass "sealed: the test's Quickshell is on the private bus (which starts nothing), scratch HOME and XDG, no real display" || fail "seals: $SEALS"
if grep -E 'ReferenceError|TypeError|is not defined|Cannot assign|Unable to assign|Failed to load|unavailable|Required property' "$LOG" | head -3 | grep -q .; then
  fail "QML errors: $(grep -E 'ReferenceError|TypeError|is not defined|Cannot assign|Unable to assign|Failed to load|unavailable|Required property' "$LOG" | head -3)"
else pass "no QML errors"; fi
echo "runs: $FAILS failed"
exit $FAILS
