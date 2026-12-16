#!/bin/bash
# bin/overherd-write: the only way Overherd writes its settings file. The new
# text swapped in for the file in one step (mv --exchange), only if the file
# still holds what the save read (bin/overherd-read's digest); another
# program's save is never lost. Ported with Transom's write-swap and its
# tests (Transom 0.3.1). On a scratch folder; nothing else touched.
set -uo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd)
dir=$(mktemp -d -t ovh-write.XXXXXX)
FAILS=0
cleanup() { if [ "$FAILS" = 0 ]; then rm -rf "$dir"; else echo "kept: $dir"; fi; }
trap cleanup EXIT
check() { if [ "$2" = "$3" ]; then echo "PASS $1"; else echo "FAIL $1"; echo "    got:  $2"; echo "    want: $3"; FAILS=$((FAILS + 1)); fi; }
ws() { local text=$1; shift; printf '%s' "$text" | timeout -k 1 5 "$ROOT/bin/overherd-write" "$@" 2>/dev/null; echo "$?"; }
# The digest bin/overherd-read gives with a file (what the settings save reads).
sum() { OVERHERD_DIGEST=1 OVERHERD_FILES="$1" "$ROOT/bin/overherd-read" 1000 1000 | python3 -I -c 'import sys; print(sys.stdin.buffer.read().split(b"\0")[1].decode())'; }
left() { ls -A "$1" | grep -c -v -E '^(t|new)\.json$|^real$|^link\.json$'; }
mkdir -p "$dir/ws"; w="$dir/ws"

# The reader's digest and the writer's agree (NULs counted as \001 by both).
printf 'a\000b' > "$w/nul.json"
check "the reader's digest is the writer's (NULs as \\001), with the file read" "$(sum "$w/nul.json")" "$(printf 'a\001b' | sha256sum | cut -c1-64)@$(stat -L -c '%d:%i' "$w/nul.json")"
rm "$w/nul.json"

printf '{"a": 1}\n' > "$w/t.json"; chmod 644 "$w/t.json"; d=$(sum "$w/t.json")
check "saved, the file made private, nothing left beside it" \
  "$(ws '{"a": 2}' "$w/t.json" "$d" 8 1000),$(cat "$w/t.json"),$(stat -c %a "$w/t.json"),$(left "$w")" '0,{"a": 2},600,0'
check "...the file changed since it was read (another program's save): left as it is, nothing beside it" \
  "$(ws '{"a": 3}' "$w/t.json" "$d" 8 1000),$(cat "$w/t.json"),$(left "$w")" '7,{"a": 2},0'
check "...missing when read: made, private" "$(ws '{"n": 1}' "$w/new.json" - 8 1000),$(cat "$w/new.json"),$(stat -c %a "$w/new.json"),$(left "$w")" '0,{"n": 1},600,0'
check "...missing when read, there now: left as it is" "$(ws '{"n": 2}' "$w/new.json" - 8 1000),$(cat "$w/new.json"),$(left "$w")" '7,{"n": 1},0'
d=$(sum "$w/t.json")
check "...a write cut short (a full disk): nothing written, nothing left beside it" "$(ws '{"a"' "$w/t.json" "$d" 8 1000),$(cat "$w/t.json"),$(left "$w")" '6,{"a": 2},0'
check "...past the cap: nothing written" "$(ws '{"a": 22}' "$w/t.json" "$d" 9 8),$(cat "$w/t.json")" '6,{"a": 2}'
mkdir -p "$w/real"; printf '{"l": 1}\n' > "$w/real/x.json"; ln -s real/x.json "$w/link.json"
check "...a symlinked file (a dotfile manager's): the link stays a link, its file holds the save" \
  "$(ws '{"l": 2}' "$w/link.json" "$(sum "$w/link.json")" 8 1000),$(readlink "$w/link.json"),$(cat "$w/real/x.json"),$(ls -A "$w/real" | wc -l)" '0,real/x.json,{"l": 2},1'
# Re-pointed between the read and the write to another file with the same
# bytes (a dotfile manager adopting it): that file isn't the one read, so it
# isn't written (#18670: the read's file identity goes with its digest).
printf '{"same": 1}\n' > "$w/real/s1.json"; printf '{"same": 1}\n' > "$w/real/s2.json"; ln -sfn real/s1.json "$w/link.json"; d=$(sum "$w/link.json")
ln -sfn real/s2.json "$w/link.json"
C0=$(stat -c %z "$w/real/s2.json")
check "...a link re-pointed after the read to a file with the same bytes: neither written" \
  "$(ws '{"same": 2}' "$w/link.json" "$d" 11 1000),$(cat "$w/real/s1.json"),$(cat "$w/real/s2.json")" '7,{"same": 1},{"same": 1}'
