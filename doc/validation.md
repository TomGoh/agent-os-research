# Agent OS R2 实机验收手册

本手册适用于麒麟 100 普通版 `pd2508-bp4a-userdebug` 的 XHyper Agent OS 安装项。R2 有双入口和单入口两种 ISO，XHyper 系统载荷相同。双入口还可以安装冻结的 pKVM 对照。以下命令以已安装的 `10.42.27.18:5555` 为例，复测其他设备时用 `adb devices -l` 确认对应序列号。[方案与 SVG](README.md) · [R2 镜像校验](../artifacts/integrated-iso-20261208/mac-fix/SHA256SUMS)

## 1. 安装与初始检查

在 Ventoy 中启动文件名带 `AgentOS-R2` 的 ISO，然后选择 `Install Kylin 100 (XHyper with Agent OS)`。安装后，Android 可以照常配置办公网的静态 IP、默认网关和 DNS。Android 为 Guest 另建 `avf_br0`，并在它上面发放内部 DHCP 租约。

```sh
serial=10.42.27.18:5555
adb -s "$serial" shell getprop sys.boot_completed
adb -s "$serial" shell getprop init.svc.xkernel_vm_service
adb -s "$serial" shell pm path com.kylinos.agentos
adb -s "$serial" shell pm path com.kylinos.agentos.runtime
adb -s "$serial" shell getenforce
adb -s "$serial" shell su 0 /system_ext/bin/xkernel_vmctl status
```

开机完成后应看到 `1`，管理服务应为 `running`，两个 APK 都应有实际路径。首次打开 App 前，实例通常为 `STOPPED`。本次实机记录来自普通工程镜像的 `Permissive` 环境。命令中的 `su 0` 需要设备允许该调试方式。[初版启动记录](../artifacts/integrated-iso-20261208/board-start-20261208/board-observation.txt) · [R2 板测记录](../artifacts/integrated-iso-20261208/board-fix-20261208/README.md)

## 2. Agent OS 冷启动

1. 从 Android 桌面打开 **Agent OS**，记录点击时间。等待内嵌 WebView 显示 DSH 的真实页面。
2. 读取 `xkernel_vmctl status` 和串口。串口先出现 `AGENT_OS_GUEST_IPV4=<租约>`，然后出现 `AGENT_OS_GUEST_READY`，实例随后显示 `READY`。
3. 在 DSH 页面手动配置模型凭据，打开新会话并发送一条简短请求。记录应答是否流式到达并结束。使用同一会话刷新或重新打开 App 时，核对 Guest 的 CID 和会话状态。

```sh
adb -s "$serial" shell su 0 /system_ext/bin/xkernel_vmctl status
adb -s "$serial" shell su 0 /system_ext/bin/xkernel_vmctl console |
  grep -E 'udhcpc:|AGENT_OS_GUEST_(IPV4|READY|[A-Z_]*FAILED)'
```

在 R2 临时部署的实机样本中，x-kernel 获得 `10.181.99.12` 后约在启动 19 秒时可观察到 `READY`。设备负载和首次实例盘复制会影响冷启动耗时。未配置模型凭据时，可先验收 DSH 页面和匿名 HTTP `401`。这一步证明本机回环、AVF vsock 和 Guest Web 服务已经连成完整路径。[R2 冷启动状态](../artifacts/integrated-iso-20261208/board-fix-20261208/verify-agent-os-ready.txt) · [匿名网页探测](../artifacts/integrated-iso-20261208/board-fix-20261208/agent-os-vsock-and-http.txt)

## 3. 两台虚拟机同时联网

通过 **OS 之 OS** 的电源按钮启动 V10 Linux 虚拟机。具备设备调试权限时，也可以使用系统安装的启动器。此操作会打开 V10 窗口。

```sh
adb -s "$serial" shell su 0 am start -W --user 0 \
  -a android.virtualization.VM_LAUNCHER \
  -n com.android.virtualization.vmlauncher/.MainActivity
```

以下命令在 Android 的有权限 shell 中执行。核对实际运行中的 crosvm 参数和父进程。每次启动分配的 CID 和 DHCP 租约会变化。

```sh
for vm_name in crosvm_agent_os crosvm_kylinos; do
  vm_pid=$(pidof "$vm_name") || continue
  printf '%s %s\n' "$vm_name" "$vm_pid"
  tr '\0' '\n' < "/proc/$vm_pid/cmdline" | grep -A1 -E '^--(cid|mem|net)$'
  manager_pid=$(awk '/^PPid:/{print $2}' "/proc/$vm_pid/status")
  sha256sum "/proc/$manager_pid/exe"
done
ls -1 /sys/class/net/avf_br0/brif
cat /sys/class/net/avf_br0/address /sys/class/net/avf_br0/addr_assign_type
dumpsys tethering | grep -E 'avf_br0 -|Current upstream interface|IpServer.*client:'
```

通过时，crosvm 的 `--net` 参数含两组不同的 MAC，`brif` 有两个 TAP，Tethering 显示两笔不同的租约。R2 的 `virtmgr` 散列可从 ISO 的 `build-info/BUILD-IDENTITY.txt` 获取。网桥地址类型 `3` 表示其 MAC 已由程序显式设置。记录启停前后的网桥 MAC，用于核对其生命周期。[R2 文件身份](../artifacts/integrated-iso-20261208/mac-fix/iso-dual/BUILD-IDENTITY.txt) · [双 VM 实测](../artifacts/integrated-iso-20261208/board-fix-20261208/dual-fixed-https.txt)

