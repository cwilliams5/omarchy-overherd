#!/bin/bash
# Spikes A3b + A5, live on the desktop WITH THE MAINTAINER WATCHING. Uses a
# throwaway Herdr server (scratch HOME, every HERDR_*/XDG_*_HOME unset) and
# its own client window (app id org.omarchy.overherd-test); the user's real
# Herdr is never touched. Steps, run one at a time:
#   live.sh prep           scratch server, workspaces alpha + bravo (bravo blocked)
#   live.sh launch         no client open: focus bravo, then launch a client window
#   live.sh jump <label>   focus that agent, find its client window via the process
#                          tree, focus the window (Hyprland switches workspace)
#   live.sh notify <label> a real Omarchy toast; clicking it runs `jump <label>`
#   live.sh cleanup        end the test client (its window closes), stop the server
set -u
STATE=${XDG_RUNTIME_DIR:-/tmp}/overherd-a3b.state
SELF=$(readlink -f "$0")
APP_ID=org.omarchy.overherd-test

load() { [ -f "$STATE" ] && . "$STATE"; ET=${D:-}/home; SOCK=$ET/.config/herdr/herdr.sock; }
cleanenv() { # prints env -u args for every variable that could reach the real Herdr
  local v; for v in $(compgen -e | grep -E '^(HERDR_.*|XDG_(CONFIG|STATE|DATA|CACHE)_HOME|TMUX|TMUX_PANE)$'); do printf -- '-u %s ' "$v"; done
}
H() { env $(cleanenv) HOME="$ET" herdr "$@"; }
log() { echo "$(date +%T) $*" | tee -a "$D/live.log"; }

pane_of() { H pane list | python3 -I -c '
import json,sys
want=sys.argv[1]
ps=json.load(sys.stdin)["result"]["panes"]
ws={w["workspace_id"]:w["label"] for w in json.loads(sys.argv[2])["result"]["workspaces"]}
print(next(p["pane_id"] for p in ps if ws.get(p["workspace_id"])==want))' "$1" "$(H workspace list)"; }

client_window() { # address of the window whose process tree holds OUR herdr client
  python3 -I - "$ET" <<'PY'
import json, os, subprocess, sys
et = sys.argv[1].encode()
clients = json.loads(subprocess.run(["hyprctl", "clients", "-j"], capture_output=True, text=True).stdout)
bypid = {}
for c in clients: bypid.setdefault(c["pid"], []).append(c)
def comm(p):
    try: return open(f"/proc/{p}/comm").read().strip()
    except OSError: return ""
def ppid(p):
    try: return int(open(f"/proc/{p}/stat").read().rsplit(")", 1)[1].split()[1])
    except OSError: return 0
for p in os.listdir("/proc"):
    if not p.isdigit() or comm(p) != "herdr": continue
    try:
        cmd = open(f"/proc/{p}/cmdline", "rb").read().split(b"\0")
        env = open(f"/proc/{p}/environ", "rb").read().split(b"\0")
    except OSError: continue
    if b"server" in cmd or (b"HOME=" + et) not in env: continue
    q = int(p)
    while q > 1 and q not in bypid: q = ppid(q)
    wins = bypid.get(q, [])
    pick = [w for w in wins if w["title"].startswith("Herdr")] or wins
    if pick:
        w = pick[0]
        print(w["address"], w["workspace"]["name"], w["class"], w["title"], sep="\t")
        sys.exit(0)
sys.exit(1)
PY
}

focus_window() { # the way Omarchy's own launch-or-focus does it
  hyprctl dispatch "hl.dsp.focus({ window = \"address:$1\" })" >/dev/null 2>&1 || hyprctl dispatch focuswindow "address:$1" >/dev/null
}

case "${1:-}" in
prep)
  D=$(mktemp -d -t overherd-a3b.XXXXXX); echo "D=$D" > "$STATE"; load
  mkdir -p "$ET"
  env $(cleanenv) HOME="$ET" setsid herdr server >> "$D/server.log" 2>&1 < /dev/null &
  for ((i = 0; i < 100; i++)); do [ -S "$SOCK" ] && break; sleep 0.1; done
  printf 'onboarding = false\n[ui.toast]\ndelivery = "off"\n' > "$ET/.config/herdr/config.toml"
  H server reload-config >/dev/null 2>&1
  H workspace create --cwd "$ET" --label alpha >/dev/null
  H workspace create --cwd "$ET" --label bravo >/dev/null
  H pane report-agent --source overherd-test --agent claude --state idle "$(pane_of alpha)" >/dev/null
  H pane report-agent --source overherd-test --agent claude --state blocked "$(pane_of bravo)" >/dev/null
  log "prep: scratch server at $SOCK; alpha idle, bravo blocked"
  ;;
