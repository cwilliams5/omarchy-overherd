#!/bin/bash
# FileGate.qml (release review M7): a file is read into the shell only when
# its folder's listing shows a regular file of 1 byte to the cap. The real
# FileGate in an offscreen Quickshell, sealed (tests/sealed.sh), on a scratch
# folder; a FileView reads only while it says ok, as every reader does.
set -u
ROOT=$(cd "$(dirname "$0")/.." && pwd)
source "$ROOT/tests/sealed.sh"
D=$(mktemp -d -t ovh-fg.XXXXXX)
mkdir -p "$D/cfg" "$D/dir" "$D/home/.config" "$D/home/.local/state" "$D/home/.local/share" "$D/home/.cache"
cp "$ROOT/src/FileGate.qml" "$ROOT/src/Model.js" "$ROOT/tests/filegate/shell.qml" "$D/cfg/"
LOG=$D/qs.log
FAILS=0 QPID=""
cleanup() { [ -n "$QPID" ] && kill "$QPID" 2>/dev/null; wait 2>/dev/null; sealed_bus_stop; if [ "$FAILS" = 0 ]; then rm -rf "$D"; else echo "kept: $D"; fi; }
trap cleanup EXIT
sealed_bus_start "$ROOT/tests/nested-bus.conf" || { echo "FAIL no private bus"; FAILS=1; exit 1; }
ENVV=(env)
for v in $(compgen -e | grep -E '^(HERDR_.*|HYPRLAND_INSTANCE_SIGNATURE|WAYLAND_DISPLAY|DISPLAY|QT_QPA_PLATFORMTHEME)$'); do ENVV+=(-u "$v"); done
ENVV+=(DBUS_SESSION_BUS_ADDRESS="$SEALED_BUS" HOME="$D/home" XDG_CONFIG_HOME="$D/home/.config" XDG_STATE_HOME="$D/home/.local/state" XDG_DATA_HOME="$D/home/.local/share" XDG_CACHE_HOME="$D/home/.cache")
ipc() { "${ENVV[@]}" QT_QPA_PLATFORM=offscreen timeout 5 qs ipc -p "$D/cfg" --any-display call -- "$@" 2>/dev/null; }
pass() { echo "PASS $1"; }
fail() { echo "FAIL $1"; FAILS=$((FAILS + 1)); }
eventually() { local i; for ((i = 0; i < $1 * 10; i++)); do eval "$3" && { pass "$2"; return 0; }; sleep 0.1; done; fail "$2 (state $(ipc test state), reads $(ipc test reads))"; return 1; }

