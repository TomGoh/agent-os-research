# Guest 内的 DSH 运行与更新

在 x-kernel ARM64 glibc 根盘中，将 `agentos-dsh.mjs`、`dhcp-hook.sh`、`releases.mjs`、`start.sh` 和 `web-compat.yml` 安装至 `/opt/agent-os/guest/`。将两个 Shell 脚本设为可执行，并在 BusyBox `/etc/inittab` 中加入 `::respawn:/opt/agent-os/guest/start.sh`。镜像使用现有的 Node 24、Node 附带的 `npm/node_modules/tar` 和预装 DSH 应用 `/opt/deepseek-harness`。这五个文件不包含 Rootfs、Node 安装包或 DSH 的前端。

`start.sh` 启动并保留 `udhcpc` 续租进程。应用从 Android 虚拟系留取得 `10.0.2.15/24`、`10.0.2.2` 默认路由和 DNS，通过 virtio 网卡使用正常的网络。可以对已有完整路由和 DNS 的实验镜像设置 `AGENTOS_PRECONFIGURED_NETWORK=1`。此设置不会建立网络。

DSH 监听 Guest 回环端口 `3090`。Supervisor 只向 Android TAP 的 `10.0.2.2` 提供 Guest `3091` 网页转发和 `3092` 控制端口。控制请求每连接一行 `<64 位十六进制密钥> STATUS|ENTRY|UPDATE <仓库 HTTPS 地址> <发布标签>\n`，Host 从第三个只读 virtio 块设备的数据中取出密钥，Guest 从该设备的 `/dev/vdc` 读取。未经认证的连接直接关闭。响应是一行 JSON。只有 `ENTRY` 返回当次启动的 DSH 认证链接，日志只输出固定的 `AGENT_OS_GUEST_READY`。启动与升级均检查匿名 HTTP 401、令牌换取会话 303、认证页面 200。

在 Guest 本机可以通过目录权限保护的 Unix 套接字检查运行状态或排队更新。

```sh
/usr/local/bin/node /opt/agent-os/guest/agentos-dsh.mjs status
/usr/local/bin/node /opt/agent-os/guest/agentos-dsh.mjs update https://github.com/TomGoh/deepseek-harness dsh-v0.2.4
```

包与版本指针位于 `/var/lib/agent-os`。首个版本使用镜像里的 DSH 包与 `/root/.dsh`，后续版本将会话、凭据和配置复制到独立的数据目录，实际工作区仍留在原路径。候选版本先在临时工作区和空 DSH home 中启动，再以旧数据副本试运行。通过网页认证检查后原子切换版本指针。切换失败时重新启动旧版本，原数据副本仍在。具有链接或特殊文件的 DSH home 目前会使更新失败，以免候选在数据复制后沿链接写入原位置。这里的试运行检查适配程度，发布包仍是用户选择的软件来源提供的可执行代码。

公开的 GitHub 仓库可发布独立的 `agentos-dsh-linux-arm64.tar.gz`。包根目录包含安装好的 `node_modules/@deepseek-ai/dsh/lib/bin.js` 和 `agentos-release.json`，其格式为 `{"schema":1,"platform":"linux-arm64-glibc","commit":"<Git 提交完整 SHA>","tag":"<发布标签>"}`。更新器核对 GitHub 发布标签的提交、附件的 SHA-256 和包内清单。它只解出普通文件和目录，拒绝链接、越界路径和不匹配的内容。包必须在构建侧准备。只有源码的 Git 提交需要先生成兼容的 ARM64/glibc 运行包，再发布到相应标签。Guest 不需要运行 npm 安装脚本或通用源码构建。

本地可用 `node --test guest/runtime.test.mjs` 校验发布包、健康握手、切换和失败恢复。测试使用模拟的 GitHub 和 DSH 进程，板端的完整验证仍取决于实际镜像、认证块设备、Android 系留和产品端启动方式。