launch)
  load
  if win=$(client_window); then log "a test client window already exists: $win"; exit 0; fi
  H agent focus "$(pane_of bravo)" >/dev/null && log "focused bravo with no client attached"
  # omarchy-launch-tui stays attached until the terminal exits: detach it.
  setsid -f omarchy-launch-tui --app-id=$APP_ID env $(cleanenv) HOME="$ET" herdr > /dev/null 2>&1 < /dev/null
  for ((i = 0; i < 50; i++)); do win=$(client_window) && break; sleep 0.2; done
  log "launched: ${win:-NO WINDOW FOUND}"
  log "active window now: $(hyprctl activewindow -j | python3 -I -c 'import json,sys; w=json.load(sys.stdin); print(w.get("class"), "|", w.get("title"), "| ws", w.get("workspace",{}).get("name"))')"
  ;;
jump)
  load; label=${2:?label}
  H agent focus "$(pane_of "$label")" >/dev/null && log "agent focus $label"
  if win=$(client_window); then
    addr=${win%%$'\t'*}
    focus_window "$addr" && log "focused window $win"
  else
    log "no client window: would launch one here"
  fi
  touch "$D/jumped-$label"
  log "active window now: $(hyprctl activewindow -j | python3 -I -c 'import json,sys; w=json.load(sys.stdin); print(w.get("class"), "|", w.get("title"), "| ws", w.get("workspace",{}).get("name"))')"
  ;;
notify)
  load; label=${2:?label}
  rm -f "$D/jumped-$label"
  omarchy-notification-send --app-name Overherd -u normal "Overherd test" "$label needs you: Allow touch hello.txt?" --exec "$SELF" jump "$label"
  log "toast sent; waiting up to 90 s for the click"
  for ((i = 0; i < 450; i++)); do [ -f "$D/jumped-$label" ] && { log "the click ran the jump"; exit 0; }; sleep 0.2; done
  log "no click within 90 s"
  ;;
status)
  load
  if win=$(client_window); then log "test client window: $win"; else log "no test client window"; fi
  log "focused in the scratch Herdr: $(H api snapshot | python3 -I -c 'import json,sys; s=json.load(sys.stdin)["result"]["snapshot"]; ws={w["workspace_id"]:w["label"] for w in s["workspaces"]}; print(ws.get(s["focused_workspace_id"]), "| agents:", ", ".join(ws.get(a["workspace_id"])+"="+a["agent_status"] for a in s["agents"]))')"
  log "active window now: $(hyprctl activewindow -j | python3 -I -c 'import json,sys; w=json.load(sys.stdin); print(w.get("class"), "|", w.get("title"), "| ws", w.get("workspace",{}).get("name"))')"
  ;;
cleanup)
  load
  case "$D" in */overherd-a3b.*) ;; *) echo "no test state; nothing to clean"; exit 1 ;; esac
  for p in $(pgrep -x herdr); do
    if tr '\0' '\n' < /proc/$p/environ 2>/dev/null | grep -qx "HOME=$ET"; then kill "$p" 2>/dev/null && echo "ended test herdr pid $p"; fi
  done
  sleep 1
  ls -la "$D" >/dev/null 2>&1 && cp "$D/live.log" "${XDG_RUNTIME_DIR:-/tmp}/overherd-a3b-live.log" 2>/dev/null
  rm -rf "$D" "$STATE"; echo "removed $D"
  ;;
*) sed -n 2,12p "$SELF" ;;
esac
