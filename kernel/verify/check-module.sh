#!/bin/bash
# Step 5: module-level checks before insmod.
#  1) .gnu.linkonce.this_module size + init/exit relocation offsets must equal a module shipped on the device
#     (kernel 4.4 does NOT check sizeof(struct module) - a mismatch silently corrupts memory)
#  2) every undefined symbol of the module must be exported by the device kernel (__ksymtab_*)
# Usage: CROSS=arm-buildroot-linux-musleabihf- check-module.sh fuse.ko device-ref/kallsyms.txt <device-module.ko>
set -euo pipefail
CROSS=${CROSS:-arm-buildroot-linux-musleabihf-}
MOD=$1; KSYMS=$2; REF=$3; rc=0
sz(){ ${CROSS}readelf -S -W "$1" | awk '/\.gnu\.linkonce\.this_module/{print $6; exit}'; }
rel(){ ${CROSS}readelf -r -W "$1" | awk '/Relocation section .*this_module/{f=1;next} /Relocation section/{f=0} f && /R_ARM/{print $1, $5}' | sort; }
echo "this_module size: ours=0x$(sz "$MOD") device=0x$(sz "$REF")"; [ "$(sz "$MOD")" = "$(sz "$REF")" ] || { echo 'FAIL: struct module size differs'; rc=1; }
if [ "$(rel "$MOD")" = "$(rel "$REF")" ]; then echo "init/exit offsets: identical ($(rel "$MOD" | tr '\n' ' '))"; else echo 'FAIL: init/exit offsets differ'; rel "$MOD"; rel "$REF"; rc=1; fi
awk '{print $3}' "$KSYMS" | sed -n 's/^__ksymtab_//p' | sort -u > /tmp/.dev_exports
${CROSS}nm -u "$MOD" | awk '{print $2}' | sort -u > /tmp/.mod_undef
missing=$(comm -23 /tmp/.mod_undef /tmp/.dev_exports)
echo "undefined symbols: $(wc -l < /tmp/.mod_undef), device exports: $(wc -l < /tmp/.dev_exports)"
[ -z "$missing" ] && echo 'all symbols exported by the device' || { echo "FAIL: missing on device:"; echo "$missing"; rc=1; }
echo ".modinfo: $(${CROSS}objcopy -O binary --only-section=.modinfo "$MOD" /dev/stdout | tr '\0' ' ')"
exit $rc
