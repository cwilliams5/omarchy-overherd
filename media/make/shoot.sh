#!/bin/bash
# The README's screenshots, in the hidden rig (rig.sh): full frames into
# $RAW, cropped by compose.sh. Nothing touches the real desktop.
#   shoot.sh [stills|gif] [theme]
set -euo pipefail
M=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
R=$M/rig.sh
RAW=${RAW:-$M/raw}
mkdir -p "$RAW"
ctl() { "$R" run omarchy-shell io.github.cwilliams5.overherd.control "$@"; }
panel() { "$R" run omarchy-shell io.github.cwilliams5.overherd "$@" >/dev/null 2>&1; }
dismiss() { "$R" run omarchy-shell notifications dismissAll >/dev/null 2>&1 || true; }
trap '"$R" stop >/dev/null 2>&1' EXIT

mode=${1:-stills}
"$R" start "${2:-tokyo-night}"
"$R" scene
if [[ $mode == gif ]]; then
  # The jump, as four frames: working elsewhere; an agent asks; the panel;
  # Enter, and Herdr opens on that agent.
  G=$RAW/gif; rm -rf "$G"; mkdir -p "$G"
  windows() { "$R" run hyprctl clients -j | jq length; }
  n=$(windows)
  "$R" run hyprctl dispatch "hl.dsp.exec_cmd(\"$("$R" run sh -c 'echo $HOME')/apps/editor\")" >/dev/null
  for _ in $(seq 100); do (( $(windows) > n )) && break; sleep 0.1; done
  sleep 3; dismiss; sleep 1
  "$R" shot "$G/1.png"
  "$R" block web-app-auth "npm test -- auth"
  sleep 2.5
  "$R" shot "$G/2.png"
  dismiss; sleep 1
  panel open; sleep 2.5
  "$R" shot "$G/3.png"
  n=$(windows)
  "$R" run wtype -k Return
  for _ in $(seq 100); do (( $(windows) > n )) && break; sleep 0.1; done
  sleep 3
  "$R" shot "$G/4.png"
  "$R" run hyprctl clients -j | jq -c '.[] | {class, title, at, size}' > "$G/clients.json"
  ls -l "$G"
  exit 0
fi
# Lived-in waits: the Codex finished as the scene came up; the Claude asks
# two minutes later; the shot a minute after that.
sleep 120
"$R" block web-app-auth "npm test -- auth"
sleep 60
ctl state > "$RAW/state.json"

# 1. hero: the panel, with the keyboard cursor on the first row.
dismiss; sleep 1
panel open; sleep 3
"$R" shot "$RAW/hero.png"
panel close; sleep 1

# 2. a toast: another agent asks.
dismiss; sleep 1
"$R" block api-db "npm run migrate -- --dry-run"
sleep 2.5
"$R" shot "$RAW/toast.png"
sleep 1; "$R" shot "$RAW/toast2.png"

# 3. settings: the panel's gear view (g).
dismiss; sleep 1
panel open; sleep 2
"$R" run wtype g; sleep 1.5
"$R" shot "$RAW/settings.png"
panel close
ls -l "$RAW"
