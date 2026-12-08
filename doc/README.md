# 麒麟 100 Agent OS 实验版技术说明

这份文档对应 2026 年 12 月 8 日交付的麒麟 100 普通版 XHyper 镜像。Android 桌面的 **Agent OS** 应用负责启动非保护 x-kernel 虚拟机，并在内置 WebView 中显示 DeepSeek Harness（DSH）。DSH 和它的工具运行在 Guest 内。首次使用时，用户在 DSH 中配置模型凭据。V10 Linux 虚拟机沿用原来的入口和桌面镜像，两台 Guest 通过各自的虚拟网卡接入 Android 的共享网桥。[构建与交付记录](../artifacts/integrated-iso-20261208/README.md)

**当前状态。** 首版在实机 `10.42.27.18` 暴露了 Guest MAC 缺失、启动日志过量以及网桥地址随成员变化三个问题。修订版 R2 已在同机重新安装。实装版 Agent OS 可冷启动并显示 DSH，两台 Guest 可同时访问外网，V10 正常退出后原 x-kernel 实例仍可联网。第 7 节记录实测与验收范围。[R2 镜像身份](../artifacts/integrated-iso-20261208/mac-fix/iso-dual/BUILD-IDENTITY.txt) · [R2 实装复测](../artifacts/integrated-iso-20261208/board-r2-install-20261208/r2-cold-bridge-dual-and-exit.txt)

## 1. 系统结构

![Agent OS 系统结构，包含 Android App、运行时、AVF、x-kernel Guest 和 DSH](architecture.svg)

| 组件 | 职责 | 本版配置 |
| --- | --- | --- |
| Agent OS App | 提供启动、停止、状态和更新入口，用 WebView 展示 DSH。 | 包名 `com.kylinos.agentos`，预装于 `/system_ext/app/AgentOs/AgentOs.apk`。 |
| AgentOsRuntime | 校验调用方，通过 Binder 操作虚拟机，提供 Android 本机网页中继。 | 包名 `com.kylinos.agentos.runtime`，预装于 `/system_ext/priv-app/AgentOsRuntime/AgentOsRuntime.apk`，设为持久进程。 |
| `xkernel_vm_service` | 持有 AVF 实例，管理磁盘、启动、退出和资源回收，打开当前实例的 vsock。 | 运行 `/system_ext/bin/xkernel_vm_service`，读取 `/system_ext/etc/agent_os/xkernel_vm.json`。 |
| Android Virtualization Framework（AVF） | 通过 virtmgr 和 crosvm 创建 Guest 与虚拟设备，并为支持联网的 VM 配置网卡。 | Agent OS 选择 `backend=avf` 与 `protection=none`。新 `com.android.virt` APEX 内的 crosvm 二进制沿用冻结版本。 |
| x-kernel Guest | 提供 Linux ABI、设备驱动和运行 DSH 所需的用户空间。 | ARM64，2 vCPU、2048 MiB 内存、`huge_pages=true`。 |
| DSH | 提供网页、会话、工作区和模型请求。 | Guest 初装 DSH `0.2.3-alpha.4`，使用 Node.js `24.22.3`。 |

Android App 绑定运行时服务时使用显式 Binder 接口。运行时核对签名权限、调用 UID 对应的包名和签名证书。镜像审计从动态分区提取两个 APK 并验证签名，两者的证书都与 `framework-res.apk` 一致。Android 端的 SELinux 策略与产品一起构建，本版实机状态仍以板上的 `getenforce` 和运行日志为准。[产品配置](../android/product/agent-os.mk) · [运行时服务](../android/runtime/src/com/kylinos/agentos/runtime/RuntimeService.java) · [Android 镜像审计](../artifacts/integrated-iso-20261208/audit-android.sh)

## 2. 启动、停止与数据持久化

![Agent OS 启动时序，Android、AVF 和 Guest 逐级进入 DSH 就绪](startup.svg)

