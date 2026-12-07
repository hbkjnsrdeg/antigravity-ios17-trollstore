# Antigravity iOS Remote (TrollStore · iOS 15+)

专为 **巨魔（TrollStore）** 与 **iOS 15+** 打造的 Antigravity 手机远程客户端，支持官方 Web 面板、局域网/中转双通道智能切换、Bonjour 局域网自动发现，并通过 GitHub Actions 自动编译打包为未签名 IPA。

## 核心特性

- **适配巨魔（iOS 15.0+）**：纯原生 SwiftUI + UIKit/WebKit 实现，最低部署目标 `iOS 15.0`，无签名构建（`CODE_SIGNING_ALLOWED=NO`），可直接通过 TrollStore 安装。
- **官方 Web 面板支持**：内置持久化 `WKWebView`（保留登录 Cookie / Session）、下拉刷新、前进/后退手势、全屏沉浸模式、桌面版 UA 切换及局域网自签名 HTTPS 信任选项。
- **局域网 / 中转双通道自动切换**：
  - 支持 **智能双通道（Auto）** / **仅局域网（LAN）** / **仅中转（Relay）** 三种模式。
  - 通过 `NWPathMonitor` 实时监听 Wi-Fi / 蜂窝网络变化：Wi-Fi 下优先低延迟探测局域网直连，不可达或切换蜂窝网络时自动无感切换至中转/官方 Web 面板；回到 Wi-Fi 后定时探测并自动切回局域网。
  - 顶部状态栏实时显示当前通道（`LAN` / `RELAY`）与往返延迟（ms）。
- **Bonjour (mDNS) 局域网扫描**：
  - 自动扫描 `_antigravity._tcp`、`_http._tcp`、`_https._tcp` 局域网服务，解析 IPv4/IPv6 与端口，一键设为当前主机的局域网直连地址或新建主机配置。
- **GitHub Actions 自动打包未签名 IPA**：
  - 基于 `XcodeGen`（`project.yml`）在 `macos-15` Runner 自动生成工程并编译打包 `AntigravityRemote-iOS15-TrollStore-Unsigned.ipa`。
  - 每次推送到 `main` 或手动触发都会上传 Actions Artifact；推送 `v*` 标签自动发布 GitHub Release。

## 目录结构

```text
├── .github/workflows/build-ipa.yml   # GitHub Actions 未签名 IPA 自动打包工作流
├── project.yml                       # XcodeGen 工程配置 (iOS 15.0+, 无签名)
└── AntigravityRemote/
    ├── Info.plist                    # ATS 局域网 + Bonjour / 本地网络权限配置
    ├── App/AntigravityRemoteApp.swift
    ├── Models/ServerProfile.swift    # 主机配置与通道状态模型
    ├── Services/
    │   ├── ConnectionManager.swift   # NWPathMonitor + 双通道自动探测与切换
    │   └── BonjourScanner.swift      # Bonjour (mDNS) 局域网服务发现与解析
    └── Views/
        ├── ContentView.swift         # 主界面（状态栏 + Web 面板 + 底部工具栏）
        ├── WebPanelView.swift        # WKWebView 封装（持久化登录、自签名证书、失败回退）
        ├── BonjourScannerView.swift  # Bonjour 扫描界面
        └── SettingsView.swift        # 多主机管理与双通道策略设置
```

## 获取与安装 IPA

1. 推送代码到 GitHub 仓库的 `main` 分支（或在 Actions 页面手动点击 **Run workflow**）。
2. 等待 **Build Unsigned IPA (TrollStore iOS 15+)** 构建完成。
3. 在 Workflow Run 的 **Artifacts** 中下载 `AntigravityRemote-iOS15-TrollStore-Unsigned` 并解压得到 `.ipa`（或直接从 Releases 下载）。
4. 将 `.ipa` 分享至 iPhone 上的 **TrollStore** 安装即可使用。
