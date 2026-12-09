# 麒麟 100 的 Agent OS 安装镜像

2026 年 12 月 8 日先后交付了首版与修订后的安装镜像。修订解决了虚拟机网卡缺少有效 MAC、启动期间日志过多，以及一台虚拟机退出时网桥自身地址变化的问题。以下先记录证据位置，再保留首版的构建和交付过程。[项目说明](../../doc/README.md) · [实验档案总目录](../README.md)

| 要查阅的内容 | 对应记录 |
| --- | --- |
| 首版的构建输入与镜像回读 | [源码清单](frozen-aosp-manifest.xml) · [参考树及缓存核对](reference.log) · [双入口镜像成员](build-evidence/package/iso-members.tsv) · [双入口引导记录](build-evidence/package/el-torito.txt) · [单入口引导记录](build-evidence/compact-el-torito.txt) |
| 首次装机故障和逐项修正 | [初始虚拟机状态](board-start-20261208/board-observation.txt) · [初始 DHCP 抓包](board-start-20261208/tap-dhcp.txt) · [修复及复测说明](board-fix-20261208/README.md) |
| 修订后的安装镜像及复现方法 | [构建、复现与交付](mac-fix/README.md) · [发行镜像文件名和散列](mac-fix/SHA256SUMS) · [Ventoy 写入回读](mac-fix/ventoy-r2-delivery.log) |
| 修订后重新安装的设备状态 | [实装文件与首次启动](board-r2-install-20261208/first-boot.txt) · [双机联网与正常退出](board-r2-install-20261208/r2-cold-bridge-dual-and-exit.txt) |
| 共享网桥修复的代码评审 | [父子提交、评审留言与构建结果](bridge-gerrit/README.md) |

本次使用编译机 `compiler` 的 `/data3/ago/agent-os-integrated-20261208`。普通版目标为 `pd2508-bp4a-userdebug`。安装器沿用已冻结的 Compare ISO，默认安装 XHyper Agent OS，保留原 pKVM 对照项。XHyper Host 内核、启动组和 V10 桌面磁盘来自冻结版。

宿主内核、XHyper 和 V10 磁盘的来源记录从冻结对照 ISO 的 `/build-info` 目录提取，并与修订后的双入口 ISO 内的相应文件逐字节核对。[宿主内核构建来源](frozen-host-provenance.json) · [XHyper 打包来源](frozen-xhyper-provenance.json) · [对照 ISO 构建标识](frozen-BUILD-IDENTITY.txt)

## 输入和构建

