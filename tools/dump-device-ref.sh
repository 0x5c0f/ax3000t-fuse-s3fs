#!/bin/bash
# Read-only dump of the reference data needed to verify fuse.ko against YOUR router's kernel.
# Nothing is written on the router. Output: $OUT/{kallsyms.txt,device-info.txt,lib-modules.tar.gz,modules/,kernel.fit,Image}
# Usage: ROUTER=root@192.168.31.1 OUT=device-ref ./tools/dump-device-ref.sh
# Password-only dropbear (stock Xiaomi): sshpass cannot answer the host-key prompt, so also accept the key on first use:
#   SSH="sshpass -f /path/to/pwfile ssh" SSH_OPTS="-o StrictHostKeyChecking=accept-new -o HostKeyAlgorithms=+ssh-rsa -o PubkeyAcceptedAlgorithms=+ssh-rsa" ./tools/dump-device-ref.sh
set -euo pipefail
ROUTER=${ROUTER:-root@192.168.31.1}
OUT=${OUT:-device-ref}
SSH=${SSH:-ssh}
SSH_OPTS=${SSH_OPTS:--o HostKeyAlgorithms=+ssh-rsa -o PubkeyAcceptedAlgorithms=+ssh-rsa}
R(){ $SSH $SSH_OPTS "$ROUTER" "$@"; }
mkdir -p "$OUT"
R 'cat /proc/version; echo; cat /proc/cmdline; echo; grep -E "^(Hardware|Features|model name)" /proc/cpuinfo; echo; cat /proc/modules' > "$OUT/device-info.txt"
R 'cat /proc/kallsyms' > "$OUT/kallsyms.txt"
R 'tar -C /lib/modules/$(uname -r) -cf - .' | gzip -9 > "$OUT/lib-modules.tar.gz"
mkdir -p "$OUT/modules" && tar -C "$OUT/modules" -xzf "$OUT/lib-modules.tar.gz"
echo "modules -> $OUT/modules/ ($(ls "$OUT/modules" | grep -c '\.ko$') .ko)"
VOL=$(R 'for v in /sys/class/ubi/ubi*_*; do [ "$(cat $v/name 2>/dev/null)" = kernel ] && basename $v; done; true' | head -1)
[ -n "$VOL" ] || { echo 'cannot find ubi volume named "kernel"'; exit 1; }
R "cat /dev/$VOL" > "$OUT/kernel.fit"
echo "kernel volume /dev/$VOL -> $OUT/kernel.fit ($(stat -c %s "$OUT/kernel.fit") bytes)"
if command -v dumpimage >/dev/null; then
  dumpimage -l "$OUT/kernel.fit" | sed -n '1,12p'
  dumpimage -T flat_dt -p 0 -o "$OUT/kernel.lzma" "$OUT/kernel.fit" >/dev/null
  python3 -c "import lzma,sys;open(sys.argv[2],'wb').write(lzma.open(sys.argv[1]).read())" "$OUT/kernel.lzma" "$OUT/Image"
  rm -f "$OUT/kernel.lzma"
  echo "raw Image -> $OUT/Image"
else
  echo 'install u-boot-tools (dumpimage) to extract the raw Image'
fi
echo 'DEV_BASE is usually _stext rounded down to 0x...8000:'; grep -E ' (_stext|_text)$' "$OUT/kallsyms.txt" || true
