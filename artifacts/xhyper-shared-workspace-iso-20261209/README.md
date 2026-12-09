# 麒麟 100 普通版 XHyper Agent OS 共享存储安装镜像

这份 ARM64 安装镜像基于麒麟 100 普通版 `pd2508-bp4a-userdebug`，GRUB 提供一个 XHyper 安装项。装机后从 Android 桌面打开 Agent OS，应用通过 AVF 启动非保护 x-kernel 虚拟机，并在内嵌 WebView 中显示虚拟机里的 DeepSeek Harness。镜像将 Android 的共享存储接入 DSH 工作区。[产品集成说明](../../android/product/README.md)

成品 `Kylin100-Dev-pd2508-Ordinary-XHyper-AgentOS-SharedStorage-20261209-ARM64.iso` 已发布到 `~/Kylin/misc/ISO`，大小为 14,898,102,272 字节。封装脚本在逐项读回后写出了同名的 `.iso.sha256`，整盘 SHA-256 为 `09b15414dc9caf42d607f91c480efb7e34b6cab9cd99dbe7971e60cdd717deb9`。[整盘校验文件](SHA256SUMS)

ISO 和校验文件已写入 Ventoy 数据卷根目录。写盘脚本将数据刷入 U 盘，读回 ISO 的 SHA-256 与本地成品一致，随后安全弹出 U 盘。[写盘读回记录](ventoy-delivery.log) · [写盘脚本](../integrated-iso-20261208/ventoy-deliver.ps1)

## 使用共享工作区

Agent OS 实例配置启用 `share_android_storage`。虚拟机服务使用 Android 的 `everybody` 组访问 FUSE 目录，并向 AVF 传入固定的 `type=p9`、`sl-shared` 导出配置。导出路径为用户 0 的整个 `/storage/emulated/0`，x-kernel 通过 Virtio-9P 挂载到 `/mnt/hostshare`。Guest 启动程序将同一挂载呈现在 `/mnt/sl-shared`，在未指定工作区时将其设为 DSH 默认工作目录。在 DSH 的 **Add Workspace** 选择器中，打开主目录下的 **Android** 即可选择共享根目录或它的子目录。DSH 的会话和模型配置保存在虚拟机实例盘中。[服务补丁](../../android/product/patches/xkernel-vm-service-android-share.patch) · [Guest 启动程序](../../guest/start.sh)

V10 使用自己的 Virtio-FS 导出。实机上 V10 暴露了 `Documents`、`Download` 等单独的共享目录，其中 `Documents` 对应 Guest 内的 `/mnt/sk-shared/文档`。两个 Guest 能从各自的挂载点访问 Android 上的对应文件。网络沿用此前在 Android 侧验证的共享网桥方案。Agent OS 提交 `1e8c1a0` 记录了全零 MAC 兼容处理，`virtmgr` 给 Guest 配置有效的单播地址，`vmnic` 为共享网桥设定固定 MAC。[V10 挂载记录](../xkernel-shared-storage-20261209/v10-shared-mounts.txt) · [网桥构建记录](../integrated-iso-20261208/mac-fix/README.md)