1. Android 的 `post-fs-data` 阶段创建 `/data/misc/agent_os_vm`。`sys.boot_completed=1` 触发 init 启动 `xkernel_vm_service`，此时服务等待客户端请求。
2. 用户打开 **Agent OS** 后，App 查询实例状态。如果收到 `STOPPED`，本次打开会请求启动一次。虚拟机服务检查上次实例的回收状态，初始化可写根盘，再通过 AVF 创建虚拟机。
3. Guest 的 BusyBox `init` 启动 `start.sh`。脚本先等待 `eth0` 的 DHCP 租约，最长 35 秒，再等待 vsock 中继，最长 10 秒。脚本清除大、小写的代理环境变量后启动 DSH。`udhcpc` 在运行期间继续续租。
4. Guest 先验证匿名请求返回 `401`，然后验证带入口令牌的请求产生 `303` 和认证 Cookie，最后验证有 Cookie 的请求获得 `200` 和 HTML。通过后，Guest 写出串口标记 `AGENT_OS_GUEST_READY`。Android 运行时再通过 vsock 查询 DSH 的当前状态，取得入口后交给 WebView。就绪流程覆盖页面与鉴权，模型是否能完成一轮请求还需单独测试。
5. 关闭应用界面会释放 WebView 和服务绑定，运行中的虚拟机由 `xkernel_vm_service` 继续持有。用户在 App 中确认停止后，服务调用 AVF 的停止接口。Guest 内执行 `poweroff` 则由 AVF 回报 Guest 主动退出。应分别观察这两条路径的退出和资源回收。

[成品 init 配置](../artifacts/integrated-iso-20261208/build-evidence/receipts/android/xkernel_vm_service.rc) · [App 生命周期](../android/app/src/com/kylinos/agentos/MainActivity.java) · [Guest 启动脚本](../guest/start.sh) · [DSH 就绪探测](../guest/agentos-dsh.mjs)

| 配置 | 值及作用 |
| --- | --- |
| Guest 内核 | `/system_ext/etc/agent_os/kernel.bin`。首版启动参数为 `panic=-1 console=ttyS0 loglevel=4`。修订版将日志级别改为 `warn`。 |
| 第一块磁盘 | `/system_ext/etc/agent_os/dummy.img`，8 MiB 只读占位盘。 |
| 第二块磁盘 | `/data/misc/agent_os_vm/rootfs.img`，可写 ext4 实例根盘。服务在实例盘缺失时从 `/system_ext/etc/agent_os/rootfs.img` 复制模板，复制完成后通过重命名发布。 |
| 实例状态 | `/data/misc/agent_os_vm`。服务以启动标识和进程身份检查上次退出是否完成，再决定能否创建新实例。 |
| VM 等待参数 | 串口就绪窗口 `120 s`，停止超时 `30 s`，资源回收观察窗口 `10 s`。这些值是流程上限或观察窗口，实机耗时以测量为准。 |
| Host 大页策略 | 成品 `init.pd2508.rc` 设置 THP `enabled=madvise`、`shmem_enabled=advise`、`hugepages-2048kB/shmem_enabled=inherit`。AVF 配置也开启 `huge_pages`，实际大页使用量需上板观察。 |

Guest 会话、模型配置、工作区和 DSH 发布版本写入可写实例盘。普通停止、再次打开 App 和 Host 重启都可重新使用该盘。跨版本保留数据取决于安装或升级是否保留 `/data`。[成品 VM JSON](../artifacts/integrated-iso-20261208/build-evidence/receipts/android/xkernel_vm.json) · [成品 Host init](../artifacts/integrated-iso-20261208/build-evidence/receipts/android/init.pd2508.rc) · [虚拟机服务补丁](../android/product/patches/xkernel-vm-service-agent-os.patch)

## 3. 网页通道与 Guest 网络

![x-kernel 和 V10 通过各自的 TAP 加入共享网桥，本机网页另走实例 vsock](network.svg)

### WebView 与虚拟机管理

WebView 打开 `http://127.0.0.1:13080/`。Android 运行时把 HTTP 和 WebSocket 的字节流通过当前实例的 vsock `3091` 送到 Guest，Guest 的静态中继接着连接 DSH 的 `127.0.0.1:3090`。网页、认证 Cookie 和流式消息使用同一个 Android 本机来源。WebView 保留 JavaScript 和 DOM 存储，将页面与资源限定到该来源，并关闭文件访问、内容访问、混合内容和第三方 Cookie。[WebView 配置](../android/app/src/com/kylinos/agentos/DshWebView.java) · [Android 网页中继](../android/runtime/src/com/kylinos/agentos/runtime/WebRelay.java) · [Guest 网页兼容配置](../guest/web-compat.yml)

