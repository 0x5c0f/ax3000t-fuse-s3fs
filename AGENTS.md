# AGENTS.md

Guidance for AI coding agents (and humans) working on this repository. Read this first; README.md is the user-facing doc.

## What this project is

Mount S3-compatible object storage on the **Xiaomi AX3000T RD03v2 (IPQ5018) stock firmware** without re-flashing:

- `fuse.ko`: `fs/fuse` built from QSDK `linux-msm` @ `31cfce3e8cccb6ec4a74f9d8aec4a735ac0c40eb` (Linux 4.4.60) with a kernel config reverse-engineered from the device (`kernel/config-ax3000t-rd03v2-4.4.60`).
- `s3fs`: s3fs-fuse 1.98, fully static, ARMv7, musl 1.1.24, OpenSSL/curl/libxml2/libfuse linked in.

Verified target: ROM `2.0.28`, kernel `4.4.60 #0 SMP PREEMPT Wed Dec 24 02:43:56 2025`, musl 1.1.19 userland, 186 MB RAM, ~12 MB free on `/data/userdisk`.

**Core risk:** the stock kernel checks neither vermagic, symbol CRCs nor signatures (`MODULE_STRIPPED`, no `MODVERSIONS`). A module with a wrong struct layout is *accepted* and corrupts memory at runtime. Correctness rests entirely on the ABI verification in `kernel/verify/`.

## Layout

```
kernel/build-fuse-ko.sh            fetch toolchain + kernel, build vmlinux, fuse.ko, configfs.ko
kernel/config-ax3000t-rd03v2-4.4.60  THE device-matched config (do not regenerate blindly)
kernel/kcflags.txt                 warning suppressions only (QSDK adds -Werror in sub-Makefiles)
kernel/config-sources/             QSDK/OpenWrt fragments + merged baseline (provenance only)
kernel/verify/                     ABI verification toolkit (see below)
s3fs/build-static.sh               static s3fs build; sources pinned in s3fs/sources.lock (sha256)
tools/dump-device-ref.sh           READ-ONLY dump of kallsyms/modules/kernel FIT from a router
deploy/s3fs-mount.sh               start|stop|restart|status; crash guard, BOOT_DELAY=180, stale-mount recovery, lock, DISABLED switch; reads $BASE/s3fs.conf
deploy/s3fs.conf.example           BUCKET/URL/ENDPOINT/MNT placeholders
```

Gitignored (never commit): `bin/ sources/ release/ work/ device-ref/`, `.env`, `*.passwd`, `passwd`, `s3fs.conf`, `*.core`.

## Build

Host: Ubuntu 24.04 / WSL2. Packages: see README "Building from source".

```sh
WORK=$PWD/work/s3fs   ./s3fs/build-static.sh      # ~6 min; expect BUILD_OK and GNU_STACK 0x100000
WORK=$PWD/work/kernel ./kernel/build-fuse-ko.sh   # first run fetches ~1.1 GB; expect work/kernel/fuse.ko
qemu-arm-static work/s3fs/stage/s3fs --version    # smoke test, prints V1.98 with OpenSSL
```

A rebuilt `fuse.ko` is byte-identical to the v0.1.0 release (sha256 `c0a59758...`). A rebuilt `s3fs` differs only by embedded build paths.

## Verification (must pass before anyone insmods a new fuse.ko)

```sh
SSH="sshpass -f <pwfile> ssh" SSH_OPTS="-o StrictHostKeyChecking=accept-new -o HostKeyAlgorithms=+ssh-rsa -o PubkeyAcceptedAlgorithms=+ssh-rsa" \
  ROUTER=root@192.168.31.1 OUT=device-ref ./tools/dump-device-ref.sh
export OBJDUMP=$PWD/work/kernel/armv7-eabihf--musl--stable-2018.11-1/bin/arm-buildroot-linux-musleabihf-objdump
export DEV_KALLSYMS=$PWD/device-ref/kallsyms.txt DEV_IMAGE=$PWD/device-ref/Image KBUILD=$PWD/work/kernel/linux-msm OUT=$PWD/work
cd kernel/verify && python3 symdiff.py && python3 offcmp.py && \
  python3 modcmp.py ../../device-ref/modules/configfs.ko $KBUILD/fs/configfs/configfs.ko && \
  CROSS=${OBJDUMP%objdump} ./check-module.sh ../../work/kernel/fuse.ko $DEV_KALLSYMS ../../device-ref/modules/configfs.ko
```

Expected on the verified firmware:

| Step | Expected |
|---|---|
| `symdiff.py` | jaccard ~0.948 |
| `sym2cfg.py` | runs; remaining diffs are drivers/crypto unrelated to FUSE |
| `offcmp.py` (65 funcs in `funcs.txt`) | all OK except `copy_page_to_iter`, `copy_page_from_iter`, `iov_iter_copy_from_user_atomic` with `dev_only=[-228]`, a known literal-pool artefact (data decoded as code in the raw Image) |
| `modcmp.py` configfs | device-only/ours-only offsets empty, `NONE` |
| `check-module.sh` | exit 0, `this_module` 0x1c0, init/exit 0xdc/0x194, all symbols exported |

Any other DIFF means a config mismatch. Use `sym2cfg.py` plus manual disassembly reading, fix the config, rebuild, re-run. **Do not explain away a new DIFF without reading the disassembly around it (as was done for `-228`).**

