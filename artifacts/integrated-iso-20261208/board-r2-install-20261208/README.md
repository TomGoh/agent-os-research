# 从修订安装镜像装机后的实机验收

2026 年 12 月 8 日在 `10.42.27.18` 的已安装系统上验证。设备重启后的 boot ID 为 `afbc568d-5c86-43d2-8e92-813297c9db65`。运行中 `virtmgr`、`vmnic` 的可执行文件散列与安装产物一致，`xkernel_vm.json` 也与安装产物一致。三处文件均来自启动时挂载的安装分区。[冷启产物、进程和网桥回读](first-boot.txt)

| 已匹配的安装产物 | SHA-256 |
| --- | --- |
| `virtmgr` | `ac9696a379261e69c63205d61c6aabf201be5e2e286a6bf5bc320a0f9d533d95` |
| `vmnic` | `075c9294f9c6b24ac89391f7e9a740b66414b5aedaa6ac388f7023c86ae38c3f` |
| `xkernel_vm.json` | `49ef4654e6fb47d78218c3fc5e3b20b5222866a5124f01f4afd808021ed50d6b` |

用户打开 Agent OS 后，虚拟机服务首次发出创建动作到报告 DSH 就绪为 17.13 秒。从 AVF 的 `Started` 事件到 DSH `Ready` 为 13.00 秒。Guest 以 `loglevel=warn` 启动，使用 CID `2048` 和 `02:00:00:00:08:00`，从 Android 网桥得到 `172.16.221.10/24`。Android 可见 DSH WebView，匿名本机网页中继返回 `401`。静态控制探针通过原生 vsock 查询到 `READY`，Guest 随后通过 HTTPS 查询特意使用的不存在的 GitHub 发布标签，得到 `MISSING_RELEASE`。以上探测没有使用模型 Key。[首次就绪事件](agent-os-first-ready-timing.txt) · [网页中继](android-web-anonymous.txt) · [Guest 出网](xkernel-https-first.txt)

实装 `vmnic` 首次创建 `avf_br0` 时自动设置 `3a:41:9f:e2:10:51`，`addr_assign_type=3`，网关为 `172.16.221.47/24`。[冷启网桥回读](first-boot.txt)

V10 由正常启动入口创建，运行的 `virtmgr` 同样与安装产物匹配，内存为 `6144 MiB`，CID `2049`、MAC `02:00:00:00:08:01`。冷盘首次启动约 64 秒时，V10 的 `enp0s13` 获得 `172.16.221.11/24`，默认路由经 `172.16.221.47`，无凭据直连 DeepSeek `/models` 收到 `401`。V10 使用同一个新桥，Android 同时保持首个 x-kernel 实例运行。HTTPS 探测覆盖 DNS、TLS 和 HTTP，使用实际模型凭据的会话仍待验证。[V10 启动与网络](r2-v10-and-agent-os.txt) · [冷盘启动进度](v10-cold-wait.txt) · [等待期间的进程和网卡采样](v10-cold-observe.txt)

两台 Guest 同时运行时，Tethering 表分别列出 `172.16.221.10` 和 `172.16.221.11`，对应 `avf_tap_2048` 和 `avf_tap_2049`。期间，x-kernel 的 GitHub HTTPS 查询和 V10 的 DeepSeek HTTPS 查询都通过。`22:03:02` 发出 V10 Guest `poweroff` 请求，`22:03:17` 的 V10 crosvm 退出码为 `0`，随后只移除了 `avf_tap_2049`。桥 MAC 和 `addr_assign_type=3` 保持不变，原 x-kernel PID `4322`、CID `2048` 和 `READY` 状态保持，随后同一 GitHub HTTPS 查询再次通过。验收结束时 App 仍在前台，x-kernel 保持运行供用户继续操作。[双 Guest、正常关机和出网复测](r2-cold-bridge-dual-and-exit.txt)
