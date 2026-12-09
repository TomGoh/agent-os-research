# 实验、构建与实机档案

这里保存麒麟 100 上 Agent OS 实验的证据和复现材料。系统如何工作、网络数据怎样传递，见[方案说明](../doc/README.md)。装机后怎样验证，见[实机验收手册](../doc/validation.md)。

## 按阶段查阅

| 阶段 | 内容与入口 |
| --- | --- |
| 验证 x-kernel 能否运行 DeepSeek Harness | 在麒麟 100 的 XHyper 环境中启动 x-kernel，构建虚拟机系统盘，从 Android 浏览器打开 DeepSeek Harness，并检查所需的 Linux 系统接口。[早期试验](xkernel-dsh-npvm-20261208/README.md) |
| 把 Agent OS 装入麒麟 100 | 固定 Android、宿主内核、XHyper 和虚拟机磁盘的版本，将应用、系统服务和网络配置打入安装镜像。[安装镜像构建与交付](integrated-iso-20261208/README.md) |
| 定位和修复实机问题 | 根据串口日志和抓包排查启动与网络故障，再验证固定网桥地址后两台虚拟机可以同时联网。[首版问题证据](integrated-iso-20261208/board-start-20261208/board-observation.txt) · [临时部署与复测](integrated-iso-20261208/board-fix-20261208/README.md) |
| 重新安装并正式验收 | 读回实装文件，验证首次启动、两台虚拟机并行访问外部 HTTPS，以及 V10 正常退出后 x-kernel 继续联网。[修订镜像装机验收](integrated-iso-20261208/board-r2-install-20261208/README.md) |
| 提交共享网桥修复 | 保存 Gerrit 父子提交关系、构建验证和原评审下的留言。[评审记录](integrated-iso-20261208/bridge-gerrit/README.md) |
| 共享 Android 工作目录 | 核对 V10 的文件共享方式，验证 x-kernel 读写 Android 目录并修复普通文件创建。[共享测试与构建记录](xkernel-shared-storage-20261209/README.md) |
| 交付集成共享目录的安装镜像 | 使用 `agentos` 分支的 Guest 内核，集成 Android 共享存储和 DSH 目录入口，保留一个 XHyper 安装选项。[镜像构建与交付记录](xhyper-shared-workspace-iso-20261209/README.md) |

## 按需要取用证据

- [虚拟机内核构建](xkernel-dsh-npvm-20261208/rebase/README.md)和[系统盘重建](xkernel-dsh-npvm-20261208/rootfs/README.md)记录了源码版本、依赖和校验值。
- [修订安装镜像的重构方法](integrated-iso-20261208/mac-fix/README.md)记录了参考镜像、编译机输入和打包脚本。[交付镜像校验表](integrated-iso-20261208/mac-fix/SHA256SUMS)记录实际发行文件名和 SHA-256。[U 盘读回记录](integrated-iso-20261208/mac-fix/ventoy-r2-delivery.log)可确认写入的文件。
- [实装文件校验](integrated-iso-20261208/board-r2-install-20261208/first-boot.txt)记录虚拟机管理程序、网络程序和配置的散列。[虚拟机启停和网络回读](integrated-iso-20261208/board-r2-install-20261208/r2-cold-bridge-dual-and-exit.txt)记录两份地址租约、两台虚拟机的 HTTPS 响应和 V10 退出状态。

Git 中保存版本清单、复现脚本、校验值和有助于复查结论的日志。ISO、内核二进制和虚拟机磁盘保存在工作机或编译机，按照相应记录校验或重建。试验目录中的监控进程编号、临时锁和已取消的传输记录供本机排查使用。
