#!/bin/bash
# Rebuild fuse.ko for Xiaomi AX3000T RD03v2 (IPQ5018, QSDK kernel 4.4.60, firmware built 2025-12-24)
# Usage: WORK=/path/to/workdir ./build-fuse-ko.sh
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
WORK=${WORK:-$HOME/build-fuse}
mkdir -p "$WORK" && cd "$WORK"
# 1) toolchain: Bootlin armv7-eabihf musl stable-2018.11-1 (gcc 7.3.0; device kernel was built with gcc 7.5.0)
TC=armv7-eabihf--musl--stable-2018.11-1
if [ ! -d $TC ]; then
  curl -fSL -o $TC.tar.bz2 https://toolchains.bootlin.com/downloads/releases/toolchains/armv7-eabihf/tarballs/$TC.tar.bz2
  tar xf $TC.tar.bz2 && rm -f $TC.tar.bz2
fi
export ARCH=arm CROSS_COMPILE=$WORK/$TC/bin/arm-buildroot-linux-musleabihf-
# 2) kernel source: CodeLinaro QSDK linux-msm @ 31cfce3e (QSDK 11.4.0.5, Linux 4.4.60)
if [ ! -d linux-msm/.git ]; then
  mkdir -p linux-msm && cd linux-msm && git init -q
  git remote add origin https://git.codelinaro.org/clo/qsdk/oss/kernel/linux-msm
  git fetch --depth 1 origin 31cfce3e8cccb6ec4a74f9d8aec4a735ac0c40eb
  git checkout -q FETCH_HEAD && cd ..
fi
cd linux-msm
# 3) config verified against the device kernel (struct offsets identical)
cp "$HERE/config-ax3000t-rd03v2-4.4.60" .config
make HOSTCFLAGS='-fcommon -O2' olddefconfig
KCF=$(cat "$HERE/kcflags.txt")
# 4) vmlinux (System.map) and fs/configfs/configfs.ko are only needed for verification (verify/*.py, check-module.sh);
#    modules_prepare is enough for fuse.ko
make HOSTCFLAGS='-fcommon -O2' KCFLAGS="$KCF" -j"$(nproc)" vmlinux
make HOSTCFLAGS='-fcommon -O2' KCFLAGS="$KCF" -j"$(nproc)" M=fs/configfs modules
make HOSTCFLAGS='-fcommon -O2' KCFLAGS="$KCF" -j"$(nproc)" M=fs/fuse modules
${CROSS_COMPILE}strip --strip-debug -o "$WORK/fuse.ko" fs/fuse/fuse.ko
sha256sum "$WORK/fuse.ko"
echo "compare with: $HERE/../bin/SHA256SUMS (byte-identical output is not guaranteed across toolchain builds; verify with verify/*.py)"
