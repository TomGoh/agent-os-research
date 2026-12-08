# Agent OS R2 安装镜像构建记录

R2 收录三项改动。AVF 为共享网桥上的各虚拟机显式配置单播 MAC，vmnic 在创建共享网桥时固定其 MAC 并保留本地转发表项，x-kernel 启动日志等级配置为 `warn`。产物审计以实机验证的 virtmgr 和 VM 配置散列、最终编译的 vmnic 散列作为输入，并与冻结版核对 crosvm 和三项 Guest 静态载荷。实机使用独立网络命名空间验证了内核创建网桥及固定 MAC 的行为。

## 发布结果

两个成品位于 `~/Kylin/misc/ISO`，整盘 SHA-256 校验列在 [SHA256SUMS](SHA256SUMS)，每个文件还有同目录的 `.iso.sha256`。[发布日志](publish.log)

| 文件 | 大小 | 安装项 |
| --- | ---: | --- |
| `Kylin100-Dev-pd2508-Ordinary-XHyper-AgentOS-R2-20261208-ARM64.iso` | 18,915,000,320 字节 | XHyper Agent OS，冻结 pKVM 对照 |
| `Kylin100-Dev-pd2508-Ordinary-XHyper-AgentOS-Compact-R2-20261208-ARM64.iso` | 14,818,082,816 字节 | XHyper Agent OS |

双入口回读 19 项成员，单入口回读 16 项成员。两者的 UEFI El Torito 引导记录、V10 镜像链接、启动载荷和新 `super.tar.gz` 均通过校验。双入口保留冻结 pKVM 三项安装载荷。差异传输复用了原归档的 4.64 GB 内容，实际从编译机接收约 54.6 MB。[双入口回读](iso-dual/iso-members.tsv) · [单入口回读](iso-compact/iso-members.tsv) · [动态分区审计](compiler/logs/audit.log) · [板测记录](../board-fix-20261208/README.md)

双入口 R2 已写入 Ventoy 数据卷根目录，整份文件的 SHA-256 回读与本地一致。Windows 于 2026-12-08 21:45:21 安全弹出该盘。[Ventoy 交付日志](ventoy-r2-delivery.log)

## 重构方法

编译机 `compiler` 在 `/data3/ago/agent-os-integrated-20261208` 使用原来的 `bp4a-userdebug` 构建缓存。最终 `superimage` 的结果和日志须来自 `logs/mac-fix-super-final.rc` 和 `logs/mac-fix-super-final.log`。远端归档存于 `/data3/ago/agent-os-integrated-20261208/mac-fix-package-final`，其中 `r2-inputs.txt` 记录 raw super、`super.tar.gz`、virtmgr、vmnic、crosvm 和 VM 配置的 SHA-256。`prepare-super-archive.sh` 能从相同构建结果重做归档，并逐字节核查解压后唯一的 `super.img`。远端已有归档可直接用于重构。

在包含原版 Compact 和双入口 ISO 的独立输出目录运行以下命令。新接收目录和各校验目录由本次重构独占。脚本先校验原版 ISO 与远端归档，在 ISO 内仅更新 XHyper 的 `super.tar.gz` 和两份构建清单，再验证安装载荷和 UEFI 引导记录。每次重构以当次生成的整盘校验文件为准。

```bash
record="$HOME/Kylin/agent-os/artifacts/integrated-iso-20261208/mac-fix"
remote=/data3/ago/agent-os-integrated-20261208/mac-fix-package-final
destination=/path/to/iso-rebuild
staging=$(mktemp -d "$destination/.receive.XXXXXXXX")
bash "$record/receive-super-archive.sh" "$remote" "$destination" "$staging"
python3 "$record/remaster-r2.py" compact "$staging/inputs" "$destination" \
    --evidence-dir "$staging/verify-compact"
python3 "$record/remaster-r2.py" dual "$staging/inputs" "$destination" \
    --evidence-dir "$staging/verify-dual"
```
