#!/bin/bash
# bin/overherd-read: the bounded file read every file of Overherd's goes
# through (release review X1). On a scratch folder; nothing else touched.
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
for i in 1 2 3 4; do head -c 400 /dev/zero | tr '\0' y > part$i.json; done
# run <cap> <total> <files...> -> RESULT: a JSON list of [code, text]; RC
run() { RESULT=$(timeout -k 1 3 "$ROOT/bin/overherd-read" "$@" | python3 -I -c 'import json,sys; p=sys.stdin.buffer.read().split(b"\0"); print(json.dumps([[p[i].decode(), p[i+1].decode("utf-8","replace")] for i in range(0, len(p) - 1, 2)]))'); RC=${PIPESTATUS[0]}; }
check() { if python3 -I -c "import json,sys; r=json.loads(sys.argv[1]); sys.exit(0 if ($2) else 1)" "$RESULT"; then echo "PASS $1"; else echo "FAIL $1 (rc $RC: $RESULT)"; FAILS=$((FAILS + 1)); fi; }

run 1000 100000 ok.json missing.json fifo.json dev.json dir.json big.json link.json empty.json utf.json
check "a small regular file: read whole" "r[0]==['0','{\"a\":1}\n']"
check "missing: 3" "r[1]==['3','']"
check "a FIFO: 4, never opened (answered at once)" "r[2]==['4','']"
check "a link to a device: 4" "r[3]==['4','']"
check "a folder: 4" "r[4]==['4','']"
check "over the cap: 5, nothing of it printed" "r[5]==['5','']"
check "a link to a regular file (a dotfile manager's): read" "r[6]==['0','{\"a\":1}\n']"
check "an empty file: read, empty" "r[7]==['0','']"
check "UTF-8 and trailing newlines kept" "r[8]==['0','{\"ü\":\"é\"}\n\n']"
[ "$RC" = 0 ] && echo "PASS ...exit 0 when every file was answered" || { echo "FAIL exit $RC"; FAILS=$((FAILS + 1)); }
run 9 100000 utf.json
check "the cap counts bytes, not characters (13 bytes, 9 characters)" "r==[['5','']]"
run 1000 1000 part1.json part2.json part3.json part4.json
check "a batch past its total: the rest not read (7)" "[x[0] for x in r]==['0','0','7','7']"
S=$(date +%s%N); run 1000 100000 fifo.json fifo.json fifo.json; E=$(( ($(date +%s%N) - S) / 1000000 ))
[ "$E" -lt 900 ] && echo "PASS FIFOs don't hold a batch up (${E} ms)" || { echo "FAIL FIFOs took ${E} ms"; FAILS=$((FAILS + 1)); }
timeout 3 "$ROOT/bin/overherd-read" x 10 ok.json >/dev/null 2>&1; [ $? = 2 ] && echo "PASS a bad cap is refused" || { echo "FAIL a bad cap"; FAILS=$((FAILS + 1)); }
set -- $(for i in $(seq 257); do echo ok.json; done)
timeout 3 "$ROOT/bin/overherd-read" 10 10 "$@" >/dev/null 2>&1; [ $? = 2 ] && echo "PASS more than 256 files is refused" || { echo "FAIL 257 files"; FAILS=$((FAILS + 1)); }
echo "read: $FAILS failed"
exit $FAILS
