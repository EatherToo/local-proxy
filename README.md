<p align="center">
  <img src="docs/images/icon.png" alt="Flash Proxy" width="96" height="96">
</p>

# Flash Proxy

本地 HTTP/HTTPS **转发代理**：把指定域名或本机路径前缀转到你的开发后端。Go 内核 + macOS / Windows 原生界面，不依赖 WebView。

<p align="center">
  <img src="docs/images/macos-rules.png" alt="规则页" width="820">
</p>

## 能做什么

| 能力 | 说明 |
|---|---|
| **域名转发（模式 A）** | 作为系统 HTTP/HTTPS 代理，匹配规则里的 `https://主机` 入口，终结 TLS 后转发到后端；未匹配的 CONNECT 原样透传 |
| **本地服务转发（模式 B）** | 在本机固定端口（默认 `10087`）提供 HTTP 入口，按路径前缀（或整站）转发，无需证书 |
| **规则编辑与分组** | 两段式规则（后端 + 入口），支持注释、分组开关、行级诊断，点「应用」后热更新 |
| **证书与信任** | 自签 CA、按需签发叶证书；UI 引导安装/卸载信任（私钥不离开本机、不经控制面暴露） |
| **系统代理与崩溃恢复** | 模式 A 可接管系统代理；独立 `flashproxy-recovery` 在内核被强杀时尽量恢复 |
| **运行观测** | 运行状态（监听地址、连接计数、最近请求）、连接日志；不记录请求正文 / Cookie / Authorization |
| **中英界面** | 内置 `zh-CN` / `en` 语言包，可从侧栏切换；支持导入用户语言包 |

<p align="center">
  <img src="docs/images/macos-runtime.png" alt="运行状态" width="400">
  &nbsp;
  <img src="docs/images/macos-logs.png" alt="连接日志" width="400">
</p>

## 技术栈

| 层 | 技术 |
|---|---|
| 内核 | Go（`flashproxyd`）+ 独立恢复进程 `flashproxy-recovery` |
| 控制面 | loopback HTTP + Bearer；状态推送用 SSE（无 WebSocket / 开放 CORS） |
| macOS UI | Swift + AppKit（macOS 12+） |
| Windows UI | C# + WinUI 3（Windows 10 1809+；本阶段真机实测可跳过） |
| 配置 | JSON schema `version=2`，原文含注释落盘；`revision` 单调递增 |
| i18n | 仓库共享 `i18n/{zh-CN,en}.json`，双端同构加载 |

依赖方向（简化）：

```text
UI  ──/v1──►  control  ──►  coordinator  ──►  config / modes / cert / sysproxy
数据面只读 RuntimeSnapshot ──► router / forward / proxyhttp(A) / localin(B)
```

详细设计见 [`技术方案/`](技术方案/)，契约见 [`api/`](api/)。

## 规则写法（速览）

每行两个部分，空格或 Tab 分隔；`#` 开头为注释：

```text
# 后端地址                    入口
https://api.my.dev            https://openai.com
http://127.0.0.1:8080         https://api.example.com
https://api.my.dev            127.0.0.1:10087
https://api.my.dev            127.0.0.1:10087/openai
```

- **域名转发入口**：必须是 `https://主机`（仅 443）
- **本地服务入口**：`127.0.0.1:端口` 或带路径前缀；端口须与本地服务监听端口一致
- 同一入口多条规则时，**后写的生效**

## 快速开始（macOS）

### 安装包

仓库构建产物示例：

```text
dist/FlashProxy-0.1.0-macos.dmg
```

将 **Flash Proxy.app** 拖到「应用程序」。若 Gatekeeper 拦截（当前为 ad-hoc 签名），可：

```bash
xattr -dr com.apple.quarantine "/Applications/Flash Proxy.app"
```

然后右键 → 打开。

### 从源码打包

```bash
# 需要：Go ≥ 1.22、Xcode / Swift toolchain
bash scripts/package-macos.sh          # 生成 dist/FlashProxy.app
bash scripts/package-macos-dmg.sh      # 再打 DMG
```

### Windows

```text
apps/windows/FlashProxy/
```

用 Visual Studio / WinUI 3 工程打开构建；安装器脚本见 `packaging/windows/`（按 `技术方案/11`）。

## 使用提示

1. 在 **规则** 页编辑并点 **应用**；顶部开关只控制监听启停，不会代替「应用」保存草稿。
2. 首次用域名转发：在对应模式设置里 **安装并信任根证书**，再按需开启系统代理。
3. 关窗 ≠ 退出：菜单栏 / 托盘仍可打开窗口；显式退出才会停内核并恢复系统代理。
4. 数据目录：macOS `~/Library/Application Support/FlashProxy/`；Windows `%LOCALAPPDATA%\FlashProxy\`。

## 开发与测试

```bash
go test ./...
# 关键路径建议加 race：
go test -race ./internal/router ./internal/forward ./internal/control ./internal/sysproxy

# macOS UI
cd apps/macos/FlashProxy && swift test
```

Agent / 贡献约定见 [`AGENTS.md`](AGENTS.md)。实现与文档冲突时：**先改 `技术方案/`，再改代码与契约**。

## 一期明确不做

App Store / MSIX / 自动更新、匹配流量 WebSocket、TUN、上游代理、mTLS、调试抓包面板。

## 文档索引

| 文档 | 内容 |
|---|---|
| [00 总览](技术方案/00-总览与设计决策.md) | 架构与固定决策 |
| [01 配置](技术方案/01-配置存储与规则解析.md) | 规则语法与热加载 |
| [07 控制 API](技术方案/07-控制API与事件协议.md) | `/v1` 与 SSE |
| [08–10 UI](技术方案/08-原生UI交互与状态模型.md) | 交互与双端实现 |
| [11 打包](技术方案/11-进程平台集成与打包发布.md) | 单实例、签名、安装 |
| [12 验收](技术方案/12-测试验收与实施计划.md) | 测试矩阵 |

---

**Flash Proxy** · 工程标识 `FlashProxy` · `com.flashproxy.app`
