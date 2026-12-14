"""Shared settings for the ABI verification scripts. Override with environment variables."""
import os, re, bisect, subprocess
OBJDUMP = os.environ.get('OBJDUMP', 'arm-buildroot-linux-musleabihf-objdump')
DEV_KALLSYMS = os.environ.get('DEV_KALLSYMS', 'device-ref/kallsyms.txt')   # /proc/kallsyms of the router
DEV_IMAGE = os.environ.get('DEV_IMAGE', 'device-ref/Image')                # raw kernel Image extracted from the FIT
DEV_BASE = int(os.environ.get('DEV_BASE', '0x81208000'), 16)              # virtual address of Image offset 0
KBUILD = os.environ.get('KBUILD', 'linux-msm')                            # our kernel tree (vmlinux + System.map)
OUT = os.environ.get('OUT', '.')
norm = lambda s: re.sub(r'\.(isra|constprop|part|cold|clone|lto_priv)\.?\d*.*$', '', s)
SKIP = re.compile(r'^(__ksymtab|__kstrtab|__kcrctab|__initcall|__setup|__param|__mod_|__UNIQUE|\$|\.L)')
def text_syms(path, core_only):
    """function symbols (T/t/W/w). core_only: skip lines tagged with [module]."""
    S = {}
    for l in open(path):
        p = l.split()
        if len(p) < 3 or (core_only and len(p) != 3):
            continue
        if p[1] in 'TtWw' and not SKIP.match(p[2]):
            S.setdefault(p[2], int(p[0], 16))
    return S
def next_addr(sorted_addrs, a):
    i = bisect.bisect_right(sorted_addrs, a)
    return sorted_addrs[i] if i < len(sorted_addrs) else a + 0x400
NORM = [(re.compile(r'^(b|bl|blx|b[a-z]{2}|bl[a-z]{2}|cbz|cbnz)(\.w|\.n)?\s+(0x)?[0-9a-f]+(\s+<[^>]*>)?'), r'\1 TGT'),
        (re.compile(r'(0x)?[0-9a-f]{8} <[^>]*>'), 'TGT'), (re.compile(r';.*$'), ''),
        (re.compile(r'\[pc, #-?\d+\]'), '[pc,LIT]'),
        (re.compile(r'^(add|sub|adr)\s+(r\d+|ip|fp|lr), pc, #\d+'), r'\1 \2, pc, PCREL')]
def disasm(start, end, raw_image=None, elf=None):
    if raw_image:
        cmd = [OBJDUMP, '-D', '-b', 'binary', '-marm', '--adjust-vma=%#x' % DEV_BASE,
               '--start-address=%#x' % start, '--stop-address=%#x' % end, raw_image]
    else:
        cmd = [OBJDUMP, '-d', '--start-address=%#x' % start, '--stop-address=%#x' % end, elf]
    ins = []
    for l in subprocess.run(cmd, capture_output=True, text=True).stdout.splitlines():
        m = re.match(r'\s*[0-9a-f]+:\s+([0-9a-f]{8})\s+(.*)$', l)
        if m:
            t = m.group(2).strip()
            for r, s in NORM:
                t = r.sub(s, t)
            ins.append(re.sub(r'\s+', ' ', t).strip())
    return ins
# struct-member style accesses: [rX, #off], excluding sp/pc relative
OFF = re.compile(r'\[(?!sp|pc)(r\d+|ip|fp|lr|sl), #(-?\d+)\]|\[(?!sp|pc)(r\d+|ip|fp|lr|sl)\]')
def offsets(ins):
    s = set()
    for x in ins:
        for m in OFF.finditer(x):
            s.add(int(m.group(2)) if m.group(2) else 0)
    return s