运行时经 vsock `3092` 使用 `STATUS`、`ENTRY` 和 `UPDATE` 三个控制命令。每个请求发送一行，Guest 返回一条 JSON 响应。`ENTRY` 只在 DSH 就绪后返回当前 Web 进程的入口令牌，WebView 用它建立 Cookie 会话。VM 服务只允许对当前实例访问 `3091` 和 `3092`，并在连接前后核对实例代次，随后将已连接的文件描述符交给运行时读写。Guest 中继只接受 Host CID `2`。这组地址与端口在虚拟机上下文内生效，已安装设备的 `10.42.27.18` 是 Android Host 的管理地址。[Android 控制客户端](../android/runtime/src/com/kylinos/agentos/runtime/GuestControl.java) · [实例端口授权](../android/product/patches/xkernel-vm-service-agent-os.patch) · [Guest vsock 中继](../guest/vsock-relay.c)

Android 网页中继最多处理 32 条并发连接，设置了 `120 s` 空闲期限与 `8 s` 写入期限。Guest 中继最多容纳 48 条连接，网页和控制流的空闲期限分别为 `300 s` 和 `10 s`。控制客户端单次读写期限为 `2.2 s`，响应限制为 4 KiB。DSH 关闭 HTTP 和 WebSocket 压缩以适配当前 Guest 路径。网页流式请求出现问题时，可以分别核对 Guest 的本地 HTTP、vsock 中继和模型网络连通性。[中继实现](../android/runtime/src/com/kylinos/agentos/runtime/WebRelay.java) · [网页兼容配置](../guest/web-compat.yml) · [Guest 中继实现](../guest/vsock-relay.c)

### 虚拟网卡、地址分配与出口

每台启用网络的 AVF 虚拟机都有一个 virtio-net 设备。virtmgr 请求 `vmnic` 创建设备对应的独立 TAP，以 VM 的上下文标识 CID 区分接口，再把 TAP 的文件描述符传给 crosvm。两台 Guest 的 TAP 加入 Linux 网桥 `avf_br0`。Android 将该桥登记为 `TETHERING_VIRTUAL` 全局下游，提供普通 IPv4 DHCP、网关、DNS 和到 Android 上游的转发与 NAT。因而 Guest 里任何具备相应用户空间工具的程序都能使用系统网络路径，包括 DSH 访问模型 API 和下载更新包。本版网络范围是 Android 上游可达的 IPv4 服务，IPv6 和外部主动入站未列入本次验收。[304899 PS3 构建开关](../artifacts/integrated-iso-20261208/304899-ps3.patch) · [304900 PS4 共享桥](../artifacts/integrated-iso-20261208/304900-ps4.patch)

Android PC 的办公网配置可以继续使用静态 IP、网关和 DNS。办公网属于 Tethering 的上游，Guest 的 DHCP 只在内部的 `avf_br0` 下游工作，由 Android 自己发放租约。Guest 拿到租约后，能访问哪些外部服务取决于 Host 的上游默认路由、DNS 和办公网策略。

在 `bp4a` 中启用 `RELEASE_AVF_ENABLE_VM_BRIDGE_NETWORK`，将 `vm_bridge_network` 编进 AVF。追加补丁仅对 `avf_br0` 移除 `setStaticIpv4Addresses` 的单客户端配置，让 Android 选择不冲突的子网并启用 DHCP 地址池。共享桥等待 Tethering 启动回调，最多 `8 s`。x-kernel 的 DHCP 脚本应用租约中的地址、掩码和网关，移除旧的全局 IPv4 地址，替换默认路由，并原子更新 `/etc/resolv.conf`。安装镜像内的 V10 磁盘经只读检查，NetworkManager 的 IPv4 配置为 `method=auto`，因此也会向该地址池申请租约。实际地址以各 Guest 的新租约为准。[共享桥追加补丁](../android/product/patches/virtualization-agent-os-bridge.patch) · [最终编译补丁散列](../artifacts/integrated-iso-20261208/build-evidence/receipts/compiled-virtualization-followup.sha256) · [Guest DHCP 脚本](../guest/dhcp-hook.sh) · [V10 磁盘检查记录](../artifacts/integrated-iso-20261208/README.md)

### 两台虚拟机的共用和回收