check "...and that other file isn't touched at all (not even swapped in and back)" "$(stat -c %z "$w/real/s2.json")" "$C0"
# A plain file replaced after the read by one with the same bytes: not the
# file read either.
cp "$w/t.json" "$dir/t.keep"
printf '{"p": 1}\n' > "$w/t.json"; d=$(sum "$w/t.json"); printf '{"p": 1}\n' > "$w/t2.json"; mv "$w/t2.json" "$w/t.json"
check "...a file replaced after the read by one with the same bytes: not written" "$(ws '{"p": 2}' "$w/t.json" "$d" 8 1000),$(cat "$w/t.json")" '7,{"p": 1}'
cp "$dir/t.keep" "$w/t.json"
ln -sfn real/x.json "$w/link.json"; rm -f "$w/real/s1.json" "$w/real/s2.json"
mkdir "$w/dir.json"
check "...a folder where the file was: left alone" "$(ws '{}' "$w/dir.json" "$d" 2 1000),$(left "$w")" '7,1'
rmdir "$w/dir.json"
# A disk that can't swap files (no RENAME_EXCHANGE): nothing written, not
# even a plain replace, which could lose another program's save.
mkdir -p "$dir/noxbin"; printf '#!/bin/sh\nfor a; do [ "$a" = --exchange ] && exit 1; done\nexec /usr/bin/mv "$@"\n' > "$dir/noxbin/mv"; chmod +x "$dir/noxbin/mv"
d=$(sum "$w/t.json")
check "...a disk that can't swap files: nothing written, nothing left beside it" \
  "$(PATH="$dir/noxbin:$PATH" ws '{"a": 4}' "$w/t.json" "$d" 8 1000),$(cat "$w/t.json"),$(left "$w")" '8,{"a": 2},0'
# A save that lands between the swap and the swap back: whatever came out
# is kept beside the file, never deleted.
printf '#!/bin/sh\nn=$(( $(cat "%s/mvcount" 2>/dev/null || echo 0) + 1 )); echo $n > "%s/mvcount"\n[ $n = 2 ] && printf third > "%s/t.json"\nexec /usr/bin/mv "$@"\n' "$dir" "$dir" "$w" > "$dir/noxbin/mv"
printf '{"a": 5}\n' > "$w/t.json"
check "...another save while it swaps back: theirs in place, the one in between kept beside it (said: 9)" \
  "$(PATH="$dir/noxbin:$PATH" ws '{"a": 6}' "$w/t.json" "$d" 8 1000),$(cat "$w/t.json"),$(cat "$w"/t.json.conflict-* 2>/dev/null),$(left "$w")" '9,{"a": 5},third,1'
rm -f "$dir/mvcount"; printf '{"a": 5}\n' > "$w/t.json"
check "...and a second one in the same second gets a name of its own, nothing hidden left" \
  "$(PATH="$dir/noxbin:$PATH" ws '{"a": 6}' "$w/t.json" "$d" 8 1000),$(ls "$w" | grep -c '^t\.json\.conflict-'),$(ls -A "$w" | grep -c '^\.t\.json\.')" '9,2,0'
rm -f "$w"/t.json.conflict-* "$dir/mvcount"
# Replaced by an identical copy just before the swap (after every check
# before it): what the swap displaced isn't the file read, so it's swapped
# back.
printf '#!/bin/sh\nn=$(( $(cat "%s/mvcount" 2>/dev/null || echo 0) + 1 )); echo $n > "%s/mvcount"\n[ $n = 1 ] && { cp "%s/t.json" "%s/t.copy"; mv -f "%s/t.copy" "%s/t.json"; }\nexec /usr/bin/mv "$@"\n' "$dir" "$dir" "$w" "$w" "$w" "$w" > "$dir/noxbin/mv"; rm -f "$dir/mvcount"
printf '{"r": 1}\n' > "$w/t.json"; d=$(sum "$w/t.json")
check "...a file replaced by an identical copy just before the swap: swapped back, not written" \
  "$(PATH="$dir/noxbin:$PATH" ws '{"r": 2}' "$w/t.json" "$d" 8 1000),$(cat "$w/t.json"),$(left "$w")" '7,{"r": 1},0'
