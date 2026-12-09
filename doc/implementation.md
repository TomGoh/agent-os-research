# Agent OS 的实现与配置

麒麟 100 电脑上的 Android 是宿主系统。Android 桌面上的 Agent OS 应用通过系统服务启动 x-kernel 虚拟机，并显示虚拟机内 DeepSeek Harness（DSH）提供的网页。下文用到的组件名称、数据流和验收范围见[方案说明](README.md)和[实机验收手册](validation.md)。

## 谁创建虚拟机

应用首先通过 Binder 调用 Android 进程间接口。运行时服务验证调用方的签名权限、用户标识对应的包名和证书，再请求虚拟机管理服务启动实例。管理服务使用 Android 虚拟化框架（AVF）。AVF 中的 `virtmgr` 管理虚拟机生命周期，`crosvm` 提供磁盘、网卡等虚拟设备，并通过 Android 内核中的 XHyper 驱动运行虚拟机。[应用生命周期](../android/app/src/com/kylinos/agentos/MainActivity.java) · [运行时及调用校验](../android/runtime/src/com/kylinos/agentos/runtime/RuntimeService.java) · [虚拟机管理扩展](../android/product/patches/xkernel-vm-service-agent-os.patch)

| 安装在 Android 中的组件 | 部署位置与作用 |
| --- | --- |
| Agent OS 应用 | `/system_ext/app/AgentOs/AgentOs.apk`，包名 `com.kylinos.agentos`。提供操作入口和内嵌网页。 |
| Agent OS 运行时 | `/system_ext/priv-app/AgentOsRuntime/AgentOsRuntime.apk`，包名 `com.kylinos.agentos.runtime`。转发网页流量，查询状态和执行更新请求。 |
| 虚拟机管理服务 | `/system_ext/bin/xkernel_vm_service`。Android 初始化程序在系统启动完成时启动它，它随后等待应用发出请求。 |
| 虚拟机配置 | `/system_ext/etc/agent_os/xkernel_vm.json`。选择 `backend=avf` 和 `protection=none`，分配 2 个虚拟 CPU、2 GiB 内存并请求大页。包含共享存储的镜像设置 `share_android_storage: true`。 |

镜像审计从 Android 分区中读出了两份应用安装包。两者的签名证书与系统的 `framework-res.apk` 一致。管理服务根据上次启动记录与进程身份检查旧实例是否退出，再决定是否创建新实例。[Android 产品清单](../android/product/agent-os.mk) · [分区审计程序](../artifacts/integrated-iso-20261208/audit-android.sh) · [虚拟机配置](../android/product/xkernel_vm.json)

启动时，虚拟机内的 BusyBox 初始化程序运行 `start.sh`。脚本先根据 x-kernel 的挂载结果设置共享工作区，最多等待 35 秒取得网络租约，再最多等待 10 秒建立与宿主系统的套接字连接。随后脚本清除历史环境中用于代理访问的变量并启动 DSH，域名解析和模型请求使用虚拟机的系统网络。`udhcpc` 会持续按租约期限续租。[启动脚本](../guest/start.sh) · [网络配置脚本](../guest/dhcp-hook.sh)

虚拟机管理服务在 120 秒内等待串口就绪标记，停止超时为 30 秒，资源回收观察窗口为 10 秒。修订后的安装镜像使用内核启动参数 `panic=-1 console=ttyS0 loglevel=warn`。此前的 `loglevel=4` 在 x-kernel 中会开启调试日志，同步输出大量串口日志曾使启动超过就绪期限。Android 开启的透明大页策略为 `enabled=madvise`、`shmem_enabled=advise`，并让 2 MiB 共享内存大页继承该设置。是否实际分配了大页，需要读运行时的内存统计。[成品启动配置](../artifacts/integrated-iso-20261208/build-evidence/receipts/android/xkernel_vm_service.rc) · [宿主内核的大页设置](../artifacts/integrated-iso-20261208/build-evidence/receipts/android/init.pd2508.rc) · [启动超时记录](../artifacts/integrated-iso-20261208/board-fix-20261208/timed-start-2049.txt)

## 网页和控制请求怎样传递

