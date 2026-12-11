# Flash Proxy — Agent 指南

本地 HTTP/HTTPS 转发代理（产品显示名 **Flash Proxy**；工程/数据目录等技术标识仍为 `LocalProxy`）：Go 内核 + macOS AppKit / Windows WinUI 3 原生 UI。 
权威设计：`技术方案/`（冲突以 `00` 第 4 节为准；控制契约以 `07` 为准；配置以 `01` 为准）。

## 1. 产品与运行模型

| 进程 | 二进制/工程 | 职责 |
|---|---|---|
| 内核 | `cmd/localproxyd` | 控制面 + 模式 A/B 数据面 + 协调器 |
| UI | `apps/macos` / `apps/windows` | 可反复开关；关窗≠退出 |
| 恢复守护 | `cmd/localproxy-recovery` | A 接管系统代理时独立存活，强杀后恢复 |

三类监听均 `tcp4 127.0.0.1`：控制面 `:0`、A 代理 `:0`、B 固定端口（默认 `10087`）。动态端口以实际 bind 结果上报 UI。

数据目录名 `LocalProxy`，bundle id `com.localproxy.app`。  
macOS：`~/Library/Application Support/LocalProxy/`，日志 `~/Library/Logs/LocalProxy/`。  
Windows：`%LOCALAPPDATA%\LocalProxy\`（不用 Roaming）。  
UI 语言：仓库 `i18n/{zh-CN,en}.json` 内置；用户包 `…/LocalProxy/i18n/packs/`；偏好 `prefs.json` 的 `ui_locale`（首次跟系统语言）。

## 2. 技术规范

### 2.1 技术栈锁定

| 层 | 技术 | 约束 |
|---|---|---|
| 内核 | Go ≥ 1.22（需 `ReverseProxy.Rewrite`、`ResponseController`） | module：`localproxy.app/localproxy` |
| Go 依赖 | 标准库 + `fsnotify` + `golang.org/x/net/idna` + 必要平台绑定 | 新增依赖须许可审查并锁定版本 |
| macOS UI | Swift + AppKit，最低 macOS 12 | **禁止** WKWebView / HTML 壳 |
| Windows UI | C# + WinUI 3 + XAML，最低 10.0.17763 | **禁止** WebView2；本阶段真机实测跳过 |
| 控制契约 | loopback HTTP + Bearer；事件用 SSE | **禁止** 控制面 WebSocket / cookie / 开放 CORS |
| 配置 | schema `version=2`，`revision` 单调 uint64；A=`proxy_port`（默认 10088），B=`local_port`（默认 10087） | 原文含注释落盘；派生规则不写回；A/B 端口不得相同 |

### 2.2 架构与依赖方向

```
cmd → internal/app(coordinator) → internal/{config,router,forward,proxyhttp,localin,cert,sysproxy,recovery,control,platform,logx}
数据面 → router / forward / 只读 RuntimeSnapshot
控制面 → coordinator（禁止直接改系统设置 / 写信任库）
platform 适配器 ↛ UI
公开 DTO ↛ 内部结构（私钥、token、完整 snapshot 不得经 JSON 意外暴露）
```

- 配置与启停等**写操作**由协调器**串行**执行。
- 路由与请求处理只读不可变 `RuntimeSnapshot`（`atomic.Pointer` 一次替换）。
- UI 只调控制面 `/v1`；不直接写 `config.json`、不改系统代理、不安装 CA、不持有私钥。
- 网络 / 磁盘 / 进程 / 授权离开 UI 主线程；视图更新回主线程。

### 2.3 状态语义（禁止自创枚举）

| 概念 | 合法值 | 说明 |
|---|---|---|
| `enabled` | bool | 持久化启动**意图** |
| mode `phase` | `stopped\|starting\|running\|stopping\|error\|recovery_required` | 真实运行态；UI 不得乐观抢先显示 running |
| `system_proxy_state` | `off\|applying\|on\|restoring\|error` | 仅模式 A |
| CA trust | `not_created\|untrusted\|trusted\|unknown\|error` | `unknown` **不能**当 trusted |
| 请求 `phase` | `started\|headers\|completed\|cancelled\|failed` | 最近请求元数据 |
| 连接 kind | `proxy_http\|direct_tunnel\|terminated_tls\|local_http` | 计数分类 |

### 2.4 控制协议约定

- 路径前缀 `/v1`；成功 `{data,request_id}`；错误 `{error:{code,message,details},request_id}`。
- `Authorization: Bearer <session-token>`；Host 必须精确 `127.0.0.1:<控制端口>`；拒绝任何 Origin。
- 写操作带 `base_revision` 与 `Idempotency-Key`；长操作 202 + `operation_id`。
- 事件信封：`{id,instance_id,type,time,config_revision,data}`。
- 契约变更：**先**改 `技术方案/07` + `api/control-v1.openapi.yaml` + `api/events-v1.schema.json` + `tests/contracts/`，**再**改内核与双端客户端。

### 2.5 隐私与安全红线

- **禁止**记录/事件化：请求正文、Authorization、Cookie、query 参数值、私钥、完整证书链私钥材料。
- 私钥永不经 HTTP、事件、CLI argv、普通日志、崩溃包导出；导出证书仅公钥 PEM。
- token 不进 argv、URL、长期环境变量或日志；发现文件仅当前用户可读。
- 匹配流量的 Upgrade/WebSocket → `501 upgrade_unsupported`；未匹配 CONNECT 仍字节透传。
- 出站 Transport：`Proxy=nil`；禁止 `InsecureSkipVerify`；禁止并发改共享 `TLSClientConfig.ServerName`。

### 2.6 错误与超时（实现须对齐文档）

- 配置体 ≤ 1MiB；每模式 ≤ 5000 规则；单行 ≤ 8KiB；控制 JSON body ≤ 2MiB。
- 响应头超时默认 30s（不约束 SSE 静默）；拨号 10s；入口 TLS 握手 10s。
- 常见错误码沿用 07：`config_invalid`、`revision_conflict`、`idempotency_conflict`、`port_in_use`、`ca_not_trusted`、`upstream_*`、`recovery_required` 等；未知枚举不得当成 running。

### 2.7 测试与完成标准

1. **TDD**：先写失败测试 → 最小实现 → 重构。
2. **模块完成** = 对应技术方案验收向量有测试且通过；禁止空壳宣称完成。
3. 提交前：`go test ./...`；`router` / `forward` / `control` / `sysproxy` 加 `-race`。
4. 改真实系统状态的测试必须有 before/after 清理；默认用 fake。
5. Windows 真机/1809/强杀本阶段标 **skipped**，不标 pass。

### 2.8 一期明确不做

App Store / MSIX / 自动更新、匹配流量 WebSocket、TUN、上游代理、mTLS、调试抓包面板、后端非 origin 路径。

---

## 3. 文件划分规范

### 3.1 仓库顶层

```text
AGENTS.md
技术方案/                      # 设计权威，实现不得与之漂移（先改文档再改代码）
cmd/localproxyd/main.go
cmd/localproxy-recovery/main.go
internal/<module>/             # 见 3.2；禁止跨包循环依赖
api/control-v1.openapi.yaml
api/events-v1.schema.json
tests/integration/             # 跨模块内核集成
tests/fixtures/upstream/       # 可控上游
tests/fixtures/frontend/       # 独立 origin 前端页
tests/contracts/               # 双端共用契约样例
tests/platform/{macos,windows}/
apps/macos/LocalProxy/         # 见 3.3
apps/windows/LocalProxy/       # 见 3.4
packaging/{macos,windows}/
scripts/
```

**禁止**：在 `internal/` 外复制业务逻辑；在 UI 工程内实现路由/转发/证书签发；把平台 API 放进 UI 线程文件冒充服务层。

### 3.2 Go `internal/` 文件职责（一个概念一个文件，按文档命名）

| 包 | 规定文件 | 职责边界 |
|---|---|---|
| `app` | `coordinator.go`, `modes.go`, `connections.go`, `config_tx.go` | 串行写、启停事务；不解析规则文本 |
| `config` | `model.go`, `parser.go`, `validate.go`, `normalize.go`, `store.go`, `watcher.go`, `migrate.go` | 原文↔模型↔诊断↔落盘；不 listen、不改系统代理 |
| `router` | `snapshot.go`, `domain.go`, `prefix.go`, `urlbuilder.go`, `identity.go` | 不可变快照与匹配；不做 HTTP 出站 |
| `forward` | `transport.go`, `rewrite.go`, `cors.go`, `stream.go`, `errors.go` | 共享出站与 CORS/SSE；不管理监听器 |
| `proxyhttp` | `server.go`, `connect.go`, `tunnel.go`, `tlsconn.go` | 模式 A；不处理 B 路径前缀 |
| `localin` | `server.go`, `listener.go` | 模式 B；不碰 CA/系统代理 |
| `cert` | `authority.go`, `leaf.go`, `cache.go`, `trust.go`, `trust_darwin.go`, `trust_windows.go` | CA/叶/信任；不改系统代理 |
| `sysproxy` | `model.go`, `journal.go`, `transaction.go`, `watch.go`, `adapter_darwin.go`, `adapter_windows.go` | 系统代理事务；不签发证书 |
| `recovery` | `supervisor.go`, `lease.go`, `restore.go` | 守护与恢复；不依附 UI 生命周期 |
| `control` | `server.go`, `auth.go`, `dto.go`, `config.go`, `modes.go`, `certs.go`, `operations.go`, `events.go`, `logs.go` | HTTP/SSE 适配；业务经 coordinator |
| `platform` | `paths.go`, `instance.go`, `discovery.go`, `autostart_*.go`, `activation_*.go`, `process_*.go` | 路径/单实例/发现/自启 |
| `logx` | `event.go`, `ring.go`, `redact.go`, `rotate.go`, `request.go` | 脱敏与环形缓存；**不得**删 recovery journal |

平台文件后缀：`*_darwin.go` / `*_windows.go`；共享接口放无后缀文件。测试：`*_test.go` 与包同目录；集成测试放 `tests/integration`。

### 3.3 macOS UI（相对 `apps/macos/LocalProxy/`）

```text
App/           # 启动、单实例、主窗口
Controllers/   # 页面与 Sheet
ViewModels/    # 状态投影与命令
Models/        # ControlDTO、PresentationState
Services/      # Discovery、ControlClient、SSE、CommandQueue…
Controls/      # 编辑器、行号、诊断等自定义控件
Platform/      # StatusItem、辅助功能
Resources/     # 本地化与资源
Tests/  UITests/
```

不得新增 WebView 容器；平台授权/进程管理放 `Services/` 或 `Platform/`，不写进 ViewController 业务杂糅。

### 3.4 Windows UI（相对 `apps/windows/LocalProxy/`）

```text
Views/         # XAML 页面与 Dialog（成对 .xaml / .xaml.cs）
ViewModels/
Models/        # ControlDtos.cs、UiState.cs
Services/
Controls/      # RuleEditor 等
Platform/      # 托盘、单实例、DPI、剪贴板
Resources/Strings/
Tests/  UITests/
LocalProxy.csproj
```

XAML 视图只做绑定与交互转发；业务与协议在 ViewModel/Services。

### 3.5 测试与契约文件

| 路径 | 用途 |
|---|---|
| `internal/<pkg>/*_test.go` | 包内单元与故障注入 |
| `tests/integration/` | 三监听器、配置提交、流式热更 |
| `tests/contracts/` | OpenAPI/事件 JSON 样例，Swift 与 .NET 共用 |
| `tests/platform/macos/` | service ID、helper、可自动化恢复 |
| `tests/platform/windows/` | fake 注册表语义；真机脚本可存在但默认 skipped |
| `apps/*/Tests/` | SSE 解析、诊断坐标、CommandQueue 等 |

---

## 4. 命名规范

### 4.1 Go

| 类别 | 规范 | 示例 |
|---|---|---|
| 包名 | 小写单单词，与目录同名 | `config`, `sysproxy`, `logx` |
| 文件名 | 小写蛇形；平台后缀 `_darwin`/`_windows` | `adapter_darwin.go` |
| 导出类型/函数 | 大驼峰；首字母缩写全大写 | `RuntimeSnapshot`, `ParseRules`, `ServeHTTP` |
| 未导出 | 小驼峰 | `baseRevision`, `leafCache` |
| 接口 | 名词或 `er` 后缀，薄接口 | `TrustManager`, `Adapter` |
| 测试 | `TestXxx` / `BenchmarkXxx` / `FuzzXxx`；表驱动 `tests []struct` | `TestParseRules_CRLF` |
| 错误码字符串 | `snake_case`，与 07 一致 | `revision_conflict`, `upstream_tls_failed` |
| 上下文 key / 日志字段 | `snake_case` | `request_id`, `config_revision` |
| 规范路由键 | 文档格式 | `a:<host>:443`, `b:<port>:<prefix>` |
| 规则 ID | SHA-256 hex 64 字符 | `RuleID(...)` |

JSON/DTO 字段：对外 `snake_case`（`rules_text`, `inject_cors`, `listen_address`）。  
Go 结构体字段大驼峰 + `json:"snake_case"`；**控制 DTO 与内部模型分类型**，禁止直接 `json` 编码含私钥的内部对象。

### 4.2 配置与协议字面量

- 模式标识：API 路径用 `a` / `b`（`/v1/modes/a/start`）；代码枚举可用 `ModeA`/`ModeB`，序列化必须是 `a`/`b` 或文档规定字段名 `mode_a`/`mode_b`。
- 事件 `type`：点分小写 — `state.changed`, `config.applied`, `certificate.changed`, `resync_required`。
- 发现文件字段：`protocol_version`, `instance_id`, `pid`, `process_start_time`, `port`, `token`。

### 4.3 Swift（macOS）

| 类别 | 规范 | 示例 |
|---|---|---|
| 类型 | UpperCamelCase | `RulesViewController`, `ControlClient` |
| 文件 | 与主类型同名 | `CommandQueue.swift` |
| 属性/方法 | lowerCamelCase | `baseRevision`, `apply()` |
| 异步 | `async`/`await`；避免回调地狱 | `func apply() async` |
| UI 状态 | 不可变快照 + `dispatch` | `AppStore.dispatch(Action)` |
| 页面 ID | 简短枚举 | `PageID.modeA / .modeB / .runtime / .logs` |

目录分层名固定：`App` / `Controllers` / `ViewModels` / `Models` / `Services` / `Controls` / `Platform`。

### 4.4 C#（Windows）

| 类别 | 规范 | 示例 |
|---|---|---|
| 类型/文件 | PascalCase，文件与主类同名 | `RulesViewModel.cs` |
| 方法/属性 | PascalCase | `ApplyAsync()`, `BaseRevision` |
| 私有字段 | `_camelCase` 或团队统一一种 | `_commandQueue` |
| 异步 | 后缀 `Async` + `CancellationToken` | `ConnectAsync(ct)` |
| XAML 页面 | `Views/FooPage.xaml` + code-behind | `ShellPage` |
| JSON DTO | 与 07 字段一致；`ulong` 读 revision | `ConfigV2` |

与 Swift 对位的服务名保持语义一致：`DiscoveryService`, `ControlClient`, `SseParser`, `CommandQueue`, `SessionCoordinator`（C# 用 `SseParser`/`UrlComposer` 等 Pascal 形式）。

### 4.5 API 路径与操作

- HTTP 路径：小写、名词复数或文档固定形式 — `/v1/config`, `/v1/events`, `/v1/operations/{id}`。
- 模式动作：`/v1/modes/{a|b}/start|stop`。
- 证书：`/v1/cert/status|export|install|uninstall`。
- Idempotency-Key、X-Request-ID：请求头名用文档大小写；日志字段 `idempotency_key`, `request_id`。

### 4.6 Git / 产物命名

- 二进制：`localproxyd`, `localproxy-recovery`（无空格、小写）。
- 包名/安装目录：`LocalProxy`。
- 契约文件：`control-v1.openapi.yaml`, `events-v1.schema.json`（含版本后缀）。
- 测试夹具域名使用 `.test` 或本地 mock，避免真实密钥入库。

---

## 5. 文档索引

| 文档 | 用途 |
|---|---|
| `技术方案/00` | 总览与固定决策 |
| `技术方案/01` | 配置、语法、诊断、热加载 |
| `技术方案/02` | 路由、路径、URL compose |
| `技术方案/03` | 转发、CORS、SSE |
| `技术方案/04` | A/B 入口与连接生命周期 |
| `技术方案/05` | 证书与信任 |
| `技术方案/06` | 系统代理与崩溃恢复 |
| `技术方案/07` | 控制 API 与事件 |
| `技术方案/08–10` | 共享 UI / macOS / Windows |
| `技术方案/11` | 平台集成与打包 |
| `技术方案/12` | 测试矩阵与里程碑 |

实现与文档冲突时：**先更新技术方案，再改代码与契约**，并补测试。
