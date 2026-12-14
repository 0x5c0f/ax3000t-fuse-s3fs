#!/usr/bin/env python3
"""Step 2: map symbols that differ (symdiff.py output) to the CONFIG_ options controlling their source files.
Run with KBUILD=<kernel tree> OUT=<dir with only_*_text.txt>."""
import os, re, sys, collections, json
root=os.environ.get('KBUILD','linux-msm')
only_dev=set(open(os.path.join(os.environ.get('OUT','.'),'only_dev_text.txt')).read().split())
only_ours=set(open(os.path.join(os.environ.get('OUT','.'),'only_ours_text.txt')).read().split())
func_re=re.compile(r'^[A-Za-z_][\w \*\t]*?\b([A-Za-z_]\w*)\s*\(')
defs=collections.defaultdict(set)
for dp,dn,fn in os.walk(root):
    rel=os.path.relpath(dp, root)
    if rel.startswith(('.git','Documentation','tools')): continue
    for f in fn:
        if not f.endswith('.c'): continue
        p=os.path.join(dp,f)
        try:
            for line in open(p,errors='ignore'):
                m=func_re.match(line)
                if m:
                    s=m.group(1)
                    if s in only_dev or s in only_ours: defs[s].add(os.path.relpath(p, root))
        except Exception: pass
mk_cache={}
def cfg_for(path):
    d,f=os.path.split(os.path.join(root,path)); o=f[:-2]+'.o'
    res=[]
    def scan(dirn, name):
        out=[]
        for mk in ('Makefile','Kbuild'):
            mp=os.path.join(dirn,mk)
            if not os.path.exists(mp): continue
            txt=open(mp,errors='ignore').read().replace('\\\n',' ')
            for line in txt.split('\n'):
                if re.search(r'(^|[\s=+])'+re.escape(name)+r'(\s|$)', line):
                    m=re.findall(r'CONFIG_[A-Z0-9_]+', line)
                    lhs=line.split('=')[0]
                    if m: out += re.findall(r'CONFIG_[A-Z0-9_]+', lhs) or m
                    else:
                        mm=re.match(r'\s*([\w-]+?)-(objs|y)\s*[:+]?=', line)
                        if mm and mm.group(1) not in ('obj','lib'): out.append('COMPOSITE:'+mm.group(1))
        return out
    r=scan(d,o)
    hops=0
    while r and all(x.startswith('COMPOSITE:') for x in r) and hops<3:
        r=scan(d, r[0].split(':')[1]+'.o'); hops+=1
    if not r:
        pd,bn=os.path.split(d)
        r=scan(pd, bn+'/') or ['DIR:'+d]
    return sorted(set(r))
for label,S in (('ENABLE (only on device)',only_dev),('DISABLE (only in ours)',only_ours)):
    cnt=collections.Counter(); unresolved=0
    for s in S:
        fs=defs.get(s)
        if not fs: unresolved+=1; continue
        f=sorted(fs)[0]
        for c in cfg_for(f): cnt[c]+=1
    print(f'\n===== {label}: {len(S)} syms, unresolved(no src def)={unresolved} =====')
    for c,n in cnt.most_common(80): print(f'{n:5d} {c}')