`127.0.0.1` 是回环地址，只指收到该请求的系统自己。Android 和虚拟机有独立的网络环境，因此两端可以分别监听自己的 `127.0.0.1`。运行时用虚拟套接字（`AF_VSOCK`）连接这两个环境。虚拟套接字使用虚拟机实例编号和端口寻找对端，网页连接与出口网卡的 IP 地址相互独立。

| 连接 | 内容及实际去向 |
| --- | --- |
| Android 的 `127.0.0.1:13080` | 内嵌网页向运行时发出 HTTP 和 WebSocket 请求。运行时通过虚拟机内的 `vsock 3091` 转发到其本机监听的 DSH `127.0.0.1:3090`。 |
| 虚拟机的 `vsock 3092` | 运行时逐行发送 `STATUS`、`ENTRY` 或 `UPDATE`，读取虚拟机返回的 JSON。它们分别用于查询状态、取得登录入口和更新 DSH。 |
| 虚拟机的 `eth0` | DSH 调用模型服务、查询发行包或访问其他外部网络时，由虚拟机网络栈通过虚拟网卡发包。 |

虚拟机管理服务只允许打开当前 Agent OS 实例的 `3091` 和 `3092`，并在连接前后核对实例是否已经换代。连接完成后，服务把文件描述符交给运行时读写。虚拟机的中继只接收来自宿主系统编号 `2` 的连接。Android 上用于运维的 `10.42.27.18` 属于电脑的外部网络接口。[实例端口授权](../android/product/patches/xkernel-vm-service-agent-os.patch) · [Android 控制客户端](../android/runtime/src/com/kylinos/agentos/runtime/GuestControl.java) · [虚拟机内中继](../guest/vsock-relay.c)

DSH 启动时检查三类响应。匿名访问返回 `401`。使用当前 DSH 进程生成的登录令牌时，服务设置会话 Cookie 并返回 `303` 重定向。浏览器带着 Cookie 再请求时，应收到 `200` 和网页。通过后才输出 `AGENT_OS_GUEST_READY`。网页显示组件只允许访问指定的 Android 本机地址，保留 JavaScript 与网页存储，关闭文件访问、内容访问、混合内容和第三方 Cookie。[就绪检查](../guest/agentos-dsh.mjs) · [网页显示组件配置](../android/app/src/com/kylinos/agentos/DshWebView.java)

网页登录和模型认证发生在不同连接中。DSH 生成的登录令牌用于建立 Android 内嵌网页的会话。用户录入的模型密钥由虚拟机内的 DSH 使用，用于认证它自己发向模型服务的 HTTPS 请求。排查 HTTP `401` 时，应先看响应来自 Android 本机网页入口，还是来自外部模型服务。

Android 网页中继最多处理 32 个并发连接，空闲期限为 120 秒，单次写入期限为 8 秒。虚拟机中继最多处理 48 个连接，网页连接与控制连接的空闲期限分别为 300 秒和 10 秒。控制客户端的交互期限为 2.2 秒，响应上限为 4 KiB。当前虚拟机的网页配置关闭了 HTTP 和 WebSocket 压缩。[Android 网页中继](../android/runtime/src/com/kylinos/agentos/runtime/WebRelay.java) · [控制客户端](../android/runtime/src/com/kylinos/agentos/runtime/GuestControl.java) · [网页兼容配置](../guest/web-compat.yml)

## 共享网桥怎样建立和回收

产品通过构建开关 `RELEASE_AVF_ENABLE_VM_BRIDGE_NETWORK` 启用共享网桥。每台联网的虚拟机都看到一块 `virtio-net` 虚拟网卡。Android 中的网络辅助服务 `vmnic` 为该虚拟机创建一个 TAP 软件接口。`virtmgr` 按实例编号为接口命名，并把打开的接口交给 `crosvm`，由它在虚拟网卡和 TAP 之间收发以太网帧。所有已联网的虚拟机各用一个 TAP，并把它加入 Android 中的 Linux 网桥 `avf_br0`。[共享网桥原始实现](../artifacts/integrated-iso-20261208/304900-ps4.patch) · [启用共享网桥的编译开关](../artifacts/integrated-iso-20261208/304899-ps3.patch)

