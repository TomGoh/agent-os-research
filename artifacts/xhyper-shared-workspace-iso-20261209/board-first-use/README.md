# 共享存储镜像装机初检与 V10 退出

2026 年 12 月 9 日，用户把单 XHyper 入口共享存储镜像安装到 `10.42.27.18`。网线接稳后，Android 使用静态地址 `10.42.27.18/24` 和网关 `10.42.27.253`。Android 能解析并访问外部地址。读回的 Agent OS 内核、虚拟机服务和实例配置均与镜像校验清单一致。运行中的 `crosvm`、`virtmgr` 和 `vmnic` 也与成品散列一致。[镜像构建清单](../BUILD-IDENTITY.txt) · [宿主和 Guest 状态读回](host-after-exit.txt)

Agent OS 通过桌面入口启动，实例 `1` 的 CID 为 `2048`，crosvm 进程编号为 `5100`。Guest 日志报告目录选择器入口 `/root/Android`、默认工作区 `/mnt/sl-shared`、内网地址 `10.92.191.10`，随后进入 `READY`。这次验证了装机后的共享入口初始化。双向文件内容的核对仍以另一次明确的读写测试为准。[启动和挂载结果](host-after-exit.txt) · [共享读写验收步骤](../../../doc/validation.md#检查-android-共享工作区)

## V10 虚拟机退出

用户在 Agent OS 运行时打开了 V10。监控同时看到 Agent OS 和 V10 的 crosvm 进程，V10 的进程编号为 `6517`。V10 配置使用 6 GiB 内存，关闭自动内存气球并请求大页。宿主的透明大页和共享内存大页模式分别是 `madvise` 和 `advise`。[故障前后采样](observer.txt) · [读回配置](host-after-exit.txt)

| 时间（北京时间） | 观测 |
| --- | --- |
| 10:54:06.836 | V10 的 vCPU 3 访问 Guest 物理地址 `0x1f3200000` 时，宿主缺页处理返回 `-ENOMEM`，`resume_action=1`。crosvm 同一毫秒报告 `vcpu crashed`。 |
| 10:54:53.143 | 管理进程收到 V10 crosvm 以状态 `33` 退出。距 vCPU 报错约 46 秒。 |
| 10:54:53.185 | `vmnic` 从共享网桥移除 V10 的 `avf_tap_2049`。Agent OS 的 `avf_tap_2048` 和 `eth0` 上游保留。Agent OS 实例和进程编号均维持原值，随后网桥收发字节继续增长。 |

`-ENOMEM` 是宿主在 vCPU 退出结构中提供的缺页处理结果。`crosvm` 读取 `XH_VCPU_EXIT_PAGE_FAULT` 类型中的 `attempt`，把 `-12` 转成错误文本并结束该虚拟 CPU 的执行。冻结的 crosvm 产物 `0c0fadc1` 包含这条诊断路径，对应来源提交 `2ef7baa323f6`。目前能定位到宿主需求分页的返回结果，进一步定位仍需同一时刻的宿主内核跟踪。宿主的可用内存是在 V10 退出后读取的。[本次缺页和退出日志](v10-exit.txt) · [crosvm 产物来源](../../integrated-iso-20261208/frozen-android-provenance.json)

集成 Agent OS 前的 12 月 8 日普通版 XHyper 对比基线也记录了 `attempt=-12`、`vcpu crashed` 和退出码 `33`。这次 V10 退出前，监控记录的 Android 网线链路和已有 Agent OS 实例均正常。此前 11 月的内核跟踪曾将同型故障关联到长时锁页过程中的页面迁移失败，本轮的日志还无法确定是否在相同内核函数返回。对比基线的完整记录位于 `xhyper-workspace/docs/artifacts/kylin100-compare-20261208-board18/README.md`。[集成前的退出日志](compare-baseline-exit.txt)
