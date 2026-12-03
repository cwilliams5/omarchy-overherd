#!/bin/bash
# Waits (up to 3 min) for the user to leave workspace Game, then: A) raises the
# scratch test window on bravo, B) focuses the user's real Herdr on this
# session's pane and raises that window. Logs before/after states.
cd "$(dirname "$0")"
ws() { hyprctl activeworkspace -j | python3 -I -c 'import json,sys; print(json.load(sys.stdin)["name"])'; }
aw() { hyprctl activewindow -j | python3 -I -c 'import json,sys; w=json.load(sys.stdin); print(w.get("class"), "|", w.get("title"), "| ws", w.get("workspace",{}).get("name"))'; }
realpane() { herdr api snapshot | python3 -I -c 'import json,sys; s=json.load(sys.stdin)["result"]["snapshot"]; print(s["focused_pane_id"])'; }
end=$((SECONDS + 180))
while [ $SECONDS -lt $end ]; do [ "$(ws)" != "Game" ] && break; sleep 0.3; done
[ "$(ws)" = "Game" ] && { echo "$(date +%T) you never left Game; nothing done"; exit 0; }
sleep 3
echo "$(date +%T) TRIGGER: workspace $(ws); window: $(aw); real Herdr focused pane: $(realpane) (this session: $HERDR_PANE_ID)"
echo "--- A: raise the scratch test window on bravo"
./live.sh jump bravo
echo "$(date +%T) after A: workspace $(ws); window: $(aw)"
sleep 4
echo "--- B: real Herdr back to this session"
herdr agent focus "$HERDR_PANE_ID" >/dev/null 2>&1 && echo "$(date +%T) real agent focus ok"
ADDR=$(python3 -I -c '
import json, os, subprocess
home=os.environ["HOME"].encode()
clients=json.loads(subprocess.run(["hyprctl","clients","-j"],capture_output=True,text=True).stdout)
bypid={}
for c in clients: bypid.setdefault(c["pid"],[]).append(c)
def comm(p):
    try: return open(f"/proc/{p}/comm").read().strip()
    except OSError: return ""
def ppid(p):
    try: return int(open(f"/proc/{p}/stat").read().rsplit(")",1)[1].split()[1])
    except OSError: return 0
for p in os.listdir("/proc"):
    if not p.isdigit() or comm(p)!="herdr": continue
    try:
        cmd=open(f"/proc/{p}/cmdline","rb").read().split(b"\0"); env=open(f"/proc/{p}/environ","rb").read().split(b"\0")
    except OSError: continue
    if b"server" in cmd or (b"HOME="+home) not in env: continue
    q=int(p)
    while q>1 and q not in bypid: q=ppid(q)
    for w in bypid.get(q,[]): print(w["address"]); raise SystemExit
')
hyprctl dispatch "hl.dsp.focus({ window = \"address:$ADDR\" })" >/dev/null 2>&1 || hyprctl dispatch focuswindow "address:$ADDR" >/dev/null
sleep 0.5
echo "$(date +%T) after B: workspace $(ws); window: $(aw); real Herdr focused pane: $(realpane)"
