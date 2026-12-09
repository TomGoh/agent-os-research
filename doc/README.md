# 在麒麟 100 上运行 DeepSeek Harness

用户在麒麟 100 的 Android 桌面打开 **Agent OS**，就能看到 DeepSeek Harness 的对话界面。DeepSeek Harness（简称 DSH）是一个可以调用模型、读写工作区文件和执行工具的助手。它的服务和工具都在一台运行 x-kernel 的虚拟机里执行。用户在界面中配置有效的模型密钥后，可以向模型发起对话。电脑上原有的 V10 Linux 桌面虚拟机也可以同时联网。

项目验证三项能力。第一，用 x-kernel 运行 DSH，并把虚拟机里的网页呈现在 Android 桌面。第二，让两台虚拟机共用电脑的外部网络，并独立启停。第三，让 DSH 直接以 Android 的共享存储作为工作区，在两个系统中读写同一份文件。

## 电脑上运行了哪些系统

电脑启动后，用户首先进入麒麟 100 的 Android 系统。Android 管理应用和网络，并为虚拟机提供服务，因此下文称它为**宿主系统**。XHyper 是在底层运行虚拟机的虚拟化软件。Android 的虚拟化服务在它之上创建虚拟机、分配内存和挂载磁盘。

| 用户看到的入口 | 入口打开后的系统和程序 |
| --- | --- |
| Android 桌面的 **Agent OS** | 应用启动 x-kernel 虚拟机，并把虚拟机内 DSH 提供的网页嵌入窗口。x-kernel 提供运行 Linux 程序所需的系统接口。 |
| Android 桌面的 **OS 之 OS** | 原有的虚拟机管理应用启动麒麟 V10 Linux 桌面。下文称它为 **V10 虚拟机**。 |

![麒麟 100 电脑、Android 宿主系统、Agent OS 和虚拟机的关系](architecture.svg)

Agent OS 采用 XHyper 的**非保护虚拟机**配置。包含共享存储的安装镜像提供唯一的 `Install Kylin 100 (XHyper with Agent OS)` 安装项。原有双入口对照镜像另带 pKVM 安装项，供基线比较使用。[共享存储镜像交付记录](../artifacts/xhyper-shared-workspace-iso-20261209/README.md) · [安装与实机验收](validation.md)

## 打开应用后发生什么

1. Android 开机完成时启动虚拟机管理服务。用户第一次打开 **Agent OS** 时，应用才请求这个服务启动 x-kernel 虚拟机。若同一台虚拟机已经运行，应用会查询它的状态。
2. x-kernel 在启动时挂载可用的共享存储。虚拟机启动程序设置工作区入口，取得上网所需的地址，准备与 Android 通信的本机通道，然后启动 DSH。DSH 服务通过本地网页及登录检查后，虚拟机向 Android 报告就绪。
3. Agent OS 使用内嵌的网页显示组件（WebView）打开 DSH。用户在这个窗口里录入模型密钥、创建会话或选择工作区。关闭窗口时，Android 的管理服务继续运行虚拟机。需要回收虚拟机内存时，可以在应用中选择停止。

![从打开 Agent OS 到准备共享工作区和显示 DSH 网页的过程](startup.svg)

## 一条对话怎样到达模型并返回

这里涉及**本机网页通道**和**虚拟机外网通道**。它们各有用途，因此排查时应先判断是网页打不开，还是网页已打开但模型没有回复。

1. **应用把消息交给 DSH。** 用户在窗口里按下发送后，网页请求先到 Android 本机地址 `127.0.0.1:13080`。Android 的转发程序通过一种连接宿主系统和虚拟机的套接字（vsock），把请求送入这台 x-kernel 虚拟机。虚拟机内的转发程序再把请求交给 DSH 的 `127.0.0.1:3090`。这两个 `127.0.0.1` 分别指 Android 自己和虚拟机自己。
2. **DSH 通过虚拟网卡访问模型。** DSH 在虚拟机内向配置的模型服务发起 HTTPS 请求。数据从虚拟机的网卡进入 Android，再经 Android 的网络共享服务和电脑的物理网卡送到外部网络。模型密钥由用户在 DSH 中配置，DSH 使用它向模型服务认证。
3. **模型回复沿两段路径返回。** 外部服务的回复先经过 Android 的物理网卡和网络共享服务，再回到发出请求那台虚拟机里的 DSH。DSH 生成网页可以显示的回复，应用窗口通过原来的本机通道收到内容并显示。

