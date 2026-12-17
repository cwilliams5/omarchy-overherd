#!/bin/bash
# bin/overherd-write: the only way Overherd writes its settings file. The new
# text swapped in for the file in one step (mv --exchange), only if the file
# still holds what the save read (bin/overherd-read's digest), in the very
# file it read; another program's save is never lost. Exit 7: the same file
# holds other bytes (read again, retry); 10: the name doesn't lead to that
# file any more (never retried: the user decides, #18670). Ported with
# Transom's write-swap and its tests (Transom 0.3.1). On a scratch folder;
# nothing else touched.
set -uo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd)
dir=$(mktemp -d -t ovh-write.XXXXXX)
FAILS=0
cleanup() { if [ "$FAILS" = 0 ]; then rm -rf "$dir"; else echo "kept: $dir"; fi; }
trap cleanup EXIT
check() { if [ "$2" = "$3" ]; then echo "PASS $1"; else echo "FAIL $1"; echo "    got:  $2"; echo "    want: $3"; FAILS=$((FAILS + 1)); fi; }
# ws <text> <writer args>: the exit code; what it printed goes to $dir/out.
ws() { local text=$1; shift; printf '%s' "$text" | timeout -k 1 5 "$ROOT/bin/overherd-write" "$@" > "$dir/out" 2>/dev/null; echo "$?"; }
# The digest bin/overherd-read gives with a file (what the settings save reads).
sum() { OVERHERD_DIGEST=1 OVERHERD_FILES="$1" "$ROOT/bin/overherd-read" 1000 1000 | python3 -I -c 'import sys; print(sys.stdin.buffer.read().split(b"\0")[1].decode())'; }
# left <folder>: files left there besides the fixtures and kept copies;
# kept <folder> <name>: the kept versions of <name> there
# (.<name>.kept-<time>-<random>); keptwith <folder> <name> <text>: how many
# of them hold exactly <text>.
KEPT='\.kept-[0-9]{8}-[0-9]{6}-[A-Za-z0-9]{6}$'
left() { ls -A "$1" | grep -c -v -E "^(t|new)\.json\$|^real\$|^link\.json\$|^\.[a-z0-9]+\.json$KEPT"; }
kept() { ls -A "$1" | grep -c -E "^\.$2$KEPT"; }
keptwith() { local f n=0; for f in "$1"/."$2".kept-*; do [ -f "$f" ] && [ "$(cat "$f")" = "$3" ] && n=$((n + 1)); done; echo "$n"; }
mkdir -p "$dir/ws"; w="$dir/ws"

# The reader's digest and the writer's agree (NULs counted as \001 by both).
printf 'a\000b' > "$w/nul.json"
check "the reader's digest is the writer's (NULs as \\001), with the file read" "$(sum "$w/nul.json")" "$(printf 'a\001b' | sha256sum | cut -c1-64)@$(stat -L -c '%d:%i' "$w/nul.json")"
rm "$w/nul.json"

printf '{"a": 1}\n' > "$w/t.json"; chmod 644 "$w/t.json"; d=$(sum "$w/t.json")
check "saved, the file's mode kept, nothing left beside it but the old version" \
  "$(ws '{"a": 2}' "$w/t.json" "$d" 8 1000),$(cat "$w/t.json"),$(stat -c %a "$w/t.json"),$(left "$w"),$(kept "$w" t.json)" '0,{"a": 2},644,0,1'
check "...and it prints the identity of the file it made, nothing else" "$(cat "$dir/out")" "$(stat -L -c '%d:%i' "$w/t.json")"
check "...the version it replaced kept beside it (hidden), holding what was read, never deleted (a program may still be writing into it)" \
  "$(cat "$w"/.t.json.kept-*)" '{"a": 1}'
check "...a file replaced since it was read (another program's save, by rename): not the file read, left as it is, nothing beside it" \
  "$(ws '{"a": 3}' "$w/t.json" "$d" 8 1000),$(cat "$w/t.json"),$(left "$w")" '10,{"a": 2},0'
d=$(sum "$w/t.json"); printf '{"a": 9}\n' > "$w/t.json.in"; cat "$w/t.json.in" > "$w/t.json"; rm "$w/t.json.in"
check "...the same file edited in place since it was read: left as it is, nothing beside it (7: read again)" \
  "$(ws '{"a": 3}' "$w/t.json" "$d" 8 1000),$(cat "$w/t.json"),$(left "$w")" '7,{"a": 9},0'
