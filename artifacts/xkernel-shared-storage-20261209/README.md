# Android 与 x-kernel 的共享工作目录

2026 年 12 月 9 日，在麒麟 100 的 Android 主机 10.42.27.18 上核对 V10 的文件共享，并在同一台主机上验证 x-kernel 读写 Android 的共享存储。V10 使用 Virtio-FS，主机分别导出 `Documents`、`Download`、`Pictures`、`Movies` 和 `Music`。本次 V10 的文件系统挂载在 `/mnt/sk-shared` 下，例如 `Documents` 对应 `/mnt/sk-shared/文档`。[V10 实际挂载点](v10-shared-mounts.txt)

## x-kernel 的实现

Android 当前的 `crosvm` 已有 Virtio-9P 服务端。x-kernel 的冻结源码也有 9P 客户端，交付内核的两个相关开关原先关闭。先在原提交 `7745e7a57ec2` 上启用两项，独立测试虚拟机能够读入 Android 写的探针文件，并覆盖一个已有文件。尝试新建普通文件失败。原客户端调用 `Tmknod`，Android 的服务端拒绝这种节点创建请求。修订后普通文件使用 `Tlcreate`，并用单独的文件句柄保留父目录。第二次启动成功新建、重命名和覆盖文件，Android 和 V10 都读回了预期内容。启动时未分配共享设备的对照组也进入了 Guest 用户空间。[启用配置后的测试](create-before.txt) · [修订后的测试](create-after.txt) · [V10 读回](v10-read-shared-files.txt) · [关闭共享的启动检查](without-share.txt) · [x-kernel 补丁](x-kernel-9p.patch)

Android 应用使用的 `xkernel_vm_service` 通过已有的 AVF 参数接口传入一个固定的 9P 导出配置。实机测得原进程账号缺少 Android 的 `everybody` 组，无法经过 `/storage`。添加这一组后，以相同账号访问 FUSE 存储目录的检查通过。产品配置只对显式开启共享的非保护 AVF 实例导出目录。[权限对照](android-storage-permission.txt) · [虚拟机服务补丁](../../android/product/patches/xkernel-vm-service-android-share.patch) · [产品配置说明](../../android/product/README.md#共享-android-工作目录)

## Agent OS 实例验收

在原装机环境临时替换虚拟机服务、Guest 内核和启动配置。待原 Agent OS 实例退出后，把原可写系统盘复制到候选盘，只更新 Guest 启动程序。原实例盘保留在设备上。新的 AVF 实例使用 `/storage/emulated/0` 整个共享存储为导出源，启动日志确认 DSH 默认工作目录为 `/mnt/sl-shared`。Guest 报告 DSH 就绪，Android 上打开 Agent OS 后，本机网页中继按预期拒绝未登录的请求并返回 HTTP 401。V10 进程贯穿这次变更仍保持运行。[实机激活脚本](activate-shared-workspace.sh) · [服务与内核读回、启动校验](agent-os-activation.txt) · [Android 应用与网页中继](app-start.txt)

本次设备使用调试环境中的临时绑定挂载，Android 重启后会恢复使用系统镜像内的服务和配置。要使共享在系统启动后生效，需把补丁、虚拟机载荷和启用共享的产品配置打入安装镜像。实机验证覆盖普通文件读写、新建和重命名。

DSH 的目录选择器打开时从 Guest 主目录开始浏览。后续验证在主目录增加 `Android` 链接，指向现有的 `/mnt/sl-shared` 挂载点。重新打开应用后，选择器显示该入口，点进去能够浏览 Android 的 `DCIM`、`Documents`、`Download` 等目录。[启动与界面验证](workspace-picker.txt)

## 重建并验证

1. 在独立检出中按[冻结内核构建记录](../xkernel-dsh-npvm-20261208/rebase/README.md)获取 `7745e7a57ec2`，对该检出应用 [x-kernel 补丁](x-kernel-9p.patch)。从 ARM64 的 `gunyah_crosvm_defconfig` 初始化 `.config`，设置 `KFEAT_FS_9P=y` 与 `KFEAT_DRIVER_VIRTIO_9P=y`，运行 `make defconfig`，确认生效后运行 `make build`。
2. 在 Android 参考源码树中按[产品配置说明](../../android/product/README.md)叠加服务补丁。产品使用带新启动程序的根盘，以及步骤 1 生成的 `kernel.bin`。生成 Android 载荷时，用 `AGENT_OS_KERNEL_SHA256` 传入新内核的校验值。在该实例的 `xkernel_vm.json` 中设置 `"share_android_storage": true`。
3. 独立物理测试使用从原根盘读出的静态 ARM64 BusyBox。将 [Guest 探针](probe-guest-init.sh)放入小型 ext4 测试盘的 `/etc/init.d/rcS`，由 `/etc/inittab` 执行。第一块虚拟盘仍为 8 MiB 只读占位盘。Android 端通过 [启动脚本](probe-android.sh)导出新建的专用探针目录。验收比较 Guest 的结果和 Android 端的文件内容。

本次实机使用普通版 Android 编译缓存直接链接虚拟机服务。将[准备依赖](android-build/prepare-dependencies.sh)与[编译服务](android-build/build-service.sh)复制到同一个空目录，分别设置 `SERVICE_SRC` 为叠完两个补丁的服务源码目录，`AOSP_SRC` 为对应的麒麟 100 普通版源码目录，`AOSP_CACHED_OUT` 为该版本 `pd2508` 的成品及中间产物目录。依次运行两个脚本，再用同一套 Android 工具链的 `llvm-strip` 去掉符号。实机激活记录保存了链接完成后安装的服务 ELF 散列。
