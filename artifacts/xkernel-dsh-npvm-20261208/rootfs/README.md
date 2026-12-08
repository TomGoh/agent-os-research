# x-kernel 的 ARM64 DeepSeek Harness rootfs

镜像采用 `starry-test-harness` 提供的 `rootfs-v20261120` Debian/glibc ARM64 成品。使用 fork 中的发布下载脚本验证了重组后的压缩镜像和清单，然后在 `compiler` 上制作独立的 ext4 派生镜像。保留 BusyBox init、Debian 用户态、动态加载器、Bash、`ip` 和 CA 证书。从派生镜像省去 glibc 编译测试和 LTP，以减少传输量。[上游校验清单](upstream-release/SHA256SUMS) · [组装脚本](tools/assemble-rootfs.sh)

DeepSeek Harness 采用官方 npm 发布包 `@deepseek-ai/dsh@0.2.3-alpha.4`。用户 fork 的 `da0d9842537f4ce472691d53ad9467eaa5a0b0a8` 是相同版本的发布合并提交。Node 采用 Node.js 官方 ARM64 glibc 版 `24.22.3`。依赖安装按 Linux ARM64/glibc 选择原生模块并生成锁文件。镜像中没有配置模型凭据。[用户 fork](https://github.com/TomGoh/deepseek-harness) · [运行时清单](runtime-manifest.toml) · [依赖锁](runtime-dependencies/package-lock.json)

| 成品 | 值 |
| --- | --- |
| 格式 | ARM64 Debian/glibc，单文件原始 ext4 |
| 文件 | `output/xkernel-rootfs-dsh-glibc-aarch64.img` |
| 字节数 | `3064504320` |
| SHA-256 | `7d1ab09755660851694b7a8c2a9f59510d71d5fbaed481e1b3642bb5f491d15e` |

`e2fsck -fn` 检查通过。组装时确认 Bash 和 Node 使用 ARM64 glibc 动态加载器，并通过 ARM64 QEMU user-mode 在该镜像的库环境中得到 Node `v24.22.3` 和 DSH `0.2.3-alpha.4` 的版本输出。实机启动和网络结果由本次集成验收另行记录。[组装及校验日志](output/assemble.log)

将原始镜像接到 virtio-blk。内核参数沿用 `root=/dev/vda rw console=ttyS0`，镜像的 BusyBox init 在串口产生 root shell。`/usr/local/bin/xkernel-dsh-smoke` 检查架构、glibc、Node 和 DSH；可传入测试环境的 HTTP 地址额外检查网络。如果单独启动 DSH，使用 `/usr/local/bin/dsh --version` 核对版本，或在 Guest 中通过 `DSH_TELEMETRY_DISABLED=1 /usr/local/bin/dsh --profile web --host 127.0.0.1 --port 3080 --no-open` 启动本地 Web 服务。[Guest 检查脚本](tools/xkernel-dsh-smoke)

## 重新生成镜像

在 Linux 构建机上准备提交 `8edecd333e64076cf132ed7d4af20d0642a237fd` 的 `starry-test-harness`。第一条命令在新目录获取并校验固定发布包，按 `package-lock.json` 安装 ARM64/glibc 依赖。第二条命令需要 loop 挂载权限、ext4 工具和 `qemu-aarch64`。

```bash
bash tools/prepare-rootfs-inputs.sh /path/to/new-build-dir /path/to/starry-test-harness
sudo bash tools/assemble-rootfs.sh /path/to/new-build-dir
```

已有本地归档时，可以设置 `AGENT_OS_BASE_ARCHIVE` 或 `AGENT_OS_NODE_ARCHIVE` 使用经校验的缓存。新镜像使用组装时生成的散列。`board/deploy-rootfs.sh` 固定的是本次实测镜像，应按新产物单独完成校验和验收。