printf '{"a": 2}\n' > "$w/t.json"
check "...missing when read: made, private" "$(ws '{"n": 1}' "$w/new.json" - 8 1000),$(cat "$w/new.json"),$(stat -c %a "$w/new.json"),$(left "$w"),$(cat "$dir/out")" "0,{\"n\": 1},600,0,$(stat -L -c '%d:%i' "$w/new.json")"
check "...missing when read, there now: left as it is" "$(ws '{"n": 2}' "$w/new.json" - 8 1000),$(cat "$w/new.json"),$(left "$w")" '10,{"n": 1},0'
d=$(sum "$w/new.json"); rm "$w/new.json"
check "...there when read, removed since: nothing made in its place" "$(ws '{"n": 3}' "$w/new.json" "$d" 8 1000),$([ -e "$w/new.json" ] && echo made),$(left "$w")" '10,,0'
ln -s nowhere.json "$w/new.json"
check "...missing when read, a link to nowhere there now: nothing made through it" "$(ws '{"n": 4}' "$w/new.json" - 8 1000),$([ -e "$w/nowhere.json" ] && echo made),$(left "$w")" '10,,0'
rm "$w/new.json"
# Missing when read and still missing at the check, made by another program
# a moment before it's made here (an ln stand-in): theirs stays.
mkdir -p "$dir/lnbin"; printf '#!/bin/sh\nprintf theirs > "%s/new.json"\nexec /usr/bin/ln "$@"\n' "$w" > "$dir/lnbin/ln"; chmod +x "$dir/lnbin/ln"
check "...missing when read, made by another program just before it's made here: theirs stays, nothing beside it" \
  "$(PATH="$dir/lnbin:$PATH" ws '{"n": 5}' "$w/new.json" - 8 1000),$(cat "$w/new.json"),$(left "$w")" '10,theirs,0'
rm "$w/new.json"
d=$(sum "$w/t.json")
check "...a write cut short (a full disk): nothing written, nothing left beside it" "$(ws '{"a"' "$w/t.json" "$d" 8 1000),$(cat "$w/t.json"),$(left "$w")" '6,{"a": 2},0'
check "...past the cap: nothing written" "$(ws '{"a": 22}' "$w/t.json" "$d" 9 8),$(cat "$w/t.json")" '6,{"a": 2}'
mkdir -p "$w/real"; printf '{"l": 1}\n' > "$w/real/x.json"; ln -s real/x.json "$w/link.json"
check "...a symlinked file (a dotfile manager's): the link stays a link, its file holds the save, the old version kept beside the file (not the link)" \
  "$(ws '{"l": 2}' "$w/link.json" "$(sum "$w/link.json")" 8 1000),$(readlink "$w/link.json"),$(cat "$w/real/x.json"),$(ls -A "$w/real" | wc -l),$(kept "$w/real" x.json),$(kept "$w" link.json)" '0,real/x.json,{"l": 2},2,1,0'
# Re-pointed between the read and the write to another file with the same
# bytes (a dotfile manager adopting it): that file isn't the one read, so it
# isn't written (#18670: the read's file identity goes with its digest).
printf '{"same": 1}\n' > "$w/real/s1.json"; printf '{"same": 1}\n' > "$w/real/s2.json"; ln -sfn real/s1.json "$w/link.json"; d=$(sum "$w/link.json"); ds1=$d
ln -sfn real/s2.json "$w/link.json"
C0=$(stat -c %z "$w/real/s2.json")
check "...a link re-pointed after the read to a file with the same bytes: neither written" \
  "$(ws '{"same": 2}' "$w/link.json" "$d" 11 1000),$(cat "$w/real/s1.json"),$(cat "$w/real/s2.json")" '10,{"same": 1},{"same": 1}'
check "...and that other file isn't touched at all (not even swapped in and back)" "$(stat -c %z "$w/real/s2.json")" "$C0"
# A plain file replaced after the read by one with the same bytes: not the
# file read either.
cp "$w/t.json" "$dir/t.keep"
printf '{"p": 1}\n' > "$w/t.json"; d=$(sum "$w/t.json"); printf '{"p": 1}\n' > "$w/t2.json"; mv "$w/t2.json" "$w/t.json"
check "...a file replaced after the read by one with the same bytes: not written" "$(ws '{"p": 2}' "$w/t.json" "$d" 8 1000),$(cat "$w/t.json")" '10,{"p": 1}'
cp "$dir/t.keep" "$w/t.json"
ln -sfn real/s1.json "$w/link.json"; rm "$w/real/s1.json"
check "...a link whose file was removed after the read: nothing made through it" "$(ws '{"same": 3}' "$w/link.json" "$ds1" 11 1000),$([ -e "$w/real/s1.json" ] && echo made)" '10,'
ln -sfn real/x.json "$w/link.json"; rm -f "$w/real/s1.json" "$w/real/s2.json"
mkdir "$w/dir.json"
check "...a folder where the file was: left alone" "$(ws '{}' "$w/dir.json" "$d" 2 1000),$(left "$w")" '10,1'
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
  "$(PATH="$dir/noxbin:$PATH" ws '{"a": 6}' "$w/t.json" "$d" 8 1000),$(ls "$w" | grep -c '^t\.json\.conflict-'),$(ls -A "$w" | grep -c '^\.t\.json\.[A-Za-z0-9]\{6\}$')" '9,2,0'
