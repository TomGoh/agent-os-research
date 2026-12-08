# 原 UnixBench 会话的 Android 浏览器实测

2026-12-08，在 `10.42.27.18` 上用 ADB 操作实际 Android 浏览器。操作对象为同一台非保护 x-kernel Guest 上原有的 UnixBench 会话。复用原工作区、同一会话和原 DSH 凭据。测试问题来自原浏览器输入框中未发出的草稿，文本摘要为 `770dd87097223db070c915c67b8c89c662faa76147433a2d173eb900ae2eed56`。

系统浏览器可以打开原会话。点击发送后浏览器开始重连，旧会话日志的最后序号仍为 51。之后在 Via `mark.via.gp` 上复查。直接连接 Guest 的 DSH 端口也超时，同一虚拟网卡上单独启动的最小 HTTP 服务同时返回 `200`。将 DSH 直接监听在 Guest TAP 上并关闭 HTTP 与 WebSocket 压缩后，同样观察到超时。详见[原浏览器发送](browser-send.txt)及[独立 HTTP 对照](via-network-control.txt)。

后续将 DSH 绑定到 Guest 回环 `127.0.0.1:3090`，由 Guest 的私有网卡 `10.0.2.15:3091` 转发。Android 仍通过 `127.0.0.1:13080` 访问。此次启动保留关闭 HTTP 与 WebSocket 压缩的临时覆盖。该覆盖由启动参数提供，现有会话和配置文件保持原样。Android 和 Guest 都没有重启。详见[Guest 回环转发](guest-loopback-relay.cjs)、[临时配置](guest-web-compat.yml)及[监听恢复记录](guest-web-recovery.txt)。

Via 打开工作区的原会话，在浏览器中填入原问题并点击一次发送。会话请求返回 HTTP `200`，网页通过 WebSocket 接收会话更新。Guest 持久会话日志按问题摘要匹配到新的第 3 轮，事件序号 184 确认该轮以 `completed` 结束。模型没有重试，页面显示了包含仓库布局、运行流程、基准项目和结果格式的完整回复。Chrome 和 Via 的测试阶段使用的监听路径不同，本轮结果无法单独归因于浏览器。详见[Via 页面发送与流式接收](via-send.txt)及[Guest 会话结果](guest-session.txt)。

DSH 使用内置读取工具查看源码。一次额外 Shell 操作由于 Guest 缺少与 DSH 工作区沙箱匹配的后端，弹出权限申请。我在 Via 页面选择了拒绝，DSH 随后继续并完成回复。该轮从送达到完成共约 104.6 秒，期间包含等待审批的时间。详见[权限交互与后续生成](via-approval.txt)。

最后刷新了 Via 的同一个标签页。页面重新返回 HTTP `200`，自动恢复了原会话，完整回复再次显示，页面没有进入重连状态。Via 保持在前台供继续使用。详见[刷新复测](via-reload.txt)。
