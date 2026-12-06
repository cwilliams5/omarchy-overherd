#!/usr/bin/python3 -I
"""The live cost: sample the running Omarchy shell's children (read-only /proc) and
attribute each new one by command line. Usage: tests/live-sample.py <shell pid> <seconds> (read-only)"""
import collections, os, sys, time
pid, secs = int(sys.argv[1]), float(sys.argv[2])
def cmd(p):
    try:
        with open(f"/proc/{p}/cmdline", "rb") as f: return f.read().replace(b"\0", b" ").decode("utf-8", "replace").strip()
    except OSError: return ""
def kids(p):
    out = []
    try:
        for t in os.listdir(f"/proc/{p}/task"):
            try:
                with open(f"/proc/{p}/task/{t}/children") as f: out += f.read().split()
            except OSError: pass
    except OSError: pass
    return out
def cpu(p):
    with open(f"/proc/{p}/stat") as f: v = f.read().rsplit(")", 1)[1].split()
    return int(v[11]) + int(v[12]), int(v[13]) + int(v[14])   # own, reaped children
def overherd(c):
    keys = ("herdr api snapshot", "herdr session list", "overherd-jump", "omarchy-agent-usage-update", "--app-name Overherd",
            "/.claude/projects/", "/.grok/sessions/", "/.codex/sessions/")
    return any(k in c for k in keys)
seen, hits, others = set(), collections.Counter(), collections.Counter()
t0 = time.time(); c0 = cpu(pid)
while time.time() - t0 < secs:
    for k in kids(pid):
        if k in seen: continue
        seen.add(k); c = cmd(k)
        (hits if overherd(c) else others)[c[:90]] += 1
    time.sleep(0.02)
c1 = cpu(pid); hz = os.sysconf("SC_CLK_TCK"); el = time.time() - t0
print(f"sampled {el:.0f} s; whole shell cpu {(c1[0]-c0[0])/hz:.2f} s ({(c1[0]-c0[0])/hz/el*100:.2f} %), its children {(c1[1]-c0[1])/hz:.2f} s")
print(f"Overherd's processes seen: {sum(hits.values())} ({sum(hits.values())/el*60:.2f}/min)")
for c, n in hits.most_common(10): print(f"  {n:4d}  {c}")
print(f"other plugins' processes seen: {sum(others.values())} ({sum(others.values())/el*60:.2f}/min)")
for c, n in others.most_common(8): print(f"  {n:4d}  {c}")
