# 2026-12-08 Agent OS 与 V10 联网实机复测

实机 `10.42.27.18` 的 Android 上游沿用静态地址 `10.42.27.18/24` 和网关 `10.42.27.253`。本轮只临时挂载修复后的 `virtmgr` 和 Agent OS 虚拟机配置。Android 的 boot ID 与 Agent OS 可写根盘 inode 在操作前后相同。[部署日志](deploy-agent-os.txt) · [配置部署日志](deploy-guest-config.txt)

## 启动修复

- 在 AVF 为共享网桥创建虚拟网卡时，为每个 CID 显式设置本地管理的单播 MAC。原板进程的 `virtmgr` SHA-256 为 `9bb5f9c987bb7cf81a822ee96426a583c23ea6b5e09d9bb707ed57703e9cc205`，修复后运行进程的 SHA-256 为 `ac9696a379261e69c63205d61c6aabf201be5e2e286a6bf5bc320a0f9d533d95`。[实机进程回读](verify-agent-os-ready.txt) · [编译机散列](compiler-virtmgr.sha256)
- 修复 MAC 后，CID `2049` 获得 `10.181.99.11`，但 Guest 命令行的 `loglevel=4` 使冻结 x-kernel 打印大量调试日志，碰到了 120 秒就绪门限。配置改为 `loglevel=warn` 后，CID `2050` 获得 `10.181.99.12`，约 19 秒时已报告 `READY`。Guest 串口报告 `AGENT_OS_GUEST_READY`，Agent OS 中有可见的 DSH WebView。通过 Android 的 `127.0.0.1:13080` 发匿名请求，收到 `401`，验证网页中继和 Guest HTTP 鉴权链。 [首次超时](timed-start-2049.txt) · [修复后就绪](verify-agent-os-ready.txt) · [匿名网页探测](agent-os-vsock-and-http.txt)

## 双虚拟机验证

第一轮 V10 使用原启动器二进制，由 Linux Guest 生成合法 MAC，成功获得与 x-kernel 不同的 DHCP 租约。该轮 V10 在 `21:14:22.788` 的 XHyper guest memory fault 中收到 `-ENOMEM`，随后以 crosvm `VmCrash`（退出码 `33`）退出。Android 移除了 V10 的 TAP，x-kernel 保持 `READY`。同机冻结基线的单 V10 启动也有相同故障记录。[首次双机状态](dual-vm-state.txt) · [V10 退出细节](v10-exit-detail.txt) · [退出后桥状态](v10-exit-observation.txt)

第二轮按正式镜像将使用的同一份 `virtmgr` 冷启动 V10，保持原 `6144 MiB` 配置。实机从运行进程核对 SHA-256，`crosvm` 实际传入 `mac=02:00:00:00:08:04`。启动之后恢复了 Agent OS 前台，V10 在后台继续联网。 [V10 实际启动命名空间](deploy-v10-exact-ui.txt) · [V10 启动过程](v10-exact-ui-boot.txt)

| Guest | CID | MAC | DHCP 租约 | 并行时通过的检查 |
| --- | ---: | --- | --- | --- |
| x-kernel | 2050 | `02:00:00:00:08:02` | `10.181.99.12` | DSH `READY`，Guest 经 HTTPS 请求 GitHub 上不存在的发布标签并收到 `MISSING_RELEASE`，激活版本仍为 `seed`。 |
| V10 | 2052 | `02:00:00:00:08:04` | `10.181.99.14` | Guest 默认路由经 `10.181.99.162`，无 Key 直连 DeepSeek `/models` 收到 `401`。 |

Android 的 Tethering 表同时列出两个租约，`avf_br0` 同时包含 `avf_tap_2050` 和 `avf_tap_2052`。V10 的同一 crosvm 进程跨过第一轮故障的时间点，运行 81 秒时仍可直连 HTTPS。探测覆盖 DNS、TLS 与 HTTP，模型推理仍待验证。[双机并行探测](dual-fixed-https.txt) · [81 秒复测](dual-fixed-stability.txt)

## V10 退出时保持 Agent OS 联网

第二轮 V10 在 `21:18:24` 收到 Guest Agent 发出的正常 `poweroff` 请求。`21:19:05`，crosvm 以 `0` 退出，`avf_tap_2052` 被移除。Agent OS 仍使用原 PID `6120`、CID `2050`，保持 `READY`。网桥仍然 `TetheredState`，但 Guest 的一次 HTTPS 请求返回 `DOWNLOAD_FAILED`。[V10 退出和最初复测](v10-normal-stop-and-xkernel-https.txt) · [退出后网络状态](xkernel-after-v10-stop.txt)

抓包显示 x-kernel 发往网关 `10.181.99.162:53` 的报文一直使用网关旧 MAC `12:9e:5f:10:a5:90`。网桥此时使用剩余 TAP 的 MAC `5e:d5:9f:d5:5a:dd`，内核记录的 `addr_assign_type` 是 `1`。单独将现有网桥固定为 Guest 正在使用的 `12:9e:5f:10:a5:90` 后，`addr_assign_type` 变为 `3`，同一个 Agent OS 实例无需重启即可完成 HTTPS 请求，并再次收到预期的 `MISSING_RELEASE`。正式镜像从 `vmnic` 创建网桥时显式配置独立于 TAP 的稳定 MAC，再启动 Tethering。[TAP 的故障帧头](xkernel-poststop-tap.txt) · [网桥地址恢复前后](xkernel-bridge-mac-recovery.txt)

固定地址后的第三轮仍以 `6144 MiB` 创建 V10。V10 获得独立租约 `10.181.99.15`，MAC 为 `02:00:00:00:08:05`。并行阶段两台 Guest 均完成同样的 HTTPS 探测。V10 在 `21:21:47` 以退出码 `0` 退出后，网桥仍保有原固定 MAC 和 `addr_assign_type=3`，只剩 `avf_tap_2050`。原 Agent OS 实例再次完成 GitHub HTTPS 探测。实机验收固定地址语义使用的是对现有网桥的一次临时设置，正式镜像冷启动自动创建固定地址还需从成品验收。[完整成员变更复测](pinned-bridge-membership-retest.txt)

## 冷创建地址对照

在同一 Android Host 内核上，用隔离的网络命名空间测试新网桥。写回相同的随机 MAC 时，Guest 端发出的一个 ICMP Echo 请求没有获得应答。将随机 MAC 的最后一位翻转再写入，Guest 端获得应答，移除虚拟端口后 MAC 保持一致。两条路径的差异是内核调用网桥更新 MAC 回调来初始化本地转发表。最终 `vmnic` 补丁对新建桥使用后一种方式，并在设置失败时回收刚建的桥。[隔离网络脚本](check-bridge-cold-address.sh) · [相同 MAC 对照](cold-bridge-same.txt) · [不同 MAC 的冷创建测试](cold-bridge-changed.txt) · [最终 vmnic 构建日志](vmnic-final-build.log) · [最终二进制散列](vmnic-final-build.sha256)

[原样写回网桥 MAC 的补丁初稿](bridge-address-rejected.patch)保留了第一个对照方案的实现。复现正式修复时使用 [Gerrit 评审记录](../bridge-gerrit/README.md)中的版本。

## 回滚路径

根命名空间中的临时挂载可分别用 `deploy-virtmgr.sh rollback` 和 `deploy-guest-config.sh rollback` 撤销。板端脚本会核对目标进程的文件散列和挂载目标。V10 冷启动时，修复二进制只在 UI 进程派生时短暂出现在 zygote 命名空间，派生完成后即恢复 zygote 的原二进制。UI 进程自己的挂载随进程销毁而消失。
