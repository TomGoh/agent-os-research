# Agent OS 实机验收手册

麒麟 100 电脑启动后，Android 负责显示桌面和管理本机网络。打开桌面上的 **Agent OS** 应用，系统会启动一台使用 x-kernel 内核的虚拟机。DeepSeek Harness 是在这台虚拟机内运行的智能助手服务，简称 DSH。Agent OS 应用会显示 DSH 提供的对话页面。

同一台电脑还可以运行 V10 虚拟机。V10 是麒麟 100 原有的 Linux 桌面虚拟机，可以从 Android 的 **OS 之 OS** 打开。实机验收覆盖 Agent OS 打开对话页面、DSH 访问 Android 工作区、两台虚拟机同时联网，以及关闭 V10 后 Agent OS 继续联网。[项目说明](README.md)

## 1. 确认设备已安装目标镜像

要验收共享工作区，使用 2026 年 12 月 9 日交付的单 XHyper 入口共享存储镜像。通过 Ventoy 启动后，选择 `Install Kylin 100 (XHyper with Agent OS)`。该选项会安装带 Agent OS 的麒麟 100 普通版工程镜像。复测原联网结果时，也可使用 2026 年 12 月 8 日网络验收镜像中的同名选项。[共享存储镜像及校验值](../artifacts/xhyper-shared-workspace-iso-20261209/README.md) · [原网络验收镜像](../artifacts/integrated-iso-20261208/mac-fix/README.md)

进入 Android 桌面后，按办公网要求为电脑配置 IP 地址、默认网关和 DNS 服务器。电脑可以使用静态 IP。Android 会为两台虚拟机另建内部网络，并在其中通过 DHCP 自动分配地址。虚拟机在一定期限内使用获分配的地址，这项分配记录称为 DHCP 租约。

需要查看设备内部状态时，在工作电脑上使用 Android 调试桥（ADB）。ADB 可以在已授权调试的设备上执行命令。先运行 `adb devices -l`，确认目标设备列为 `device`。以下示例的 `10.42.27.18` 是 Android 的管理地址，`5555` 是 ADB 连接端口。复测其他设备时，把 `serial` 的值换成列表中对应的设备标识。示例中的 `su 0` 用于在已允许该调试方式的工程镜像上取得设备管理员权限。

```sh
adb devices -l
serial=10.42.27.18:5555

adb -s "$serial" shell getprop sys.boot_completed
adb -s "$serial" shell getprop init.svc.xkernel_vm_service
adb -s "$serial" shell pm path com.kylinos.agentos
adb -s "$serial" shell pm path com.kylinos.agentos.runtime
adb -s "$serial" shell getenforce
adb -s "$serial" shell su 0 /system_ext/bin/xkernel_vmctl status
```

Android 启动完成时，第一项应返回 `1`，虚拟机管理服务应为 `running`，两个应用包都应返回安装路径。首次打开 Agent OS 前，虚拟机通常为 `STOPPED`。本次实机的 SELinux 输出为 `Permissive`。[装机后的系统与应用检查记录](../artifacts/integrated-iso-20261208/board-r2-install-20261208/first-boot.txt)

## 2. 首次打开 Agent OS

1. 从 Android 桌面打开 **Agent OS**，等待应用内显示 DSH 对话页面。
2. 如需核对启动过程，在工作电脑上执行下列命令。第一条读取虚拟机当前状态。第二条读取虚拟机通过串口输出的启动日志。
3. 使用有效的模型访问凭据完成推理验收时，在 DSH 页面配置模型服务，发出一条简短的测试请求。确认回复逐步显示并正常结束。重新打开应用后，可以核对会话内容及虚拟机编号，确认是否回到了同一个会话和实例。

```sh
adb -s "$serial" shell su 0 /system_ext/bin/xkernel_vmctl status
adb -s "$serial" shell su 0 /system_ext/bin/xkernel_vmctl console |
  grep -E 'udhcpc:|AGENT_OS_GUEST_(IPV4|READY|[A-Z_]*FAILED)'
```

正常启动时，串口先出现 `AGENT_OS_GUEST_IPV4`，表示虚拟机取得了 IPv4 地址，随后出现 `AGENT_OS_GUEST_READY`，状态命令应返回 `READY`。装机实测从管理服务发起创建到报告 DSH 就绪约 **17 秒**。首次复制虚拟磁盘以及设备负载都会影响耗时。[首次启动计时](../artifacts/integrated-iso-20261208/board-r2-install-20261208/agent-os-first-ready-timing.txt)

应用能显示页面，说明 Android 应用已能访问虚拟机内的网页服务。测试时，向 Android 侧的网页转发接口发起匿名请求，收到 HTTP `401`，表示网页服务已接收请求并要求提供身份凭据。模型推理的验收依据是使用有效凭据发出请求后，收到完整的模型回复。[网页转发探测](../artifacts/integrated-iso-20261208/board-r2-install-20261208/android-web-anonymous.txt)

### 检查 Android 共享工作区

