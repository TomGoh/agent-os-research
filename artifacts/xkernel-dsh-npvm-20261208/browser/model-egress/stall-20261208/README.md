# DSH 网页与模型调用故障排查

2026-12-08 在 Android `10.42.27.18` 上复查网页打不开及模型请求转圈。宿主启动 ID 为 `663d31c5-3134-4861-af40-a1da5a8faccf`，crosvm PID 为 `13417`。x-kernel 为 `7745e7a57`，DSH 为 `0.2.3-alpha.4`，Node 为 `24.22.3`。沿用原来的可写根盘和 `/root/.dsh`。本次用串口控制实验 Guest，未重启 Android 或 Guest。

## 资源与网络

- 故障期间 Guest 配置为 2 个 vCPU、2 GiB 内存。Guest 报告 `MemTotal=2071804 kB`、`MemAvailable=1709876 kB`、`MemFree=1620188 kB`，负载为 `0.00 0.01 0.00`。Android 约有 9.9 GB 可用内存，两条 vCPU 线程也未跑满。Guest 串口仍可执行命令。
- 从 Android 直连 Guest 的 `10.0.2.15:3085`，同一张虚拟网卡上的独立 Node HTTP 服务返回 `200`。同一轮的 Android 直连 `10.0.2.15:3080` 和经原网页入口 `127.0.0.1:13080` 均超时。Guest 自身直连 `10.0.2.15:3080` 也超时。详见[并行 HTTP 对照](current-independent-http.txt)。
- 依用户授权，从指定文件读取凭据。先在 WSL 测试，再在 Guest 经实际 TAP、ADB 和 WSL 代理测试 DeepSeek 官方 `POST /anthropic/v1/messages`。两次请求均使用独立的最小测试提示词和 `deepseek-flash`。WSL 收到 `200` 并在 0.51 秒收到完整流，Guest 收到 `200` 并在 1.29 秒收到完整流。没有在日志中保存凭据、用户会话内容或请求正文。详见 [WSL 流式检查](host-official-stream.txt)和 [Guest 流式检查](guest-official-stream.txt)。
- 同一个 Guest 上的正式 DSH 安装以独立 `headless` 配置、空工作目录和同一凭据完成最小推理，3.64 秒返回 `OK`，进程退出码为 `0`。测试结束后移除了临时工作目录、Android 一次性凭据传递脚本和监听端口。详见 [DSH 推理结果](headless-model-check.txt)。

## 网页故障与恢复

DSH 原监听端口 `3080` 无响应。首次重启仍有同样现象，迁移至 Guest `3086` 后通过 Android 原入口完成 `401 → 303 → 200`，随后复测再次超时。该次恢复说明新监听可以工作，但不足以证明服务稳定。当前故障点在 Guest 上的 DSH Web 请求处理链路。已有观测不足以确定是 x-kernel 的套接字通知、Node 的 I/O 回调，还是 DSH Web 自身状态导致。详见[服务恢复日志](process-recovery.txt)和[监听计数探测](web-handle-check.txt)。

宿主还观察到原 `toybox nc` 网页转发在多次访问后有旧子进程残留。恢复期间关闭了 8 个匹配全参数的旧转发及诊断进程，重启 DSH 至 Guest `3087`，Android 仍使用原地址 `127.0.0.1:13080`。新转发将连接建立等待限制为 4 秒、单端输入结束后的等待限制为 2 秒、空闲等待限制为 45 秒。模型代理继续使用原连接方式。详见[转发恢复脚本](bounded-web-relay.sh)和[连接清理记录](relay-cleanup.txt)。

最后一次恢复后，在 5、15、30、50 和 65 秒复查，已鉴权页面均返回 HTTP `200`。已鉴权 WebSocket 握手返回 `101`，该连接开启时发起的四个并行页面请求均返回 `200`。保留原 UnixBench 工作区、会话和配置。本轮完整推理使用隔离的 `headless` 配置，浏览器验收范围是页面及 WebSocket。详见[定时页面复测](bounded-web-recovery.txt)、[WebSocket 与并行请求](web-final.txt)和[最终运行状态](runtime-verified.txt)。

旧的 UnixBench 会话里记录了多次约 10.5 秒后出现的 `TRANSPORT` 重试，没有附带 HTTP 状态。Guest 时钟比 Android 快约 8 小时。按两边时钟差校准，这些事件早于本轮网页无响应。重试时长与 Undici 连接器的 10 秒超时接近，仅凭会话事件无法确认具体连接阶段。详见[脱敏会话事件](current-session-metadata.txt)。