rm -f "$w"/t.json.conflict-* "$dir/mvcount"
# Replaced by an identical copy just before the swap (after every check
# before it): what the swap displaced isn't the file read, so it's swapped
# back.
printf '#!/bin/sh\nn=$(( $(cat "%s/mvcount" 2>/dev/null || echo 0) + 1 )); echo $n > "%s/mvcount"\n[ $n = 1 ] && { cp "%s/t.json" "%s/t.copy"; mv -f "%s/t.copy" "%s/t.json"; }\nexec /usr/bin/mv "$@"\n' "$dir" "$dir" "$w" "$w" "$w" "$w" > "$dir/noxbin/mv"; rm -f "$dir/mvcount"
printf '{"r": 1}\n' > "$w/t.json"; d=$(sum "$w/t.json")
check "...a file replaced by an identical copy just before the swap: swapped back, not written, this save's text (in place a moment) kept, not deleted" \
  "$(PATH="$dir/noxbin:$PATH" ws '{"r": 2}' "$w/t.json" "$d" 8 1000),$(cat "$w/t.json"),$(left "$w"),$(keptwith "$w" t.json '{"r": 2}')" '10,{"r": 1},0,1'
rm -f "$dir/mvcount"
# Edited in place just before the swap: the same file, other bytes (7).
printf '#!/bin/sh\nn=$(( $(cat "%s/mvcount" 2>/dev/null || echo 0) + 1 )); echo $n > "%s/mvcount"\n[ $n = 1 ] && printf "{\\"r\\": 3}\\n" > "%s/t.json"\nexec /usr/bin/mv "$@"\n' "$dir" "$dir" "$w" > "$dir/noxbin/mv"
printf '{"r": 1}\n' > "$w/t.json"; d=$(sum "$w/t.json")
check "...the same file edited in place just before the swap: swapped back, theirs in place (7: read again), this save's text kept" \
  "$(PATH="$dir/noxbin:$PATH" ws '{"r": 2}' "$w/t.json" "$d" 8 1000),$(cat "$w/t.json"),$(left "$w"),$(keptwith "$w" t.json '{"r": 2}')" '7,{"r": 3},0,2'
