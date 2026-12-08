# 共享网桥 MAC 修复评审

在 `pt-pd2508-starkylin2.0_dev` 上，将网桥 MAC 修复直接叠到易纪千的 304900 第 4 版补丁。评审修改了 `vmnic` 创建网桥时的地址初始化和失败回滚。x-kernel 未协商 MAC 特性时回退到全零地址，属于虚拟机内的网卡驱动问题。Agent OS 的安装镜像通过 `virtmgr` 提供有效网卡地址来兼容该内核。[原评审及留言](https://code.kylinos.cn/c/2030/kylin100/platform/packages/modules/Virtualization/+/304900) · [网桥修复 363013](https://code.kylinos.cn/c/2030/kylin100/platform/packages/modules/Virtualization/+/363013) · [配套策略 363012](https://code.kylinos.cn/c/2030/kylin100/platform/system/sepolicy/+/363012)

两条新评审与 304899、304900 使用同一 topic `avf-vm-bridge-network`。在编译机用两个评审的文件验证了 `vmnic` 的 ARM64 Clippy、Rust 编译、`plat_sepolicy.cil` 和 SELinux neverallow 检查。实际生成的策略仅为 `vmnic` 添加两个地址 ioctl 和四个建桥或管理桥成员的 ioctl。[构建收据](build-summary.txt) · [重构验证脚本](validate.sh)

修订镜像装机后，实测验证了固定网桥地址时的双虚拟机联网和退出回收。两条修复通过 Gerrit 提交评审，原评审的留言和服务端返回的提交关系均已归档。[装机验收](../board-r2-install-20261208/README.md) · [原评审留言](comment-304900.md) · [服务端评审回读](gerrit-receipt.json) · [网桥修复推送记录](push-avf.txt) · [策略推送记录](push-sepolicy.txt)
