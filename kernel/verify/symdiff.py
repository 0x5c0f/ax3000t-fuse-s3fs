#!/usr/bin/env python3
"""Step 1: compare function symbols of our vmlinux (System.map) with the router kallsyms.
Writes only_dev_text.txt / only_ours_text.txt into $OUT. Iterate the kernel config until jaccard ~0.95."""
import os
from common import *
dev = set(map(norm, text_syms(DEV_KALLSYMS, True)))
ours = set(map(norm, text_syms(os.path.join(KBUILD, 'System.map'), False)))
c = dev & ours
print(f'device={len(dev)} ours={len(ours)} common={len(c)} only_device={len(dev-ours)} only_ours={len(ours-dev)} jaccard={len(c)/len(dev|ours):.3f}')
open(os.path.join(OUT, 'only_dev_text.txt'), 'w').write('\n'.join(sorted(dev - ours)))
open(os.path.join(OUT, 'only_ours_text.txt'), 'w').write('\n'.join(sorted(ours - dev)))