rm -f "$dir/mvcount"
# A read-only file (someone made it so): left as it is, mode and all.
printf '{"ro": 1}\n' > "$w/ro.json"; chmod 444 "$w/ro.json"
check "...a read-only file: nothing written, its mode kept" "$(ws '{"ro": 2}' "$w/ro.json" "$(sum "$w/ro.json")" 9 1000),$(cat "$w/ro.json"),$(stat -c %a "$w/ro.json")" '6,{"ro": 1},444'
chmod 644 "$w/ro.json"; rm "$w/ro.json"
# A pipe where the file was: left alone at once (read, it would hang).
mkfifo "$w/fifo.json"; start=$(date +%s%N)
check "...a pipe where the file was: left alone, at once" "$(ws '{}' "$w/fifo.json" "$d" 2 1000),$(( ($(date +%s%N) - start) / 1000000 < 1500 )),$([ -p "$w/fifo.json" ] && echo pipe)" '10,1,pipe'
rm "$w/fifo.json"
# The new text reaches the disk before it replaces anything.
mkdir -p "$dir/syncbin"
printf '#!/bin/sh\necho "sync $*" >> "%s/order"\nexec /usr/bin/sync "$@"\n' "$dir" > "$dir/syncbin/sync"
printf '#!/bin/sh\necho "mv $*" >> "%s/order"\nexec /usr/bin/mv "$@"\n' "$dir" > "$dir/syncbin/mv"; chmod +x "$dir/syncbin/sync" "$dir/syncbin/mv"
: > "$dir/order"; printf '{"s": 1}\n' > "$w/t.json"
PATH="$dir/syncbin:$PATH" ws '{"s": 2}' "$w/t.json" "$(sum "$w/t.json")" 8 1000 >/dev/null
check "...the new text synced to disk before the swap" "$(cut -d' ' -f1,2 "$dir/order" | head -2 | paste -sd'|')" "sync -d|mv --exchange"
# Stopped by its deadline: before the swap, nothing written and nothing
# left; after it, the check and its clean-up finish first.
printf '#!/bin/sh\nn=$(( $(cat "%s/shacount" 2>/dev/null || echo 0) + 1 )); echo $n > "%s/shacount"\n[ $n = "$(cat "%s/shaslow")" ] && sleep 1.5\nexec /usr/bin/sha256sum "$@"\n' "$dir" "$dir" "$dir" > "$dir/syncbin/sha256sum"; chmod +x "$dir/syncbin/sha256sum"
rm -f "$dir/shacount"; echo 1 > "$dir/shaslow"; printf '{"k": 1}\n' > "$w/t.json"; d=$(sum "$w/t.json")
code=$(printf '{"k": 2}\n' | PATH="$dir/syncbin:$PATH" timeout -k 3 1 "$ROOT/bin/overherd-write" "$w/t.json" "$d" 9 1000; echo $?)
check "...stopped before the swap: nothing written, nothing left beside the file" "$code,$(cat "$w/t.json"),$(left "$w")" '124,{"k": 1},0'
rm -f "$dir/shacount"; echo 2 > "$dir/shaslow"
code=$(printf '{"k": 3}\n' | PATH="$dir/syncbin:$PATH" timeout -k 3 1 "$ROOT/bin/overherd-write" "$w/t.json" "$d" 9 1000; echo $?)
check "...stopped after the swap: the check finishes, the old version kept, nothing else left" "$(cat "$w/t.json"),$(left "$w"),$(keptwith "$w" t.json '{"k": 1}')" '{"k": 3},0,1'
# The name no longer leading where it did: swapped back.
printf '{"A": 1}\n' > "$w/real/a.json"; printf '{"B": 1}\n' > "$w/real/b.json"; ln -sfn real/a.json "$w/link.json"; d=$(sum "$w/link.json")
printf '#!/bin/sh\nn=$(( $(cat "%s/mvcount" 2>/dev/null || echo 0) + 1 )); echo $n > "%s/mvcount"\n[ $n = 1 ] && ln -sfn real/b.json "%s/link.json"\nexec /usr/bin/mv "$@"\n' "$dir" "$dir" "$w" > "$dir/noxbin/mv"; rm -f "$dir/mvcount"
check "...a link re-pointed during the save: both files left as they were" \
  "$(PATH="$dir/noxbin:$PATH" ws '{"A": 2}' "$w/link.json" "$d" 8 1000),$(cat "$w/real/a.json"),$(cat "$w/real/b.json"),$(readlink "$w/link.json")" '10,{"A": 1},{"B": 1},real/b.json'
printf '{"P": 1}\n' > "$w/t.json"; d=$(sum "$w/t.json"); printf '{"P": 1}\n' > "$w/real/p.json"
printf '#!/bin/sh\nn=$(( $(cat "%s/mvcount" 2>/dev/null || echo 0) + 1 )); echo $n > "%s/mvcount"\n[ $n = 1 ] && ln -sfn real/p.json "%s/t.json"\nexec /usr/bin/mv "$@"\n' "$dir" "$dir" "$w" > "$dir/noxbin/mv"; rm -f "$dir/mvcount"
check "...a file turned into a link during the save (a dotfile manager adopting it): the link stays" \
  "$(PATH="$dir/noxbin:$PATH" ws '{"P": 2}' "$w/t.json" "$d" 8 1000),$(readlink "$w/t.json"),$(cat "$w/real/p.json")" '10,real/p.json,{"P": 1}'
rm -f "$w/t.json"
# The folder holding the file a link (a dotfile manager linking the whole
# folder), re-pointed to a folder with an identical file: after the read,
# and during the save (after every check before the swap).
mkdir -p "$dir/dl/A" "$dir/dl/B"; printf '{"f": 1}\n' > "$dir/dl/A/s.json"; printf '{"f": 1}\n' > "$dir/dl/B/s.json"
ln -sfn A "$dir/dl/cfg"; d=$(sum "$dir/dl/cfg/s.json"); ln -sfn B "$dir/dl/cfg"
check "...its folder a link re-pointed after the read: neither file written" \
  "$(ws '{"f": 2}' "$dir/dl/cfg/s.json" "$d" 8 1000),$(cat "$dir/dl/A/s.json"),$(cat "$dir/dl/B/s.json")" '10,{"f": 1},{"f": 1}'
