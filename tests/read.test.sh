#!/bin/bash
# bin/overherd-read: the bounded file read every file of Overherd's goes
# through (release review X1; 1.0.2: names in the environment, NULs
# counted, a bounded folder lookup). On a scratch folder; nothing else
# touched.
set -u
ROOT=$(cd "$(dirname "$0")/.." && pwd)
D=$(mktemp -d -t ovh-read.XXXXXX)
FAILS=0
cleanup() { if [ "$FAILS" = 0 ]; then rm -rf "$D"; else echo "kept: $D"; fi; }
trap cleanup EXIT
cd "$D"
echo '{"a":1}' > ok.json
printf '{"ü":"é"}\n\n' > utf.json
head -c 5000 /dev/zero | tr '\0' x > big.json
mkfifo fifo.json; ln -s /dev/zero dev.json; mkdir dir.json; ln -s ok.json link.json; : > empty.json
ln -s nowhere.json dangling.json
for i in 1 2 3 4; do head -c 400 /dev/zero | tr '\0' y > part$i.json; done
# run <cap> <total> <files...> -> RESULT: a JSON list of [code, text]; RC.
# The names go in the environment, as absolute paths (never the arguments).
run() {
  local cap=$1 total=$2; shift 2
  local list="" f
  for f in "$@"; do list+="${list:+$'\n'}$D/$f"; done
  RESULT=$(OVERHERD_DIGEST=1 OVERHERD_FILES="$list" timeout -k 1 3 "$ROOT/bin/overherd-read" "$cap" "$total" | python3 -I -c 'import json,sys; p=sys.stdin.buffer.read().split(b"\0"); print(json.dumps([[p[i].decode(), p[i+2].decode("utf-8","replace"), p[i+1].decode()] for i in range(0, len(p) - 1, 3)]))')
  RC=${PIPESTATUS[0]}
}
check() { if python3 -I -c "import json,sys; r=[x[:2] for x in json.loads(sys.argv[1])]; d=[x[2] for x in json.loads(sys.argv[1])]; sys.exit(0 if ($2) else 1)" "$RESULT"; then echo "PASS $1"; else echo "FAIL $1 (rc $RC: $RESULT)"; FAILS=$((FAILS + 1)); fi; }
pass() { echo "PASS $1"; }
fail() { echo "FAIL $1"; FAILS=$((FAILS + 1)); }

run 1000 100000 ok.json missing.json fifo.json dev.json dir.json big.json link.json empty.json utf.json dangling.json
check "a small regular file: read whole" "r[0]==['0','{\"a\":1}\n']"
check "missing: 3" "r[1]==['3','']"
check "a FIFO: 4, never opened (answered at once)" "r[2]==['4','']"
check "a link to a device: 4" "r[3]==['4','']"
check "a folder: 4" "r[4]==['4','']"
check "over the cap: 5, nothing of it printed" "r[5]==['5','']"
check "a link to a regular file (a dotfile manager's): read" "r[6]==['0','{\"a\":1}\n']"
check "an empty file: read, empty" "r[7]==['0','']"
check "UTF-8 and trailing newlines kept" "r[8]==['0','{\"ü\":\"é\"}\n\n']"
check "a link that leads nowhere: 4, not 'missing' (a save would replace the link)" "r[9]==['4','']"
[ "$RC" = 0 ] && pass "...exit 0 when every file was answered" || fail "exit $RC"
OVERHERD_FILES="$D/ok.json" "$ROOT/bin/overherd-read" 1000 1000 | python3 -I -c 'import sys; sys.exit(0 if sys.stdin.buffer.read().split(b"\0")[1] == b"" else 1)' && pass "no digest unless asked for (OVERHERD_DIGEST=1: the settings save's)" || fail "a digest nobody asked for"
check "each read carries the SHA-256 of what it printed; a missing file the folder it was missing from; nothing for the rest" \
  "d[0]=='$(printf '{"a":1}\n' | sha256sum | cut -c1-64)@$(stat -L -c '%d:%i' "$D/ok.json")' and d[1]=='-@$(stat -L -c '%d:%i' "$D")' and d[2]=='' and d[5]==''"
