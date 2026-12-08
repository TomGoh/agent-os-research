# Guest 内的 DSH 运行与更新

使用 `tools/prepare-android-payload.sh` 生成 ARM64 glibc Guest 根盘。脚本将启动程序、DHCP 钩子和静态 ARM64 `vsock-relay` 装至 `/opt/agent-os/guest/`，由 BusyBox 的 `/etc/inittab` 启动。镜像复用现有 Node 24、Node 附带的 `npm/node_modules/tar` 和预装的 `/opt/deepseek-harness`。构建机可通过 `AGENT_OS_VSOCK_RELAY` 使用经过架构和静态链接检查的预编译中继。

`start.sh` 启动并保留 `udhcpc` 续租进程。应用从 Android 所连网段取得 IPv4 地址、默认路由和 DNS，通过 virtio 网卡直接联网。钩子用租约替换冻结内核的默认静态地址并在首次绑定或换址时仅记录 `AGENT_OS_GUEST_IPV4=<地址>`。可以对已配置路由和 DNS 的实验镜像设置 `AGENTOS_PRECONFIGURED_NETWORK=1` 跳过租约步骤。

DSH 在 Guest 回环端口 `3090` 提供网页，控制服务单独监听回环端口 `3092`。Android 通过对应虚拟机的 vsock 端口 `3091` 和 `3092` 访问这两项服务。Guest 中继只接受 Host 的 CID 2。控制连接发送一行 `STATUS`、`ENTRY` 或 `UPDATE <仓库 HTTPS 地址> <发布标签>`，并收到一行 JSON。只有 `ENTRY` 返回当次启动的 DSH 认证链接。网页服务通过匿名 HTTP 401、令牌换取会话 303、认证页面 200 的检查后记录固定的 `AGENT_OS_GUEST_READY`。

在 Guest 本机可以通过目录权限保护的 Unix 套接字检查运行状态或排队更新。

```sh
/usr/local/bin/node /opt/agent-os/guest/agentos-dsh.mjs status
/usr/local/bin/node /opt/agent-os/guest/agentos-dsh.mjs update https://github.com/TomGoh/deepseek-harness dsh-v0.2.4
```

包与版本指针位于 `/var/lib/agent-os`。首个版本使用镜像里的 DSH 包与 `/root/.dsh`，后续版本将会话、凭据和配置复制到独立的数据目录，实际工作区仍留在原路径。候选版本先在临时工作区和空 DSH home 中启动，再以旧数据副本试运行。通过网页认证检查后原子切换版本指针。切换失败时重新启动旧版本，原数据副本仍在。具有链接或特殊文件的 DSH home 目前会使更新失败，以免候选在数据复制后沿链接写入原位置。这里的试运行检查适配程度，发布包仍是用户选择的软件来源提供的可执行代码。

公开的 GitHub 仓库可发布独立的 `agentos-dsh-linux-arm64.tar.gz`。包根目录包含安装好的 `node_modules/@deepseek-ai/dsh/lib/bin.js` 和 `agentos-release.json`，其格式为 `{"schema":1,"platform":"linux-arm64-glibc","commit":"<Git 提交完整 SHA>","tag":"<发布标签>"}`。更新器核对 GitHub 发布标签的提交、附件的 SHA-256 和包内清单。它流式解包至私有临时目录，摘要校验完成后才使用暂存包。只允许普通文件和目录。失败会清理本次新增的候选程序包，历史版本和数据副本继续保留。源码版本由构建侧生成 ARM64/glibc 运行包并上传到相应标签。

本地运行 `node --test guest/runtime.test.mjs` 可验证发布包、握手、切换和失败恢复，运行 `python3 guest/dhcp-hook.test.py` 可验证动态租约。使用 `cc -pthread guest/vsock-relay.test.c` 可编译中继数据传输测试。板端还需验证 AVF 实例的 vsock 和真实 DHCP。
