# 共享网桥 MAC 修复评审

在 `pt-pd2508-starkylin2.0_dev` 上，将网桥 MAC 修复直接叠到易纪千的 304900 PS4。评审只修改 vmnic 建桥时的地址初始化和相应失败回滚。x-kernel 未协商 MAC 特性时回退到全零地址属于 Guest 驱动，Agent OS R2 的 `virtmgr` MAC 配置仍作为产品兼容处理。[原评审及留言](https://code.kylinos.cn/c/2030/kylin100/platform/packages/modules/Virtualization/+/304900) · [网桥修复 363013](https://code.kylinos.cn/c/2030/kylin100/platform/packages/modules/Virtualization/+/363013) · [配套策略 363012](https://code.kylinos.cn/c/2030/kylin100/platform/system/sepolicy/+/363012)

两条新评审与 304899、304900 使用同一 topic `avf-vm-bridge-network`。在编译机用两个评审的文件验证了 `vmnic` 的 ARM64 Clippy、Rust 编译、`plat_sepolicy.cil` 和 SELinux neverallow 检查。实际生成的策略仅为 `vmnic` 添加两个地址 ioctl 和四个建桥或管理桥成员的 ioctl。[构建收据](build-summary.txt) · [重构验证脚本](validate.sh)

R2 实装测试使用已打包的产品实现验证了相同的固定桥地址行为。GitHub 研究档案保留实机检查、Gerrit 评审与留言回读。[R2 板测](../board-r2-install-20261208/README.md) · [304900 PS4 留言](comment-304900.md) · [Gerrit 回读](gerrit-receipt.json)