check "...with the identity of the file actually read (a link's target, not the link)" "d[6]=='$(printf '{"a":1}\n' | sha256sum | cut -c1-64)@$(stat -L -c '%d:%i' "$D/ok.json")'"
run 9 100000 utf.json
check "the cap counts bytes, not characters (13 bytes, 9 characters)" "r==[['5','']]"
run 1000 1000 part1.json part2.json part3.json part4.json
check "a batch past its total: the rest not read (7)" "[x[0] for x in r]==['0','0','7','7']"
# Never opened at all, not even non-blocking: a writer waiting on a FIFO is
# released the moment anything opens it for reading.
mkfifo waiting.json; (exec 3> waiting.json; echo opened > released.txt) & WP=$!
run 1000 100000 waiting.json; sleep 0.3
[ ! -e released.txt ] && pass "a FIFO isn't opened at all (a writer waiting on it is still waiting)" || fail "the FIFO was opened"
kill "$WP" 2>/dev/null; wait "$WP" 2>/dev/null; rm -f waiting.json released.txt
S=$(date +%s%N); run 1000 100000 fifo.json fifo.json fifo.json; E=$(( ($(date +%s%N) - S) / 1000000 ))
[ "$E" -lt 900 ] && pass "FIFOs don't hold a batch up (${E} ms)" || fail "FIFOs took ${E} ms"

# NUL bytes (bash dropped them from a $(...) substitution, so they once went
# uncounted: a file over the cap came back as "the whole file", 2026-12-15).
printf 'ab\0\0\0\0cd' > nul.bin
python3 -I -c 'import sys; open(sys.argv[1],"wb").write(b"{\"a\": 1}" + b"\0" * 70000)' padded.json
for i in 1 2; do head -c 400 /dev/zero > zeros$i.bin; done
run 5 100 nul.bin
check "a file with NULs over the cap: 5 (every byte counted)" "r==[['5','']]"
run 100 1000 nul.bin
check "...under it: every byte back, NULs as \\x01 (no JSON parser takes it for the file)" "r==[['0','ab\\x01\\x01\\x01\\x01cd']]"
check "...its digest is of what it printed (\\x01 for each NUL)" "d[0].split('@')[0]=='$(printf 'ab\001\001\001\001cd' | sha256sum | cut -c1-64)'"
run 65536 4194304 padded.json
check "a 70 KB JSON file padded with NULs, cap 64 KB: 5, not a valid {\"a\": 1}" "r==[['5','']]"
run 1000 500 zeros1.bin zeros2.bin
check "NUL bytes count toward the batch total" "[x[0] for x in r]==['0','7']"
OVERHERD_FILES="$D/nul.bin" "$ROOT/bin/overherd-read" 100 1000 2> nul.err >/dev/null
[ ! -s nul.err ] && pass "no byte silently dropped (nothing said on stderr)" || fail "stderr: $(head -c 200 nul.err)"
cp ok.json locked.json; chmod 000 locked.json
run 1000 100000 locked.json
check "a file that can't be read: 6" "r==[['6','']]"
chmod 600 locked.json

# Names never in the arguments (#18045: a transcript's path names the
# agent's working folder, and arguments are readable by every account).
timeout 3 "$ROOT/bin/overherd-read" 10 100 "$D/ok.json" >/dev/null 2>&1; [ $? = 2 ] && pass "a file name in the arguments is refused (names come in the environment)" || fail "a name in argv was taken"
timeout 3 "$ROOT/bin/overherd-read" x 10 >/dev/null 2>&1; [ $? = 2 ] && pass "a bad cap is refused" || fail "a bad cap"
L=$(for i in $(seq 257); do echo "$D/ok.json"; done)
OVERHERD_FILES="$L" timeout 3 "$ROOT/bin/overherd-read" 10 10 >/dev/null 2>&1; [ $? = 2 ] && pass "more than 256 files is refused" || fail "257 files"
run 1000 1000 ok.json
OVERHERD_FILES="ok.json" timeout 3 "$ROOT/bin/overherd-read" 1000 1000 | head -c 2 | grep -q '^3' && pass "a relative name: missing (3), never read from wherever it runs" || fail "a relative name was read"

