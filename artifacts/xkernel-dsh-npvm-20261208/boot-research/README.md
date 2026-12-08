# 非保护 x-kernel 在冻结 XHyper 基线上的启动方法

2026-12-08，本记录根据已有测试和源码选取启动参数。历史测试验证了 XHyper 上非保护 x-kernel 的串口和根文件系统。当前 Android 基线与网络仍需实机验证。

## 已有证据和构建输入

- 10 月 27 日 QEMU 内宿主通过 XHyper 和普通 crosvm 将 AArch64 x-kernel 启动至 `kylin-x:~#`，执行 `uname -a` 与交互标记/回显成功。参数使用 2 vCPU、256 MiB、`console=ttyS0`、只读盘 0 占位和盘 1 rootfs。该轮没有 VirtIO 网卡。 [测试记录](/home/haoze/Kylin/xhyper-workspace/docs/artifacts/qemu-xkernel-guest-20261027/README.md) · [启动脚本](/home/haoze/Kylin/xhyper-workspace/docs/artifacts/qemu-xkernel-guest-20261027/tools/xk-run.py)
- 10 月 2 日的麒麟 100 构建使用 `fix/gunyah-coherent-dma` 的 `gunyah_crosvm_defconfig`，打开 DMA 共享池、关闭 KVM MEM_SHARE 和 MMIO_GUARD 两个专用开关。当前通用 `qemu_crosvm_defconfig` 仍打开这两个 KVM 专用开关。使用变基后的对应配置，确认导出的实际配置启用 AArch64、NS16550 MMIO 串口、文件系统、ext4、VirtIO PCI、VirtIO BLK、网络、VirtIO NET 及动态加载器。若启用 `KFEAT_ROOTFS_SECONDARY_BLOCK`，保留占位盘，历史为 8 MiB。 [旧构建身份](/home/haoze/Kylin/xhyper-workspace/docs/artifacts/risotto-20261002/README.md)
- 冻结版原生 crosvm 的 SHA-256 为 `beb813aa0fb37531c4bffdbf1d309d007b9b1300c011353b8e8f94c7106892ec`，使用 `/dev/xhyper`。T11206 已用平台相同的显式后端参数在独立目录运行 x-kernel，并用私有控制套接字停止。 [冻结产物记录](/home/haoze/Kylin/xhyper-workspace/docs/artifacts/kylin100-compare-20261208-baseline/README.md) · [显式后端证据](/home/haoze/Kylin/xhyper-workspace/docs/artifacts/t11206-platform-crosvm-20261020/README.md)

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

显式的 Guest MAC 是必要的。直接指定 crosvm 的 `host-ip,netmask,mac` 只配置宿主 TAP 的 MAC，该路径将 Guest MAC 保持为 `None`，因而不通告 `VIRTIO_NET_F_MAC`。x-kernel 没有该特性时使用全零地址。Android 的现有 init 规则已将 `/dev/net/tun` 链接到 `/dev/tun`。 [crosvm TAP 分支](/home/haoze/Kylin/xhyper-workspace/.wt-gerrit-conflicts-20261208/crosvm-dev/src/crosvm/sys/linux/device_helpers.rs:986) · [VirtIO MAC](/home/haoze/Kylin/xhyper-workspace/.wt-gerrit-conflicts-20261208/crosvm-dev/devices/src/virtio/net.rs:586) · [x-kernel MAC 分支](/home/haoze/Kylin/xkernel-workspace/x-kernel/drivers/devices/virtio/src/net.rs:318) · [静态地址构建参数](/home/haoze/Kylin/xkernel-workspace/x-kernel/xtask/xkmake/src/cli.rs:131)

先以 `ip addr`、`ip route` 和到 `10.0.2.2` 的 TCP 请求验证 virtio-net 及 Linux 套接字。Android 可以在 TAP 地址运行有超时的 `toybox nc -l -s 10.0.2.2 -p 18080`，提供固定的测试数据。宿主专用 TAP 测试不涉及全局 IP 转发、NAT、DNS 或实际 DeepSeek API。需要接通真实模型时，再单独验证 DNS、TLS、路由和受控服务凭据。

相比之下，这个 Dev 源码的 `vm run` raw JSON 加载路径未传递网络字段。直接后端允许单独验证串口和网络，不依赖修改系统管理应用。 [AVF raw 配置](/home/haoze/Kylin/kylin100/kylin100-pt-pd2508-starkylin2.0_dev/packages/modules/Virtualization/android/vm/src/run.rs:283)