- 第一台 VM 请求网络时，服务创建 `avf_br0` 并启用 Tethering。修订版在启用 Tethering 前翻转内核生成 MAC 的最后一位并设置到网桥，初始化本地转发表项，标记 `NET_ADDR_SET`。以后加入和移除 TAP 时，网关的二层地址保持稳定。之后的 VM 各自加入一个 TAP。
- 正常退出时，服务只移除退出实例的 TAP。它读取 `/sys/class/net/avf_br0/brif` 确认实际桥成员，最后一个成员离开后才停 Tethering 并删除网桥。若成员读取出错，服务保留共享网络。
- virtmgr 异常退出时，最后一个文件描述符关闭会使内核回收非持久 TAP。后台线程每 3 秒检查一次桥成员，处理异常退出留下的空桥；桥生命周期和 TAP 成员变更受同一把互斥锁保护。
- 两台 Guest 共享二层网桥和 Android 上游带宽。独立 TAP 与租约解决地址及退出回收冲突，应用或模型吞吐还取决于设备资源和上游网络。此拓扑没有额外的 Guest 间二层隔离。

[网桥成员及回收代码](../android/product/patches/virtualization-agent-os-bridge.patch) · [AVF 产物回读](../artifacts/integrated-iso-20261208/build-evidence/receipts/android/virt-components.sha256)

## 4. Guest 内核和根盘来源

x-kernel 基于本次冻结的上游 `main` 提交 `3652798b5c1d`，将适配分支重基为 `fa9445c2e` 和 `7745e7a57`。其中 `7745e7a57` 延用主线的 DMA 映射接口，为涉及 Host 共享的 coherent DMA 缓冲区选择缓存一致的共享映射，同时保留受限 DMA 池及普通页回退路径。Guest 内核构建为 ARM64，配置包含 PCI virtio 块设备、网卡、vsock 和第二块根盘。镜像提取的 `kernel.bin` 散列与这次重基后的成品一致。[重基记录](../artifacts/xkernel-dsh-npvm-20261208/rebase/README.md) · [内核构建配置](../artifacts/xkernel-dsh-npvm-20261208/rebase/.config) · [镜像中 Guest 文件的散列](../artifacts/integrated-iso-20261208/build-evidence/receipts/android/guest-payload.sha256)

根盘使用 `starry-test-harness` 的 `rootfs-v20261120`（记录提交 `8edecd33`），提供 ARM64 Debian/glibc 用户空间、ext4 和 BusyBox init。基底镜像预装 ARM64 Node.js `24.22.3` 以及官方 npm 发布的 DSH `0.2.3-alpha.4`。集成脚本从校验后的基底制作副本，将 ext4 保留比例设置为 1%，写入 Guest 启动器、DHCP 脚本、DSH 管理程序和静态 ARM64 vsock 中继，并更新 `inittab`。打包前逐个回读新增文件并运行 `e2fsck`。[根盘版本和依赖清单](../artifacts/xkernel-dsh-npvm-20261208/rootfs/runtime-manifest.toml) · [载荷生成脚本](../tools/prepare-android-payload.sh) · [载荷构建记录](../artifacts/integrated-iso-20261208/build-evidence/payload2.log)

| Guest 路径 | 用途 |
| --- | --- |
| `/opt/agent-os/guest` | Guest 启动、网络、DSH 管理与 vsock 中继。 |
| `/opt/deepseek-harness` | 镜像携带的初始 DSH 发行包。 |
| `/root/.dsh` | 初始 DSH 用户状态。模型配置由用户首次录入。 |
| `/root/dsh-workspace` | 默认工作区；DSH 更新前后的版本继续使用此路径。 |
| `/run/agent-os` | 临时就绪标记与控制套接字。 |
| `/var/lib/agent-os` | 后续发行包、每个版本的数据目录与激活记录 `active.json`。 |

## 5. DSH 与 Android App 如何独立更新

Android App 对接的是本机 Web 界面与控制协议。DSH 本身位于 Guest 的可写根盘内，因此更新一个兼容的 DSH 版本可以沿用现有 App 和 ISO。当前更新入口接收公开的 GitHub HTTPS 仓库和发布标签。发布须包含 `agentos-dsh-linux-arm64.tar.gz`，其中 `agentos-release.json` 记录 `schema=1`、`platform=linux-arm64-glibc`、提交和标签。下载器解析标签指向的提交，检查发布资产的大小、SHA-256 和包内清单。发布包仍应兼容镜像中的 ARM64 用户空间、Node.js 和 DSH 的 Web 启动接口。[发行包协议与检查](../guest/releases.mjs) · [生成发行包的脚本](../tools/package-dsh-release.sh)

