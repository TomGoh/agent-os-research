# DSH 在 x-kernel 上的运行依赖核查

2026-12-08 核查 Android `10.42.27.18` 上运行的 ARM64 Guest。内核构建提交为 `7745e7a57ec2`，根盘为 Debian/glibc，Node 为 `24.22.3`，官方 DSH 为 `0.2.3-alpha.4`，对应 fork 提交 `da0d9842537f`。核查使用同一台 XHyper 非保护 Guest。宿主启动 ID 与 crosvm PID 保持原值。试验只运行独立诊断进程和临时文件，保持了用户会话和浏览器配置。详见[根盘清单](../rootfs/runtime-manifest.toml)和 [Via 端到端验收](../browser/browser-replay-20261208/README.md)。

## 已确认影响 DSH 的缺口

| 功能 | 证据 | 影响 |
| --- | --- | --- |
| DSH Shell 和受限 PTC 工作流的 Landlock 沙箱 | ARM64 的 `landlock_create_ruleset`、`landlock_add_rule`、`landlock_restrict_self`（444–446）都返回 `ENOSYS`。已随 DSH 安装的 `landlock-run --probe` 退出码为 125。 | DSH 无法通过 Landlock 启用 `read-only` 或 `workspace-write` 模式的受限进程。当 Bubblewrap 也不可用时，Shell 请求升级权限。使用同一沙箱服务的受限 PTC 工作流会遇到同一依赖。 |
| DSH Shell 和受限 PTC 工作流的 Bubblewrap 沙箱 | 根盘没有 `bwrap`。临时提取经过 SHA-256 校验的 Debian ARM64 Bubblewrap `0.13.1` 后，`--version` 成功。DSH 的真实只读配置仍以 `ENOENT` 失败，错误发生在为 `/dev/null` 安装设备绑定挂载后重新打开 `/newroot/null`。独立探测中，Guest 能通过 `O_PATH` 打开 `/dev/null`，但对应 `/proc/self/fd` 链接为 `/null`，Linux 对照为 `/dev/null`。简单的嵌套 tmpfs 和文件绑定对照通过，Bubblewrap 路径的进一步定位仍需单独确认。 | 补装软件包不能独自打通本次测试的 Bubblewrap 路径。当前证据指向设备文件的路径呈现或挂载相关语义。 |
| 持久终端的前台状态和等待输入检测 | 运行中 Guest 缺少 `/proc/<pid>/task/<tid>/syscall`、`/proc/<pid>/mem`。冻结源码没有输出 epoll `fdinfo` 的 `tfd:` 行，进程 `stat` 中的 `tty_nr` 和 `tpgid` 留为零。 | DSH 无法可靠识别前台进程组及其等待输入的状态。ARM64 `node-pty` 实测完成启动 Bash、输入回显和终端缩放。标准预设的 Bash 子进程也实测通过。 |
| 进程资源和诊断数据 | 写入 16 MiB 缓冲区后，Guest 的 Node 报告 `process.memoryUsage().rss = 0`、`os.cpus().length = 0`。冻结版 `/proc/<pid>/stat` 未填写 RSS 和部分 CPU 统计字段，`/proc/stat` 只输出汇总 CPU 行。`/proc/net/unix`、`/proc/net/tcp` 缺失。 | Node 和依赖这些 procfs 字段的工具可能误报内存、CPU 数量或套接字状态。DSH 查询 systemd 用户管理器时会用 `/proc/net/unix`，并支持后备查询。 |
| 系统调用跟踪 | 根盘自带 `strace`，但跟踪自己的 `/bin/true` 子进程时，`PTRACE_TRACEME` 返回 `ENOSYS`。 | 当前无法用 Guest 内的 `strace` 枚举 DSH 的所有系统调用。该限制影响调试能力。 |