rm -f "$dir/mvcount"
# A read-only file (someone made it so): left as it is, mode and all.
printf '{"ro": 1}\n' > "$w/ro.json"; chmod 444 "$w/ro.json"
check "...a read-only file: nothing written, its mode kept" "$(ws '{"ro": 2}' "$w/ro.json" "$(sum "$w/ro.json")" 9 1000),$(cat "$w/ro.json"),$(stat -c %a "$w/ro.json")" '6,{"ro": 1},444'
chmod 644 "$w/ro.json"; rm "$w/ro.json"
# A pipe where the file was: left alone at once (read, it would hang).
mkfifo "$w/fifo.json"; start=$(date +%s%N)
check "...a pipe where the file was: left alone, at once" "$(ws '{}' "$w/fifo.json" "$d" 2 1000),$(( ($(date +%s%N) - start) / 1000000 < 1500 )),$([ -p "$w/fifo.json" ] && echo pipe)" '7,1,pipe'
rm "$w/fifo.json"
# The new text reaches the disk before it replaces anything.
mkdir -p "$dir/syncbin"
printf '#!/bin/sh\necho "sync $*" >> "%s/order"\nexec /usr/bin/sync "$@"\n' "$dir" > "$dir/syncbin/sync"
printf '#!/bin/sh\necho "mv $*" >> "%s/order"\nexec /usr/bin/mv "$@"\n' "$dir" > "$dir/syncbin/mv"; chmod +x "$dir/syncbin/sync" "$dir/syncbin/mv"
: > "$dir/order"; printf '{"s": 1}\n' > "$w/t.json"
PATH="$dir/syncbin:$PATH" ws '{"s": 2}' "$w/t.json" "$(sum "$w/t.json")" 8 1000 >/dev/null
check "...the new text synced to disk before the swap" "$(cut -d' ' -f1,2 "$dir/order" | paste -sd'|')" "sync -d|mv --exchange"
# Stopped by its deadline: before the swap, nothing written and nothing
# left; after it, the check and its clean-up finish first.
printf '#!/bin/sh\nn=$(( $(cat "%s/shacount" 2>/dev/null || echo 0) + 1 )); echo $n > "%s/shacount"\n[ $n = "$(cat "%s/shaslow")" ] && sleep 1.5\nexec /usr/bin/sha256sum "$@"\n' "$dir" "$dir" "$dir" > "$dir/syncbin/sha256sum"; chmod +x "$dir/syncbin/sha256sum"
rm -f "$dir/shacount"; echo 1 > "$dir/shaslow"; printf '{"k": 1}\n' > "$w/t.json"; d=$(sum "$w/t.json")
code=$(printf '{"k": 2}\n' | PATH="$dir/syncbin:$PATH" timeout -k 3 1 "$ROOT/bin/overherd-write" "$w/t.json" "$d" 9 1000; echo $?)
check "...stopped before the swap: nothing written, nothing left beside the file" "$code,$(cat "$w/t.json"),$(left "$w")" '124,{"k": 1},0'
rm -f "$dir/shacount"; echo 2 > "$dir/shaslow"
code=$(printf '{"k": 3}\n' | PATH="$dir/syncbin:$PATH" timeout -k 3 1 "$ROOT/bin/overherd-write" "$w/t.json" "$d" 9 1000; echo $?)
check "...stopped after the swap: the check finishes, the old version goes, nothing left" "$(cat "$w/t.json"),$(left "$w")" '{"k": 3},0'
# The name no longer leading where it did: swapped back.
printf '{"A": 1}\n' > "$w/real/a.json"; printf '{"B": 1}\n' > "$w/real/b.json"; ln -sfn real/a.json "$w/link.json"; d=$(sum "$w/link.json")
printf '#!/bin/sh\nn=$(( $(cat "%s/mvcount" 2>/dev/null || echo 0) + 1 )); echo $n > "%s/mvcount"\n[ $n = 1 ] && ln -sfn real/b.json "%s/link.json"\nexec /usr/bin/mv "$@"\n' "$dir" "$dir" "$w" > "$dir/noxbin/mv"; rm -f "$dir/mvcount"
check "...a link re-pointed during the save: both files left as they were" \
  "$(PATH="$dir/noxbin:$PATH" ws '{"A": 2}' "$w/link.json" "$d" 8 1000),$(cat "$w/real/a.json"),$(cat "$w/real/b.json"),$(readlink "$w/link.json")" '7,{"A": 1},{"B": 1},real/b.json'
printf '{"P": 1}\n' > "$w/t.json"; d=$(sum "$w/t.json"); printf '{"P": 1}\n' > "$w/real/p.json"
printf '#!/bin/sh\nn=$(( $(cat "%s/mvcount" 2>/dev/null || echo 0) + 1 )); echo $n > "%s/mvcount"\n[ $n = 1 ] && ln -sfn real/p.json "%s/t.json"\nexec /usr/bin/mv "$@"\n' "$dir" "$dir" "$w" > "$dir/noxbin/mv"; rm -f "$dir/mvcount"
check "...a file turned into a link during the save (a dotfile manager adopting it): the link stays" \
  "$(PATH="$dir/noxbin:$PATH" ws '{"P": 2}' "$w/t.json" "$d" 8 1000),$(readlink "$w/t.json"),$(cat "$w/real/p.json")" '7,real/p.json,{"P": 1}'
rm -f "$w/t.json"
check "...and it says nothing but its exit code: no output for the shell to collect" "$(printf x | "$ROOT/bin/overherd-write" "$w/zz.json" - 1 1000 | wc -c)" "0"

echo "write: $FAILS failed"
exit $FAILS
