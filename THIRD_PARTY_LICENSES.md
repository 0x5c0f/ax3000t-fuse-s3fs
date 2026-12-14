# Third-party components / 第三方组件

The release binaries are built from the following upstream sources (exact URLs and SHA-256 in `s3fs/sources.lock`; the kernel source is pinned in `kernel/build-fuse-ko.sh`). Corresponding source code for every release is attached to that release as `sources-<version>.tar.gz`.

发布的二进制由以下上游源码编译。具体下载地址和 SHA-256 见 `s3fs/sources.lock`，内核源码的版本固定在 `kernel/build-fuse-ko.sh` 里。每个 Release 都会附带对应的完整源码包 `sources-<version>.tar.gz`。

| Component | Version | License | Upstream | Used in |
|---|---|---|---|---|
| s3fs-fuse | 1.98 | GPL-2.0-or-later | https://github.com/s3fs-fuse/s3fs-fuse | `s3fs` |
| libfuse | 3.16.2 | LGPL-2.1 (lib/, include/), GPL-2.0 (rest) | https://github.com/libfuse/libfuse | `s3fs` (static) |
| curl | 8.24.0 | curl (MIT-style) | https://curl.se | `s3fs` (static) |
| OpenSSL | 3.5.10 | Apache-2.0 | https://github.com/openssl/openssl | `s3fs` (static) |
| libxml2 | 2.13.9 | MIT | https://gitlab.gnome.org/GNOME/libxml2 | `s3fs` (static) |
| musl libc | 1.1.24 (Bootlin toolchain) | MIT | https://musl.libc.org | `s3fs` (static) |
| Linux kernel (QSDK `linux-msm`) | 4.4.60 @ `31cfce3e8cccb6ec4a74f9d8aec4a735ac0c40eb` | GPL-2.0 | https://git.codelinaro.org/clo/qsdk/oss/kernel/linux-msm | `fuse.ko` (`fs/fuse`) |
| OpenWrt / QSDK kernel config fragments | — | GPL-2.0 | https://github.com/hzyitc/openwrt-redmi-ax3000, QSDK 11.5 k4.4 tree | `kernel/config-sources/` |

**Note on OpenSSL.** s3fs-fuse is licensed "GPL version 2 or (at your option) any later version". Apache-2.0 is compatible with GPL-3.0, so the statically linked `s3fs` binary is distributed under the terms of GPL-3.0 (one of the versions permitted by s3fs). This repository's own scripts and documentation are GPL-2.0-or-later. This is not legal advice.

**关于 OpenSSL**：s3fs-fuse 的授权是"GPL 第 2 版，或（由你选择）任何更高版本"。Apache-2.0 与 GPL-3.0 兼容，因此静态链接了 OpenSSL 的 `s3fs` 二进制按 GPL-3.0 条款分发，这是 s3fs 授权允许选用的版本之一。本仓库自有的脚本和文档采用 GPL-2.0-or-later。以上不构成法律意见。

No Xiaomi or Qualcomm firmware binaries are included in this repository or its releases. Use `tools/dump-device-ref.sh` to read them from your own device.

本仓库及其 Release **不包含**任何小米或高通的固件二进制文件。如需比对用的设备数据，请用 `tools/dump-device-ref.sh` 从你自己的设备上导出。
