# Agent OS Research

在麒麟 100 的 Android 桌面打开 **Agent OS**，可以使用由 x-kernel 虚拟机运行的 DeepSeek Harness。DeepSeek Harness（DSH）提供模型对话、工作区和工具执行。Android 应用显示 DSH 提供的网页，虚拟机保存会话和配置，并通过共享网桥访问外部网络。电脑原有的 V10 Linux 桌面虚拟机也可以使用这一网络。

**在 DSH 中使用 Android 文件。** 安装包含共享存储的单入口镜像后，打开 DSH 的「添加工作区」，从「主目录」进入 **Android**，选择整个共享存储或其中的目录，例如 `Documents`。DSH 通过虚拟机的 Virtio-9P 文件设备读写 Android 用户 0 的 `/storage/emulated/0`，改动可在 Android 原路径看到。[共享工作区如何接入](doc/README.md#android-文件怎样成为工作区) · [安装镜像与校验值](artifacts/xhyper-shared-workspace-iso-20261209/README.md)

在 2026 年 12 月 8 日交付的修订镜像上，已经实测 Agent OS 首次启动后显示 DSH、两台虚拟机同时访问外部 HTTPS，以及 V10 正常退出后 x-kernel 继续联网。[装机后的验收记录](artifacts/integrated-iso-20261208/board-r2-install-20261208/README.md)

| 如果你想了解 | 从这里开始 |
| --- | --- |
| 完整方案如何工作 | [系统架构、数据流与共享工作区](doc/README.md) |
| 上板安装后怎样验证 | [实机验收手册](doc/validation.md) |
| 配置项、端口和源码在哪里 | [实现与配置](doc/implementation.md) |
| 怎样重做安装镜像 | [共享存储镜像](artifacts/xhyper-shared-workspace-iso-20261209/README.md) · [原网络验收镜像](artifacts/integrated-iso-20261208/mac-fix/README.md) |
| 怎样查找构建、板测和评审证据 | [实验档案总目录](artifacts/README.md) |

## 获取源码和重建虚拟机文件

仓库保存 Android 应用、系统运行时、产品配置、虚拟机启动程序以及可复现的构建脚本。`agents/deepseek-harness` 通过 Git 子模块指向验证所用的 DSH 源码提交 `da0d9842537f4ce472691d53ad9467eaa5a0b0a8`。

```bash
git clone --recurse-submodules https://github.com/TomGoh/agent-os-research.git
```

虚拟机内核与根盘按固定源码、依赖和校验记录重建。共享存储镜像采用 x-kernel 的 `agentos` 分支，在原 DMA 适配上增加 9P 修复和构建配置。`tools/prepare-android-payload.sh` 在已校验的根盘副本中安装启动程序，并生成供 Android 构建使用的内核、占位盘、根盘及校验单。生成的大文件保存在 Git 工作树之外。[x-kernel 分支](https://gitee.com/jose47/x-kernel/tree/agentos) · [共享存储产物来源](artifacts/xhyper-shared-workspace-iso-20261209/README.md#固定构建输入) · [ARM64 根盘重建](artifacts/xkernel-dsh-npvm-20261208/rootfs/README.md)

单独验证 Android 应用时，可以用 [SDK 构建脚本](android/app/build-sdk.sh) 生成 APK。要获得预装应用、虚拟机和网络配置的安装镜像，应执行[完整产品构建](android/product/README.md)。兼容的 DSH 版本可以单独发布，附件可用[发行包组装脚本](tools/package-dsh-release.sh)生成。

## 早期实验

在 Android 应用完成集成前，开发者曾通过 Android 上的 Via 浏览器访问 x-kernel 虚拟机里的 DSH，完成过一次 UnixBench 源码问答。那次试验采用独立的浏览器接入与网络配置。有关 x-kernel Linux 接口的观察记录可用来定位工具执行和命令隔离问题。[早期浏览器验收](artifacts/xkernel-dsh-npvm-20261208/browser/browser-replay-20261208/README.md) · [Linux 接口核查](artifacts/xkernel-dsh-npvm-20261208/dsh-abi-audit/README.md)