ln -sfn A "$dir/dl/cfg"
printf '#!/bin/sh\nn=$(( $(cat "%s/mvcount" 2>/dev/null || echo 0) + 1 )); echo $n > "%s/mvcount"\n[ $n = 1 ] && ln -sfn B "%s/cfg"\nexec /usr/bin/mv "$@"\n' "$dir" "$dir" "$dir/dl" > "$dir/noxbin/mv"; rm -f "$dir/mvcount"
check "...its folder re-pointed during the save: both files as they were, no temporary file left, this save's text kept where it was in place (A)" \
  "$(PATH="$dir/noxbin:$PATH" ws '{"f": 2}' "$dir/dl/cfg/s.json" "$d" 8 1000),$(cat "$dir/dl/A/s.json"),$(cat "$dir/dl/B/s.json"),$(ls -A "$dir/dl/A" "$dir/dl/B" | grep -c '^\.s\.json\.[A-Za-z0-9]\{6\}$'),$(keptwith "$dir/dl/A" s.json '{"f": 2}'),$(kept "$dir/dl/B" s.json)" '10,{"f": 1},{"f": 1},0,1,0'
rm -f "$dir/mvcount"; rm -rf "$dir/dl"
check "...and refused, it prints nothing (its exit code says it)" "$(printf x | "$ROOT/bin/overherd-write" "$w/zz.json" - 2 1000 | wc -c),$([ -e "$w/zz.json" ] && echo made)" "0,"
# The version a save replaced, kept: a program that had it open writes into
# it after the swap (an editor saving in place), and that write is kept.
rm -f "$w"/.t.json.kept-*; printf '{"e": 1}\n' > "$w/t.json"
exec 3<> "$w/t.json"
check "an editor has the file open; a save goes in" "$(ws '{"e": 2}' "$w/t.json" "$(sum "$w/t.json")" 8 1000),$(cat "$w/t.json")" '0,{"e": 2}'
printf '{"e": 9}\n' >&3
check "...the editor's write after the swap lands in the kept version, not lost" "$(cat "$w"/.t.json.kept-*)" '{"e": 9}'
check "...later saves keep every earlier version: none is ever deleted (the user removes them)" \
  "$(ws '{"e": 3}' "$w/t.json" "$(sum "$w/t.json")" 8 1000),$(ws '{"e": 4}' "$w/t.json" "$(sum "$w/t.json")" 8 1000),$(kept "$w" t.json),$(keptwith "$w" t.json '{"e": 9}'),$(keptwith "$w" t.json '{"e": 2}'),$(keptwith "$w" t.json '{"e": 3}')" '0,0,3,1,1,1'
printf '{"e": 10}\n' >&3; exec 3>&-
check "...and an editor writing after those later saves still lands in its kept version" "$(grep -l '"e": 10' "$w"/.t.json.kept-* | wc -l)" '1'
check "...each named for when it was kept (.t.json.kept-<date>-<time>-<random>), never a .late- file" "$(ls -A "$w" | grep -c -E '^\.t\.json\.kept-[0-9]{8}-[0-9]{6}-[A-Za-z0-9]{6}$'),$(ls "$w" | grep -c late)" '3,0'
rm -f "$w"/.t.json.kept-* "$w/t.json"
# Missing when read: bound to the folder it was missing from. A folder link
# re-pointed since (to a folder without it either): not made there.
mkdir -p "$dir/dm/A" "$dir/dm/B"; ln -sfn A "$dir/dm/cfg"
dm=$(OVERHERD_DIGEST=1 OVERHERD_FILES="$dir/dm/cfg/s.json" "$ROOT/bin/overherd-read" 1000 1000 | python3 -I -c 'import sys; p=sys.stdin.buffer.read().split(b"\0"); print(p[0].decode() + " " + p[1].decode())')
check "the reader: a missing file comes with the folder it was missing from" "$dm" "3 -@$(stat -L -c '%d:%i' "$dir/dm/A")"
ln -sfn B "$dir/dm/cfg"
check "...its folder link re-pointed since: not made in the other folder" "$(ws '{"m": 1}' "$dir/dm/cfg/s.json" "${dm#3 }" 8 1000),$(ls -A "$dir/dm/A" "$dir/dm/B" | grep -c json)" '10,0'
ln -sfn A "$dir/dm/cfg"
check "...the same folder: made" "$(ws '{"m": 1}' "$dir/dm/cfg/s.json" "${dm#3 }" 8 1000),$(cat "$dir/dm/A/s.json")" '0,{"m": 1}'
rm -rf "$dir/dm"

echo "write: $FAILS failed"
exit $FAILS
