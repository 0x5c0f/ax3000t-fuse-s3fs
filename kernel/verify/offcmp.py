#!/usr/bin/env python3
"""Step 3: struct-offset comparison of kernel functions used by fuse (device Image vs our vmlinux).
Usage: offcmp.py [funcs.txt]   -> every function must print OK (or a reviewed, explained DIFF)."""
import os, sys
from common import *
funcs = open(sys.argv[1] if len(sys.argv) > 1 else os.path.join(os.path.dirname(__file__), 'funcs.txt')).read().split()
dev = text_syms(DEV_KALLSYMS, True); our = text_syms(os.path.join(KBUILD, 'System.map'), False)
da = sorted(set(dev.values())); oa = sorted(set(our.values())); bad = []
for f in funcs:
    if f not in dev or f not in our:
        print(f'MISSING {f} dev={f in dev} ours={f in our}'); continue
    d = offsets(disasm(dev[f], next_addr(da, dev[f]), raw_image=DEV_IMAGE))
    o = offsets(disasm(our[f], next_addr(oa, our[f]), elf=os.path.join(KBUILD, 'vmlinux')))
    st = 'OK ' if d == o else 'DIFF'
    if d != o: bad.append(f)
    print(f'{st} {f:36s} dev_only={sorted(d-o)[:12]} ours_only={sorted(o-d)[:12]}')
print('FUNCS WITH STRUCT-OFFSET DIFFERENCES:', len(bad), bad)
print('NOTE: offsets that only show up on the device side inside literal pools are objdump artefacts (data decoded as code); review by hand.')