# --tail: the end of one file, named in OVERHERD_FILE.
printf '0123456789' > ten.txt
tl() { OVERHERD_FILE="$1" timeout -k 1 3 "$ROOT/bin/overherd-read" --tail "$2"; echo "|$?"; }
[ "$(tl "$D/ten.txt" 4)" = "6789|0" ] && pass "--tail: the last bytes" || fail "--tail: $(tl "$D/ten.txt" 4)"
[ "$(tl "$D/ten.txt" 99)" = "0123456789|0" ] && pass "--tail: a short file whole" || fail "--tail short: $(tl "$D/ten.txt" 99)"
[ "$(tl "$D/missing.txt" 4)" = "|3" ] && pass "--tail: missing, 3, nothing printed" || fail "--tail missing: $(tl "$D/missing.txt" 4)"
S=$(date +%s%N); T=$(tl "$D/fifo.json" 4); E=$(( ($(date +%s%N) - S) / 1000000 ))
[ "$T" = "|4" ] && [ "$E" -lt 900 ] && pass "--tail: a FIFO, 4 at once, never opened (${E} ms)" || fail "--tail FIFO: $T in ${E} ms"
[ "$(tl "$D/nul.bin" 3 | od -An -c | tr -s ' ')" = "$(printf '\001cd|0\n' | od -An -c | tr -s ' ')" ] && pass "--tail: NULs as \\001" || fail "--tail NUL"
timeout 3 "$ROOT/bin/overherd-read" --tail 4 "$D/ten.txt" >/dev/null 2>&1; [ $? = 2 ] && pass "--tail: a name in the arguments is refused" || fail "--tail took a name in argv"

# --find: the first matching name, looking at no more than <limit> entries
# (#18178, #18233: the limit applies while the folder is read, not after).
mkdir days; for i in $(seq 1 40); do : > "days/rollout-2026-12-15T10-00-$i-other$i.jsonl"; done
: > days/rollout-2026-12-15T11-00-00-THREAD.jsonl; ln -s ../ok.json days/rollout-x-LINKED.jsonl
fd() { OVERHERD_DIR="$1" OVERHERD_PREFIX="$2" OVERHERD_SUFFIX="$3" timeout -k 1 3 "$ROOT/bin/overherd-read" --find "$4"; echo "|$?"; }
[ "$(fd "$D/days" rollout- -THREAD.jsonl 1000)" = "rollout-2026-12-15T11-00-00-THREAD.jsonl|0" ] && pass "--find: the one name that matches" || fail "--find: $(fd "$D/days" rollout- -THREAD.jsonl 1000)"
[ "$(fd "$D/days" rollout- -NONE.jsonl 1000)" = "|3" ] && pass "--find: none, 3" || fail "--find none"
[ "$(fd "$D/days" rollout- -NONE.jsonl 10)" = "|5" ] && pass "--find: more entries than the limit, 5 (stops reading the folder)" || fail "--find limit: $(fd "$D/days" rollout- -NONE.jsonl 10)"
[ "$(fd "$D/days" rollout- -LINKED.jsonl 1000)" = "|3" ] && pass "--find: a link named like it isn't taken" || fail "--find link"
[ "$(fd "$D/nofolder" rollout- -THREAD.jsonl 1000)" = "|3" ] && pass "--find: no folder, 3" || fail "--find no folder"

echo "read: $FAILS failed"
exit $FAILS
