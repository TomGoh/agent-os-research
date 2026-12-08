# 非保护 x-kernel 与 DeepSeek Harness 实机验证

2026 年 12 月 8 日，使用麒麟 100 普通版对照安装镜像的 XHyper 入口，在 `10.42.27.18` 上启动 ARM64 x-kernel，并运行 DeepSeek Harness 的命令行和网页界面。测试从 `/data/local/tmp/xkernel-dsh-20261208` 直接启动虚拟机，使用系统自带 `crosvm`、独立控制套接字和专用 TAP 接口。宿主启动标识和组件散列前后一致，实验虚拟机关机后清除了 TAP 和控制套接字。[对照安装镜像的组件来源](../integrated-iso-20261208/frozen-android-provenance.json) · [板端最终状态](board/final-host-state.txt)

## 来源和构建

- x-kernel 的 `fix/gunyah-coherent-dma` 已将两笔修复重放到上游 `main` `3652798b5c1d214c95163ac37d7e05ebf193e6b3`。新分支头为 `7745e7a57ec23c1d0c957ace7dc4a6f7462b8ae9`。原分支头保存在 `refs/backup/fix/gunyah-coherent-dma/20261208`。ARM64 镜像及目标 Clippy 验证通过，仓库全量检查的前置工具和 Git hook 测试限制见构建收据。[变基、构建日志与产物](rebase/README.md)
- DSH fork 放在 `/home/haoze/Kylin/agent-os/agents/deepseek-harness`，`master` 为 `da0d9842537f4ce472691d53ad9467eaa5a0b0a8`。代理下载 Git commit 和 GitHub 官方归档后，按 Git 树逐项校验并补齐工作树。验证了当前提交 25,279 个跟踪路径，`git fsck --full --strict` 通过。历史深度为 1。[完整工作树验证](source/local-full-checkout.log) · [代理传输与逐文件校验](source/transfer-scout/README.md)
- 基于 starry-test-harness `rootfs-v20261120` 的 ARM64 Debian/glibc 发布镜像制作 ext4 rootfs。内置 Node.js `24.22.3` 和官方 npm `@deepseek-ai/dsh@0.2.3-alpha.4`，后者与 fork 的发布提交对应。内核与根盘使用 AArch64 Linux ABI、virtio PCI、网络和缓存一致 DMA。镜像和内核推到设备后都读回核对 SHA-256。[rootfs 来源与验证](rootfs/README.md) · [内核传输](board/deploy-kernel-and-scripts.log) · [根盘传输](board/deploy-rootfs.log)

## 实机证据

- 部署前，`vm list` 为空，系统分区中没有发现 x-kernel 或其启动器。虽然 `init.pd2508.rc` 设置 `xk.vm.keymint.enabled=1`，运行中的 KeyMint 来自 `/vendor/bin/hw/android.hardware.security.keymint-service`。[部署前核对](board/before-installed-xkernel.txt)
- 最终运行使用冻结版 `/apex/com.android.virt/bin/crosvm`，通过 `/dev/xhyper` 创建 VM。实际参数是 2 vCPU、2048 MiB、无气球、不开启保护模式。Guest 到达串口 shell，`uname -m` 返回 `aarch64`，`getconf` 返回 glibc `2.43`，Node 和 DSH 均输出了预期版本。[最终进程、参数和文件描述符](board/serial-03.host.txt) · [最终串口日志](board/serial-03.log)
- Guest 通过 `eth0` 的 `10.0.2.15/24` 向宿主专用 TAP `10.0.2.2` 发出 HTTP 请求，返回状态 `200` 和预设正文。DSH Web 在 Guest 的 `127.0.0.1:3080` 启动。匿名请求返回 `401`，本地启动令牌换取会话返回 `303`，带会话的请求返回 `200` 和 HTML。测试未记录令牌。此轮使用隔离的 TCP 网络和本地 Web 认证，未调用 DeepSeek 模型 API。[最终检查结果](board/run-03.log)
- 首轮已启动 x-kernel 并运行 DSH CLI，因测试脚本预设 `curl` 和 `poweroff` 命令名而未完成验收。第二轮改用 Node HTTP 和 BusyBox 关机，确认了 TAP 通信与服务启动，Web 检查观察到默认的匿名 `401`。最后一轮按 DSH 自身的正常认证流程验证 `401 → 303 → 200`，并完成 Guest 正常关机、crosvm 状态 0 退出。第二轮日志中的一次性本地启动链接已脱敏。[首轮](board/run-01.log) · [第二轮](board/run-02.log) · [最终轮](board/run-03.log)

## 复现所需文件

先按[内核构建](rebase/README.md)和[系统盘构建](rootfs/README.md)生成 `rebase/kernel.bin` 及 `rootfs/output/xkernel-rootfs-dsh-glibc-aarch64.img`，并对照[试验产物校验表](SHA256SUMS)。内核配置要求把系统盘放在第二块虚拟盘上，第一块为 8 MiB 的全零只读占位盘。可以用 `truncate -s 8M dummy.img` 创建占位盘，校验值应为 `2daeb1f36095b44b318410b3f4e8b5d989dcc7bb023d1426c492dab0a3053e74`。

在选定的实验设备上准备 `/data/local/tmp/xkernel-dsh-20261208`，将内核放为该目录中的 `Image`，另放入 `dummy.img` 和归档的 `http-response.sh`。根盘传输脚本要求该目录已存在，并把校验通过的 `rootfs.img` 放入其中。根盘是供启动修改的试验副本。复现时应核对脚本所用的 ADB 设备标识与当前实验目标一致。[启动参数依据](boot-research/README.md) · [启动脚本](board/run-xkernel.sh) · [本机 HTTP 探测脚本](board/http-response.sh) · [根盘传输脚本](board/deploy-rootfs.sh) · [串口检查脚本](board/check-console.py)

当天另一次试验验证了 Android 浏览器访问虚拟机内 DSH，当时的 Android 回环入口为 `http://127.0.0.1:13080/`。当前集成版本及其设备验收见[安装镜像构建与交付](../integrated-iso-20261208/README.md)。[早期浏览器启动和运行记录](browser/README.md)