x-kernel 的 Virtio 网卡驱动在未协商到 MAC 特性时仍会使用全零地址。本镜像通过 Android 侧给每台虚拟机配置有效地址，避免进入该分支。[Guest 网卡驱动](https://gitee.com/jose47/x-kernel/blob/c91881093bf4bdc484883c6090a92c05612c90e9/drivers/devices/virtio/src/net.rs)

## 固定构建输入

| 输入 | 来源和校验 |
| --- | --- |
| 2026 年 12 月 8 日普通版单 XHyper 入口镜像 | 整盘 SHA-256 `aaaf434edb38ef641476bd1a3b2cc6f4da576be9cd5f6d9f29f34222ebbc5b4e`。用[前版校验表](../integrated-iso-20261208/mac-fix/SHA256SUMS)查实际文件名。 |
| x-kernel ARM64 `kernel.bin` | Gitee fork 的 `agentos` 分支已核对至 `c91881093bf4bdc484883c6090a92c05612c90e9`，基于缓存一致 DMA 适配的 `7745e7a57ec23c1d0c957ace7dc4a6f7462b8ae9`。成品为 12,787,729 字节，SHA-256 `9fea137c337acfaf581b9cedc6f7c4a4a5ec4fb6344bc1e843766c63ead9e6a4`。[Gitee 分支](https://gitee.com/jose47/x-kernel/tree/agentos) · [DMA 适配记录](../xkernel-dsh-npvm-20261208/rebase/README.md) |
| Android `xkernel_vm_service` | 基线 `5251ae1ee93f007712725f9b036fe3378aa14ea9`。先应用 Agent OS 适配补丁，再应用共享补丁。镜像采用已实机启动的剥离符号版 Android ARM64 ELF，SHA-256 `727e0c8d26bf0841b1ba41cd27f54046ae65ebff160c2fd9ead5b53d74ce9766`。[Agent OS 适配补丁](../../android/product/patches/xkernel-vm-service-agent-os.patch) · [链接和实机记录](../xkernel-shared-storage-20261209/README.md#重建并验证) |
| Guest 系统盘与启动程序 | 从旧 ISO 的 `system_ext_a.img` 提取干净的根盘模板，模板 SHA-256 `88b7cad65bc0d79d0951660385f299ca8f9c2f4a8b0c17858d3f9a125ac16392`。应用 Agent OS `4cdfa076ebbf936b6df0da2b5c5ab1dfa3e95bf6` 中的 `guest/start.sh`，SHA-256 `b024f455201ac114f20df9e4687fd570f9ffa15d6acdac59beb2e9953bdc821d`。 |

重新编译内核时，在独立检出切到上述 Gitee 提交。执行 `cp platforms/kplat-aarch64/agentos_defconfig .config` 和 `make defconfig`，确认实际配置含 `KFEAT_FS_9P=y` 与 `KFEAT_DRIVER_VIRTIO_9P=y`，再执行 `make build`。`kernel.bin` 与 `bundle.toml` 位于 `target/xkmake/kplat-aarch64/release/`。此次成品在 `~/Kylin/xkernel-workspace/.agentos-shared-dir-20261209/`，文件名分别为 `agentos-branch-kernel.bin` 和 `agentos-branch-bundle.toml`。

ARM64 发行内核和包含 9P 单元测试的内核均已编译成功。打包输入来自发行构建，9P 测试镜像完成了编译检查。[发行构建日志](agentos-branch-build.log) · [9P 测试构建日志](agentos-branch-p9-unit-build.log) · [内核构建清单](agentos-branch-bundle.toml)

重新链接服务时，将[准备依赖](../xkernel-shared-storage-20261209/android-build/prepare-dependencies.sh)与[链接服务](../xkernel-shared-storage-20261209/android-build/build-service.sh)放入同一个独立目录，设置已叠完两个补丁的 `SERVICE_SRC`、对应的 `AOSP_SRC` 和普通版构建缓存 `AOSP_CACHED_OUT`。依次运行两个脚本，使用同一套 Android LLVM 工具链的 `llvm-strip` 生成打包输入。此次服务位于 `~/.cache/agent-os-android-share.e4Pjdtvz/direct-rust/xkernel_vm_service.stripped`。制备脚本会核对输入哈希，记录的路径可通过环境变量指定。

## 在 WSL 重建 ISO

运行环境需要 Bash、Python 3.11 或更新版本、`xorriso`、`pigz`、GNU tar、GNU coreutils 和普通版 AOSP 主机工具。`host_bin` 应提供 `lpunpack`、`avbtool`、`fec`、`debugfs` 和 `e2fsck`。预留空间给两个 12 GiB 的 `super.img`、分区、根盘和 ISO。首次提取会创建 `work`，输出 ISO 所在目录应已存在。使用新路径重建可以保留此前成品和记录。

```bash
repo="$HOME/Kylin/agent-os"
record="$repo/artifacts/xhyper-shared-workspace-iso-20261209"
iso_dir="$HOME/Kylin/misc/ISO"
base_sha=aaaf434edb38ef641476bd1a3b2cc6f4da576be9cd5f6d9f29f34222ebbc5b4e
base="$iso_dir/$(awk -v sha="$base_sha" '$1 == sha {print $2}' \
  "$repo/artifacts/integrated-iso-20261208/mac-fix/SHA256SUMS")"
work="$iso_dir/.agentos-shared-workspace-rebuild-$(date +%Y%m%d-%H%M%S)"
host_bin="$HOME/Kylin/kylin100/builds/dev-ordinary-key-protection-20261208-092114/incremental/output/host/linux-x86/bin"
kernel_dir="$HOME/Kylin/xkernel-workspace/.agentos-shared-dir-20261209"
kernel="$kernel_dir/agentos-branch-kernel.bin"
bundle="$kernel_dir/agentos-branch-bundle.toml"
service="$HOME/.cache/agent-os-android-share.e4Pjdtvz/direct-rust/xkernel_vm_service.stripped"
source_commit=4cdfa076ebbf936b6df0da2b5c5ab1dfa3e95bf6
destination_dir="$iso_dir/agentos-rebuild"
mkdir -p "$destination_dir"
destination="$destination_dir/Kylin100-Dev-pd2508-Ordinary-XHyper-AgentOS-SharedStorage-20261209-ARM64.iso"

bash "$record/extract-base.sh" "$base" "$work" "$host_bin"
AGENT_OS_ANDROID_HOST_TOOLS="$host_bin" AGENT_OS_SHARE_KERNEL="$kernel" \
  AGENT_OS_SHARE_SERVICE="$service" bash "$record/prepare-system-ext.sh" "$work"
python3 "$record/package-iso.py" "$base" "$work" "$host_bin" "$kernel" "$bundle" \
  "$source_commit" "$destination"
(cd "$destination_dir" && sha256sum -c "$(basename "$destination").sha256")
```

[提取脚本](extract-base.sh)核对旧 ISO、`super.tar.gz`、解包后的 `super.img` 和 `system_ext_a.img`。[分区制备脚本](prepare-system-ext.sh)从分区内取出干净根盘，更新 Guest 启动程序、服务、内核、配置和 init 组，然后按原配置重算 AVB。[封装脚本](package-iso.py)将 `system_ext_a` 原位写回 `super.img`，核对分区以外的字节，回读 tar 和完整 ISO，同时更新 `BUILD-IDENTITY.txt` 与 `flash-images.tsv`。每次重建使用当次生成的整盘校验值。

## 验收记录

本次构建工作目录为 `~/Kylin/misc/ISO/.agentos-shared-workspace-build-20261209`。[分区读回清单](system-ext-inputs.txt)记录最终分区及六项载荷的散列。新版分区 SHA-256 为 `4e76718a3f9c141546996f3822775a92205585727165409fec518b3d2d1adf18`，长度仍为 2,782,294,016 字节。重新计算 SHA-1 校验树和双根 FEC 后，AVB 描述符中的变化为校验树根摘要。外层 ext4 和实际提取的 Guest 根盘均通过只读 `e2fsck`。服务、init、虚拟机配置、内核和根盘的 SELinux 扩展属性、权限和属主经过逐件比对，Guest 启动程序从最终分区中的根盘再次读回。[制备与验收日志](prepare-system-ext.log) · [基底 AVB 元数据](avb-original.txt) · [成品分区 AVB 元数据](avb-new.txt)

外层封装通过了 12 GiB `super.img` 内 `system_ext_a` 之外的逐字节对照。归档解出的 `super.img` 与回填后的原始镜像一致。封装脚本逐项读回 ISO 并核对散列，核验了 UEFI El Torito 启动记录、唯一 XHyper 安装项和 V10 镜像与配置的链接。[安装项](install-entry.txt) · [UEFI 启动记录](el-torito.txt) · [V10 链接](v10-links.txt) · [ISO 文件散列](iso-members.tsv) · [构建身份](BUILD-IDENTITY.txt) · [安装载荷清单](flash-images.tsv) · [封装日志](package-iso.log)

此前共享实测使用已安装设备上的临时替换。Guest 能从 Android 读取文件，并能新建、重命名和覆盖普通文件，Android 与 V10 读回了相同内容。实测中 Agent OS 服务二进制与本次打包的服务一致，Guest 使用当时的验证内核 `fd0717dcc49ac7ab7e3e545dd742568916b68b4c820359d1780b57bf29498f64`。板端还确认 DSH 目录选择器可以进入 **Android** 入口并浏览共享子目录。本次 ISO 使用来自 Gitee 发布分支的内核，验收范围为镜像、引导结构和载荷的静态回读。[实机激活记录](../xkernel-shared-storage-20261209/agent-os-activation.txt) · [V10 文件读回](../xkernel-shared-storage-20261209/v10-read-shared-files.txt) · [DSH 选择器实测](../xkernel-shared-storage-20261209/workspace-picker.txt)

安装本镜像后的首次检查已确认 Agent OS 就绪、共享工作区初始化和 Guest 获取地址。V10 并行运行时触发了此前对比基线也出现过的 Guest 缺页错误，随后退出。[装机初检与 V10 退出记录](board-first-use/README.md)
