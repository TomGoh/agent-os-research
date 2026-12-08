# 非保护 x-kernel 在冻结 XHyper 基线上的启动方法

2026-12-08，本记录根据已有测试和源码选取启动参数。历史测试验证了 XHyper 上非保护 x-kernel 的串口和根文件系统。当前 Android 基线与网络仍需实机验证。

## 已有证据和构建输入

- 10 月 27 日，QEMU 中的宿主系统使用 XHyper 和普通 `crosvm` 将 AArch64 x-kernel 启动至 `kylin-x:~#`。`uname -a` 与串口输入回显通过检查。该轮使用 2 个虚拟 CPU、256 MiB 内存、`console=ttyS0`、第一块只读占位盘和第二块系统盘，未安装 VirtIO 网卡。历史工程记录的相对路径为 `xhyper-workspace/docs/artifacts/qemu-xkernel-guest-20261027/`。
- 10 月 2 日的麒麟 100 构建使用 `fix/gunyah-coherent-dma` 的 `gunyah_crosvm_defconfig`，打开 DMA 共享池并关闭 KVM 的 `MEM_SHARE` 和 `MMIO_GUARD`。当时通用的 `qemu_crosvm_defconfig` 开启了这两个 KVM 开关。后续实测使用变基后的对应配置，确认启用 AArch64、NS16550 MMIO 串口、ext4、VirtIO PCI、VirtIO 块设备、VirtIO 网卡和动态加载器。启用 `KFEAT_ROOTFS_SECONDARY_BLOCK` 时，第一块磁盘应保留占位，本次使用 8 MiB。[实测内核配置](../rebase/.config)
- 冻结版原生 `crosvm` 的 SHA-256 为 `beb813aa0fb37531c4bffdbf1d309d007b9b1300c011353b8e8f94c7106892ec`，使用 `/dev/xhyper`。此前在 T11206 上已用同样的显式后端参数在独立目录启动 x-kernel，再通过私有控制套接字停止。历史工程记录的相对路径为 `xhyper-workspace/docs/artifacts/t11206-platform-crosvm-20261020/`。[冻结组件来源](../../integrated-iso-20261208/frozen-android-provenance.json) · [本轮实际后端](../board/serial-03.host.txt)

## Android 直启和串口

把本轮的 unsigned AArch64 Linux Image、占位 raw 盘和可写 ext4 盘副本推至独立 `/data/local/tmp` 目录。使用冻结镜像已有的 `/apex/com.android.virt/bin/crosvm`。启动前核对当前 boot ID、后端及程序散列。桌面 Guest 正在运行时暂停本轮操作，留出 VMID、内存和设备资源。基线的 APEX、`/system/xkernel`、`/vmdata/kylinos`、启动盘和宿主策略保持原样。

```sh
D=/data/local/tmp/xkernel-dsh-20261208
exec /apex/com.android.virt/bin/crosvm --no-syslog run \
  --hypervisor xhyper --disable-sandbox --cpus 2 --mem 1024 \
  --no-pmu --no-balloon --no-usb \
  --params 'panic=-1 console=ttyS0 loglevel=8' \
  --serial type=stdout,hardware=serial,num=1,console=true,earlycon=true,stdin=true \
  --socket "$D/crosvm.sock" \
  --block "path=$D/dummy.img,ro=true,lock=false" \
  --block "path=$D/rootfs.img,ro=false,lock=false" \
  "$D/Image"
```

第一轮保持测项精简，PCI 地址使用 crosvm 生成的设备树。使用 `adb -s 10.42.27.18:5555 shell -T 'su 0 sh /data/local/tmp/xkernel-dsh-20261208/run.sh'` 建立原始输入输出通道，外层驱动保留 stdin 并持续保存 stdout/stderr。观察来宾提示符后注入 `uname -m`、动态加载器查询和独立整行完成标记。完成标记不应匹配串口对输入命令的回显。记录运行中独立 crosvm 进程所持的 `/dev/xhyper` 或 `anon_inode:xhyper-vm`。从 Guest 正常关机，或使用该进程独有的套接字 `/apex/com.android.virt/bin/crosvm stop "$D/crosvm.sock"`。验证进程、控制套接字和本轮网卡均已清除。

## 独立网络

当前 x-kernel 在发现第一张网卡时将其注册为 eth0，默认静态 IPv4 为 `10.0.2.15/24`，默认网关为 `10.0.2.2`。与内核构建的实际 `--guest-ip` 和 `--gateway` 对齐，并先确认 Android 路由表没有占用测试网段。

```sh
# Android root，声明专用 TAP，生命周期由本轮调用管理。
ip tuntap add dev xkdsh0 mode tap
ip addr add 10.0.2.2/24 dev xkdsh0
ip link set xkdsh0 up
# crosvm run 增加这一项。
# --net tap-name=xkdsh0,mac=02:00:00:00:02:15
# 正常退出并确认 crosvm 不再持有 TAP 后仅删除本轮网卡。
ip tuntap del dev xkdsh0 mode tap
```

实机启动时，需要为虚拟网卡显式提供 MAC。直接指定 `crosvm` 的 `host-ip,netmask,mac` 会设置宿主 TAP 的 MAC。在该路径中，虚拟网卡地址保持 `None`，设备不通告 `VIRTIO_NET_F_MAC`。本次使用的 x-kernel 在未协商该特性时回退到全零地址。Android 初始化规则已将 `/dev/net/tun` 链接到 `/dev/tun`。相关代码位于 `crosvm` 的 `src/crosvm/sys/linux/device_helpers.rs` 与 `devices/src/virtio/net.rs`，以及 x-kernel 的 `drivers/devices/virtio/src/net.rs` 与 `xtask/xkmake/src/cli.rs`。[编译时网络设置](../rebase/.config) · [实机启动参数](../board/serial-03.host.txt)

先以 `ip addr`、`ip route` 和到 `10.0.2.2` 的 TCP 请求验证 virtio-net 及 Linux 套接字。Android 可以在 TAP 地址运行有超时的 `toybox nc -l -s 10.0.2.2 -p 18080`，提供固定的测试数据。宿主专用 TAP 测试不涉及全局 IP 转发、NAT、DNS 或实际 DeepSeek API。需要接通真实模型时，再单独验证 DNS、TLS、路由和受控服务凭据。

当时开发分支中的 `vm run` 从原始 JSON 配置启动时未传递网络字段，代码入口位于 Virtualization 项目的 `android/vm/src/run.rs`。因此，早期试验直接调用后端来验证串口和网络。[实际启动脚本](../board/run-xkernel.sh)
