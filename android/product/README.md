# 麒麟 100 Agent OS 产品集成

普通版 XHyper 产品在同一个 Android 源码树中构建 Agent OS 应用、运行时服务、网络桥、虚拟机服务和虚拟网络的系统改动。应用由平台签名，通过签名权限绑定运行时。运行时向现有 x-kernel 服务请求启停虚拟机，网络桥由 init 管理。

## 接入普通版产品

1. 在 Android 源码树中放置本仓库 `android/`、x-kernel 虚拟机服务和其控制应用。虚拟机服务的已核对基线是 `5251ae1ee93f007712725f9b036fe3378aa14ea9`。
2. 在独立构建检出中，对虚拟机服务应用 `patches/xkernel-vm-service-agent-os.patch`。这个补丁保留现有控制接口，增加 TAP 和透明大页选项，并让 init 读取本产品的非保护 Guest 配置。
3. 对 `packages/modules/Connectivity` 应用 `patches/connectivity-virtual-tether-owner.patch`。已核对的 Connectivity 基线是 `d6dfa1552e6d73578c4a678180b7847caadde123`。该补丁在系统内部串行校验虚拟网络所有权。旧版 V10 的按类型停止操作不能停止 Agent OS 的具名网络。
4. 由仓库脚本生成 ARM64 `kernel.bin`、`dummy.img` 和带 Guest 启动程序的 `rootfs.img`。在产品 makefile 中设定 `AGENT_OS_VM_SERVICE_DIR` 和 `AGENT_OS_PAYLOAD_DIR`，再继承 `agent-os.mk`。根盘模板只在可写实例盘缺失时复制。原实验会话盘包含用户数据，应通过独立的迁移流程导入。
5. 按普通版产品目标构建并核对 `system_ext`、Tethering APEX 与最终的动态分区布局。当前原始根盘约 3 GB，完整镜像尺寸以普通版 target-files 和 super 镜像打包结果为准。

## 网络和生命周期

| 接口 | 用途 |
| --- | --- |
| Android `127.0.0.1:13080` | App WebView 打开 DSH 网页，转发至 Guest TAP 的 `3091`。 |
| Android `/dev/socket/agent_os_guest_control` | 仅运行时应用的 SELinux 域可连接。宿主探测和 Guest 管理使用固定请求。 |
| Android `xkdsh0` 与 Guest 网卡 | 通过 Android 的具名 VIRTUAL tethering 提供 IPv4、默认路由、DNS 和共享出口。静态租约为 `10.0.2.2/24` 和 `10.0.2.15/24`。 |
| Guest TAP 的 `3092` | 通过每台设备生成的控制密钥认证。Guest 从第三块只读磁盘读取密钥。 |

当前 Android Tethering 实现只有一个 VIRTUAL 网络槽位。Agent OS 和旧版 V10 使用不同的 TAP，当前产品配置要求两者分时运行。Android 默认网络及其上游变化由 Tethering 服务管理。

### V10 与 x-kernel 并发联网

Gerrit 304899 的当前补丁为 `cee0ef5dd59f`，为普通版打开 AVF 网络桥接模式。304900 的当前补丁为 `07a59c071013`，由 AVF 将每台虚拟机的 TAP 加入 `avf_br0`，并统一通过 Android Tethering 连接上游。两笔变更均未合入，已对本次查验的源码作 `git apply --check`。冻结设备的虚拟化 APEX 未包含这套共享网桥实现。[编译开关 304899](https://code.kylinos.cn/c/2030/kylin100/platform/build/release/+/304899) · [共享网桥 304900](https://code.kylinos.cn/c/2030/kylin100/platform/packages/modules/Virtualization/+/304900)

桥接模式仍请求静态单客户地址，需要在桥上改用多地址 DHCP 池。`vmnic` 需要在 SELinux 强制模式下获得受限的桥管理 ioctl 权限。共享桥和 Tethering 的引用管理需要覆盖失败清理和非常规退出。并发验收应检查两台分别取得租约、关停任意一台时另一台连接继续工作，以及最后一台退出后的回收。共享桥模式还需要用虚拟机身份为 WebView 定位 Guest，优先验证基于 vsock 的回环转发。

运行时等 Android 报告 `xkdsh0` 已进入 tethered 状态后再启动 Guest。Guest 的控制服务通过健康检查后，运行时才向签名 App 提供短期 Web 入口。应用关闭后，运行时继续监控虚拟机状态。虚拟机回收确认后，运行时按原具名请求释放自己的网络。

首次装机验收包括在 SELinux 强制模式下确认运行时和网络桥的域，验证 VM 启停、TAP 回收、Android 侧 WebView 登录、Guest 的 DNS 和一般网络访问，以及 V10 与 Agent OS 的互斥切换。用系统正常的网络出口检查模型服务，并从 App 安装和回滚一版可校验的 DSH。
