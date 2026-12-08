# Agent OS Research

本仓库保存麒麟 100、XHyper 和 x-kernel 上的 DeepSeek Harness 验证资料。已在 `10.42.27.18` 的普通版 XHyper 基线上启动非保护 ARM64 Guest，并从 Android 的 Via 浏览器完成 UnixBench 源码问答。刷新页面后，同一会话和完整回复仍然可见。详见[实机记录](artifacts/xkernel-dsh-npvm-20261208/browser/browser-replay-20261208/README.md)和 [Linux 接口核查](artifacts/xkernel-dsh-npvm-20261208/dsh-abi-audit/README.md)。

## Android App 交付设计

用户点击桌面图标后，App 显示虚拟机启动进度，服务就绪后在 **App 内的 WebView** 直接显示 Guest 提供的 DSH 网页。聊天、工作区、登录和历史会话沿用 DSH 的界面。WebView 通过同一个 Android 回环地址访问页面资源、HTTP 请求和 WebSocket，整个流程留在 App 内。

| 组件 | 职责 |
| --- | --- |
| Android App | 通过受限的 Binder 接口启停虚拟机并显示状态，收到就绪信号后加载 WebView。App 提供 DSH 更新入口，由 DSH 界面处理模型 Key 的录入。 |
| 麒麟 100 系统服务 | 管理平台 crosvm、XHyper 虚拟机、虚拟磁盘、私有网络及回环转发。参考已有 T11206 方案，使用平台授权和匹配的 SELinux 策略。 |
| 静态载荷 | 随系统交付带版本及散列的 ARM64 内核、Debian/glibc 根盘、Node.js、首装 DSH 和虚拟机配置。Guest 启动时自动启动所选版本的 DSH，沿用已验证的 Guest 回环监听和转发路径。 |
| 持久数据 | 将用户工作区、会话和模型配置放在实例的可写盘。系统更新替换版本化的静态载荷，并保留实例数据。 |
| 模型出口 | Android 侧接管现有由 ADB 和 WSL 提供的转发，使用设备网络连接 DeepSeek，Guest 负责验证 TLS。 |

首版在冻结普通版 XHyper 基线上验证。现有实验以 root 启动 crosvm 并使用 ADB 管理，量产路径还要验证系统服务在 SELinux 强制模式下的权限、网络连通和资源回收。原型验收包括装机后点开 App、配置模型 Key、完成一轮问答，以及重启后恢复历史。TAP 和 WebSocket 已经实测。Guest 与 Host 都编入了 vsock 支持，实际虚拟机未配置该设备。

在 `.18` 的运行中 Guest 上做了独立的模型出口探测。Android 通过一次性 TCP 转发直连 `api.deepseek.com:443`，Guest 的 Node.js 完成 TLS 证书与域名校验，无凭据的 `GET /models` 返回 HTTP `401`。该请求全程使用 Android 的网络。正式交付仍需在 App 的模型设置里配置凭据，并完成独立于 WSL 的模型会话验收。详见 [Android 出口探测](artifacts/xkernel-dsh-npvm-20261208/browser/model-egress/android-direct-egress-check.txt)。

### 独立更新 DSH

App 通过稳定的 Guest 服务接口取得运行状态和经过认证的 Web 入口。Guest 启动器为每个已安装版本提供端口、启动和健康检查适配，WebView 直接渲染该版本提供的完整前端。Android 侧可独立更新，DSH 也可独立更新。

App 的更新页面可以选择 DSH 仓库、发布版本或确切提交。Guest 优先安装对应的可校验发布包。指定只有源码的提交时，Guest 需要可用的 Git、Node.js、包管理器和固定的构建命令。当前根盘要增加 Git，并为用户选定的软件来源提供受控更新网络。

新版本先安装到独立目录，检查架构、Node.js 版本、x-kernel 接口和 Web 登录及连接。涉及数据格式迁移时，先用工作区和会话的快照试运行。通过后再切换活动版本，失败时保留旧版本和原数据。以后版本只要满足 Guest 的运行条件和启动契约，App 就可以继续展示其前端并管理更新。

## 获取源码和重建载荷

`agents/deepseek-harness` 以 Git 子模块固定到实测对应提交 `da0d9842537f4ce472691d53ad9467eaa5a0b0a8`。仓库保存源码版本、x-kernel 的两笔适配提交、脚本、依赖锁、校验记录和板测证据。内核与根盘是本地生成产物，上游发布包由脚本按版本取得。

```bash
git clone --recurse-submodules https://github.com/TomGoh/agent-os-research.git
```

从 [x-kernel 源码准备和构建](artifacts/xkernel-dsh-npvm-20261208/rebase/README.md)及 [ARM64 根盘重建](artifacts/xkernel-dsh-npvm-20261208/rootfs/README.md)可以复建载荷。板测成品的散列和原始配置在[验证总记录](artifacts/xkernel-dsh-npvm-20261208/README.md)。