在 V10 的终端验证网络时，可直接执行下列命令。无凭据访问 `/models` 预期返回 `401`，表示 Guest 完成了 DNS、TLS 和 HTTP 访问。[V10 HTTPS 日志](../artifacts/integrated-iso-20261208/board-fix-20261208/dual-fixed-https.txt)

```sh
ip -4 -br addr
ip -4 route
curl --noproxy '*' --max-time 15 -sS -o /dev/null \
  -w 'HTTPS_STATUS=%{http_code}\n' https://api.deepseek.com/models
```

在 Agent OS 中用 WebView 发送一条模型请求，记录 DSH 是否收到并完成应答。此次板测的无凭据证据来自 Guest 的 GitHub 发布查询，`MISSING_RELEASE` 表示已经得到 GitHub 的 HTTP 响应，激活版本仍为 `seed`。`DOWNLOAD_FAILED` 表示获取失败，需要结合实际链路定位。`probe-guest-control.c` 的 `status` 模式经 Host 原生 vsock 读取运行状态，可用于定位 WebView 之前的控制通道。便携式安装验收使用 App 本身的模型请求。[x-kernel 并行 HTTPS 日志](../artifacts/integrated-iso-20261208/board-fix-20261208/xkernel-https-during-v10.txt) · [Guest 控制探针源码](../artifacts/integrated-iso-20261208/board-fix-20261208/probe-guest-control.c)

## 4. 停止其中一台虚拟机

1. 记下两台 crosvm 的 PID、CID、桥成员和 `avf_br0` 的 MAC。通过 V10 终端执行 `poweroff`。
2. 等其 crosvm 以状态 `0` 正常退出，并确认 V10 的 TAP 已从 `brif` 移除。资源回收期间，Guest 可能已停止而 Host 进程仍在退出。
3. 比较 x-kernel 的 PID、CID、租约和 `READY` 状态，确认共享桥仍使用原 MAC。重新从 Agent OS 发起同样的网络请求，并确认它完成。
4. 若要覆盖反向顺序，重新启动 V10，然后从 Agent OS 工具栏正常停止 x-kernel。检查 V10 的租约、路由和 HTTPS。完成后再测试最后一台 VM 退出，确认共享桥和 Tethering 下游都被回收。

R2 正式 ISO 重装已验证 Agent OS 冷启动、V10 默认 6 GiB 与 x-kernel 并发 HTTPS，以及 V10 正常退出后原 x-kernel 继续联网。反向退出顺序和使用实际模型凭据的推理仍需实测。V10 在冻结基线上出现过偶发 `ENOMEM`，临时部署首轮也记录到相同类型的退出，其后两轮和 R2 实装复测均通过。遇到 crosvm 退出码 `33` 时，应保留该次日志并按 VM 崩溃记录。[固定 MAC 后成员变化复测](../artifacts/integrated-iso-20261208/board-fix-20261208/pinned-bridge-membership-retest.txt) · [首轮 V10 退出证据](../artifacts/integrated-iso-20261208/board-fix-20261208/v10-exit-detail.txt) · [R2 实装复测](../artifacts/integrated-iso-20261208/board-r2-install-20261208/r2-cold-bridge-dual-and-exit.txt)

## 5. 按证据定位故障

| 表现 | 下一条直接证据 | 本次实例 |
| --- | --- | --- |
| App 一直显示启动中 | 查 VM 是否已创建，再看串口的最后一条启动标记。 | 找到运行中的 crosvm 与 `udhcpc: broadcasting discover` 后，按 DHCP 路径排查。 |
| TAP 已有 DHCP Discover，网桥收不到 | 对比同一时间窗的 TAP 和网桥 DHCP 帧头及源 MAC。 | 源 MAC 全零时，Linux 网桥在入口丢弃。AVF 显式传入 CID 派生的单播 MAC 后，Guest 成功取得租约。 |
| Guest 已拿到地址，120 秒又报失败 | 看开启的日志级别，以及 DHCP、vsock 和 DSH 各自完成的时间。 | `loglevel=4` 启用 debug，串口影响启动。`loglevel=warn` 的板测在 19 秒内达到 `READY`。 |
| 第二台退出后 DSH 页面仍在，模型网络失败 | 比较网桥当前 MAC 和 Guest 报文内的网关目的 MAC，同时检查桥地址类型。 | 旧版网桥自动换 MAC，DNS 请求继续发给旧地址。固定网桥地址后原实例恢复。 |
| App 可显示页面，模型请求失败 | 分别核对 Guest 的 DNS、TLS、模型 HTTP 响应，以及 DSH 的模型配置。 | `READY` 与匿名 `401` 已覆盖应用通道，完整模型请求仍需验证 Key、模型和流式输出。 |

分析时优先使用限制到 DHCP、DNS 帧头的抓包，避免记录模型请求、入口令牌或会话内容。冷网桥的受控复测可运行归档的隔离脚本，对照相同 MAC 写入和不同 MAC 写入的单播表现。[首轮 DHCP 抓包](../artifacts/integrated-iso-20261208/board-start-20261208/tap-dhcp.txt) · [网关 MAC 恢复证据](../artifacts/integrated-iso-20261208/board-fix-20261208/xkernel-bridge-mac-recovery.txt) · [冷网桥隔离脚本](../artifacts/integrated-iso-20261208/board-fix-20261208/check-bridge-cold-address.sh)
