#!/bin/bash
# Static checks for shapes the marketplace's reviewer blocks, which no
# behaviour test can see (release review round 2). Reads the source only.
set -u
ROOT=$(cd "$(dirname "$0")/.." && pwd)
cd "$ROOT"
FAILS=0
pass() { echo "PASS $1"; }
fail() { echo "FAIL $1"; FAILS=$((FAILS + 1)); }
# A deadline inside a pipeline covers the producer, not the reader (#16241):
# `timeout` goes outside the `bash -c`.
HITS=$(grep -n -E -e '"-c", "[^"]*timeout ' src/*.qml | head -3)
[ -z "$HITS" ] && pass "no deadline inside a pipeline" || fail "a deadline inside a pipeline: $HITS"
# Every helper a Process runs is under `timeout -k` (or through BoundedRead,
# TailRead or helperCommand, which add it).
HITS=$(grep -n -E 'command: \["' src/*.qml | grep -v -E 'command: \["timeout", "-k"' | head -3)
[ -z "$HITS" ] && pass "every Process command starts with timeout -k" || fail "a Process command without timeout -k: $HITS"
HITS=$(grep -n -E '\.command = \[' src/*.qml | grep -v -E '\.command = \["timeout", "-k"|\.command = helperCommand\(' | head -3)
[ -z "$HITS" ] && pass "...and every command set at run time" || fail "a command without timeout -k: $HITS"
# Nothing run detached (no deadline, no limit: #17219), and no text through
# omarchy-notification-send (it puts it in argv: #16792).
HITS=$(grep -n -E 'execDetached|Util\.execArgv|omarchy-notification-send"' src/*.qml | grep -v -E '^[^:]+:[0-9]+:\s*//' | head -3)
[ -z "$HITS" ] && pass "nothing run detached; no omarchy-notification-send" || fail "detached or argv-text runs: $HITS"
# A FileView never loads a file (#16912, #15104): every one watches only
# (preload: false), apart from /proc/<pid>/stat (a kernel-made line).
BAD=$(awk 'FNR == 1 { file = FILENAME } /FileView \{/ { open = 1; start = FNR; text = ""; depth = 0 }
  open { text = text $0 "\n"; n = gsub(/\{/, "{"); m = gsub(/\}/, "}"); depth += n - m
         if (depth <= 0 && FNR > start || (depth <= 0 && n > 0 && m > 0)) {
           if (text !~ /preload: false/ && text !~ /\/proc\//) print file ":" start
           open = 0 } }' src/*.qml | head -3)
[ -z "$BAD" ] && pass "every FileView only watches (or reads /proc/<pid>/stat)" || fail "a FileView that loads a file: $BAD"
# A program that can't start sends no exit (src/Run.qml): every process a
# caller waits on is a Run that says what to do then.
BAD=$(awk 'FNR == 1 { file = FILENAME } /(^|[^A-Za-z])Run \{/ { open = 1; start = FNR; text = ""; depth = 0 }
  open { text = text $0 "\n"; n = gsub(/\{/, "{"); m = gsub(/\}/, "}"); depth += n - m
         if (depth <= 0 && FNR > start || (depth <= 0 && n > 0 && m > 0)) {
           if (text !~ /onNeverStarted/) print file ":" start
           open = 0 } }' src/*.qml | head -3)
[ -z "$BAD" ] && pass "every Run says what a run that never started does" || fail "a Run without onNeverStarted: $BAD"
HITS=$(grep -n -E '^\s*(property Process [a-z]+: )?Process \{' src/BoundedRead.qml src/TailRead.qml src/HerdrSession.qml src/Windows.qml | head -3)
[ -z "$HITS" ] && pass "...and the readers, the snapshot and the window lookup are Runs" || fail "a waited-on Process that isn't a Run: $HITS"
# From the settings writer's swap on, nothing is deleted (#18670): every
# version the name no longer holds is kept beside it, for the user to remove.
# The only deletions allowed: the temporary file before any swap (the stop
# trap, and a swap that failed, which swapped nothing).
HITS=$(awk '/(^|[^a-z])(rm|unlink|shred)[ (]/ {
    ok = ($0 ~ /^trap .rm -f -- "\$tmp". EXIT$/) || (prev ~ /^if ! mv --exchange -T -- "\$tmp" "\$target"/ && $0 ~ /^  rm -f -- "\$tmp"$/)
    if (!ok) print FILENAME ":" FNR ": " $0 }
  { prev = $0 }' bin/overherd-write | head -3)
[ -z "$HITS" ] && pass "nothing deleted after the writer's swap (only its own temporary file before one)" || fail "a deletion in the writer: $HITS"
# The helpers never read a file whole, /proc's included (#18541, #18515):
# every read has a size.
HITS=$(grep -n -E '\.read\(\)|\.readlines\(\)|read_text\(|read_bytes\(' bin/overherd-jump bin/overherd-read | head -3)
[ -z "$HITS" ] && pass "the helpers read files only up to a size" || fail "a whole-file read in a helper: $HITS"
echo "static: $FAILS failed"
exit $FAILS
