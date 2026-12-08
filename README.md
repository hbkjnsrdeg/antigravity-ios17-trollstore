# Antigravity Remote (iOS 17.0+ · 巨魔 TrollStore 2)

专为 **iOS 17.0+ 巨魔（TrollStore 2）** 打造的 Antigravity 手机远程桌面客户端，统一接入 **局域网直连（LAN）**、**多中转节点池（Relay Pool）** 与 **官方原生远程链接（`accounts.google.com/AccountChooser?...&continue=https://antigravity.google.com/r/...`）**，通过 GitHub Actions 自动编译打包出带桌面图标的未签名 `.ipa`。

## 核心能力

1. **三通道统一路由引擎（`TransportRouter`）**
   - **局域网直连（LAN）**：内置 Bonjour (mDNS) 扫描 `_antigravity._tcp` / `_http._tcp` / `_https._tcp`，解析 IPv4/IPv6 与端口一键接入，支持局域网自签名 HTTPS 证书。
   - **多中转节点池（Multi-Relay Pool）**：支持添加任意多个中转地址（自建中转、Cloudflare Tunnel、FRP、Nginx 反代、Tailscale 等），每个节点独立配置优先级、自定义 HTTP Header 与 Keychain 加密 Token，支持**全节点并发测速（Race Probe）**与断线自动故障转移（Failover）。
   - **原生远程链接智能解析（`NativeLinkParser`）**：支持粘贴、相机扫码或 URL Scheme（`antigravity-remote://`）直接导入：
     - `https://accounts.google.com/AccountChooser?Email=...&continue=https%3A%2F%2Fantigravity.google.com%2Fr%2F<id>`
     - `https://antigravity.google.com/r/<id>`
     - 局域网 IP / 中转地址（自动剥离 `?token=` 存入 iOS Keychain）
   - **智能切换**：`NWPathMonitor` 监听 Wi-Fi ↔ 5G 蜂窝网络切换，蜂窝网自动跳过 LAN 直连最优中转/原生链接，回到 Wi-Fi 自动回切局域网。

2. **双引擎无缝协同**
   - **官方远程面板运行时（`OfficialRemoteRuntimeView`）**：针对 Google AccountChooser OAuth 与 `antigravity.google.com/r/...` 原生链接，使用 iOS 17 Mobile Safari UA 避免 Google `403 disallowed_useragent` 拦截，持久化登录态 Cookie，支持全屏沉浸模式、下拉刷新与断连回调自动切通道。
   - **纯原生 SwiftUI 协议工作台（`AGYProtocolClient` + `SessionChatView`）**：针对局域网 Daemon / 自建中转网关，提供原生 REST + WebSocket（带 Ping 保活与 SSE 自动回退）流式对话、Markdown 渲染与代码复制、思考过程折叠、工具调用实时终端输出、带触觉反馈的「批准执行 / 拒绝」审批卡片、远程文件树浏览与 Git Diff 审阅。

3. **iOS 17.0 巨魔自动打包（GitHub Actions）**
   - `macos-15` + `XcodeGen` + `xcodebuild` 无签名编译，自动生成 `1024x1024` 深色科技风 `AppIcon.png`，打包产出 `AntigravityRemote-iOS17-TrollStore.ipa`。
   - 每次推送到 `main` 自动上传 Artifact；推送 `v*` 标签或在 Actions 页面勾选 `create_release` 自动创建 GitHub Release。

## 打包与安装到桌面（TrollStore 2）

1. 将本仓库推送到 GitHub（`main` 分支）。
2. 打开仓库的 **Actions** -> **Build Unsigned IPA (iOS 17.0 TrollStore)**，等待绿灯完成。
3. 在产物（Artifacts）或 Releases 中下载 `AntigravityRemote-iOS17-TrollStore.ipa`。
4. 在 iPhone（iOS 17.0）上用 **TrollStore** 打开安装，桌面即出现 **Antigravity** 图标。
5. 打开 App 点击 **「粘贴 / 扫码导入原生链接」**，直接粘贴你的 `accounts.google.com/AccountChooser?...&continue=https://antigravity.google.com/r/...` 链接，并可在「节点池 / Bonjour」页继续添加局域网与多个中转节点。
