#!/usr/bin/env python3
"""Step 4: compare a module built by us with the same module shipped on the device (e.g. configfs.ko).
Usage: modcmp.py device.ko ours.ko"""
import sys, re, subprocess, collections
from common import OBJDUMP, offsets
def funcs(path):
    out = subprocess.run([OBJDUMP, '-d', '-r', path], capture_output=True, text=True).stdout
    F = collections.OrderedDict(); cur = None
    for l in out.splitlines():
        m = re.match(r'^[0-9a-f]+ <([^>]+)>:', l)
        if m:
            cur = re.sub(r'\.(isra|constprop|part)\.\d+$', '', m.group(1)); F[cur] = []; continue
        m = re.match(r'\s*[0-9a-f]+:\s+([0-9a-f]{8})\s+(.*)$', l)
        if cur and m:
            t = re.sub(r';.*$', '', m.group(2)); t = re.sub(r'\b[0-9a-f]+ <[^>]*>', 'TGT', t)
            F[cur].append(re.sub(r'\s+', ' ', t).strip())
    return F
d, o = funcs(sys.argv[1]), funcs(sys.argv[2])
sd = set().union(*[offsets(v) for v in d.values()]); so = set().union(*[offsets(v) for v in o.values()])
print(f'functions device={len(d)} ours={len(o)} identical={sum(1 for f in d if f in o and d[f]==o[f])}')
print(f'distinct struct offsets device={len(sd)} ours={len(so)}')
print('device-only offsets:', sorted(sd - so)); print('ours-only offsets  :', sorted(so - sd))
bad = [f for f in d if f in o and len(d[f]) == len(o[f]) and offsets(d[f]) != offsets(o[f])]
print('same-length functions with differing offsets:', bad or 'NONE')
