# ARM64 x-kernel 变基与构建

2026-12-08 通过 `git ls-remote` 和 `git fetch` 核对 `openkylin/x-kernel` 的 `main`，基点为 `3652798b5c1d214c95163ac37d7e05ebf193e6b3`。原修复分支的 `78586b51fd099383ac41c0e938b082983f53073d` 保存在 `refs/backup/fix/gunyah-coherent-dma/20261208`。本地 `fix/gunyah-coherent-dma` 已在 `~/Kylin/xkernel-workspace/.wt-xkernel-gunyah-coherent-dma` 变基，保留两笔提交和作者。原 `main` 工作树干净。未推送。[引用](refs.txt) · [变基日志](rebase.log) · [提交差异](range-diff.txt)

| 旧提交 | 新提交 | 适配内容 |
| --- | --- | --- |
| `e8b9d9083` | `fa9445c2e` | 保留 `restricted-dma-pool` 和无预留池时的普通页分配，沿用主线已有的平台回调和页表同步；分配和释放继续使用同一来源。 |
| `78586b51f` | `7745e7a57` | 将 Host 模拟设备的缓存一致性要求移到主线 `DmaMappingIf`，按 XHyper 配置使用普通可缓存共享映射，原硬件 DMA 配置继续走非缓存路径。 |

编译机 `/data3/ago/xkernel-dsh-npvm-20261208/kernel-src` 从确切提交 `7745e7a57ec23c1d0c957ace7dc4a6f7462b8ae9` 干净构建。`make defconfig`、`make -j96 build` 成功。成品使用 4 KiB 小端 ARM64 Linux Image 格式，2 vCPU，启用 ext4、virtio PCI 块设备和网卡、PTY、第二块盘作为根文件系统，以及 Host 缓存一致 DMA。关闭 pKVM 客户机的 MMIO guard 与逐页共享。默认来宾 `10.0.2.15`，网关 `10.0.2.2`。[构建脚本](build-kernel.sh) · [解析配置](.config) · [构建日志](kernel-build.log)

`kernel.bin` 为 12,685,329 字节，回读 SHA-256 `32ed16baf9b3cf907163e63243af511737549093bdaf56a3f803802bb1f75bbd`。[镜像头和散列校验](kernel-proof.txt) · [构建元数据](bundle.toml)

修改的 Rust 源码通过格式检查，目标配置运行 `xkmake clippy` 返回 0。完整 `make clippy` 的仓库卫生前置检查要求 `cargo-shear`、`licensure`，这两个工具在编译机缺失，改用同一配置直接运行项目的 xkmake Clippy 检查。[目标 Clippy 日志](kernel-xkmake-clippy.log) · [完整入口日志](kernel-clippy.log)

## 获取固定源码并构建

`xkernel-dma-fixes.bundle` 保存两笔变基后的原始提交。以下命令在新的目录取回上游基点和归档提交，再使用板测所用的构建配置。

```bash
bash prepare-kernel-source.sh /path/to/new-xkernel-checkout
cd /path/to/new-xkernel-checkout
cp platforms/kplat-aarch64/gunyah_crosvm_defconfig .config
make defconfig
make build
```
