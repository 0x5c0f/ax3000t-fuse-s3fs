# ax3000t-fuse-s3fs

[English](README.md) | **简体中文**

在 **小米 AX3000T RD03v2（高通 IPQ5018）原厂固件**上，以可加载内核模块的方式补上 FUSE，再运行全静态的 `s3fs`，把 S3 兼容对象存储（已用七牛 Kodo 测试）挂载成一个目录。**不需要刷机。**

> **免责声明**：本项目为非官方项目，与小米、高通无关。加载与内核不匹配的模块可能导致路由器崩溃重启。原厂内核**不校验** vermagic、符号 CRC 和签名，不匹配的模块不会被拒绝加载。如果你的固件不是下表所列版本，使用预编译的 `fuse.ko` 前请先阅读[验证你的固件](#验证你的固件)。使用前提是已获得路由器的 root SSH 权限，获取方法不在本项目范围内。

## 已验证固件

| 项 | 值 |
|---|---|
| 型号 / 硬件 | 小米 AX3000T，`RD03v2`，IPQ5018（2 × Cortex-A53，32 位用户态） |
| ROM | `2.0.28`（release） |
| 内核 | `Linux version 4.4.60 ... (gcc version 7.5.0 (OpenWrt GCC 7.5.0 unknown)) #0 SMP PREEMPT Wed Dec 24 02:43:56 2025` |
| libc | musl 1.1.19 |

其他固件版本、联发科版 AX3000T **不在验证范围内**，请先重新验证。

## 原理

| 组件 | 说明 |
|---|---|
| `fuse.ko`（约 105KB） | 用配套的 QSDK 内核源码（CodeLinaro `linux-msm` 提交 `31cfce3e`，Linux 4.4.60）编出的 `fs/fuse`。所用内核配置是对照设备逆向还原的，方法是符号比对加反汇编比对，见下文。运行时用 `insmod` 加载。 |
| `s3fs`（约 4.5MB） | s3fs-fuse 1.98，全静态编译（musl 1.1.24），内含 OpenSSL 3.5.10、curl 8.24.0、libxml2 2.13.9、libfuse 3.16.2 |

不改动内核镜像、mtd 分区、引导程序和 nvram。撤销方法：`umount` 后 `rmmod fuse`，或者直接重启。

## 快速开始

1. 从 [Releases](../../releases) 下载 `fuse.ko`、`s3fs`、`SHA256SUMS`，用 `sha256sum -c SHA256SUMS` 校验。
2. 连同本仓库里的 `deploy/s3fs-mount.sh` 和 `deploy/s3fs.conf.example` 一起拷贝到路由器上。dropbear 不带 sftp，需要用 `scp -O`：
   ```sh
   ssh root@192.168.31.1 'mkdir -p /data/userdisk/s3fs'
   scp -O fuse.ko s3fs deploy/s3fs-mount.sh deploy/s3fs.conf.example root@192.168.31.1:/data/userdisk/s3fs/
   ```
3. 在路由器上执行：
   ```sh
   cd /data/userdisk/s3fs && chmod 755 s3fs s3fs-mount.sh
   : > mime.types                                  # 固件里没有 /etc/mime.types
   echo 'ACCESS_KEY:SECRET_KEY' > passwd && chmod 600 passwd
   cp s3fs.conf.example s3fs.conf && vi s3fs.conf  # 填 BUCKET / URL / ENDPOINT / MNT
   ./s3fs-mount.sh start && ./s3fs-mount.sh status
   ```
4. 开机自动挂载：在你自己的初始化脚本或自愈脚本里调用 `s3fs-mount.sh start` 即可。脚本可以重复执行，不会重复挂载。

**防崩溃保护**：`insmod` 之前，脚本先在 flash 上写一个标记文件 `$BASE/.insmod_inflight`，模块稳定运行 60 秒后再删除。如果下次启动时这个标记还在，说明上次加载后路由器崩溃重启了，脚本就拒绝再次加载，避免陷入反复重启。

**`s3fs-mount.sh` 的行为**：可以放心地让 cron 或自愈脚本每隔几分钟调用一次：
- 开机后先等待 `BOOT_DELAY`（默认 180 秒）才第一次尝试挂载；外网不通时跳过本轮；
- **只有当前运行的内核（`uname -r` 加 `uname -v`）和 `FUSE_KERNEL` 完全一致时才会 `insmod`**，`FUSE_KERNEL` 就是 fuse.ko 当初验证时对应的那个内核。固件变更后，挂载会直接停用（`state: kernel-mismatch`），不会冒崩溃的风险；
- 发现挂载失效（`/proc/mounts` 里还有记录，但 `s3fs` 进程已经退出）时，先 `umount -l`，再重新挂载；
- 带锁，同时调用时后来的那次什么都不做；`restart` 强制重新挂载；`status` 只在挂载正常时返回 0；
- `touch $BASE/DISABLED` 即可停用，不需要改动其他任何文件；日志只记录状态变化，写在 `/tmp/s3fs-mount.log`。

**断网时的表现**：在设备上把发往 S3 端点的流量丢弃来模拟断网，只影响路由器自身发出的流量，实测结果：
- 挂载点上的操作约 35 秒后返回 `EIO`（`connect_timeout` 10 秒 × `retries` 3 次）；
- `s3fs` 进程一直存活，保活脚本立即返回，路由器上的其他服务不受影响；
- 网络恢复后几秒内即可正常访问。

断网期间**有意不卸载**挂载点：一旦卸载，之后的写入就会落到 flash 上。

**挂载点**：默认是 `/data/userdisk/s3`。注意：**没挂上时**写进这个目录的数据会落到 `/data/userdisk` 这个 flash 分区上，测试设备上只剩约 12MB。写入前先用 `grep -q ' /data/userdisk/s3 fuse.s3fs ' /proc/mounts` 确认已经挂上。也可以把挂载点放在只读根文件系统的空目录上（如 `/mnt`），这样没挂上时写入会直接报错，不会把哪里写满。

### 挂载参数及原因

| 参数 | 值 | 原因 |
|---|---|---|
| `tmpdir` / `logfile` | `/tmp/...` | 放在内存里，不要放 flash |
| `ensure_diskfree` | 62 | 把 `/tmp` 里的暂存控制在约 20MB。tmpfs 显示有 86MB 空闲，但实际可用内存只有约 40MB |
| `max_dirty_data` | 50 | s3fs 1.98 允许的最小值 |
| `streamupload`、`multipart_size=5` | | 边写边上传，减少本地暂存 |
| `parallel_count=2`、`multireq_max=4` | | 默认最多 20 路并发 TLS，对 186MB 内存来说太重 |
| `max_stat_cache_size` | 1000 | 默认 10 万条，约占 40MB |
| `kernel_cache` | | 重复读取时复用页缓存 |
| `connect_timeout=10`、`readwrite_timeout=30`、`retries=3` | | 断网时尽快失败返回 |

### 使用限制

对象存储不是真正的磁盘。适合放备份、归档、一次写入的文件；**不适合**：频繁追加的日志（每追加一次都要重新上传整个对象）、数据库或 SQLite，以及路由器离线时也必须能访问的东西。断网期间，访问这个目录的操作会卡住，直到上面的超时时间到；大文件改名实际上是在服务端复制一份。

## 从源码构建

构建环境：Ubuntu 24.04（WSL2 也可以）。先安装依赖：`build-essential flex bison libncurses-dev bc libssl-dev autoconf automake libtool pkg-config meson ninja-build u-boot-tools python3 git curl file`。可选：`sshpass`（路由器只允许密码登录 SSH 时使用，见下文）、`qemu-user-static`（在构建机上运行 ARM 版 `s3fs --version`）。

```sh
WORK=$PWD/work/kernel ./kernel/build-fuse-ko.sh   # 拉取约 1.1GB 的 QSDK 内核源码和 Bootlin gcc 7.3 工具链
WORK=$PWD/work/s3fs   ./s3fs/build-static.sh      # 按 s3fs/sources.lock 下载源码并校验 sha256
```

工具链（脚本自动从 toolchains.bootlin.com 下载）：
- `fuse.ko`：`armv7-eabihf--musl--stable-2018.11-1`（gcc 7.3.0，和设备内核用的 gcc 7.5.0 最接近）
- `s3fs`：`armv7-eabihf--musl--stable-2020.02-2`（gcc 8.4.0 加 **musl 1.1.24**）

编出来的文件不保证和 Release 里的逐字节一致，请按下一节的方法验证。

## 验证你的固件

只有你的内核和上表是同一次编译的产物时，才能直接用预编译的 `fuse.ko`。否则，或者拿不准时，请把完整流程跑一遍：

```sh
ROUTER=root@192.168.31.1 OUT=device-ref ./tools/dump-device-ref.sh   # 只读导出：kallsyms、模块、内核 FIT，并解出原始 Image
# 原厂固件只允许密码登录 SSH：sshpass 无法回答主机密钥确认提示，所以还要让 ssh 首次连接时自动接受密钥：
#   SSH="sshpass -f /path/to/pwfile ssh" SSH_OPTS="-o StrictHostKeyChecking=accept-new -o HostKeyAlgorithms=+ssh-rsa -o PubkeyAcceptedAlgorithms=+ssh-rsa" ROUTER=... ./tools/dump-device-ref.sh
WORK=$PWD/work/kernel ./kernel/build-fuse-ko.sh                       # 编译 vmlinux、configfs.ko（第 4 步要用）和 fuse.ko
export OBJDUMP=$PWD/work/kernel/armv7-eabihf--musl--stable-2018.11-1/bin/arm-buildroot-linux-musleabihf-objdump
export DEV_KALLSYMS=$PWD/device-ref/kallsyms.txt DEV_IMAGE=$PWD/device-ref/Image KBUILD=$PWD/work/kernel/linux-msm OUT=$PWD/work
cd kernel/verify
python3 symdiff.py          # 1. 和设备比对函数符号的 Jaccard 相似度（测试设备上是 0.948）
python3 sym2cfg.py          # 2. 把差异反推到具体的 CONFIG_ 选项，修正配置后重新编译，反复迭代
python3 offcmp.py           # 3. 比对 65 个 VFS、页缓存、回写、task_struct 相关函数里的结构体偏移，必须全部一致
python3 modcmp.py ../../device-ref/modules/configfs.ko $KBUILD/fs/configfs/configfs.ko   # 4. 模块级比对
CROSS=${OBJDUMP%objdump} ./check-module.sh ../../work/kernel/fuse.ko $DEV_KALLSYMS ../../device-ref/modules/configfs.ko   # 5. 模块结构与符号导出检查
```

如果换过路由器或重刷过固件，SSH 提示主机密钥已变更，先执行 `ssh-keygen -R 192.168.31.1`。

`DEV_BASE`（默认 `0x81208000`）是原始 `Image` 偏移 0 处对应的虚拟地址。在测试设备上等于 `_stext - 0x200`。

在已验证的固件上，`offcmp.py` 最后只剩 3 个 `copy_page_*` 函数在设备一侧多出 `-228`。这是常量池里的数据被当成指令解码造成的（原始 Image 里没有区分代码和数据的 `$d` 符号），并不是真实的内存访问。

### 必须和设备保持一致的配置项

从 QSDK ipq50xx 的配置出发，下面每一项都会改变 FUSE 用到的结构体排布：

| 选项 | 设备上的值 | 不一致时的后果 |
|---|---|---|
| `LBDAF` | n | `struct inode` 中 `i_blocks` 的宽度变化，偏移 84 之后整体差 8 字节 |
| `HOTPLUG_CPU`（以及 `PM`、`PM_SLEEP`、`SUSPEND`） | n | 每个 `percpu_counter` 多一个链表头，`backing_dev_info` 差 48 字节 |
| `RT_GROUP_SCHED` | y | `task_struct` 在 `pid` 之前差 8 字节 |
| `HIGHMEM` | n | `kmap_atomic` 变成内联函数；设备也不导出 kmap 相关符号 |
| `CC_STACKPROTECTOR_STRONG` | y | 栈帧布局和金丝雀检查 |
| `CGROUPS`、`CPUSETS`、`MEMCG`、`MEMCG_KMEM`、`CGROUP_WRITEBACK`、`BLK_CGROUP` 等 | y | 影响 `inode`、`page`、`task_struct`、`bdi` |
| `PERF_EVENTS`、`KEYS` | n | 影响 `task_struct`、`cred` |
| `VMSPLIT_2G` | y | `PAGE_OFFSET=0x80000000` |

## 踩过的坑

1. **musl 1.2 及以上版本不能用**：在 32 位 ARM 上它使用 64 位 `time_t` 和 time64 系统调用，而 4.4 内核没有这些调用。表现为文件时间变成 1982、1995 年（纳秒被当成了秒），`futimens` 返回 EINVAL。请使用 musl 1.1.x。
2. **`LDFLAGS` 里带 `-static` 时，OpenSSL 会悄悄编成 `no-threads`**：表现为 s3fs 一开始并发 TLS 连接，就在 `free()` 里出现 SIGILL 或 SIGSEGV（musl 的 `a_crash`）。构建脚本编 OpenSSL 时会清空 LDFLAGS、加上 `threads`，并自动检查结果。
3. **Bootlin 工具链自带的 `pkg-config` 包装脚本会给路径加上 sysroot 前缀**，导致 curl 找不到 OpenSSL。构建脚本强制使用 `/usr/bin/pkg-config`。
4. **QSDK 在子目录 Makefile 里加了 `-Werror`**，在 `KCFLAGS` 里加 `-Wno-error` 压不住。只能逐个关闭对应的告警，见 `kernel/kcflags.txt`。
5. **musl 1.1 默认线程栈只有约 80KB**，用 `-Wl,-z,stack-size=1048576` 放大到 1MB。
6. 社区配置、QSDK 配置都不等于厂商的实际配置，因为 OpenWrt 会按选装的软件包自动追加内核选项。只有靠符号比对加反汇编比对才能还原准确。
7. Linaro 的 gcc 7.5 工具链已经从 releases.linaro.org 下架。依赖的东西最好固定版本，并自己留档。

## 仓库结构

```
kernel/  build-fuse-ko.sh、config-ax3000t-rd03v2-4.4.60、kcflags.txt、config-sources/（QSDK 配置片段）、verify/
s3fs/    build-static.sh、sources.lock
tools/   dump-device-ref.sh
deploy/  s3fs-mount.sh（start|stop|restart|status）、s3fs.conf.example
AGENTS.md  给 AI 编程代理看的项目说明
```

二进制文件和源码包以 **Release 附件**形式发布，不提交到仓库中。

## 许可证

与上游 [s3fs-fuse](https://github.com/s3fs-fuse/s3fs-fuse) 一致，采用 GPL-2.0-or-later。见 [LICENSE](LICENSE) 和 [THIRD_PARTY_LICENSES.md](THIRD_PARTY_LICENSES.md)。