Android 把网桥登记为网络共享服务（Tethering）的内部接口。服务从一个地址池发放不同的 IPv4 地址、内部网关和域名服务器。x-kernel 取得租约后，启动脚本更新自己的接口地址、默认路由和 `/etc/resolv.conf`。V10 的 NetworkManager 配置同样选择自动获取 IPv4 地址。电脑办公网的静态配置保存在 Android 的物理网卡上，虚拟机的地址申请在网桥内部完成。[多地址共享与成员管理补丁](../android/product/patches/virtualization-agent-os-bridge.patch) · [x-kernel 的地址配置](../guest/dhcp-hook.sh) · [V10 磁盘与网络配置核对](../artifacts/integrated-iso-20261208/README.md)

虚拟机访问外网时，数据依次经过虚拟网卡、该虚拟机的 TAP、网桥、Android 的网络共享服务和物理网卡。Android 在共享出口做 IPv4 网络地址转换（NAT）。外部连接使用宿主系统的出口地址，响应按地址转换的连接记录送回发起请求的虚拟机。两台虚拟机共享二层网桥与出口带宽。本次验收覆盖经 Android 上游可达的 IPv4 服务。

以一次装机测试为例，x-kernel 虚拟机访问 GitHub 时，先把数据包交给默认网关 `172.16.221.47`。这就是 Android 在 `avf_br0` 上的地址。Android 转发时使用物理网卡上配置的 `10.42.27.18`，再由办公网网关 `10.42.27.253` 继续转发。虚拟机内的模型请求也使用这条路径。V10 使用同一个内部网关，同时拥有自己的虚拟机地址。退出 V10 时，系统回收它的虚拟网口和连接。[地址、路由和桥成员实测](../artifacts/integrated-iso-20261208/board-r2-install-20261208/r2-cold-bridge-dual-and-exit.txt)

### 网卡地址和网关地址

| 地址 | 配置方法 | 在哪一步生效 |
| --- | --- | --- |
| 每台虚拟机网卡的 MAC | 开启共享网桥时，由 `virtmgr` 根据实例编号生成本地管理单播地址，再传给 `crosvm`。 | 虚拟机发送 DHCP 地址请求以及后续以太网数据时，该值用作源地址。 |
| 共享网桥本身的 MAC | `vmnic` 创建新桥后读取内核生成的地址，改变末字节中的一位，再把改过的地址写入网桥。 | 在网络共享启动前初始化网桥的本地转发表项。内核标记 `NET_ADDR_SET`，增删虚拟网口时继续使用相同的桥地址。 |

