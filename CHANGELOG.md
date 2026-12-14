# Changelog

## v0.1.2 - 2026-12-14

- `deploy/s3fs-mount.sh`: **kernel guard**. `insmod` happens only if `"$(uname -r) $(uname -v)"` equals `FUSE_KERNEL` (default: the verified `4.4.60 #0 SMP PREEMPT Wed Dec 24 02:43:56 2025`); otherwise `state: kernel-mismatch` is logged once. `status` reports kernel match or mismatch. Override `FUSE_KERNEL` in `s3fs.conf` only after re-verifying fuse.ko.
- Binaries unchanged from v0.1.0.

### v0.1.2（中文）

- `deploy/s3fs-mount.sh` 新增**内核校验**：只有 `"$(uname -r) $(uname -v)"` 和 `FUSE_KERNEL` 完全一致时才会 `insmod`，默认值是已验证的 `4.4.60 #0 SMP PREEMPT Wed Dec 24 02:43:56 2025`；不一致就记一条 `state: kernel-mismatch`，只记一次。`status` 会显示内核是否匹配。只有在重新验证过 fuse.ko 之后，才能在 `s3fs.conf` 里修改 `FUSE_KERNEL`。
- 二进制文件与 v0.1.0 相同。

## v0.1.1 - 2026-12-14

- `deploy/s3fs-mount.sh`: safe for periodic self-heal use.
  - `BOOT_DELAY` (default 180 s), lock against concurrent runs, stale-mount recovery (`umount -l` and remount when `s3fs` died);
  - `restart` command, `DISABLED` switch file, `status` exit code (0 only when healthy), state-change-only logging with auto-trim, `nice -n 10`.
- Documented and measured network-outage behaviour: EIO after ~35 s, `s3fs` survives, recovers within seconds, no unmount on outage.
- Binaries unchanged from v0.1.0.

### v0.1.1（中文）

- `deploy/s3fs-mount.sh` 改进，可以放心地被自愈脚本周期调用：
  - 开机延迟 `BOOT_DELAY`（默认 180 秒）、防止同时运行的锁、挂载失效后自动恢复（`s3fs` 进程退出时先 `umount -l` 再重新挂载）；
  - 新增 `restart` 命令和 `DISABLED` 停用开关；`status` 只在挂载正常时返回 0；日志只记录状态变化并自动截断；以 `nice -n 10` 运行。
- 补充了断网表现的说明及实测数据：约 35 秒后返回 EIO，`s3fs` 进程不退出，网络恢复后几秒内恢复正常；断网期间不卸载挂载点。
- 二进制文件与 v0.1.0 相同。

## v0.1.0 - 2026-12-14

- First working build for Xiaomi AX3000T RD03v2, ROM 2.0.28, kernel `4.4.60 #0 SMP PREEMPT Wed Dec 24 02:43:56 2025`.
- `fuse.ko` from QSDK `linux-msm` @ `31cfce3e` with a device-matched config. Verified by symbol diff (Jaccard 0.948), struct-offset diff of 65 kernel functions, a configfs.ko comparison, `struct module` size, and symbol export checks.
- `s3fs` 1.98 fully static (musl 1.1.24, OpenSSL 3.5.10 with threads, curl 8.24.0, libxml2 2.13.9, libfuse 3.16.2).
- Tested on device: mount/umount, directory listing, 8 MB and 12 MB round-trip md5, batch small files, delete. No kernel oops; the module stayed loaded for the whole test session.
- The release `s3fs` is the exact binary tested on the router. It was built with the same toolchain, sources and flags as `s3fs/build-static.sh` but in a different directory, so rebuilds differ in sha256 because of the embedded paths. A fixed staging prefix for reproducible hashes is planned.
- Known cosmetic issue: the `s3fs` binary embeds build-prefix paths (OpenSSL default dirs, fusermount3 path). CA certificates are read from `/etc/ssl/certs/ca-certificates.crt`, and fusermount is not used when running as root.

### v0.1.0（中文）

- 小米 AX3000T RD03v2 的首个可用版本，适用于 ROM 2.0.28，内核 `4.4.60 #0 SMP PREEMPT Wed Dec 24 02:43:56 2025`。
- `fuse.ko` 基于 QSDK `linux-msm` 提交 `31cfce3e`，使用与设备对齐的内核配置。验证项：符号比对（Jaccard 0.948）、65 个内核函数的结构体偏移比对、configfs.ko 比对、`struct module` 大小检查、符号导出检查。
- `s3fs` 1.98 全静态编译（musl 1.1.24，OpenSSL 3.5.10 已启用线程支持，curl 8.24.0，libxml2 2.13.9，libfuse 3.16.2）。
- 设备实测：挂载与卸载、列目录、8MB 和 12MB 文件往返 md5 一致、批量小文件读写、删除均正常；全程无内核 Oops，测试期间模块一直保持加载。
- Release 里的 `s3fs` 就是在路由器上实测过的那个二进制。它和 `s3fs/build-static.sh` 用的是同一套工具链、源码和编译参数，只是构建目录不同；由于二进制里嵌有构建路径，重新编译得到的 sha256 会不一样。计划之后改用固定的构建前缀，让哈希可以复现。
- 已知的非功能性问题：`s3fs` 二进制里嵌有构建时的路径（OpenSSL 默认目录、fusermount3 路径）。CA 证书实际从 `/etc/ssl/certs/ca-certificates.crt` 读取；以 root 身份运行时不会用到 fusermount。
