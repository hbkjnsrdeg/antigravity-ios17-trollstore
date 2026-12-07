# Antigravity iOS Remote (纯原生 SwiftUI · 巨魔 iOS 15+)

将 Antigravity（agy）远程连接协议完整重写为 **纯原生 iOS 15+ SwiftUI 客户端**（零 `WKWebView` 套壳），支持原生会话流式对话、工具调用日志、审批卡片确认、Git Diff 代码审查、局域网/中转双通道自动切换、Bonjour 局域网发现，以及 GitHub Actions 自动打包未签名 IPA（适配巨魔 TrollStore）。

## 核心架构（零 WebView）

- **原生协议层**：`URLSession` (REST) + `URLSessionWebSocketTask` (实时流式事件) + `Keychain` 加密 Token 存储。
- **双通道传输层**：`NWPathMonitor` 监听 Wi-Fi / 蜂窝网络切换，自动探测局域网直连（LAN）与中转节点（Relay）延迟并无感切换/故障转移。
- **Bonjour 局域网发现**：`NetServiceBrowser` + `NetService` 自动扫描 `_antigravity._tcp`、`_http._tcp`、`_https._tcp` 并解析 IPv4/IPv6 与端口。
- **原生 SwiftUI 交互**：
  - 远程会话列表 & 新建会话（实时状态：空闲 / 执行中 / 待审批 / 异常）
  - 原生聊天视图（iOS 15 原生 Markdown 渲染、可折叠思考过程、工具调用终端输出、交互式「批准执行 / 拒绝」审批卡片、一键中断执行）
  - 原生 Git Diff 代码变更审阅视图
- **巨魔未签名 IPA 打包**：GitHub Actions (`macos-15` + `XcodeGen` + `xcodebuild` 无签名编译) 自动产出 `AntigravityRemote-iOS15-TrollStore-Unsigned.ipa`。
