# DSH 模型请求的网络出口

2026-12-08，用户在 Android 浏览器内选择了 Guest 的 `/root/UnixBench` 工作区，创建会话并配置了 API Key。浏览器显示正在重试模型请求。只读检查确认宿主 ADB、Guest 串口与 DSH Web 回环转发均可用。原实验网络仅连通 Android 和 Guest，启动时未设置通往模型 API 的代理。

沿既有 virtio 网卡和 TAP 增加应用代理。Guest 的 `10.0.2.15` 连接 Android TAP 上的 `10.0.2.2:17890`，Android 通过私有 Unix 套接字的 ADB reverse，转给 WSL 回环端口。WSL 的 CONNECT 转发仅允许 `api.deepseek.com:443`，并使用已配置的本地代理转出。其他目的地址的 CONNECT 请求实测返回 `403`。Android 的宿主默认路由、IP 转发和防火墙规则保持原配置。[地址及进程核对](live-path.txt) · [转发代码](connect-relay.py) · [Android TAP 监听](tap-proxy.sh)

在 Guest 内使用 Node 向官方 `/models` 发出无凭据的 HTTPS 请求，证书校验通过并收到 HTTP `401`。首次重启后，独立的 Guest HTTP 测试服务仍可访问，DSH Web 进程一度未返回 HTTP 响应。SIGTERM 未使这个进程退出，因此单独回收该 DSH 进程，并用 DSH 文档支持的代理环境变量启动。原工作目录与 `$HOME` 中的配置和用户凭据均保留。重新认证访问 Web 的结果为 `401 → 303 → 200`。Guest 的 crosvm PID 和宿主 Boot ID 均与此前一致。未记录 Key、浏览器会话凭据或模型请求正文。[Guest 网络验证及恢复](restart-dsh-native-proxy-recovery.log) · [Android Web 验证](authenticated-web-check.txt) · [最终运行状态](final-runtime.txt)

`http://127.0.0.1:13080/` 仍是 Android PC 本机的 Web 地址。模型出口依赖当前的 WSL 代理及 ADB reverse。此次完成链路、应用重启和 Web 验收，模型推理由用户在现有会话中重试。

同日后续使用用户授权的凭据验证了官方流式请求和 Guest 内 DSH 推理，并处理了 Web 入口复发。当前 Guest Web 监听为 `10.0.2.15:3087`。详见[后续故障排查及验收](stall-20261208/README.md)。
