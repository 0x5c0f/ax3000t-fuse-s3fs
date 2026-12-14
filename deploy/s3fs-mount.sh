#!/bin/sh
# s3fs mount helper for Xiaomi AX3000T stock firmware (any S3-compatible service)
# Files expected in $BASE: fuse.ko s3fs passwd(600, "ACCESS_KEY:SECRET_KEY") mime.types(may be empty) s3fs.conf
# Usage: s3fs-mount.sh start|stop|restart|status
# Safe to call from cron/self-heal every few minutes: idempotent, locked, waits BOOT_DELAY after boot,
# recovers stale mounts, and `touch $BASE/DISABLED` turns it off without editing anything else.
BASE=${BASE:-/data/userdisk/s3fs}
[ -f "$BASE/s3fs.conf" ] && . "$BASE/s3fs.conf"
MNT=${MNT:-/data/userdisk/s3}
BOOT_DELAY=${BOOT_DELAY:-180}           # seconds after boot before the first mount attempt
# fuse.ko is only ABI-verified for this exact kernel build ("uname -r" + " " + "uname -v"). Override in
# s3fs.conf ONLY after rebuilding + verifying fuse.ko for a new kernel (see README "Verifying your firmware").
FUSE_KERNEL=${FUSE_KERNEL:-"4.4.60 #0 SMP PREEMPT Wed Dec 24 02:43:56 2025"}
TMPD=${TMPD:-/tmp/s3fs-tmp}             # RAM; never put tmpdir/logs on flash
LOG=/tmp/s3fs.log                       # s3fs's own log (errors only)
MLOG=/tmp/s3fs-mount.log                # this script's log (state changes only, auto-trimmed)
STATE=/tmp/s3fs-mount.state
LOCK=/tmp/s3fs-mount.lock
GUARD=$BASE/.insmod_inflight            # crash guard (persistent)
log(){ echo "$(date '+%F %T') $*" >> "$MLOG"; [ "$(wc -l < "$MLOG")" -gt 400 ] && tail -n 200 "$MLOG" > "$MLOG.t" && mv "$MLOG.t" "$MLOG"; return 0; }
state(){ [ "$(cat "$STATE" 2>/dev/null)" = "$1" ] && return 0; echo "$1" > "$STATE"; log "state: $1"; }
is_mounted(){ grep -q " $MNT fuse.s3fs " /proc/mounts; }
s3fs_alive(){ pidof s3fs >/dev/null 2>&1; }
uptime_s(){ cut -d. -f1 /proc/uptime; }
kernel_id(){ echo "$(uname -r) $(uname -v)"; }
kernel_ok(){ [ "$(kernel_id)" = "$FUSE_KERNEL" ]; }
lock(){
  if mkdir "$LOCK" 2>/dev/null; then echo $$ > "$LOCK/pid"; return 0; fi
  p=$(cat "$LOCK/pid" 2>/dev/null)
  if [ -n "$p" ] && kill -0 "$p" 2>/dev/null; then return 1; fi
  rm -rf "$LOCK"; mkdir "$LOCK" 2>/dev/null && echo $$ > "$LOCK/pid"
}
unlock(){ rm -rf "$LOCK"; }
load_fuse(){
  lsmod | grep -q '^fuse ' && return 0
  if [ -f "$GUARD" ]; then log 'GUARD present: previous insmod did not survive -> refuse to load fuse.ko (rm the guard file to retry)'; return 1; fi
  : > "$GUARD"; sync
  insmod "$BASE/fuse.ko" || { rm -f "$GUARD"; log 'insmod failed'; return 1; }
  ( sleep 60; lsmod | grep -q '^fuse ' && rm -f "$GUARD" && sync ) >/dev/null 2>&1 &
  log 'fuse.ko loaded'
}
wan_ok(){ ping -c1 -W2 223.5.5.5 >/dev/null 2>&1 || ping -c1 -W2 119.29.29.29 >/dev/null 2>&1; }
NICE=''; command -v nice >/dev/null 2>&1 && NICE='nice -n 10'
start(){
  [ -f "$BASE/DISABLED" ] && { state disabled; return 0; }
  : "${BUCKET:?set BUCKET in $BASE/s3fs.conf}" "${URL:?set URL}" "${ENDPOINT:?set ENDPOINT}"
  if is_mounted; then
    s3fs_alive && { state mounted; return 0; }
    log 'stale mount (s3fs process gone) -> umount -l'; umount -l "$MNT" 2>/dev/null
  fi
  [ "$(uptime_s)" -ge "$BOOT_DELAY" ] || { state boot-delay; return 0; }
  if ! lsmod | grep -q '^fuse ' && ! kernel_ok; then
    [ "$(cat "$STATE" 2>/dev/null)" = kernel-mismatch ] || log "running kernel '$(kernel_id)' != fuse.ko target '$FUSE_KERNEL' -> refuse insmod (rebuild + verify fuse.ko, then set FUSE_KERNEL in s3fs.conf)"
    state kernel-mismatch; return 1
  fi
  wan_ok || { state wan-down; return 1; }
  s3fs_alive && { log 's3fs running but not mounted -> kill'; kill $(pidof s3fs) 2>/dev/null; sleep 2; }
  load_fuse || { state fuse-unavailable; return 1; }
  mkdir -p "$MNT" "$TMPD"
  [ -z "$(ls -A "$MNT" 2>/dev/null)" ] || { state mountpoint-not-empty; return 1; }
  $NICE "$BASE/s3fs" "$BUCKET" "$MNT" -o passwd_file="$BASE/passwd" -o url="$URL" -o endpoint="$ENDPOINT" \
    -o mime="$BASE/mime.types" -o tmpdir="$TMPD" -o ensure_diskfree=62 -o streamupload \
    -o parallel_count=2 -o multireq_max=4 -o multipart_size=5 -o max_dirty_data=50 \
    -o max_stat_cache_size=1000 -o stat_cache_expire=300 -o kernel_cache \
    -o connect_timeout=10 -o readwrite_timeout=30 -o retries=3 -o dbglevel=err -o logfile="$LOG"
  sleep 3
  if is_mounted; then state mounted; log "mounted $BUCKET on $MNT (pid $(pidof s3fs))"; else state mount-failed; return 1; fi
}
stop(){ is_mounted && umount "$MNT"; sleep 1; s3fs_alive && kill $(pidof s3fs) 2>/dev/null; state stopped; }
case "$1" in
  start|stop|restart)
    lock || exit 0
    trap unlock EXIT INT TERM
    case "$1" in start) start ;; stop) stop ;; restart) stop; sleep 2; BOOT_DELAY=0 start ;; esac ;;
  status)
    if is_mounted && s3fs_alive; then echo "mounted: $MNT (s3fs pid $(pidof s3fs))"; rc=0
    elif is_mounted; then echo "STALE: $MNT listed in /proc/mounts but s3fs is not running"; rc=1
    else echo 'not mounted'; rc=1; fi
    echo "state: $(cat "$STATE" 2>/dev/null || echo unknown), uptime: $(uptime_s)s, boot delay: ${BOOT_DELAY}s"
    lsmod | grep '^fuse ' || echo 'fuse not loaded'
    if kernel_ok; then echo "kernel: matches fuse.ko target"; else echo "kernel: MISMATCH (running '$(kernel_id)', fuse.ko built for '$FUSE_KERNEL')"; fi
    [ -f "$BASE/DISABLED" ] && echo "DISABLED ($BASE/DISABLED exists)"
    if [ -f "$GUARD" ]; then echo "WARNING: crash guard present ($GUARD)"; fi
    exit $rc ;;
  *) echo "usage: $0 start|stop|restart|status"; exit 2 ;;
esac