Config options that were proven to matter (do not flip): `LBDAF=n`, `HOTPLUG_CPU=n` (and `PM`, `PM_SLEEP`, `SUSPEND`), `RT_GROUP_SCHED=y`, `HIGHMEM=n`, `CC_STACKPROTECTOR_STRONG=y`, the cgroup family (`CGROUPS`, `CPUSETS`, `MEMCG`, `MEMCG_KMEM`, `CGROUP_WRITEBACK`, `BLK_CGROUP`...)=y, `PERF_EVENTS=n`, `KEYS=n`, `IPV6=y`, `VMSPLIT_2G=y`.

## Hard rules

1. **Never commit secrets.** No access keys, router passwords, `.env`, `passwd`, real bucket names or private hostnames/IPs. `192.168.31.1` is the public Xiaomi default and is fine. Grep staged content before every commit.
2. **Never commit or release Xiaomi/Qualcomm firmware binaries** (kernel FIT, Image, `/lib/modules`, kallsyms dumps). Users dump their own with `tools/dump-device-ref.sh`.
3. **The router is someone's production gateway.** Default to read-only commands. Never write mtd partitions, the bootloader, boot-related nvram (`flag_*`), or the kernel volume. Do not `insmod`, `mount` or `reboot` without explicit human approval. Keep test files in `/tmp` (RAM). Never put s3fs `tmpdir` or logs on flash.
4. **Toolchain constraints are not optional:**
   - s3fs must use **musl 1.1.x** (Bootlin `stable-2020.02-2`). musl >= 1.2 has a 64-bit `time_t` and time64 syscalls, which break kernel 4.4 (timestamps from 1982, `futimens` EINVAL).
   - OpenSSL must be configured with `threads` and **empty LDFLAGS**: `-static` silently forces `no-threads`, which causes heap corruption (SIGILL in `free`). The build script asserts this; keep the assertion.
   - Use `/usr/bin/pkg-config`, not Bootlin's sysroot-prefixing wrapper.
   - Keep `-Wl,-z,stack-size=1048576`. musl 1.1 threads default to ~80 KB.
   - `fuse.ko` uses Bootlin `stable-2018.11-1` (gcc 7.3). The device kernel was built with gcc 7.5, and Linaro 7.5 is no longer downloadable.
5. **Keep `README.md` and `README.zh-CN.md` in sync** (same commands, paths, parameters). Update `CHANGELOG.md` for user-visible changes.
6. Pin everything: new or updated source tarballs go into `s3fs/sources.lock` with sha256; the kernel commit is pinned in `kernel/build-fuse-ko.sh`.
7. The repo license is GPL-2.0-or-later (same as upstream s3fs). The static `s3fs` binary is distributed under GPL-3.0 because of OpenSSL (Apache-2.0); see `THIRD_PARTY_LICENSES.md`. Each release must ship corresponding source (`sources-<ver>.tar`).

## Common tasks

- **Support a new firmware version:** dump device-ref, rebuild, run the full verification, adjust the config only from evidence, re-verify, then test on a device with explicit approval (insmod in `/tmp` first, watch `dmesg` and uptime). Add the ROM/kernel string to the README "Tested firmware" tables.
- **Bump s3fs or a dependency:** update `sources.lock` (URL plus sha256) and the versions in `build-static.sh`, README and `THIRD_PARTY_LICENSES.md`. Rebuild, smoke-test with qemu, then on device: mount, list a dir with >=2 files (parallel HEAD/TLS), 8 MB round-trip md5, delete.
- **Kernel guard (keep it):** `s3fs-mount.sh` refuses `insmod` unless `"$(uname -r) $(uname -v)"` equals `FUSE_KERNEL`. Firmware upgrades change the kernel, and a mismatched fuse.ko corrupts memory silently. Only bump `FUSE_KERNEL` together with a fully re-verified fuse.ko.
- **Keepalive semantics (keep them):** `s3fs-mount.sh start` must stay idempotent, fast, and must never touch the mount point while it is mounted, because a self-heal script calls it every 2 min in the background. Never unmount on WAN loss: writes would fall through to flash. Measured outage behaviour: EIO after ~35 s, `s3fs` survives, recovers within seconds.
- **Change mount parameters:** edit `deploy/s3fs-mount.sh` and the parameter table in both READMEs. s3fs 1.98 minimums: `max_dirty_data>=50`. `ensure_diskfree` must stay below the free tmpfs size, otherwise the mount refuses to start.
- **Release:** tag `vX.Y.Z`; assets are `fuse.ko`, `s3fs`, `s3fs.unstripped.gz`, `sources-vX.Y.Z.tar`, `SHA256SUMS`. Notes are bilingual.

## Debugging tips

- s3fs crash: run with `-f`, use `ulimit -c unlimited` in the subshell (the router's `core_pattern` writes to `/tmp`), then analyze with `gdb-multiarch` and the unstripped binary.
- Exit codes: 132 means SIGILL (often a musl `a_crash` on heap corruption), 139 means SIGSEGV.
- Raw-Image disassembly: `DEV_BASE=0x81208000` (`_stext - 0x200` on the verified unit). Branch-target formats differ between raw and ELF objdump output; `common.py` normalizes them.

## Open items

- Reproducible `s3fs` hashes: use a fixed staging prefix or `--openssldir`.
- No CI yet. A GitHub Actions job could run `build-static.sh` plus the qemu smoke test.