更新时，Guest 把候选版本写入独立目录，先用临时的空数据目录和临时工作区试启动，并运行与冷启动相同的网页探测。通过后，管理程序复制当前 DSH 用户状态到候选版本的数据目录，使用原工作区重新启动候选版本并再次验证网页，再原子更新 `active.json`。若激活失败，管理程序恢复旧版本进程。更新过程中 DSH Web 会重启。候选探测覆盖网页与鉴权，模型请求和工具兼容性需要另测。[激活与回退逻辑](../guest/agentos-dsh.mjs) · [Guest 运行与更新说明](../guest/README.md)

## 6. 构建与交付

编译机在 `/data3/ago/agent-os-integrated-20261208` 使用 XFS reflink 创建独立参考树，复用冻结的麒麟 100 AOSP 源码与 XHyper 输出。来源是 `pt-pd2508-starkylin2.0_dev` 的冻结 manifest。构建前逐字节核对参考输出中的 `super`、`system`、`system_ext` 和 `vendor`，在构建容器内沿用原源码和输出的逻辑路径。产品叠加 Agent OS、虚拟机服务和共享网桥改动后，以 `pd2508-bp4a-userdebug` 普通版目标和 100 路并行构建。[参考树脚本](../artifacts/integrated-iso-20261208/prepare-reference.sh) · [产品叠加脚本](../artifacts/integrated-iso-20261208/stage-product.sh) · [冻结 manifest](../artifacts/integrated-iso-20261208/frozen-aosp-manifest.xml) · [整合构建日志](../artifacts/integrated-iso-20261208/build-evidence/logs/integration.log)

包内 XHyper 启动组和 Android Host 内核来自冻结基线。成品 `com.android.virt` APEX 中的 `crosvm` 与冻结 XHyper 二进制 SHA-256 一致。共享网络改动位于 AVF 的虚拟机管理和 Android Tethering 接入层。整合后的 XHyper 安装项使用新 `super.img`，其中包含两只 APK、虚拟机服务和 Guest 文件。双入口 ISO 的 pKVM 安装项仍使用冻结的 pKVM 对照载荷。本次实验应以冻结 Compare ISO 作为原始性能基线，整合 ISO 的安装项用于验证新方案。[冻结基线来源](../artifacts/integrated-iso-20261208/frozen-android-provenance.json) · [AVF 成品散列](../artifacts/integrated-iso-20261208/build-evidence/receipts/android/virt-components.sha256) · [双入口载荷审计](../artifacts/integrated-iso-20261208/build-evidence/package/flash-images.tsv)

| 镜像 | 安装项 | 大小 | SHA-256 |
| --- | --- | ---: | --- |
| `Kylin100-Dev-pd2508-Ordinary-XHyper-AgentOS-R2-20261208-ARM64.iso` | 修订版 XHyper Agent OS、冻结 pKVM 对照。 | 18,915,000,320 字节 | `fca76cc3547ebc7c0f432c89c039edf1b751c8e44b75d1c15887eb7d94ad507c` |
| `Kylin100-Dev-pd2508-Ordinary-XHyper-AgentOS-Compact-R2-20261208-ARM64.iso` | 修订版 XHyper Agent OS。 | 14,818,082,816 字节 | `aaaf434edb38ef641476bd1a3b2cc6f4da576be9cd5f6d9f29f34222ebbc5b4e` |
| `Kylin100-Dev-pd2508-Ordinary-XHyper-AgentOS-Compact-20261208-ARM64.iso` | 首版 XHyper Agent OS。 | 14,818,082,816 字节 | `c3c1a1d8e99730e6e32b287234d4ff17391c5d4c96733e654a27d9efed805923` |
| `Kylin100-Dev-pd2508-Ordinary-XHyper-AgentOS-20261208-ARM64.iso` | XHyper Agent OS、冻结 pKVM 对照。 | 18,915,000,320 字节 | `7a997d10f48444c5b6dd78b1959044a4821cc6514af38ed5e5b872be3104e514` |

