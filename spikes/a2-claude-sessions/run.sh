#!/bin/bash
# Spike A2: what Claude Code writes to ~/.claude/sessions/<pid>.json, live,
# through a permission prompt, a question and idle. Runs ONE throwaway Claude
# session (Haiku) in a scratch folder inside a private tmux server (never
# Herdr), with the user's settings skipped (no hooks, no status line, no MCP),
# and watches the sessions folder read-only. Pass --persist to keep session
# persistence on (if the session file doesn't appear without it).
set -u
PERSIST_FLAG="--no-session-persistence"
[ "${1:-}" = "--persist" ] && PERSIST_FLAG=""
D=$(mktemp -d -t overherd-a2.XXXXXX)
echo "scratch: $D"
W=$D/work; mkdir -p "$W"
SESS="${CLAUDE_CONFIG_DIR:-$HOME/.claude}/sessions"
T="tmux -L overherd-a2 -f /dev/null"
UUID=$(cat /proc/sys/kernel/random/uuid)
LOG=$D/states.log

inotifywait -m -q "$SESS" -e close_write,moved_to,create,delete --format '%T %e %f' --timefmt %T > "$D/inotify.log" 2>&1 &
IPID=$!
cleanup() {
  $T kill-server 2>/dev/null
  kill "$IPID" 2>/dev/null
  wait 2>/dev/null
}
trap cleanup EXIT

$T new-session -d -s a2 -x 150 -y 45 -c "$W" \
  "claude --model haiku --setting-sources project --strict-mcp-config --permission-mode manual --session-id $UUID $PERSIST_FLAG"
CPID=$($T list-panes -t a2 -F '#{pane_pid}')
echo "claude pid: $CPID  session: $UUID"
F="$SESS/$CPID.json"

screen() { $T capture-pane -p -t a2 2>/dev/null; }
state() { # state <label>
  local s
  if [ -f "$F" ]; then
    s=$(python3 -I -c 'import json,sys; d=json.load(open(sys.argv[1])); print("status=%s waitingFor=%r kind=%s name=%r statusUpdatedAt=%s" % (d.get("status"), d.get("waitingFor"), d.get("kind"), d.get("name"), d.get("statusUpdatedAt")))' "$F" 2>&1)
  else
    s="(no session file)"
  fi
  echo "$(date +%T) [$1] $s" | tee -a "$LOG"
}
waitscreen() { # waitscreen <seconds> <regex>
  local i
  for ((i = 0; i < $1 * 5; i++)); do screen | grep -qiE -- "$2" && return 0; sleep 0.2; done
  echo "!! timed out waiting for /$2/"; screen | tail -15; return 1
}

waitscreen 30 'trust|❯|>' ; sleep 1
state "after start"
if screen | grep -qi 'trust'; then
  state "trust dialog showing"
  # The dialog's default is "No, exit": move to "Yes, I trust this folder".
  $T send-keys -t a2 Down; sleep 0.3; $T send-keys -t a2 Enter; sleep 2
fi
waitscreen 20 '❯|for shortcuts|\? for' ; sleep 1
state "ready"

$T send-keys -t a2 -l 'Write the numbers 1 to 60 as words, one per line. No tools.'; sleep 0.5; $T send-keys -t a2 Enter
sleep 1.5; state "mid-turn (busy?)"
waitscreen 60 'sixty' ; sleep 2
state "after the long answer"
$T send-keys -t a2 -l 'Run this exact shell command and nothing else: touch hello.txt'; sleep 0.5; $T send-keys -t a2 Enter
waitscreen 60 'Do you want|proceed|Allow|permission' ; sleep 1
state "permission prompt showing"
screen | grep -iE 'Do you want|touch|Yes|No' | head -6
$T send-keys -t a2 Escape; sleep 3
state "after denying"
waitscreen 30 '❯' ; sleep 2
state "idle after denial"

$T send-keys -t a2 -l 'Use the AskUserQuestion tool to ask me one question: do I prefer red or blue? Do nothing else.'; sleep 0.5; $T send-keys -t a2 Enter
waitscreen 60 'red|blue' ; sleep 2
state "question showing"
screen | grep -iE 'red|blue|prefer' | head -6
$T send-keys -t a2 Enter; sleep 4
state "after answering"
waitscreen 40 '❯' ; sleep 3
state "idle after answer"

$T send-keys -t a2 -l '/exit'; sleep 0.5; $T send-keys -t a2 Enter; sleep 3
state "after /exit"

echo "--- inotify on the sessions folder (this session's file only):"
grep -E "$CPID\.json" "$D/inotify.log"
echo "--- transcript for this session (delete it by exact path):"
find "${CLAUDE_CONFIG_DIR:-$HOME/.claude}/projects" -name "$UUID*.jsonl" 2>/dev/null