DSH Linux 沙箱依次探测 Bubblewrap 和 Landlock。其原生文件读取工具走独立的文件服务，因此此前 UnixBench 问答能在拒绝 Shell 权限申请后完成。相关源码包括 [DSH 沙箱选择](https://github.com/TomGoh/deepseek-harness/blob/da0d9842537f4ce472691d53ad9467eaa5a0b0a8/packages/sandbox/sandbox-local/src/index.ts#L553)、[Shell/PTY 子进程](https://github.com/TomGoh/deepseek-harness/blob/da0d9842537f4ce472691d53ad9467eaa5a0b0a8/packages/subprocess/subprocess-local/src/index.ts#L250)、[PTC 子进程的沙箱入口](https://github.com/TomGoh/deepseek-harness/blob/da0d9842537f4ce472691d53ad9467eaa5a0b0a8/packages/ptc-runtime/ptc-runtime-node/src/worker.ts#L310)、[终端前台状态检测](https://github.com/TomGoh/deepseek-harness/blob/da0d9842537f4ce472691d53ad9467eaa5a0b0a8/packages/subprocess/subprocess-local/src/process-inspector.ts#L447)、以及 x-kernel 固定构建提交中的 `process/kprocess/src/stat.rs` 与 `fs/filesystems/procfs/src/task_nodes/root.rs`。[取得对应的 x-kernel 源码](../rebase/README.md)

Bubblewrap 对目的文件描述符调用 `readlink`，随后使用返回的路径设置绑定挂载属性。独立对照确认了 devfs 描述符路径异常和普通 `O_PATH`、tmpfs、文件绑定调用的可用性。本轮未完成整个 Bubblewrap 工作区写入隔离验收。详见 [Bubblewrap 路径处理源码](https://raw.githubusercontent.com/containers/bubblewrap/v0.13.1/bind-mount.c)和 [Debian 软件包来源及校验值](https://packages.debian.org/en/sid/arm64/bubblewrap/download)。

复测时从 [Debian 发布源](https://deb.debian.org/debian/pool/main/b/bubblewrap/bubblewrap_0.13.1-1_arm64.deb)取得同名文件，再执行 `python3 -B run-bwrap-probe.py`。探测脚本会复核数据的 SHA-256。

## 根盘和部署能力

- BusyBox 负责 Guest 初始化。根盘没有 `systemd-run`、`systemctl`、D-Bus 守护进程或系统总线套接字。DSH 优先用 systemd 用户 scope 管理子进程组，当前可退回 POSIX 进程组。实际 Node 子进程能以独立进程组运行 Bash 并正确回收。冻结配置编入了 cgroup v2，当前运行环境没有挂载对应的 cgroup 控制文件。详见 [DSH 进程管理选择](https://github.com/TomGoh/deepseek-harness/blob/da0d9842537f4ce472691d53ad9467eaa5a0b0a8/packages/subprocess/subprocess-local/src/index.ts#L210)和[内核配置第 57 行](../rebase/.config)。
- 系统 Git 缺失，影响 Git 命令和工作区差异汇总。DSH 能保留本身文件工具的变更记录。系统 PATH 中没有 `rg`，但 DSH 随包提供的 ARM64 ripgrep 已实测能搜索文件。根盘同样没有 `curl`、图形通知及外部打开命令、Guest Chromium 和 SSH 服务。这些组件按启用的工具功能配备。详见 [Git 变更统计回退](https://github.com/TomGoh/deepseek-harness/blob/da0d9842537f4ce472691d53ad9467eaa5a0b0a8/packages/deliverables/workspace-changes/src/index.ts#L125)和 [DSH 内置 ripgrep](https://github.com/TomGoh/deepseek-harness/blob/da0d9842537f4ce472691d53ad9467eaa5a0b0a8/packages/util/ripgrep/src/index.ts#L14)。
- 浏览器运行在 Android。该轮试验的虚拟机代理只放行模型端点 `api.deepseek.com:443`，已经完成真实模型推理。DeepSeek 账号登录还有 `platform.deepseek.com` 和 `harness.deepseek.com`，外部 HTTP MCP 等插件也需要各自的目标地址。入口卡顿仍未归因到某个系统调用。详见[代理路径](../browser/model-egress/README.md)和 [DSH 账号服务端点](https://github.com/TomGoh/deepseek-harness/blob/da0d9842537f4ce472691d53ad9467eaa5a0b0a8/packages/account/deepseek-account/src/index.ts#L73)。

## 验证边界和原始结果

真实运行探测通过了普通 Bash、Node 独立子进程、Unix 套接字对、`inotify` 和 Node `fs.watch`、内置 ripgrep、PTY 输入和缩放。`pidfd_open`、`memfd_create` 和基础 `io_uring_setup` 能创建描述符，`seccomp` 的动作查询和 `PR_GET_NO_NEW_PRIVS` 返回成功，`clone3` 能识别无效用户指针。挂载、用户、PID 和网络命名空间的独立 `unshare` 调用均成功。上述单点检查覆盖所测接口，无法替代整套隔离语义验收。

`rseq` 和 `keyctl` 实测返回 `ENOSYS`。截至本轮，常规网页对话、文件读取、搜索和会话保存均未显示依赖这两个接口。`io_uring` 还有未覆盖的操作，当前没有确认 DSH 功能因此受阻。Landlock 版本查询的 Linux 语义见[内核文档](https://docs.kernel.org/6.8/userspace-api/landlock.html)。

- [Guest 系统调用、根盘程序和运行服务](guest-probe.txt)
- [Node、PTY、文件监听、内置搜索和 procfs 数据](node-probe.txt)
- [DSH 真实 Bubblewrap 配置的探测结果](bwrap-probe.txt)
- [挂载和文件描述符路径对照](mount-path-probe.txt)
- [WSL Linux 的 `/proc` 与 `O_PATH` 正向对照](linux-proc-control.txt)