1. 用 Android 文件管理器在 `Documents` 下创建一个用于验收的子目录，并放入一个有已知内容的文本文件。打开 Agent OS 的 DSH 页面，在「添加工作区」的「主目录」下进入 **Android**，确认可看到 `Documents` 及测试文件，选中测试子目录。
2. 通过 DSH 的工具读取测试文件，在同一子目录新建一个文本文件并写入可核对的内容。再从 Android 文件管理器打开新文件，核对文件名和内容。需要单独确认文件系统读写时，也可以在具备调试条件的 Guest 终端操作 `/mnt/sl-shared/Documents` 下的测试子目录。
3. 如需确认安装版本和挂载状态，用 ADB 核对成品配置、Guest 内核散列和串口记录。如果 DSH 页面已打开却没有 **Android** 入口，先核对 `share_android_storage` 是否启用、串口是否报告挂载失败，以及启动程序是否输出选择器入口。共享文件与 DSH 会话通过不同的路径验收。

```sh
adb -s "$serial" shell su 0 grep share_android_storage /system_ext/etc/agent_os/xkernel_vm.json
adb -s "$serial" shell su 0 sha256sum /system_ext/etc/agent_os/kernel.bin
adb -s "$serial" shell su 0 /system_ext/bin/xkernel_vmctl console |
  grep -E 'optional 9P host share|AGENT_OS_GUEST_SHARED_'
```

`share_android_storage` 应为 `true`，内核散列应与当前镜像构建清单的 `xkernel_kernel_sha256` 一致。默认配置下，串口应显示 `/root/Android` 选择器入口和 `/mnt/sl-shared` 工作区。确认为同一份文件时，以 Android 和 Guest 两端的实际读写结果为准。此前的读写和选择器验证来自临时部署，安装此 ISO 后应重复上述检查。[镜像构建清单](../artifacts/xhyper-shared-workspace-iso-20261209/BUILD-IDENTITY.txt) · [共享目录实机记录](../artifacts/xkernel-shared-storage-20261209/README.md)

## 3. 验证两台虚拟机同时联网

保持 Agent OS 的虚拟机运行，从 Android 打开 **OS 之 OS**，用其中的电源按钮启动 V10。具备设备调试权限时，也可用下列命令打开同一个 V10 启动窗口。

```sh
adb -s "$serial" shell su 0 am start -W --user 0 \
  -a android.virtualization.VM_LAUNCHER \
  -n com.android.virtualization.vmlauncher/.MainActivity
```

等 V10 进入 Linux 桌面后，在其终端执行下列命令。前两条核对 IPv4 地址和路由，最后一条访问 DeepSeek 的模型列表接口。匿名访问预期返回 `HTTPS_STATUS=401`，说明虚拟机完成了域名解析、建立了加密连接，并收到了服务端要求身份凭据的 HTTP 响应。[两台虚拟机的实测记录](../artifacts/integrated-iso-20261208/board-r2-install-20261208/r2-cold-bridge-dual-and-exit.txt)

```sh
ip -4 -br addr
ip -4 route
curl --noproxy '*' --max-time 15 -sS -o /dev/null \
  -w 'HTTPS_STATUS=%{http_code}\n' https://api.deepseek.com/models
```

V10 运行期间，可在 Agent OS 的 DSH 页面发起一条已配置凭据的模型请求，同时检查另一台虚拟机的实际出网。既有实测使用了一次独立的无凭据 HTTPS 查询，在 x-kernel 虚拟机内查询 GitHub 上一个不存在的发布标签。记录中的 `MISSING_RELEASE` 说明此次收到了 GitHub 的 HTTP 响应，已启用的发行版本仍为 `seed`。若探测返回 `DOWNLOAD_FAILED`，应结合地址、路由和域名解析结果定位原因。[x-kernel 无凭据联网探测](../artifacts/integrated-iso-20261208/board-r2-install-20261208/xkernel-https-first.txt) · [并行联网记录](../artifacts/integrated-iso-20261208/board-r2-install-20261208/r2-cold-bridge-dual-and-exit.txt)

### 如果需要核对虚拟网卡与网桥

两台虚拟机各有一张虚拟网卡。Android 为每张虚拟网卡建立一个对应的 TAP 接口，相当于把该虚拟机接入 Android 网桥 `avf_br0` 的一个端口。MAC 地址用于在同一段网络中识别接口。这里需要记录两台虚拟机各自的网卡 MAC，以及网桥接口自己的 MAC。关闭其中一台虚拟机后，可以据此判断剩余虚拟机的网关地址是否发生变化。

先在工作电脑运行 `adb -s "$serial" shell`，在设备终端内用 `su 0` 取得管理员权限，再执行以下命令。`crosvm_agent_os` 和 `crosvm_kylinos` 分别是 Agent OS 与 V10 对应的虚拟机进程名。`--cid` 后的数值是当前虚拟机的实例编号，`--mem` 后的数值是配置的内存大小。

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

