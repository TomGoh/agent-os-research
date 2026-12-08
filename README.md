# Agent OS Research

本仓库保存麒麟 100、XHyper 和 x-kernel 上的 DeepSeek Harness 验证资料。已在 `10.42.27.18` 的普通版 XHyper 基线上启动非保护 ARM64 Guest，并从 Android 的 Via 浏览器完成 UnixBench 源码问答。刷新页面后，同一会话和完整回复仍然可见。详见[实机记录](artifacts/xkernel-dsh-npvm-20261208/browser/browser-replay-20261208/README.md)和 [Linux 接口核查](artifacts/xkernel-dsh-npvm-20261208/dsh-abi-audit/README.md)。

## Android App 集成

用户点击桌面图标后，App 显示虚拟机启动进度，服务就绪后在 **App 内的 WebView** 直接显示 Guest 提供的 DSH 网页。聊天、工作区、登录和历史会话沿用 DSH 的界面。WebView 通过同一个 Android 回环地址访问页面资源、HTTP 请求和 WebSocket，整个流程留在 App 内。

| 组件 | 职责 |
| --- | --- |
| Android App | 通过受限的 Binder 接口启停虚拟机并显示状态，收到就绪信号后加载 WebView。App 提供 DSH 更新入口，由 DSH 界面处理模型 Key 的录入。 |
| 麒麟 100 系统服务 | 通过现有 x-kernel VM 控制服务和 AVF 管理 crosvm、XHyper Guest 和实例磁盘。运行时通过当前 Guest 的 vsock 向 App 提供网页和管理入口。 |
| 静态载荷 | 随系统交付带版本及散列的 ARM64 内核、Debian/glibc 根盘、Node.js、首装 DSH 和虚拟机配置。Guest 启动时自动启动所选版本的 DSH，沿用已验证的 Guest 回环监听和转发路径。 |
| 持久数据 | 将用户工作区、会话和模型配置放在实例的可写盘。系统更新替换版本化的静态载荷，并保留实例数据。 |
| Guest 网络 | AVF 为 V10 和 x-kernel 各自创建 TAP，接入 Android 的共享网桥。系统 Tethering 提供动态 DHCP、默认路由、DNS 和出口。Guest 中的 DSH 和其他程序均使用这套系统网络。 |

App、运行时服务、Guest 管理器和产品配置已放在本仓库。原型 App 可以用 [SDK 构建脚本](android/app/build-sdk.sh) 生成验证 APK，完整产品按[普通版产品集成](android/product/README.md)构建。虚拟机、网络和初始根盘随产品交付。[R2 技术设计](doc/README.md) · [实机验收手册](doc/validation.md) · [整合构建记录](artifacts/integrated-iso-20261208/README.md)

在 `.18` 的运行中 Guest 上验证了 Android VIRTUAL Tethering。Guest 取得 DHCP 租约，使用系统 DNS 和普通 HTTPS 套接字访问 GitHub 与 DeepSeek，分别得到 HTTP `200` 和预期的 HTTP `401`。同日发生的一次 Guest 退出由 `adbd` 服务重启时的进程组回收触发，现有会话盘已备份并恢复。整合版本的虚拟机由 Android 系统服务管理。详见[完整网络实测](artifacts/xkernel-dsh-npvm-20261208/browser/vm-network-20261208.md)和[退出调查](artifacts/xkernel-dsh-npvm-20261208/browser/exit-20261208.md)。

### 独立更新 DSH

App 通过稳定的 Guest 服务接口取得运行状态和经过认证的 Web 入口。Guest 启动器为每个已安装版本提供端口、启动和健康检查适配，WebView 直接渲染该版本提供的完整前端。Android 侧可独立更新，DSH 也可独立更新。

App 的更新页面可以选择公开的 DSH GitHub 仓库及发布标签。Guest 取得发布附件 `agentos-dsh-linux-arm64.tar.gz`，校验 GitHub 的 SHA-256、标签对应提交和包清单。DSH 源码提交可由仓库维护者按其发布流程构建，并用[发布包组装脚本](tools/package-dsh-release.sh)生成附件。APK 与 Guest 管理器可继续使用同一接口安装后续兼容版本。

新版本先安装到独立目录，检查架构、Node.js 版本、x-kernel 接口和 Web 登录及连接。涉及数据格式迁移时，先用工作区和会话的快照试运行。通过后再切换活动版本，失败时保留旧版本和原数据。以后版本只要满足 Guest 的运行条件和启动契约，App 就可以继续展示其前端并管理更新。

## 获取源码和重建载荷

`agents/deepseek-harness` 以 Git 子模块固定到实测对应提交 `da0d9842537f4ce472691d53ad9467eaa5a0b0a8`。仓库保存源码版本、x-kernel 的两笔适配提交、脚本、依赖锁、校验记录和板测证据。内核与根盘是本地生成产物，上游发布包由脚本按版本取得。

```bash
git clone --recurse-submodules https://github.com/TomGoh/agent-os-research.git
```

从 [x-kernel 源码准备和构建](artifacts/xkernel-dsh-npvm-20261208/rebase/README.md)及 [ARM64 根盘重建](artifacts/xkernel-dsh-npvm-20261208/rootfs/README.md)可以复建载荷。板测成品的散列和原始配置在[验证总记录](artifacts/xkernel-dsh-npvm-20261208/README.md)。

`tools/prepare-android-payload.sh` 在已校验的根盘副本里安装 Guest 启动程序，并生成供 Android 产品打包的内核、占位盘、根盘以及校验单。生成的大文件保存在 Git 工作树以外。
