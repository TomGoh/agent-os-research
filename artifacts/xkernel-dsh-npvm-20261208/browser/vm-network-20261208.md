# 2026-12-08 x-kernel 普通网络实机验证

在 `10.42.27.18` 的冻结 XHyper 基线上，用原有 virtio-net 和专用 TAP `xkdsh0` 接入 Android 的虚拟机网络共享。通过设备现有的调试通道，请求 `TetheringManager.TETHERING_VIRTUAL` 在 `xkdsh0` 上启动 `GLOBAL` 网络共享。Android 回调返回成功，`dumpsys tethering` 记录接口进入 `TetheredState`，上游为 Android 的有线网卡 `eth0`。本次验证未开启 V10 虚拟机，也未更换 Android 系统。

| 检查 | 实机结果 |
| --- | --- |
| Guest 地址和默认网关 | Guest `eth0` 为 `10.0.2.15/24`，默认路由经 `10.0.2.2` |
| DHCP 应答 | Guest BusyBox `udhcpc` 收到 `10.0.2.15`、网关 `10.0.2.2`、DNS `10.0.2.2`，退出状态为 `0`。测试 hook 仅记录租约。 |
| 交付配置脚本 | 将产品中的 DHCP hook 通过同一次链路验证。`udhcpc` 退出状态为 `0`，Guest 写出网络就绪标记。 |
| 普通程序 DNS | Guest `/etc/resolv.conf` 使用 `10.0.2.2`。Node.js 使用系统解析器。 |
| 普通程序 HTTPS | 清除代理环境变量后，Guest 访问 GitHub `/rate_limit` 和 DeepSeek `/models`，均通过 TLS 校验，分别收到 HTTP `200` 和预期的 HTTP `401`。探测未使用 API Key。 |
| DSH 网页 | 恢复原可写根盘后的独立回环验证收到 HTTP `401 → 303 → 200`，最后返回 HTML。 |

板测时的 DSH 服务仍保留之前的应用代理配置。系统级联网验证通过 Guest 的普通套接字完成。App 集成中的 Guest 启动配置使用 DHCP，并让 DSH 直接使用 Guest 的系统网络。完整产品需复测系统服务启动、冷启动获取租约和上游切换。