- [独立参考树和缓存](prepare-reference.sh) 使用 XFS reflink 复制原源码和 XHyper Android 输出，在容器内保留原有源码及 `OUT_DIR` 的逻辑路径。参考源在 `/data3/ago/kylin100`，缓存为 `/data3/ago/compare-v2/android/out-xhyper`。构建前核对原 `super`、`system`、`system_ext`、`vendor` 镜像与缓存副本逐字节一致。 [参考源清单](frozen-aosp-manifest.xml) · [原始产品身份](frozen-android-provenance.json)
- AVF 网络从 Gerrit `304899` PS3 和 `304900` PS4 开始，叠加普通 DHCP 池和网桥异常退出回收。两台虚拟机使用独立 TAP，共享 Android 上游。App 网页和管理通道通过 x-kernel 实例的 vsock 转发。 [304899](https://code.kylinos.cn/c/2030/kylin100/platform/build/release/+/304899) · [304900](https://code.kylinos.cn/c/2030/kylin100/platform/packages/modules/Virtualization/+/304900)
- V10 原始 QCOW2 只读检查显示，唯一 NetworkManager 配置的 IPv4 方法是 `auto`。历史实机 DHCP 记录也确认 `11.99.3.3` 是租约。原 V10 磁盘无需修改以适配动态地址池。
- Guest 使用非保护 AVF 配置，两个 vCPU、2 GiB 内存和大页。冻结 x-kernel 支持 AF_VSOCK。原根盘与内核在编译机已存在。新版 Guest 启动器和静态 ARM64 vsock 中继写入根盘副本；回读并执行 `e2fsck`。原始根盘保持同一散列。
- [产品叠加](stage-product.sh) 与 [Android 构建](build-android.sh) 使用冻结构建容器和 100 个并行任务。 [Android 分区审计](audit-android.sh) · [ISO 增量打包](package-integrated.sh)

## 验收范围

运行镜像需依次核对两台 Guest 的独立 DHCP 租约、DNS 和直接 TLS，App WebView 正常加载 DSH，以及分别关停 V10 和 x-kernel 时另一台持续联网。设备系统重启、ADB 守护进程重启与 Guest 生命周期分开验证。模型凭据由用户首次使用时录入。

## 首版编译机成品

| 项目 | 校验结果 |
| --- | --- |
| ISO | `Kylin100-Dev-pd2508-Ordinary-XHyper-AgentOS-20261208-ARM64.iso` |
| 编译机位置 | `/data3/ago/dist/` |
| 字节数 | `18915000320` |
| ISO SHA-256 | `7a997d10f48444c5b6dd78b1959044a4821cc6514af38ed5e5b872be3104e514` |
| XHyper `super.img` SHA-256 | `64e98c43c50b600070ae8d932a6146c6a1aa9be6167a7cf9fce325606ff6376d` |
| 安装器 | UEFI El Torito 回读通过，默认项为 `Install Kylin 100 (XHyper with Agent OS)`。 |
| 平台签名与 Guest | 两个 APK 的证书同平台证书一致；内核、占位盘和根盘从 `system_ext` 读回的字节与产物相同。 |
| crosvm 和 V10 | 从新 APEX 提取的 crosvm 与冻结二进制的 SHA-256 一致，V10 与 pKVM 对照载荷通过 ISO 读回。 |

[安装载荷散列](build-evidence/package/flash-images.tsv) · [ISO 成员回读](build-evidence/package/iso-members.tsv) · [应用签名证书摘要](build-evidence/receipts/android/AgentOs.cert.txt) · [Android 分区原始回读](build-evidence/receipts/android)

## 首版交付过程

本地镜像已在 `~/Kylin/misc/ISO` 发布，并与编译机的 SHA-256 一致。差异传输以冻结 ISO 为参考，匹配约 15.23 GB 数据，从编译机传回约 3.68 GB 内容。[本地传输日志](build-evidence/delta-delivery.log)

第一只 U 盘在写入临时目录时返回 `0x000003EE`，Windows 随后将 Ventoy 数据卷标记为 `Full Repair Needed`。已终止该盘的复制和发布流程，复测两次确认挂起进程的读写字节数保持不变。该盘根目录中没有此版本的正式 ISO 或校验文件。`chkdsk F:` 的只读检查超时，现有卷尚未执行修复。[首次 U 盘写入日志](build-evidence/ventoy-delivery.log)

更换后的 Ventoy exFAT 数据卷有 `18014011392` 字节可用。由已验证的双入口 ISO 生成 `Kylin100-Dev-pd2508-Ordinary-XHyper-AgentOS-Compact-20261208-ARM64.iso`，大小为 `14818082816` 字节，SHA-256 为 `c3c1a1d8e99730e6e32b287234d4ff17391c5d4c96733e654a27d9efed805923`。单入口版的 XHyper 启动组、Android `super`、V10 桌面镜像和配置均与双入口版散列一致。GRUB 保留 XHyper Agent OS 安装项，UEFI El Torito 回读通过。[单入口 ISO 生成程序](compact-iso.py) · [单入口载荷校验](build-evidence/compact-iso-members.tsv)

单入口 ISO 和 SHA-256 校验文件已复制到新 Ventoy 的数据卷根目录。从 U 盘进行的整文件 SHA-256 回读与本地一致。Windows 已安全弹出该盘。[最终 U 盘交付日志](build-evidence/ventoy-compact-delivery.log)