两台虚拟机的 `--net` 参数应显示不同的 MAC。`brif` 列出网桥的端口，应有两个 TAP。Android 网络共享服务的状态信息应显示两笔不同的 DHCP 租约。桥的地址类型 `3` 表示程序已显式设置桥 MAC。可以将管理进程的 SHA-256 校验值与镜像构建清单中的 `virtmgr` 条目核对，以确认运行的是哪个安装产物。[安装产物清单](../artifacts/integrated-iso-20261208/mac-fix/iso-dual/BUILD-IDENTITY.txt) · [实装网桥与租约回读](../artifacts/integrated-iso-20261208/board-r2-install-20261208/r2-cold-bridge-dual-and-exit.txt)

## 4. 确认 V10 退出后 Agent OS 仍可联网

1. 记下两台虚拟机的进程编号（PID）、实例编号（CID）、TAP 名称和网桥 MAC。在 V10 终端执行 `poweroff`。
2. 等待 V10 的虚拟机进程以状态 `0` 正常退出，再确认它的 TAP 已离开网桥。V10 桌面消失后，Android 可能还在回收虚拟机资源。
3. 核对 Agent OS 的进程编号、实例编号和网桥 MAC 与退出前一致，虚拟机状态仍为 `READY`。重做并行测试中使用的 Agent OS 联网检查，确认请求能够完成。

修订镜像的装机实测覆盖了 Agent OS 首次启动、V10 配置 6 GiB 内存时两台虚拟机并行发出 HTTPS 请求，以及 V10 退出后原有 x-kernel 实例继续联网。使用实际模型凭据的推理测试和反向退出测试仍待完成。反向退出测试需要保持 V10 运行，通过 Agent OS 工具栏停止 x-kernel，随后复测 V10 的租约、路由和 HTTPS。完成后可再退出最后一台虚拟机，以确认网桥及其网络共享状态已被回收。[装机后的完整实测记录](../artifacts/integrated-iso-20261208/board-r2-install-20261208/README.md)

## 5. 根据现象查找故障位置

| 观察到的现象 | 下一步查看什么 |
| --- | --- |
| Agent OS 长时间停留在启动界面。 | 先查虚拟机进程是否已创建，再检查最近的串口消息。如果最后反复出现 `udhcpc: broadcasting discover`，虚拟机正在尝试自动获取 IP 地址。 |
| 网卡已发出 DHCP 请求，虚拟机仍拿不到地址。 | 在同一时间段对照 TAP 与网桥上的请求。若 TAP 上的源 MAC 为全零，网桥会丢弃该帧。修订镜像为每台虚拟机的网卡提供有效的单播 MAC。[首次故障抓包](../artifacts/integrated-iso-20261208/board-start-20261208/tap-dhcp.txt) |
| 虚拟机已拿到地址，启动仍超时。 | 对照串口中的地址取得与服务就绪时间，同时核对日志设置。首版的 `loglevel=4` 会启用大量调试日志，修订镜像采用 `loglevel=warn`。[启动超时记录](../artifacts/integrated-iso-20261208/board-fix-20261208/timed-start-2049.txt) |
| V10 退出后，Agent OS 页面仍在，外部请求却失败。 | 对照网桥 MAC、地址类型与虚拟机发包时使用的网关 MAC。排查时曾发现网桥自动更换地址，而虚拟机仍使用旧地址。固定网桥 MAC 后恢复了联网。[网桥故障复现](../artifacts/integrated-iso-20261208/board-fix-20261208/xkernel-bridge-mac-recovery.txt) · [网桥隔离复测](../artifacts/integrated-iso-20261208/board-fix-20261208/check-bridge-cold-address.sh) |
| Agent OS 页面可见，模型请求却失败。 | 先确认虚拟机能解析模型服务域名并完成 HTTPS，再检查模型访问凭据、所选模型和实际响应。需要确认虚拟机内服务是否就绪时，可用控制探针的 `status` 模式从 Android 查询。[控制探针源码](../artifacts/integrated-iso-20261208/board-fix-20261208/probe-guest-control.c) |
| Agent OS 已就绪，添加工作区时看不到 **Android**。 | 核对共享开关、Guest 的 9P 挂载和 `/root/Android` 的创建日志。[共享目录验收步骤](#检查-android-共享工作区) · [挂载和回退实现](implementation.md#android-共享目录怎样接入虚拟机) |
| V10 进程以状态 `33` 退出。 | 保存日志并按虚拟机崩溃调查。在先前对照和临时部署中曾记录偶发内存映射失败 `ENOMEM`。修订镜像的实装复测记录了 V10 以状态 `0` 正常退出。[早期崩溃日志](../artifacts/integrated-iso-20261208/board-fix-20261208/v10-exit-detail.txt) · [装机后的退出记录](../artifacts/integrated-iso-20261208/board-r2-install-20261208/r2-cold-bridge-dual-and-exit.txt) |

若需抓包定位地址分配或名称解析问题，保留 DHCP、DNS 报文的必要头部信息即可。这样既能核对请求经过了哪个接口，也能让模型凭据和会话内容留在用户应用中。
