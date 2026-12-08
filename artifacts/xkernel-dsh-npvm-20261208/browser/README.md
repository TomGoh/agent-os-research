# Android PC 浏览器访问 DSH

2026-12-08，在 `10.42.27.18` 的冻结 XHyper 镜像上，延用本轮 ARM64 内核和可写根盘副本，后台运行非保护 x-kernel。Guest 上的 DSH Web 监听 `10.0.2.15:3080`，Android 侧只在 `127.0.0.1:13080` 监听。DSH 使用 Guest `/root/dsh-workspace` 作为启动工作目录。[后台运行脚本](run-live.sh) · [运行状态](live-state.txt)

Android 的默认网络标记最初将 Guest 地址选到 `eth0`。现有后台作业持有一条只匹配 UID 0 和 `10.0.2.15/32` 的路由规则，并在退出时删除规则、监听进程和 `xkdsh0`。启动时通过 Guest 到 TAP 的本地 HTTP 请求取得邻居地址。此过程没有改变宿主默认路由或对外监听地址。[重启实验 VM 的记录](relaunch.log)

通过 Android 回环转发的匿名请求返回 `401`，与 DSH 的认证配置一致。从板端私有串口日志读取 DSH 启动链接后，在 Android 自带浏览器兑换会话。初次外部 Intent 跳转后页面返回 `403`，在浏览器地址栏直接打开干净的回环地址后加载了 DeepSeek Harness 界面。实际页面及运行状态已保存。启动令牌未写入留档。[浏览器打开日志](browser-verified-open.log) · [浏览器截图](android-dsh-active.png)

会话留在运行中，访问地址为 `http://127.0.0.1:13080/`。实验作业的控制套接字在 `/data/local/tmp/xkernel-dsh-20261208/browser-live/crosvm.sock`。

同日后续在 Via 上从原 UnixBench 会话发送了之前失败的问题，Guest 保存了成功完成的模型回复。最终 Android 地址未变，Guest Web 监听为回环 `127.0.0.1:3090`，经私有接口 `10.0.2.15:3091` 转发。详见 [Android Via 浏览器实测](browser-replay-20261208/README.md)。

用户配置模型后，补齐了通过同一张虚拟网卡访问 DeepSeek 官方 API 的代理出口。DSH 已带代理重新启动。[模型网络记录](model-egress/README.md)
