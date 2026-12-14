#!/bin/sh
# s3fs mount helper for Xiaomi AX3000T stock firmware (any S3-compatible service)
# Files expected in $BASE: fuse.ko s3fs passwd(600, "ACCESS_KEY:SECRET_KEY") mime.types(may be empty) s3fs.conf
# Usage: s3fs-mount.sh start|stop|status
BASE=${BASE:-/data/userdisk/s3fs}
[ -f "$BASE/s3fs.conf" ] && . "$BASE/s3fs.conf"
MNT=${MNT:-/data/userdisk/s3}
: "${BUCKET:?set BUCKET in $BASE/s3fs.conf}" "${URL:?set URL}" "${ENDPOINT:?set ENDPOINT}"
TMPD=/tmp/s3fs-tmp                      # RAM; never put tmpdir/logs on flash
LOG=/tmp/s3fs.log
GUARD=$BASE/.insmod_inflight            # crash guard (persistent)
log(){ echo "$(date '+%F %T') $*" >> /tmp/s3fs-mount.log; }
is_mounted(){ grep -q " $MNT fuse.s3fs " /proc/mounts; }
load_fuse(){
  lsmod | grep -q '^fuse ' && return 0
  if [ -f "$GUARD" ]; then log 'GUARD present: previous insmod did not survive -> refuse to load fuse.ko'; return 1; fi
  : > "$GUARD"; sync
  insmod "$BASE/fuse.ko" || { rm -f "$GUARD"; log 'insmod failed'; return 1; }
  ( sleep 60; lsmod | grep -q '^fuse ' && rm -f "$GUARD" && sync ) &
  log 'fuse.ko loaded'
}
wan_ok(){ ping -c1 -W2 223.5.5.5 >/dev/null 2>&1 || ping -c1 -W2 119.29.29.29 >/dev/null 2>&1; }
start(){
  is_mounted && return 0
  pidof s3fs >/dev/null && { log 's3fs running but not mounted -> kill'; kill $(pidof s3fs); sleep 2; }
  wan_ok || { log 'WAN down, skip mount'; return 1; }
  load_fuse || return 1
  mkdir -p "$MNT" "$TMPD"
  [ -z "$(ls -A "$MNT" 2>/dev/null)" ] || { log "mountpoint $MNT not empty -> refuse"; return 1; }
  "$BASE/s3fs" "$BUCKET" "$MNT" -o passwd_file="$BASE/passwd" -o url="$URL" -o endpoint="$ENDPOINT" \
    -o mime="$BASE/mime.types" -o tmpdir="$TMPD" -o ensure_diskfree=62 -o streamupload \
    -o parallel_count=2 -o multireq_max=4 -o multipart_size=5 -o max_dirty_data=50 \
    -o max_stat_cache_size=1000 -o stat_cache_expire=300 -o kernel_cache \
    -o connect_timeout=10 -o readwrite_timeout=30 -o retries=3 -o dbglevel=err -o logfile="$LOG"
  sleep 3; is_mounted && log "mounted $BUCKET on $MNT" || { log 'mount failed'; return 1; }
}
stop(){ is_mounted && umount "$MNT"; sleep 1; pidof s3fs >/dev/null && kill $(pidof s3fs); log 'stopped'; }
case "$1" in
  start) start ;; stop) stop ;;
  status)
    if is_mounted; then echo "mounted: $MNT (s3fs pid $(pidof s3fs))"; rc=0; else echo 'not mounted'; rc=1; fi
    lsmod | grep '^fuse ' || echo 'fuse not loaded'
    if [ -f "$GUARD" ]; then echo "WARNING: crash guard present ($GUARD)"; fi
    exit $rc ;;
  *) echo "usage: $0 start|stop|status"; exit 2 ;;
esac
