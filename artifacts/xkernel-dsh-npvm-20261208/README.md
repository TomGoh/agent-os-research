# 非保护 x-kernel 与 DeepSeek Harness 实机验证

2026-12-08，使用冻结的麒麟 100 普通版 Compare ISO 的 XHyper 入口，在 `10.42.27.18` 上启动 ARM64 x-kernel，并运行 DeepSeek Harness 的 CLI 和 Web 界面。测试从 `/data/local/tmp/xkernel-dsh-20261208` 直接启动虚拟机，使用系统自带 crosvm、私有控制套接字和专用 TAP。宿主 Boot ID 和运行组件散列前后一致，实验 VM 关机后清除了 TAP 和控制套接字。[冻结基线](/home/haoze/Kylin/xhyper-workspace/docs/artifacts/kylin100-compare-20261208-baseline/README.md) · [板端最终状态](board/final-host-state.txt)

## 来源和构建

- x-kernel 的 `fix/gunyah-coherent-dma` 已将两笔修复重放到上游 `main` `3652798b5c1d214c95163ac37d7e05ebf193e6b3`。新分支头为 `7745e7a57ec23c1d0c957ace7dc4a6f7462b8ae9`。原分支头保存在 `refs/backup/fix/gunyah-coherent-dma/20261208`。ARM64 镜像及目标 Clippy 验证通过，仓库全量检查的前置工具和 Git hook 测试限制见构建收据。[变基、构建日志与产物](rebase/README.md)
- DSH fork 放在 `/home/haoze/Kylin/agent-os/agents/deepseek-harness`，`master` 为 `da0d9842537f4ce472691d53ad9467eaa5a0b0a8`。代理下载 Git commit 和 GitHub 官方归档后，按 Git 树逐项校验并补齐工作树。验证了当前提交 25,279 个跟踪路径，`git fsck --full --strict` 通过。历史深度为 1。[完整工作树验证](source/local-full-checkout.log) · [代理传输与逐文件校验](source/transfer-scout/README.md)
- 基于 starry-test-harness `rootfs-v20261120` 的 ARM64 Debian/glibc 发布镜像制作 ext4 rootfs。内置 Node.js `24.22.3` 和官方 npm `@deepseek-ai/dsh@0.2.3-alpha.4`，后者与 fork 的发布提交对应。内核与根盘使用 AArch64 Linux ABI、virtio PCI、网络和缓存一致 DMA。镜像和内核推到设备后都读回核对 SHA-256。[rootfs 来源与验证](rootfs/README.md) · [内核传输](board/deploy-kernel-and-scripts.log) · [根盘传输](board/deploy-rootfs.log)

## 实机证据

- 部署前，`vm list` 为空，系统分区中没有发现 x-kernel 或其启动器。虽然 `init.pd2508.rc` 设置 `xk.vm.keymint.enabled=1`，运行中的 KeyMint 来自 `/vendor/bin/hw/android.hardware.security.keymint-service`。[部署前核对](board/before-installed-xkernel.txt)
- 最终运行使用冻结版 `/apex/com.android.virt/bin/crosvm`，通过 `/dev/xhyper` 创建 VM。实际参数是 2 vCPU、2048 MiB、无气球、不开启保护模式。Guest 到达串口 shell，`uname -m` 返回 `aarch64`，`getconf` 返回 glibc `2.43`，Node 和 DSH 均输出了预期版本。[最终进程、参数和文件描述符](board/serial-03.host.txt) · [最终串口日志](board/serial-03.log)
- Guest 通过 `eth0` 的 `10.0.2.15/24` 向宿主专用 TAP `10.0.2.2` 发出 HTTP 请求，返回状态 `200` 和预设正文。DSH Web 在 Guest 的 `127.0.0.1:3080` 启动。匿名请求返回 `401`，本地启动令牌换取会话返回 `303`，带会话的请求返回 `200` 和 HTML。测试未记录令牌。此轮使用隔离的 TCP 网络和本地 Web 认证，未调用 DeepSeek 模型 API。[最终检查结果](board/run-03.log)
- 首轮已启动 x-kernel 并运行 DSH CLI，因测试脚本预设 `curl` 和 `poweroff` 命令名而未完成验收。第二轮改用 Node HTTP 和 BusyBox 关机，确认了 TAP 通信与服务启动，Web 检查观察到默认的匿名 `401`。最后一轮按 DSH 自身的正常认证流程验证 `401 → 303 → 200`，并完成 Guest 正常关机、crosvm 状态 0 退出。第二轮日志中的一次性本地启动链接已脱敏。[首轮](board/run-01.log) · [第二轮](board/run-02.log) · [最终轮](board/run-03.log)

复测使用本目录的启动、传输和串口脚本。根盘按内核配置放在第二块 virtio 盘，第一块只读占位。板端根盘是可写试验副本，存档的根盘保持原始校验值。[启动参数依据](boot-research/README.md) · [启动脚本](board/run-xkernel.sh) · [根盘传输脚本](board/deploy-rootfs.sh) · [串口检查脚本](board/check-console.py)

同日验证了 Android PC 自带浏览器访问 Guest 内的 DSH。另一个实验 VM 已转入后台运行，Android 回环入口为 `http://127.0.0.1:13080/`。[浏览器启动和运行记录](browser/README.md)