首版中，x-kernel 未协商 `VIRTIO_NET_F_MAC` 时回退到全零地址。Virtio 规范建议这种情况下由驱动使用本地管理地址。Android 在创建网卡时显式传入有效 MAC，可以兼容当前内核。网桥自身的地址则必须在创建时写入一个不同的值，才能触发该内核初始化本地转发表项。隔离试验中，写回相同地址时单播探测没有收到应答。改一个末位再写入时，单播收发通过，移除端口也没有改变桥地址。[Virtio 规范第 5.1.4.2 节](https://docs.oasis-open.org/virtio/virtio/v1.3/virtio-v1.3.html) · [虚拟网卡 MAC 配置](../android/product/patches/virtualization-agent-os-bridge-mac.patch) · [网桥 MAC 配置](../android/product/patches/virtualization-agent-os-bridge-address.patch) · [新桥的隔离试验](../artifacts/integrated-iso-20261208/board-fix-20261208/cold-bridge-changed.txt)

第一台虚拟机申请联网时，Android 创建网桥并启动共享，最长等待共享服务回调 8 秒。后续虚拟机只接入各自的 TAP。正常退出只移除退出实例的 TAP。服务读取 `/sys/class/net/avf_br0/brif`，确认空桥后再停止共享并删除网桥。读取出错时，服务保留网桥。异常退出时，内核会随最后一个文件描述符关闭而回收非持久 TAP。后台线程每 3 秒检查一次成员变动，互斥锁保护桥成员和生命周期的更新。[共享桥追加补丁](../android/product/patches/virtualization-agent-os-bridge.patch)

### 为什么还需要一条 SELinux 权限评审

`vmnic` 通过 ioctl 把网络控制命令交给 Linux 内核。Linux 的网络管理能力 `CAP_NET_ADMIN` 允许它管理网卡，Android 的强制访问控制机制 SELinux 还会逐项检查相应的 ioctl。原有规则已覆盖普通 TAP 管理和改变接口状态。共享网桥需要额外的四项操作，用于建立和删除网桥，以及加入和移出 TAP。固定桥地址需要两项操作，用于读取和写入桥 MAC。配套策略仅在虚拟机网络和共享桥功能均启用时，向 `vmnic` 自己的 UDP 控制套接字授权这六个 ioctl。[固定桥地址的代码评审](https://code.kylinos.cn/c/2030/kylin100/platform/packages/modules/Virtualization/+/363013) · [配套权限评审](https://code.kylinos.cn/c/2030/kylin100/platform/system/sepolicy/+/363012) · [编译后权限回读](../artifacts/integrated-iso-20261208/bridge-gerrit/build-summary.txt)

## Android 共享目录怎样接入虚拟机

### Android 侧导出

`share_android_storage` 缺省为 `false`。安装镜像的实例配置显式设为 `true`，虚拟机服务只在 `backend=avf` 且 `protection=none` 时接受这个设置。创建虚拟机时，服务通过 AVF 的 `crosvmExtraArgs` 传入 `--shared-dir=/storage/emulated/0:sl-shared:type=p9`。路径固定为用户 0 的内部共享存储，导出标签为 `sl-shared`。Android 初始化程序将 `everybody` 加入虚拟机服务的附加组，使启动链能够通过 Android 现有的 FUSE 存储入口访问 `/storage`。文件操作由 `crosvm` 的 9P 服务端在 Android 上执行。[服务与初始化组补丁](../android/product/patches/xkernel-vm-service-android-share.patch) · [成品实例配置](../artifacts/xhyper-shared-workspace-iso-20261209/xkernel_vm.json) · [权限实测](../artifacts/xkernel-shared-storage-20261209/android-storage-permission.txt)

### x-kernel 侧挂载和 DSH 入口

1. `agentos` 分支的 ARM64 配置解析出 `KFEAT_FS_9P=y` 与 `KFEAT_DRIVER_VIRTIO_9P=y`。本镜像提供一块标签为 `sl-shared` 的 Virtio-9P 设备。初始化文件系统时，x-kernel 使用这块设备创建 9P 客户端，发送 `TVERSION` 协商 `9P2000.L`，再以 `TATTACH` 取得指向导出根目录的 9P 句柄。挂载完成后，Guest 对 `/mnt/hostshare` 的文件操作可以通过这个客户端访问 Android 导出。[x-kernel 挂载实现](https://gitee.com/jose47/x-kernel/blob/c91881093bf4bdc484883c6090a92c05612c90e9/fs/boot/src/lib.rs) · [协议客户端](https://gitee.com/jose47/x-kernel/blob/c91881093bf4bdc484883c6090a92c05612c90e9/net/9p/src/client.rs)
2. `guest/start.sh` 从 `/proc/mounts` 检查 `/mnt/hostshare` 是否确实挂载了 `9p`，再将它绑定挂载到 `/mnt/sl-shared`。脚本在 Guest 主目录 `/root` 创建 `Android` 符号链接，指向这个挂载点。DSH 目录选择器从 Guest 主目录打开，因此能从列表进入同一份共享存储。`AGENTOS_WORKSPACE` 未设置时，脚本将它设为 `/mnt/sl-shared`，供 DSH 管理器启动初始版本时选作工作区。[启动脚本](../guest/start.sh) · [DSH 管理器](../guest/agentos-dsh.mjs) · [目录选择器实测](../artifacts/xkernel-shared-storage-20261209/workspace-picker.txt)
3. 共享设备缺失或内核挂载失败时，内核记录原因并继续启动。启动程序只有在检测到有效共享挂载时才设置共享工作区。未指定其他路径时，DSH 初始版本使用实例盘中的 `/root/dsh-workspace`。正常共享启动可检查串口的 `AGENT_OS_GUEST_SHARED_PICKER_ENTRY` 和 `AGENT_OS_GUEST_SHARED_WORKSPACE`，后者对应由启动程序设置默认路径的情况。[无共享设备的启动测试](../artifacts/xkernel-shared-storage-20261209/without-share.txt) · [共享目录验收步骤](validation.md#检查-android-共享工作区)

### 一次文件请求怎样往返

DSH 打开共享目录里的 `Documents/notes.txt` 时，Guest 文件系统把路径解析转交给 9P 客户端。需要查找 Android 文件时，客户端发送 `TWALK`，从已有目录句柄逐段查找，再用 `TLOPEN` 打开文件。`TREAD` 携带要读取的偏移和长度，`TWRITE` 携带偏移和要写入的字节。x-kernel 的 Virtio-9P 驱动把编码后的请求缓冲区和用于接收结果的缓冲区提交给 virtqueue（虚拟设备的共享队列）。Android 上 `crosvm` 的 9P 服务端处理请求，在导出的目录内执行文件操作，再通过该队列返回文件内容、写入长度或错误。上层应用通过普通文件接口收到结果。[x-kernel 9P 客户端](https://gitee.com/jose47/x-kernel/blob/c91881093bf4bdc484883c6090a92c05612c90e9/net/9p/src/client.rs) · [Virtio-9P 驱动的请求和完成处理](https://gitee.com/jose47/x-kernel/blob/c91881093bf4bdc484883c6090a92c05612c90e9/drivers/devices/virtio/src/virtio_9p.rs)

新建普通文件使用 `TLCREATE`，这条请求会把传入的目录句柄变成打开后的文件句柄。客户端先复制目录句柄，再用副本创建文件，保留原句柄供后续目录操作。早期实现用 `TMKNOD` 创建普通文件，Android 的 9P 服务端拒绝该请求，当时已有文件可以读写，新建普通文件失败。[创建文件的测试记录](../artifacts/xkernel-shared-storage-20261209/README.md#x-kernel-的实现)

网页和控制请求使用各自的 vsock 端口，外部 HTTPS 使用虚拟网卡和共享网桥，文件操作使用 Virtio-9P 的设备队列。V10 通过独立的 Virtio-FS 导出访问 Android 的部分目录。两台虚拟机在共享范围重叠处访问的是同一份 Android 文件。[共享文件链路图](README.md#android-文件怎样成为工作区) · [V10 实际挂载点](../artifacts/xkernel-shared-storage-20261209/v10-shared-mounts.txt)

## 磁盘和软件更新

虚拟机使用两块虚拟盘。第一块是 `8 MiB` 的只读占位盘 `/system_ext/etc/agent_os/dummy.img`。第二块是可写的系统盘。首次创建时，管理服务把 `/system_ext/etc/agent_os/rootfs.img` 复制到 `/data/misc/agent_os_vm/rootfs.img`，写完后通过重命名启用该文件。启动后的虚拟机使用第二块盘上的文件系统。更新 Android 后能否重用实例盘，取决于安装流程是否保留数据分区。[虚拟机配置](../android/product/xkernel_vm.json)

| 虚拟机内的路径 | 保存的内容 |
| --- | --- |
| `/opt/agent-os/guest` | 启动程序、网络配置脚本、DSH 管理器和虚拟套接字中继。 |
| `/opt/deepseek-harness` | 随安装镜像交付的初始 DSH 软件。 |
| `/root/.dsh` | 初始版本的 DSH 用户状态及配置，包括用户后来录入的模型配置。 |
| `/root/dsh-workspace` | 未开启 Android 存储共享时的默认工作目录。 |
| `/mnt/sl-shared`、`~/Android` | 同一份 Android 共享存储的两个访问路径。文件保存在宿主系统的 `/storage/emulated/0`。 |
| `/run/agent-os` | 本次启动期间使用的就绪标记和控制套接字。 |
| `/var/lib/agent-os` | 下载的发行包、版本专用的数据目录以及 `active.json` 中的激活版本记录。 |

更新入口接收公开的 GitHub 仓库 HTTPS 地址和发布标签。发布需要包含 `agentos-dsh-linux-arm64.tar.gz`，其 `agentos-release.json` 记录架构标识 `linux-arm64-glibc`、清单版本 `1`、提交和标签。管理器核对 GitHub 发布附件的 SHA-256、大小、标签指向的提交和包内清单。候选版本先在临时数据目录和临时工作区启动。通过网页与登录检查后，管理器复制现有 DSH 用户状态，带原工作区再次验证候选版本，再更新活动版本记录。失败时恢复旧版本服务。真正的模型调用和工具能力需要单独复测。[发行包检查](../guest/releases.mjs) · [版本切换和失败恢复](../guest/agentos-dsh.mjs) · [发行包组装](../tools/package-dsh-release.sh)

## 兼容性与复现资料

x-kernel 虚拟机内核采用 ARM64。源码以上游提交 `3652798b5c1d` 为基础，叠加适配提交 `fa9445c2e` 和 `7745e7a57`。后一提交调整虚拟设备使用的共享内存映射，保持宿主系统与虚拟设备对共享数据的缓存一致性。包含共享存储的镜像从此基础上的 `agentos` 分支提交 `c91881093bf4` 构建，内核配置包含 PCI 虚拟块设备、网卡、虚拟套接字和 9P 文件设备。根盘从 `starry-test-harness` 发布的 Debian/glibc 镜像派生，构建时加入 Node.js、DSH 及本项目的启动程序。[DMA 适配与内核构建](../artifacts/xkernel-dsh-npvm-20261208/rebase/README.md) · [共享存储镜像输入](../artifacts/xhyper-shared-workspace-iso-20261209/README.md#固定构建输入) · [根盘的来源与生成步骤](README.md#x-kernel-虚拟机的系统盘和内核)

历史测试已验证基础 Bash、伪终端输入和缩放、文件监听及 DSH 内置搜索。x-kernel 对 Linux 调用接口的支持仍在完善。下表保留各项限制产生的实际影响。[Linux 接口核查与原始证据](../artifacts/xkernel-dsh-npvm-20261208/dsh-abi-audit/README.md)

| 依赖 | 已经看到的现象和实际影响 |
| --- | --- |
| Landlock 和 Bubblewrap 命令隔离 | `landlock_*` 返回 `ENOSYS`。临时补装 `bwrap` 后，DSH 的绑定挂载流程仍遇到路径错误。只读和限定工作区写入的 Shell 隔离模式仍需验收。 |
| `/proc` 提供的进程及终端信息 | 部分线程调用、进程内存和描述符字段缺失，持续终端的前台进程、等待输入状态和资源统计可能偏差。 |
| 系统服务和 Git | 根盘缺少 systemd、D-Bus 和系统 Git。Node.js 子进程可使用 POSIX 进程组。部分系统进程管理和 Git 差异工具受限。 |
| 系统调用跟踪 | `PTRACE_TRACEME` 返回 `ENOSYS`，影响在虚拟机中用 `strace` 追踪系统调用。 |

编译机以 `pt-pd2508-starkylin2.0_dev` 的固定源码清单为起点，使用 XFS 的写时复制能力建立独立工作树，复用原 Android 编译输出，以 `pd2508-bp4a-userdebug` 为构建目标。修订版的 XHyper 安装项使用新 Android 动态分区镜像 `super.img`，其中打包应用、管理服务和虚拟机所需文件。XHyper 启动文件、Android 宿主内核、`crosvm` 二进制和 V10 虚拟磁盘均与选定基线核对过。双入口同时携带原 pKVM 对照安装包。进行性能对比时，以固定的对照安装介质作为基线来源。[固定源码清单](../artifacts/integrated-iso-20261208/frozen-aosp-manifest.xml) · [镜像来源](../artifacts/integrated-iso-20261208/frozen-android-provenance.json) · [构建与重构记录](../artifacts/integrated-iso-20261208/mac-fix/README.md)

原网络验收镜像已有冷启动、两台虚拟机并发 HTTPS 和 V10 退出后 x-kernel 持续联网的实装证据。共享存储镜像在保留这些网络组件的单入口基底上，只在 `super.img` 内更新 `system_ext_a`，随后读回核对服务、内核、配置、根盘和引导菜单。共享功能已有临时部署的实机读写证据，成品 ISO 的装机复测另行记录。[网络实装验收记录](../artifacts/integrated-iso-20261208/board-r2-install-20261208/README.md) · [共享存储镜像的校验与交付](../artifacts/xhyper-shared-workspace-iso-20261209/README.md) · [验收手册](validation.md)
