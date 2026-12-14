# ax3000t-fuse-s3fs

**English** | [简体中文](README.zh-CN.md)

Mount S3-compatible object storage (tested with Qiniu Kodo) as a directory on the **Xiaomi AX3000T RD03v2 (Qualcomm IPQ5018) stock firmware**, by adding FUSE as a loadable kernel module and running a fully static `s3fs`. **No re-flashing.**

> **Disclaimer.** Unofficial, not affiliated with Xiaomi/Qualcomm. Loading a kernel module that does not match your kernel can crash the router. The stock kernel checks neither vermagic, symbol CRCs nor signatures, so a mismatch is *not* rejected. Read [Verifying your firmware](#verifying-your-firmware) before using the prebuilt `fuse.ko` on anything other than the firmware listed below. You need root SSH access on the router; how to get it is out of scope.

## Tested firmware

| Item | Value |
|---|---|
| Model / hardware | Xiaomi AX3000T, `RD03v2`, IPQ5018 (2 × Cortex-A53, AArch32 userland) |
| ROM | `2.0.28` (release) |
| Kernel | `Linux version 4.4.60 ... (gcc version 7.5.0 (OpenWrt GCC 7.5.0 unknown)) #0 SMP PREEMPT Wed Dec 24 02:43:56 2025` |
| libc | musl 1.1.19 |

Other firmware versions or the MediaTek-based AX3000T **are not covered**. Re-verify first.

## How it works

| Component | What it is |
|---|---|
| `fuse.ko` (~105 KB) | `fs/fuse` from the matching QSDK kernel source (CodeLinaro `linux-msm` @ `31cfce3e`, Linux 4.4.60), built with a kernel config reverse-engineered from the device (symbol and disassembly diff, see below). Loaded at runtime with `insmod`. |
| `s3fs` (~4.5 MB) | s3fs-fuse 1.98, fully static (musl 1.1.24) with OpenSSL 3.5.10, curl 8.24.0, libxml2 2.13.9, libfuse 3.16.2 |

Nothing is written to the kernel image, mtd partitions, bootloader or nvram. To undo it: `umount` and `rmmod fuse`, or just reboot.

## Quick start

1. Download `fuse.ko`, `s3fs` and `SHA256SUMS` from the [Releases](../../releases) page and verify them with `sha256sum -c SHA256SUMS`.
2. Copy them, together with `deploy/s3fs-mount.sh` and `deploy/s3fs.conf.example` from this repository, to the router (dropbear has no sftp, so use `scp -O`):
   ```sh
   ssh root@192.168.31.1 'mkdir -p /data/userdisk/s3fs'
   scp -O fuse.ko s3fs deploy/s3fs-mount.sh deploy/s3fs.conf.example root@192.168.31.1:/data/userdisk/s3fs/
   ```
3. On the router:
   ```sh
   cd /data/userdisk/s3fs && chmod 755 s3fs s3fs-mount.sh
   : > mime.types                                  # the firmware has no /etc/mime.types
   echo 'ACCESS_KEY:SECRET_KEY' > passwd && chmod 600 passwd
   cp s3fs.conf.example s3fs.conf && vi s3fs.conf  # BUCKET / URL / ENDPOINT / MNT
   ./s3fs-mount.sh start && ./s3fs-mount.sh status
   ```
4. Start it at boot by calling `s3fs-mount.sh start` from your own init or self-heal script. It is idempotent.

**Crash guard.** Before `insmod`, `s3fs-mount.sh` writes `$BASE/.insmod_inflight` to flash and removes it after 60 s of uptime with the module loaded. If the file is still there at the next start, the previous load crashed the box, so it refuses to load again. That prevents a reboot loop.

**`s3fs-mount.sh` behaviour.** It is safe to call every few minutes from cron or a self-heal script:
- waits `BOOT_DELAY` (default 180 s) after boot before the first attempt, and skips while the WAN is unreachable;
- **refuses to `insmod` fuse.ko unless the running kernel (`uname -r` + `uname -v`) equals `FUSE_KERNEL`**, the build it was verified against. After a firmware change, the mount simply stays off (`state: kernel-mismatch`) instead of risking a crash;
- recovers a stale mount (listed in `/proc/mounts` but the `s3fs` process is gone) with `umount -l`, then remounts;
- uses a lock, so a concurrent call does nothing. `restart` forces a remount, and `status` returns 0 only when healthy;
- `touch $BASE/DISABLED` turns it off without editing anything else. Only state changes are logged, to `/tmp/s3fs-mount.log`.

**Network outages.** Measured on the device by black-holing the S3 endpoint (router-originated traffic only):
- operations on the mount fail with `EIO` after about 35 s (`connect_timeout` 10 s × `retries` 3);
- the `s3fs` process stays alive, the keepalive call returns immediately, and other router services are unaffected;
- access works again within seconds once the endpoint is reachable.

The mount is deliberately **not** unmounted during an outage, because writes would then land on flash.

**Mount point.** The default is `/data/userdisk/s3`. If it is *not* mounted, writes land on the small `/data/userdisk` flash partition (~12 MB free on the tested unit). Check `grep -q ' /data/userdisk/s3 fuse.s3fs ' /proc/mounts` before writing. A directory on the read-only rootfs, such as the empty `/mnt`, also works as a mount point and fails safely with EROFS when nothing is mounted there.

### Mount options used (and why)

| Option | Value | Reason |
|---|---|---|
| `tmpdir` / `logfile` | `/tmp/...` | RAM. Never put them on flash. |
| `ensure_diskfree` | 62 | caps staging in `/tmp` to about 20 MB. tmpfs shows ~86 MB free, but only ~40 MB of RAM is really available. |
| `max_dirty_data` | 50 | minimum accepted by s3fs 1.98 |
| `streamupload`, `multipart_size=5` | | upload while writing, less local staging |
| `parallel_count=2`, `multireq_max=4` | | the default of up to 20 concurrent TLS sessions is too heavy for 186 MB RAM |
| `max_stat_cache_size` | 1000 | the default of 100k entries is ~40 MB |
| `kernel_cache` | | reuse the page cache for repeated reads |
| `connect_timeout=10`, `readwrite_timeout=30`, `retries=3` | | fail fast when the WAN is down |

### Limitations

Object storage is not a disk. Good for backups, archives and write-once files. **Bad** for append-heavy logs (every append re-uploads the object), databases or SQLite, and anything the router needs while offline. While the WAN is down, operations block until the timeouts above. Renaming a big file is a server-side copy.

## Building from source

Host: Ubuntu 24.04 (WSL2 works). Install `build-essential flex bison libncurses-dev bc libssl-dev autoconf automake libtool pkg-config meson ninja-build u-boot-tools python3 git curl file`. Optional: `sshpass` (password-only router SSH, see below), `qemu-user-static` (run the ARM `s3fs --version` on the host).

```sh
WORK=$PWD/work/kernel ./kernel/build-fuse-ko.sh   # fetches ~1.1 GB QSDK kernel + Bootlin gcc 7.3 toolchain
WORK=$PWD/work/s3fs   ./s3fs/build-static.sh      # fetches sources listed in s3fs/sources.lock (sha256-checked)
```

Toolchains (downloaded automatically from toolchains.bootlin.com):
- `fuse.ko`: `armv7-eabihf--musl--stable-2018.11-1` (gcc 7.3.0, close to the device's gcc 7.5.0)
- `s3fs`: `armv7-eabihf--musl--stable-2020.02-2` (gcc 8.4.0 + **musl 1.1.24**)

The output is not guaranteed to be byte-identical to the release. Validate it as described below.

## Verifying your firmware

Use the prebuilt `fuse.ko` only if your kernel is byte-for-byte the same build. Otherwise, or when in doubt, run the full workflow:

```sh
ROUTER=root@192.168.31.1 OUT=device-ref ./tools/dump-device-ref.sh   # read-only: kallsyms, modules, kernel FIT -> raw Image
# password-only SSH (stock firmware): sshpass cannot answer the host-key prompt, so also accept the key on first use:
#   SSH="sshpass -f /path/to/pwfile ssh" SSH_OPTS="-o StrictHostKeyChecking=accept-new -o HostKeyAlgorithms=+ssh-rsa -o PubkeyAcceptedAlgorithms=+ssh-rsa" ROUTER=... ./tools/dump-device-ref.sh
WORK=$PWD/work/kernel ./kernel/build-fuse-ko.sh                       # builds vmlinux, configfs.ko (for step 4) + fuse.ko
export OBJDUMP=$PWD/work/kernel/armv7-eabihf--musl--stable-2018.11-1/bin/arm-buildroot-linux-musleabihf-objdump
export DEV_KALLSYMS=$PWD/device-ref/kallsyms.txt DEV_IMAGE=$PWD/device-ref/Image KBUILD=$PWD/work/kernel/linux-msm OUT=$PWD/work
cd kernel/verify
python3 symdiff.py          # 1. function-symbol Jaccard vs the device (tested: 0.948)
python3 sym2cfg.py          # 2. which CONFIG_ options explain the differences -> fix the config, rebuild, repeat
python3 offcmp.py           # 3. struct offsets in 65 VFS/page-cache/writeback/task_struct functions: all must match
python3 modcmp.py ../../device-ref/modules/configfs.ko $KBUILD/fs/configfs/configfs.ko   # 4. module-level comparison
CROSS=${OBJDUMP%objdump} ./check-module.sh ../../work/kernel/fuse.ko $DEV_KALLSYMS ../../device-ref/modules/configfs.ko   # 5. struct module + exports
```

If the router was replaced or re-flashed and SSH complains about a changed host key, run `ssh-keygen -R 192.168.31.1` first.

`DEV_BASE` (default `0x81208000`) is the virtual address of `Image` offset 0, i.e. `_stext - 0x200` on the tested unit.

On the tested firmware the only remaining `offcmp.py` differences are three `copy_page_*` functions showing `-228` on the device side. That value is a literal-pool word decoded as an instruction (a raw Image has no `$d` mapping symbols), not a real access.

### Config options that had to match the device

Starting from the QSDK ipq50xx config, each item below changes struct layouts used by FUSE:

| Option | Device | Effect if wrong |
|---|---|---|
| `LBDAF` | n | `struct inode`: `i_blocks` width, +8 bytes after offset 84 |
| `HOTPLUG_CPU` (+ `PM`, `PM_SLEEP`, `SUSPEND`) | n | `percpu_counter` gains a list_head, `backing_dev_info` +48 bytes |
| `RT_GROUP_SCHED` | y | `task_struct` +8 bytes before `pid` |
| `HIGHMEM` | n | `kmap_atomic` is inline, and the device exports no kmap symbols |
| `CC_STACKPROTECTOR_STRONG` | y | stack layout or canaries |
| `CGROUPS`, `CPUSETS`, `MEMCG`, `MEMCG_KMEM`, `CGROUP_WRITEBACK`, `BLK_CGROUP`, ... | y | `inode`, `page`, `task_struct`, `bdi` |
| `PERF_EVENTS`, `KEYS` | n | `task_struct`, `cred` |
| `VMSPLIT_2G` | y | `PAGE_OFFSET=0x80000000` |

## Pitfalls we hit

1. **musl >= 1.2 does not work.** On 32-bit ARM it uses a 64-bit `time_t` and time64 syscalls, which kernel 4.4 lacks. Symptoms: timestamps from 1982 or 1995 (nanoseconds read as seconds) and `futimens` failing with EINVAL. Use musl 1.1.x.
2. **OpenSSL silently builds `no-threads` when `LDFLAGS` contains `-static`.** Symptom: SIGILL or SIGSEGV in `free()` (musl `a_crash`) as soon as s3fs opens parallel TLS connections. The build script configures OpenSSL with empty LDFLAGS plus `threads`, and asserts the result.
3. **Bootlin's bundled `pkg-config` wrapper prefixes the sysroot**, so curl cannot find OpenSSL. The build uses `/usr/bin/pkg-config`.
4. **QSDK subdirectory Makefiles add `-Werror`**, and `-Wno-error` in `KCFLAGS` cannot override it. Disable the individual warnings instead (`kernel/kcflags.txt`).
5. **musl 1.1 default thread stack is ~80 KB.** It is raised to 1 MB with `-Wl,-z,stack-size=1048576`.
6. Neither community nor QSDK configs equal the vendor config, because OpenWrt adds options per selected package. Only the symbol and disassembly diff gets it right.
7. The Linaro gcc 7.5 toolchain is gone from releases.linaro.org. Pin what you depend on.

## Repository layout

```
kernel/  build-fuse-ko.sh, config-ax3000t-rd03v2-4.4.60, kcflags.txt, config-sources/ (QSDK fragments), verify/
s3fs/    build-static.sh, sources.lock
tools/   dump-device-ref.sh
deploy/  s3fs-mount.sh (start|stop|restart|status), s3fs.conf.example
AGENTS.md  guidance for AI coding agents
```

Binaries and source tarballs are published as **release assets**, not committed.

## License

GPL-2.0-or-later, same as upstream [s3fs-fuse](https://github.com/s3fs-fuse/s3fs-fuse). See [LICENSE](LICENSE) and [THIRD_PARTY_LICENSES.md](THIRD_PARTY_LICENSES.md).