echo '{"x":1}' > "$D/dir/a.json"
"${ENVV[@]}" OVERHERD_TEST_DIR="$D/dir" QT_QPA_PLATFORM=offscreen qs -p "$D/cfg" >> "$LOG" 2>&1 &
QPID=$!
eventually 10 "a small regular file: ok, and read" '[ "$(ipc test state)" = ok ] && [ "$(ipc test reads)" -ge 1 ]'
R=$(ipc test reads)
printf '{"y":2}\n' > "$D/dir/t.tmp" && mv "$D/dir/t.tmp" "$D/dir/a.json"
eventually 5 "replaced (a new file renamed over it): still ok, read again" '[ "$(ipc test state)" = ok ] && [ "$(ipc test reads)" -gt "$R" ]'
for i in $(seq 5); do echo x > "$D/dir/other$i.json"; sleep 0.05; done
sleep 0.5
grep -o 'GATE {[^}]*}' "$LOG" | tail -n 8 | grep -q '"state":"missing"' && fail "other files saved in the folder made it look gone" || pass "other programs' files saved in the folder: its answer holds (no flicker to missing)"
head -c 5000 /dev/zero | tr '\0' x > "$D/dir/t.tmp" && mv "$D/dir/t.tmp" "$D/dir/a.json"
eventually 5 "over the cap (replaced): large, and the reader lets go" '[ "$(ipc test state)" = large ]'
R=$(ipc test reads)
sleep 1; [ "$(ipc test reads)" = "$R" ] && pass "...and it isn't read" || fail "a file over the cap was read"
rm -f "$D/dir/a.json"; mkfifo "$D/dir/a.json"
eventually 5 "a FIFO: not listed, so missing (never opened)" '[ "$(ipc test state)" = missing ]'
[ "$(ipc test alive)" = yes ] && pass "...and the shell still answers (a FIFO read would hang it)" || fail "the shell stopped answering with a FIFO there"
rm -f "$D/dir/a.json"; ln -s /dev/zero "$D/dir/a.json"
eventually 5 "a link to a device: size 0, so empty (never opened)" '[ "$(ipc test state)" = empty ]'
[ "$(ipc test alive)" = yes ] && pass "...and the shell still answers" || fail "the shell stopped answering with a device there"
rm -f "$D/dir/a.json"; : > "$D/dir/a.json"
eventually 5 "an empty file: empty, not read" '[ "$(ipc test state)" = empty ]'
# Created, then written in chunks (listed before it's whole, its watch not
# set up yet): its size counts only from a listing after that, so it's never
# read at a partial size.
rm -f "$D/dir/a.json"
eventually 5 "(removed)" '[ "$(ipc test state)" = missing ]'
R=$(ipc test reads)
python3 -I -c 'import sys, time
f = open(sys.argv[1], "w")
for _ in range(10): f.write("x" * 500); f.flush(); time.sleep(0.02)
f.close()' "$D/dir/a.json"
eventually 5 "created and written in chunks past the cap: large" '[ "$(ipc test state)" = large ]'
sleep 0.5; [ "$(ipc test reads)" = "$R" ] && pass "...and never read at a partial size" || fail "read while being written ($(ipc test reads) reads, was $R)"
# Created empty, then written in place (a shell's `> file`, an editor saving
# in place): its size is listed again on the write, and it's read.
rm -f "$D/dir/a.json"; : > "$D/dir/a.json"
eventually 5 "(created empty)" '[ "$(ipc test state)" = empty ]'
R=$(ipc test reads)
printf '{"z":3}' >> "$D/dir/a.json"
eventually 5 "created empty, then written in place: listed again, ok, and read" '[ "$(ipc test state)" = ok ] && [ "$(ipc test reads)" -gt "$R" ]'
R=$(ipc test reads)
head -c 5000 /dev/zero | tr '\0' x >> "$D/dir/a.json"
eventually 5 "grown in place past the cap: large" '[ "$(ipc test state)" = large ]'
sleep 0.5; [ "$(ipc test reads)" = "$R" ] && pass "...and not read once more (its size was known before any read)" || fail "the grown file was read ($(ipc test reads) reads, was $R)"
: > "$D/dir/a.json"; printf '{"w":4}' >> "$D/dir/a.json"
eventually 5 "rewritten in place, small again: ok" '[ "$(ipc test state)" = ok ]'
rm -f "$D/dir/a.json"; ln -s "$D/dir/other1.json" "$D/dir/a.json"
eventually 5 "a link to a small regular file (a dotfile manager's): ok" '[ "$(ipc test state)" = ok ]'
rm -f "$D/dir/a.json"
eventually 5 "removed: missing" '[ "$(ipc test state)" = missing ]'
[ "$(ipc test expect 20)" = ok ] && pass "expect(): a file Overherd just wrote counts at once, before the listing" || fail "expect() didn't take"

SEALS=$(sealed_problems "$QPID" "$D/home" "$SEALED_BUS")
[ -z "$SEALS" ] && pass "sealed: the test's Quickshell is on the private bus, scratch HOME, no real display" || fail "seals: $SEALS"
grep -E 'ReferenceError|TypeError|is not defined|Cannot assign|Failed to load|unavailable' "$LOG" | head -3 | grep -q . && { fail "QML errors"; grep -E 'ReferenceError|TypeError|is not defined|Failed to load|unavailable' "$LOG" | head -3; } || pass "no QML errors"
echo "filegate: $FAILS failed"
exit $FAILS
