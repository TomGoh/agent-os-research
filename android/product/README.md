# 麒麟 100 Agent OS 产品集成

普通版 XHyper 产品在同一个 Android 源码树中构建 Agent OS 应用、运行时、虚拟机服务和 AVF 网络。应用由平台签名，通过 Binder 使用运行时。运行时经过 AVF 启动非保护 x-kernel Guest。

## 接入普通版产品

1. 在 Android 源码树中放置本仓库 `android/`、x-kernel 虚拟机服务及其控制应用。虚拟机服务的已核对基线是 `5251ae1ee93f007712725f9b036fe3378aa14ea9`。
2. 在独立构建检出中，对 `build/release` 叠加 Gerrit 304899 补丁集 3 `cee0ef5dd59f`，对 `packages/modules/Virtualization` 叠加 304900 补丁集 4 `07a59c071013`。在 Virtualization 中依次应用 `patches/virtualization-agent-os-bridge.patch`、`patches/virtualization-agent-os-bridge-mac.patch` 和 `patches/virtualization-agent-os-bridge-address.patch`。三个补丁分别启用 DHCP 地址池与桥成员回收、以实例 CID 配置 Guest MAC，以及在共享网络启动前固定网桥自身的 MAC。[编译开关 304899](https://code.kylinos.cn/c/2030/kylin100/platform/build/release/+/304899) · [共享网桥 304900](https://code.kylinos.cn/c/2030/kylin100/platform/packages/modules/Virtualization/+/304900)
3. 对虚拟机服务应用 `patches/xkernel-vm-service-agent-os.patch`。非保护 Guest 使用 AVF virtmgr、现有系统 crosvm 和 XHyper Host 驱动。服务只为当前 Agent OS 实例打开指定的两个 vsock 端口。
4. 由仓库脚本生成 ARM64 `kernel.bin`、`dummy.img` 和带 Guest 启动程序的 `rootfs.img`。在产品 makefile 中设定 `AGENT_OS_VM_SERVICE_DIR` 和 `AGENT_OS_PAYLOAD_DIR`，再继承 `agent-os.mk`。根盘模板只在可写实例盘缺失时复制。默认 Guest 启动参数设为 `loglevel=warn`，避免内核调试日志阻塞 DSH 冷启动。
5. 按 `pd2508-bp4a-userdebug` 普通版目标构建并核对 `system_ext`、Virtualization APEX 和最终的动态分区布局。当前原始根盘约 3 GB，实际镜像体积以普通版 target-files 与 super 镜像的结果为准。

## 共享 Android 工作目录

在非保护 AVF 配置中，可以用 `share_android_storage` 显式开启共享。先在虚拟机服务的 Agent OS 适配上叠加[共享补丁](patches/xkernel-vm-service-android-share.patch)，再用开启 Virtio-9P 的 x-kernel 构建虚拟机载荷。该开关缺省关闭。开启后，服务以 `sl-shared` 标签导出 Android 用户 0 的 `/storage/emulated/0`。Android 初始化程序给该服务添加现有的 `everybody` 组，以经过原有 FUSE 存储入口。[内核构建与实机记录](../../artifacts/xkernel-shared-storage-20261209/README.md)

x-kernel 将共享目录挂载到 `/mnt/hostshare`。Guest 启动程序把同一个挂载呈现在 `/mnt/sl-shared`，并将整个共享目录作为 DSH 的默认工作目录。DSH 的目录选择器从 Guest 主目录打开，因此启动程序也在主目录内提供 `Android` 入口。选择这个入口或其中的子目录即可添加相应的工作区。DSH 的会话和模型配置保存在虚拟机实例盘中。[Guest 启动程序](../../guest/start.sh)

## 网络和生命周期

| 接口 | 用途 |
| --- | --- |
| 共享 `avf_br0` | virtmgr 为每台虚拟机创建以 CID 区分的 TAP，并将其加入共享网桥。Android Tethering 提供多地址 DHCP、默认路由、DNS 和一般网络访问。 |
| Android `127.0.0.1:13080` | 运行时将 HTTP 和 WebSocket 转发到活动 Agent OS 实例的 vsock `3091`。 |
| Agent OS 实例的 vsock `3092` | 运行时通过授权 Binder 获取状态、短期网页入口和版本更新结果。AVF 连接始终指向指定的实例。 |

V10 和 x-kernel 分别获取 DHCP 租约。Guest DHCP 地址用于验证网络，并且不会决定 WebView 或管理连接的目标。Guest 内的网页和控制入口监听在回环地址，由 Guest 代理接收来自 Host CID 的 vsock 连接。

虚拟机由 x-kernel 服务保持，应用关闭后继续运行。正常停止释放对应的桥端口。若 virtmgr 意外退出，内核关闭非持久 TAP，Virtualization 服务根据实际桥成员回收空桥和 Tethering。存在其他 VM 的桥端口时，虚拟机停止不影响共享网络。

完整验收需要在普通版产品的 SELinux 强制模式下打开 App、确认页面和模型请求，并同时启动 V10。两台 Guest 均应取得独立租约，通过 DNS、外网 TLS 和模型端点的连通检查。分别停止其中一台时，另一台应保持连接。最后一台退出后，应回收 TAP、桥和 Tethering。