ISO 保存在 `~/Kylin/misc/ISO`。首版单入口为较小的 Ventoy 数据卷制作，移除了 pKVM 安装载荷，同时核对 XHyper 的 `boot-fat`、`boot`、`super`、V10 镜像和安装配置与首版双入口相同。R2 两个安装镜像使用同一份修订的 XHyper `super.img`，并回读核对 XHyper 启动组和 V10 载荷。R2 双入口同时包含冻结的 pKVM 对照。安装 Agent OS 时选择 `Install Kylin 100 (XHyper with Agent OS)`。[R2 两版 SHA-256](../artifacts/integrated-iso-20261208/mac-fix/SHA256SUMS) · [R2 双入口成员散列](../artifacts/integrated-iso-20261208/mac-fix/iso-dual/iso-members.tsv) · [R2 单入口成员散列](../artifacts/integrated-iso-20261208/mac-fix/iso-compact/iso-members.tsv)

2026 年 12 月 8 日，双入口 R2 已复制到 Ventoy 数据卷。整份文件的 SHA-256 从 U 盘读回后与本地一致，Windows 已安全弹出该盘。[Ventoy 回读日志](../artifacts/integrated-iso-20261208/mac-fix/ventoy-r2-delivery.log)

## 7. 已知兼容性与实机验收

### 首轮启动实测

2026 年 12 月 8 日，Agent OS 在 `10.42.27.18` 上创建了非保护实例。Android 为它创建了 `avf_tap_2048`。`avf_br0` 已进入 Tethering 的 `TetheredState`，内部网段是 `10.181.99.0/24`。Android 上游 `eth0` 使用静态地址 `10.42.27.18/24`，默认路由经 `10.42.27.253`。Guest 串口持续报告 `udhcpc: broadcasting discover`，服务随后记录就绪超时。[地址与路由回读](../artifacts/integrated-iso-20261208/board-start-20261208/upstream.txt) · [VM 状态与串口](../artifacts/integrated-iso-20261208/board-start-20261208/board-observation.txt)

实机抓包在 `avf_tap_2048` 上看到了 DHCP Discover，其以太网源 MAC、BOOTP 客户端硬件地址和 DHCP Client ID 均为 `00:00:00:00:00:00`。TAP 有接收计数，网桥接收计数仍为零，符合 Linux 网桥丢弃无效源 MAC 的行为。此前通过专用 TAP 成功联网的启动命令明确传入 `mac=02:00:00:00:02:15`。本版实际启动命令的网卡参数只有 `--net tap-fd=35`。编译树的 virtmgr 未给这个参数填 MAC，crosvm 在 MAC 缺失时不声明 `VIRTIO_NET_F_MAC`，设备配置字段取全零缺省值。Guest 等待 DHCP 时尚未进入 DSH 启动阶段。[TAP 抓包](../artifacts/integrated-iso-20261208/board-start-20261208/tap-dhcp.txt) · [网桥对照抓包](../artifacts/integrated-iso-20261208/board-start-20261208/bridge-dhcp.txt) · [此前单虚拟机启动参数](../artifacts/xkernel-dsh-npvm-20261208/board/serial-03.host.txt) · [本版 Guest 启动顺序](../guest/start.sh)

