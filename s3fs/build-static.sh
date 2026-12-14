#!/bin/bash
# Static cross build of s3fs-fuse 1.98 for Xiaomi AX3000T RD03v2 (IPQ5018, kernel 4.4.60, musl 1.1.x userland)
# Usage: WORK=/path/to/workdir ./build-static.sh      -> result: $WORK/stage/s3fs
# Pitfalls baked in (see ../README.md):
#  * toolchain MUST be musl 1.1.x (32-bit time_t). musl >= 1.2 uses time64 -> broken timestamps/futimens EINVAL on kernel 4.4
#  * OpenSSL silently builds no-threads when LDFLAGS contains -static -> heap corruption (SIGILL in free) under parallel TLS
#  * the Bootlin pkg-config wrapper prefixes the sysroot -> force /usr/bin/pkg-config
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
WORK=${WORK:-$HOME/build-s3fs}
J=${J:-$(nproc)}
mkdir -p "$WORK"/src; cd "$WORK"
TCN=armv7-eabihf--musl--stable-2020.02-2           # gcc 8.4.0 + musl 1.1.24
if [ ! -d $TCN ]; then
  curl -fSL -o $TCN.tar.bz2 https://toolchains.bootlin.com/downloads/releases/toolchains/armv7-eabihf/tarballs/$TCN.tar.bz2
  tar xf $TCN.tar.bz2 && rm -f $TCN.tar.bz2
fi
TC=$WORK/$TCN; HOST=arm-buildroot-linux-musleabihf; P=$WORK/stage; SRC=$WORK/src
DL=${DL:-$HERE/../sources}; mkdir -p "$DL"
grep -vE '^\s*(#|$)' "$HERE/sources.lock" | while read -r f sum url; do
  [ -s "$DL/$f" ] || { curl -fSL --retry 5 --retry-all-errors -o "$DL/$f.part" "$url" && mv "$DL/$f.part" "$DL/$f"; }
  echo "$sum  $DL/$f" | sha256sum -c - || { echo "checksum mismatch: $f"; exit 1; }
  tar -C $SRC -xf "$DL/$f"
done
export PATH=$TC/bin:$PATH
export CC=$HOST-gcc CXX=$HOST-g++ AR=$HOST-ar RANLIB=$HOST-ranlib STRIP=$HOST-strip
export CFLAGS="-Os -march=armv7-a -mfpu=neon-vfpv4 -ffunction-sections -fdata-sections" CXXFLAGS="-Os -march=armv7-a -mfpu=neon-vfpv4 -ffunction-sections -fdata-sections"
export LDFLAGS="-static -Wl,--gc-sections -Wl,-z,stack-size=1048576"   # 1MB default thread stack (musl 1.1 default is ~80KB)
export PKG_CONFIG=/usr/bin/pkg-config PKG_CONFIG_SYSROOT_DIR= PKG_CONFIG_PATH=$P/lib/pkgconfig PKG_CONFIG_LIBDIR=$P/lib/pkgconfig
mkdir -p $P
step(){ echo; echo "===== $1 ===== $(date +%T)"; }
step openssl
cd $SRC/openssl-3.5.10
LDFLAGS= ./Configure linux-armv4 threads no-shared no-tests no-docs no-module no-engine no-dso no-legacy --prefix=$P --libdir=lib $CFLAGS
perl -I. -Mconfigdata -e 'exit(exists $disabled{threads} ? 1 : 0)' || { echo 'FATAL: OpenSSL threads disabled'; exit 1; }
make -j$J build_sw >/dev/null && make install_sw >/dev/null
step libxml2
cd $SRC/libxml2-2.13.9
[ -x configure ] || NOCONFIGURE=1 ./autogen.sh >/dev/null
./configure --host=$HOST --prefix=$P --disable-shared --enable-static --without-python --without-zlib --without-lzma \
   --without-icu --without-http --without-ftp --without-debug --without-modules --without-catalog >/dev/null
make -j$J >/dev/null && make install >/dev/null
step curl
cd $SRC/curl-8.24.0
./configure --host=$HOST --prefix=$P --disable-shared --enable-static --with-openssl=$P --without-libpsl --without-zlib \
   --without-brotli --without-zstd --without-nghttp2 --without-libidn2 --without-libssh2 --disable-ldap --disable-ldaps \
   --disable-rtsp --disable-dict --disable-telnet --disable-tftp --disable-pop3 --disable-imap --disable-smtp --disable-gopher \
   --disable-mqtt --disable-manual --disable-docs --disable-unix-sockets --enable-ipv6 \
   --with-ca-bundle=/etc/ssl/certs/ca-certificates.crt >/dev/null
make -j$J >/dev/null && make install >/dev/null
step libfuse
cd $SRC/fuse-3.16.2
printf "[binaries]\nc = '%s'\ncpp = '%s'\nar = '%s'\nstrip = '%s'\npkg-config = '/usr/bin/pkg-config'\n[host_machine]\nsystem = 'linux'\ncpu_family = 'arm'\ncpu = 'armv7'\nendian = 'little'\n" \
  "$TC/bin/$HOST-gcc" "$TC/bin/$HOST-g++" "$TC/bin/$HOST-ar" "$TC/bin/$HOST-strip" > $WORK/arm-cross.txt
rm -rf build-arm
meson setup build-arm --cross-file $WORK/arm-cross.txt --prefix=$P --libdir=lib -Ddefault_library=static \
   -Dutils=false -Dexamples=false -Dtests=false -Duseroot=false >/dev/null
ninja -C build-arm >/dev/null && ninja -C build-arm install >/dev/null
step s3fs
cd $SRC/s3fs-fuse-1.98
[ -x configure ] || ./autogen.sh >/dev/null 2>&1
./configure --host=$HOST --prefix=$P --with-openssl \
   DEPS_CFLAGS="$($PKG_CONFIG --cflags fuse3 libcurl libxml-2.0 libcrypto)" \
   DEPS_LIBS="$($PKG_CONFIG --static --libs fuse3 libcurl libxml-2.0 libcrypto) -lpthread -ldl" >/dev/null
make -j$J >/dev/null
cp src/s3fs $P/s3fs.unstripped; cp src/s3fs $P/s3fs; $STRIP $P/s3fs
$HOST-readelf -l -W $P/s3fs | grep GNU_STACK
file $P/s3fs; sha256sum $P/s3fs
echo BUILD_OK