![对话往返经过的网页和网络通道、DSH 读写工作区经过的共享文件通道](data-flow.svg)

Android 还通过另一条套接字连接查询 DSH 是否就绪、取得网页登录入口和请求更新。网页打开说明本机通道与 DSH 服务可以工作。模型回复成功还需要虚拟机能访问模型服务，并且用户配置的凭据有效。[端口、登录与数据保存细节](implementation.md#网页和控制请求怎样传递)

## Android 文件怎样成为工作区

DSH 的窗口显示在 Android 桌面上，实际打开、读取和修改文件的是 x-kernel 虚拟机里的 DSH 进程。虚拟机有自己的盘和目录，Android 文件管理器里的 `Documents` 起初并不在这块盘上。共享存储让虚拟机能像打开本地文件一样，读写保存在 Android 上的原文件。

1. **Android 选定共享范围。** Android 文件管理器里的内部共享存储对应用户 0 的 `/storage/emulated/0`，包括 `Documents`、`Download` 和 `DCIM`。启动 Agent OS 虚拟机时，管理服务通过 Android 虚拟化框架（AVF）把这个路径交给负责提供虚拟设备的 `crosvm`。`crosvm` 将这个目录作为共享的根，Android 应用自己的私有目录位于这个范围之外。
2. **虚拟机把共享目录接入自己的文件系统。** x-kernel 找到 `crosvm` 提供的文件设备，两端约定怎样发送“列目录”“读文件”“写文件”之类的请求。这套请求格式叫 **9P**。**Virtio** 是两端交换这些请求和结果的虚拟设备接口。连接就绪后，x-kernel 把共享目录接到 `/mnt/hostshare`。启动脚本再用绑定挂载，在 `/mnt/sl-shared` 打开访问同一目录的第二个路径。
3. **DSH 把共享路径显示为工作区。** DSH 的「添加工作区」从虚拟机主目录开始。启动脚本在这里创建名为 **Android** 的链接，打开它就会进入 `/mnt/sl-shared`。用户可以选择整个共享目录或其中一个子目录。共享可用且未另外指定路径时，DSH 默认使用 `/mnt/sl-shared`。共享不可用时，DSH 仍可使用实例盘内的本地工作目录。
4. **Android 读写原文件，结果返回虚拟机。** 例如 DSH 打开 `Documents/notes.txt` 时，x-kernel 把查找、打开和读取请求通过这个虚拟设备交给 `crosvm`。`crosvm` 从 Android 原目录取出文件内容，沿同一设备返回给 x-kernel。保存改动时，`crosvm` 写入 `/storage/emulated/0/Documents/notes.txt`，所以 Android 文件管理器可以直接打开修改后的文件。打开目录选择器的网页请求使用[上一节的本机网页通道](#一条对话怎样到达模型并返回)，读取文件本身使用下图中的文件设备。

![Android 共享工作区链路。从 Android 的 /storage/emulated/0 经 crosvm 和 Virtio-9P 到 x-kernel 的 /mnt/hostshare，再通过绑定挂载和主目录 Android 链接提供给 DSH。](shared-workspace.svg)

图中的 `everybody` 是 Android 给虚拟机服务的附加组，用于访问 `/storage` 下由 FUSE 提供的共享目录。FUSE 是 Android 在这一层提供目录访问的文件系统接口。图下方的三个文件路径对应 Android 上的同一份 `notes.txt`。

[挂载、权限与协议细节](implementation.md#android-共享目录怎样接入虚拟机) · [选择器实机记录](../artifacts/xkernel-shared-storage-20261209/workspace-picker.txt)

V10 通过另一套名为 Virtio-FS 的文件设备共享若干 Android 目录。在实机上，V10 的 `/mnt/sk-shared/文档` 与 Agent OS 的 `/mnt/sl-shared/Documents` 对应 Android 上的同一个 `Documents` 目录。实测中，V10 从自己的挂载点读回了 Android 和 x-kernel 创建的文件。[V10 挂载点](../artifacts/xkernel-shared-storage-20261209/v10-shared-mounts.txt) · [文件读回](../artifacts/xkernel-shared-storage-20261209/v10-read-shared-files.txt)

## 两台虚拟机怎样同时联网

Android 为每台虚拟机创建一个独立的宿主机虚拟网口（TAP）。这些网口接入同一个软件网桥 `avf_br0`。可以把这个网桥理解为 Android 内部的一台软件交换机。Android 的网络共享服务把它接到电脑的外部网络，并为两台虚拟机分别分配地址、默认网关和域名服务器。

例如，本次在实机上，x-kernel 和 V10 分别得到 `172.16.221.10` 和 `172.16.221.11`，它们的内部网关都是 `172.16.221.47`。电脑自己仍使用办公网配置的静态地址 `10.42.27.18`，办公网网关是 `10.42.27.253`。虚拟机的自动地址分配由 Android 在内部完成，因此办公网网关无需提供 DHCP（自动分配 IP 地址的协议）。这些地址来自一次实测，其他设备和后续启动会按当时的网络配置分配地址。[装机后网络回读](../artifacts/integrated-iso-20261208/board-r2-install-20261208/r2-cold-bridge-dual-and-exit.txt) · [电脑的静态路由](../artifacts/integrated-iso-20261208/board-start-20261208/upstream.txt)

![两台虚拟机各自接入 Android 的共享网桥，同一台电脑的应用可另通过本机通道访问 DSH](network.svg)

### 为什么网卡和网桥都要有稳定的地址

网卡的 MAC 地址用于在同一段以太网内识别收发双方。修订后的安装镜像在这里处理两个不同位置的地址。

- **每台虚拟机的网卡有自己的地址。** 首版中，x-kernel 在设备没有提供 MAC 时用了全零地址。Android 的网桥丢弃了它发出的地址申请。修订后的 Android 虚拟化服务在创建网卡时，为每台虚拟机提供一个有效且不同的 MAC。
- **虚拟机看到的网关也有自己的地址。** 关闭 V10 时，Android 会从网桥拔掉 V10 对应的虚拟网口。如果网桥跟着改变 MAC，另一台虚拟机会暂时继续向旧地址发包。修订后的服务在启用网络共享之前就为网桥设置地址，并在这座网桥存在期间保持该值。

建桥和设置地址都是 Android 系统服务执行的内核操作。Android 的 SELinux 策略需要允许该服务调用对应的网络控制接口。因此，固定网桥地址的代码评审还配有一项范围明确的权限评审。[网络实现与权限配置](implementation.md#共享网桥怎样建立和回收) · [网桥地址变更的实测](../artifacts/integrated-iso-20261208/board-fix-20261208/xkernel-bridge-mac-recovery.txt)

## 会话、工作区和更新保存在哪里

安装镜像提供一份虚拟机磁盘模板。首次启动时，Android 从模板创建一个可写的磁盘文件。DSH 使用这个磁盘保存用户会话、模型配置、软件版本和虚拟机内的本地工作区文件。共享工作区内的文件保存在 Android 的原目录。重新打开应用或正常重启电脑时，管理服务继续使用原实例盘。重新安装系统时，数据能否保留取决于安装方式是否保留相应的 Android 用户数据。

在更新界面选择兼容的 DSH 发行包后，虚拟机会先在单独的目录安装并试运行。通过网页检查后，管理程序将当前设置复制到新版本的数据目录，再切换活动版本。更新过程中网页服务会重启，原工作区路径继续沿用。换用一个兼容的发行包通常可以继续使用现有 Android 应用。[磁盘路径及发行包要求](implementation.md#磁盘和软件更新)

## 安装镜像里的产物从哪里来

### x-kernel 虚拟机的系统盘和内核

`rootfs.img` 是虚拟机的系统盘模板。它是一份 ARM64 ext4 磁盘文件，里面有 Linux 用户空间、Node.js 和 DSH。构建分三步。

1. **取用已发布的 Linux 系统盘。** 从 Gitee 上 `openkylin/starry-test-harness` 的 `rootfs-v20261120` 发行版下载 `xkernel-rootfs-glibc-aarch64.img.xz`，核对 SHA-256 后解压。Debian/glibc 用户空间已由上游编入这份镜像。发布标签对应提交 `daf99804637a`，下载脚本取自 `8edecd333e64`。构建在磁盘副本中保留 BusyBox 初始化程序、Bash、网络工具和 CA 证书，并移除 glibc 编译测试和 LTP 测试套件。[上游镜像清单](../artifacts/xkernel-dsh-npvm-20261208/rootfs/upstream-release/xkernel-rootfs-glibc-aarch64.img.manifest.toml) · [根盘重建步骤](../artifacts/xkernel-dsh-npvm-20261208/rootfs/README.md)
2. **装入 DSH 和运行环境。** Node.js 使用官方 Linux ARM64 glibc 发行包 `24.22.3`。DSH 使用 npm 上发布的 `@deepseek-ai/dsh@0.2.3-alpha.4`，按 Linux ARM64/glibc 安装依赖并保留锁文件。本仓库的 DSH 子模块固定在 fork 的同版本源码提交 `da0d9842537f`。组装完成后，构建机在该磁盘的库环境中实际运行 Node.js 和 DSH，核对版本。[运行环境清单](../artifacts/xkernel-dsh-npvm-20261208/rootfs/runtime-manifest.toml) · [组装日志](../artifacts/xkernel-dsh-npvm-20261208/rootfs/output/assemble.log)
3. **生成供 Android 安装的模板。** 在上一步的磁盘副本中加入本仓库 `guest/` 内的启动脚本、DHCP 配置脚本和 DSH 管理程序，并让 BusyBox 启动时运行这些程序。虚拟套接字中继的源码是 `guest/vsock-relay.c`。当次构建传入预先编译的 ARM64 静态中继，重建脚本也可以用交叉编译器直接生成它。脚本写盘后逐文件读回，并通过 ext4 一致性检查。Android 将这份模板装进 `system_ext` 分区，首次启动虚拟机时据此创建可写的实例盘。[中继源码](../guest/vsock-relay.c) · [模板生成脚本](../tools/prepare-android-payload.sh) · [当次构建调用](../artifacts/integrated-iso-20261208/build-evidence/payload-build.sh)

虚拟机启动用的 `kernel.bin` 单独从 x-kernel 源码编译。用于网络验收的镜像基于上游 `3652798b5c1d` 和两笔 DMA 适配，编译提交为 `7745e7a57ec2`。包含共享存储的镜像进一步采用 `agentos` 分支提交 `c91881093bf4`，包含 9P 文件创建修复、可选挂载和 ARM64 配置。该镜像从前一版的干净根盘模板生成新模板，加入共享工作区启动程序。安装镜像还带一个脚本生成的 8 MiB 全零占位盘 `dummy.img`，系统盘接在占位盘之后。[原内核构建记录](../artifacts/xkernel-dsh-npvm-20261208/rebase/README.md) · [共享存储镜像的构建输入与读回校验](../artifacts/xhyper-shared-workspace-iso-20261209/README.md#固定构建输入)

### Android、XHyper 和 V10 虚拟机

最初的集成镜像以已冻结的麒麟 100 普通版双入口对照 ISO 为底座。Android 源码固定在 `pt-pd2508-starkylin2.0_dev` 的一份版本清单上。编译机建立独立检出并复用原构建缓存，叠加应用、虚拟机服务和网络补丁，按 `pd2508-bp4a-userdebug` 构建。集成结果进入 `super.img`，这个镜像容纳 Android 的多个系统分区。包含共享存储的镜像复用已校验的单入口版本，更新 `super.img` 中的 `system_ext_a`，其中包含支持共享的虚拟机服务、启动配置、x-kernel 内核和根盘模板。[固定源码清单](../artifacts/integrated-iso-20261208/frozen-aosp-manifest.xml) · [产品集成脚本](../artifacts/integrated-iso-20261208/stage-product.sh) · [共享存储镜像构建](../artifacts/xhyper-shared-workspace-iso-20261209/README.md#在-wsl-重建-iso)

| 产物 | 来源 |
| --- | --- |
| `AgentOs.apk` 和 `AgentOsRuntime.apk` | 从本仓库的 Android 应用和运行时代码随系统编译，由 Android 平台密钥签名。应用显示网页，运行时提供网页转发和状态查询。[产品清单](../android/product/agent-os.mk) · [应用读回校验](../artifacts/integrated-iso-20261208/mac-fix/compiler/receipts/android/app-apk.sha256) |
| `xkernel_vm_service` | 基于已有的 x-kernel 虚拟机服务源码 `5251ae1ee93f` 构建，加入 Agent OS 适配，负责创建虚拟机并打开网页和控制通道。包含共享存储的版本再叠加 9P 导出配置和 Android 初始化组的修改。[服务构建输入](../android/product/README.md) · [Agent OS 适配补丁](../android/product/patches/xkernel-vm-service-agent-os.patch) · [共享存储补丁](../android/product/patches/xkernel-vm-service-android-share.patch) |
| `virtmgr`、`vmnic` 和 `crosvm` | 前两个随 Android 虚拟化框架重新构建，加入每台虚拟机的网卡地址配置和共享网桥修复。XHyper 安装项使用基线中已适配 XHyper 的 `crosvm`，源码提交为 `0c0fadc1e672`。修订分区读回的 `crosvm` 与基线的散列一致。[基线的 Android 产物来源](../artifacts/integrated-iso-20261208/frozen-android-provenance.json) · [修订分区读回记录](../artifacts/integrated-iso-20261208/mac-fix/compiler/r2-inputs.txt) |
| Android 宿主内核和 `xhyper.img` | 沿用冻结基线的启动载荷。两个安装项使用同一份来自麒麟 Linux 内核仓库（`klinux`）提交 `7afaa6ce029f` 的宿主内核。XHyper 安装项的启动包由 XHyper `754de935f46b`、飞腾 D3000M 平台的资源管理器 `7e035206d746` 和该宿主内核组成。[宿主内核来源](../artifacts/integrated-iso-20261208/frozen-host-provenance.json) · [XHyper 打包来源](../artifacts/integrated-iso-20261208/frozen-xhyper-provenance.json) |
| V10 虚拟机磁盘 | 沿用冻结对照 ISO 中的 `images/kylinos-desktop.tar.gz` 和原虚拟机配置。两个安装项引用同一份桌面磁盘归档。已有记录可追溯至冻结 ISO 和归档内 QCOW2 磁盘的散列，更早的下载地址尚未找到可核对的记录。[基线磁盘散列](../artifacts/integrated-iso-20261208/frozen-BUILD-IDENTITY.txt) · [镜像内的路径回读](../artifacts/integrated-iso-20261208/mac-fix/iso-dual/v10-links.txt) |

## 装机后的验证结果

2026 年 12 月 8 日，在 `10.42.27.18` 上从修订后的安装镜像重新安装系统并验证。Agent OS 首次请求启动后约 **17 秒**，虚拟机报告 DSH 网页就绪。V10 以原来的 **6 GiB 内存配置**启动，两台虚拟机都完成了外部 HTTPS 请求。V10 正常退出后，网桥地址保持一致，原 x-kernel 虚拟机再次完成外部 HTTPS 请求。[装机后验收记录](../artifacts/integrated-iso-20261208/board-r2-install-20261208/README.md)

上述网络验收使用了无凭据的 HTTPS 请求。要验证模型功能，还需要在 DSH 中填入有效凭据，提交一条消息并确认收到完整回复。x-kernel 对 Linux 接口的支持也有边界，部分命令隔离和终端状态检测仍需单独验证。[验收步骤](validation.md) · [Linux 接口兼容性](implementation.md#兼容性与复现资料)

2026 年 12 月 9 日，在已安装的设备上临时替换虚拟机服务、内核和启动程序后，验证了 Android 与 x-kernel 之间的读取、新建、覆盖和重命名，以及 DSH 目录选择器中的 **Android** 入口。装入新版内核的单入口共享存储 ISO 已完成构建及镜像读回，使用该 ISO 重新安装后的启动和共享路径需要实装复测。[共享目录实机记录](../artifacts/xkernel-shared-storage-20261209/README.md) · [单入口 ISO 与校验值](../artifacts/xhyper-shared-workspace-iso-20261209/README.md)