全零源 MAC 的直接原因位于 x-kernel 的 virtio-net 回退逻辑。Virtio 1.3 第 5.1.4.2 节建议驱动在未协商 `VIRTIO_NET_F_MAC` 时使用本地管理地址。R2 由 AVF 显式提供有效 MAC，以兼容当前冻结的 Guest 内核。[Virtio 1.3](https://docs.oasis-open.org/virtio/virtio/v1.3/virtio-v1.3.html)

首轮实机进程带 `--cid 2048`，并已打开 `/dev/vhost-vsock`。[crosvm 参数与设备回读](../artifacts/integrated-iso-20261208/board-start-20261208/board-observation.txt)

### 修正及复测

virtmgr 在共享桥启用时，将 VM CID 的四个字节编码为本地管理单播 MAC 的后缀。在实机更换修正后的 `virtmgr` 后，CID `2049` 用 `02:00:00:00:08:01` 拿到了租约。该轮同时暴露了一个独立的超时问题。Guest 内核将 `loglevel=4` 解析为 `debug`，大量串口输出来不及在 120 秒就绪窗口内完成。将配置改为 `loglevel=warn` 后，CID `2050` 用 `02:00:00:00:08:02` 拿到 `10.181.99.12`，并在 19 秒内报告 `AGENT_OS_GUEST_READY`。Android WebView 随后打开了 DSH。V10 同时运行时，x-kernel 对 GitHub 的不存在发布标签查询获得预期响应，DSH 保持初始版本。[MAC 修复补丁](../android/product/patches/virtualization-agent-os-bridge-mac.patch) · [调试日志轮超时](../artifacts/integrated-iso-20261208/board-fix-20261208/timed-start-2049.txt) · [日志级别修正后的实机状态](../artifacts/integrated-iso-20261208/board-fix-20261208/verify-agent-os-ready.txt) · [x-kernel 并行出网](../artifacts/integrated-iso-20261208/board-fix-20261208/xkernel-https-during-v10.txt)

V10 的 TAP 退出后，内核曾自动改变网桥的 MAC。x-kernel 使用仍在缓存中的旧网关 MAC 发出 DNS 请求，导致出网失败。将现有网桥设置为报文访问的旧网关 MAC 后，原 x-kernel 实例立即恢复 HTTPS。随后保留该网桥地址，重做了双虚拟机启动和 V10 正常退出。V10 按默认 6 GiB 配置运行并获得独立租约，两台 Guest 都通过 HTTPS 检查。V10 的 TAP 删除后，网桥地址和 x-kernel 实例保持一致，x-kernel 再次通过 HTTPS 检查。测试使用无凭据的 HTTPS 请求，尚未覆盖 DeepSeek 模型推理。[网桥恢复证据](../artifacts/integrated-iso-20261208/board-fix-20261208/xkernel-bridge-mac-recovery.txt) · [固定 MAC 的双 VM 复测](../artifacts/integrated-iso-20261208/board-fix-20261208/pinned-bridge-membership-retest.txt)

实机隔离网络中的冷创建对照发现，将相同 MAC 写回新网桥会跳过初始化本地转发表的回调，导致单播 ping 失败。把内核生成 MAC 的末位翻转再写入，单播 ping 通过，移除端口后地址也保持稳定。R2 的 vmnic 采用后者。[相同 MAC 对照](../artifacts/integrated-iso-20261208/board-fix-20261208/cold-bridge-same.txt) · [不同 MAC 的冷创建测试](../artifacts/integrated-iso-20261208/board-fix-20261208/cold-bridge-changed.txt) · [最终网桥地址补丁](../android/product/patches/virtualization-agent-os-bridge-address.patch)

从 R2 正式 ISO 安装后，回读确认 `/apex` 中的 `virtmgr`、`vmnic` 和 Guest 配置与成品散列一致。首个实例从请求启动到 DSH 就绪约 17 秒，设备自动创建了地址类型为 `3` 的网桥。V10 使用原来的 6 GiB 配置，两台 Guest 分别获得 `172.16.221.10` 与 `172.16.221.11`，各自访问了外部 HTTPS。V10 正常退出后，桥 MAC 和 x-kernel 的进程及 CID 均保持一致，x-kernel 再次完成 HTTPS 请求。[R2 首次启动](../artifacts/integrated-iso-20261208/board-r2-install-20261208/first-boot.txt) · [R2 双机及正常退出](../artifacts/integrated-iso-20261208/board-r2-install-20261208/r2-cold-bridge-dual-and-exit.txt)

共享桥自身的 MAC 修复已作为独立提交叠在 304900 PS4，配套 SELinux 权限在同一评审主题下。原评审已附复现条件、实机验证和两条修复链接。[Gerrit 提交与验证记录](../artifacts/integrated-iso-20261208/bridge-gerrit/README.md)

### 已有运行证据的适用范围

此前在同类 XHyper 非保护 Guest 上，Android 的 Via 浏览器完成过 DSH 的 UnixBench 问答，并观察到 WebSocket 流式响应。另一次单 Guest 网络实验验证了经虚拟网卡访问 GitHub 和 DeepSeek HTTPS。当时使用的网页入口、出网配置和服务编排与本 ISO 不同，也未同时启动 V10。当前 ISO 已经通过镜像和配置审计，依然需要验证 App 内嵌页面、模型请求和双 VM 网络生命周期。[历史 Via 端到端记录](../artifacts/xkernel-dsh-npvm-20261208/browser/browser-replay-20261208/README.md) · [历史 Guest 网络记录](../artifacts/xkernel-dsh-npvm-20261208/browser/vm-network-20261208.md) · [本版镜像审计](../artifacts/integrated-iso-20261208/build-evidence/logs/finish.log)

历史 ABI 核查使用相同的 Guest 内核及根盘基底。基础 Bash、PTY 输入与缩放、文件监听和 DSH 内置搜索已获得实测证据。以下缺口仍影响部分 Agent 能力。[完整 ABI 核查与原始证据](../artifacts/xkernel-dsh-npvm-20261208/dsh-abi-audit/README.md)

| 依赖 | 已观察到的结果 | 对 DSH 的影响 |
| --- | --- | --- |
| Landlock 和 Bubblewrap | `landlock_*` 返回 `ENOSYS`。根盘没有 `bwrap`，历史临时补装后，DSH 的实际绑定挂载流程仍有路径错误。 | `read-only`、`workspace-write` 等受限 Shell 与相关 PTC 工作流尚未获得端到端验收。 |
| procfs 进程与终端字段 | 部分 `/proc` 节点或字段缺失，包括线程的 `syscall`、进程的 `mem` 和部分 `stat`、`fdinfo` 字段。 | 持续终端的前台程序、等待输入状态及部分资源统计可能不准。 |
| 系统服务和包 | 基底缺少 systemd、D-Bus 和系统 Git，Node 子进程可以退回 POSIX 进程组。 | 部分进程管理与 Git 差异工具受限。DSH 原生文件工具具备独立路径。 |
| 系统调用跟踪 | `PTRACE_TRACEME` 返回 `ENOSYS`。 | Guest 内 `strace` 无法用于完整枚举 DSH 的系统调用。 |

### 本版验收项目

安装与板测操作见[实机验收手册](validation.md)。

| 验收项 | 通过标准 |
| --- | --- |
| 冷启动与首次打开 App | Android 完成启动，Agent OS 与运行时都已安装。打开应用后，AVF 启动 x-kernel 并完成 DHCP、vsock 和 DSH 网页就绪。 |
| 页面、会话与模型 | WebView 显示 DSH。配置模型凭据后送出一条请求，查看流式输出完成。关闭并重新打开 App，确认能回到同一个 Guest 与会话。 |
| 通用网络 | 在两台 Guest 分别检查 IPv4 地址、默认路由和 DNS。各自访问一个可达的 HTTPS 服务，并确认租约分别对应不同虚拟网卡。 |
| 共存与回收 | V10 先启动和 x-kernel 先启动两种顺序都应通过。维持一台的 HTTPS 请求，停止另一台并观察连接和桥成员。最后一台退出后，检查 `avf_br0` 及对应 Tethering 下游是否回收。 |
| 第三方版本更新 | 从含兼容资产的公开发布标签更新。确认候选激活、状态和工作区仍可访问，并核对候选不合格时旧版本能够返回就绪。 |

已配置对应设备的 ADB 后，可以从开发机读取以下状态。`xkernel_vmctl status` 和 `console` 由具备控制权限的 Android 调用者执行，`console` 可读取串口缓存。

```sh
adb -s 10.42.27.18:5555 shell getprop sys.boot_completed
adb -s 10.42.27.18:5555 shell getprop init.svc.xkernel_vm_service
adb -s 10.42.27.18:5555 shell pm path com.kylinos.agentos
adb -s 10.42.27.18:5555 shell pm path com.kylinos.agentos.runtime
adb -s 10.42.27.18:5555 shell ls -1 /sys/class/net/avf_br0/brif
adb -s 10.42.27.18:5555 shell dumpsys tethering
```

示例使用 TCP 5555。如果设备使用其他连接方式，以 `adb devices` 中显示的序列号替换。两台 VM 都停止后，找不到 `brif` 目录与网桥已回收相符；可结合 Tethering 输出确认。串口若出现 `AGENT_OS_GUEST_DHCP_FAILED`、`AGENT_OS_GUEST_VSOCK_FAILED` 或 `AGENT_OS_GUEST_DSH_START_FAILED`，分别检查租约、vsock 和 DSH 启动。若串口已有 `AGENT_OS_GUEST_READY` 而模型请求失败，再检查 Guest 的 DNS、到模型端点的 TLS 和实际 API 响应。[Guest 串口标记](../guest/start.sh) · [DSH 探测代码](../guest/agentos-dsh.mjs) · [Android 产品验证说明](../android/product/README.md)
