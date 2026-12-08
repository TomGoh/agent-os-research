在麒麟 100 普通版上验证共享网桥时，两台虚拟机都能取得独立 DHCP 租约。正常关停 V10 后，原有网桥和另一台虚拟机的 TAP 仍在，但网桥 MAC 随成员变化而改变，另一台虚拟机继续使用缓存中的旧网关 MAC 发 DNS 请求，导致外网访问失败。将网桥 MAC 固定后，同一个虚拟机实例立即恢复 HTTPS。再次验证了两台虚拟机同时联网，以及 V10 正常退出后另一台虚拟机继续联网。

后续补丁在首次创建网桥、启用 Tethering 之前显式设置一个本地管理单播 MAC，并初始化网桥本地转发表。后续增删 TAP 时，桥 MAC 保持稳定。配套 SELinux 变更只在共享网桥开关启用时授权所需的六个 ioctl。

已发起两条评审，分别覆盖固定网桥 MAC 和权限配置。[网桥修复](https://code.kylinos.cn/c/2030/kylin100/platform/packages/modules/Virtualization/+/363013) · [SELinux 配套](https://code.kylinos.cn/c/2030/kylin100/platform/system/sepolicy/+/363012)
