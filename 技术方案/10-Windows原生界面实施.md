# 10 Windows 原生界面实施

> 本文是设计，非实现；所有源码、构建组合与验收均为计划，不表示已经兼容或实现。
> 基线：[00 总览](00-总览与设计决策.md)、[08 共享交互](08-原生UI交互与状态模型.md)；对端见 [09 macOS](09-macOS原生界面实施.md)。
> 采用 C# + WinUI 3 + 原生 XAML，目标 Windows 10 1809（build 17763）及以上，不使用 WebView/WebView2。

## 1. 工程与最低系统硬门禁

- 计划工程根为 `apps/windows/FlashProxy/`，下列路径均相对该目录；发布形态与11章统一。
- `FlashProxy.csproj` 明确TargetFramework、TargetPlatformVersion、TargetPlatformMinVersion和依赖包锁。
- 最低OS设为10.0.17763.0；较新编译SDK仅提供编译API集合，不证明17763可运行。
- 选择实现时仍受支持的 .NET LTS 与 WinUI 3/Windows App SDK 稳定版本组合，要求官方支持目标系统；具体组合在 M0 锁定。不能因为旧版本曾是 LTS 就采用已结束支持的 runtime。
- 实施首个里程碑必须锁定.NET完整版本、Windows App SDK完整包版本、Windows SDK和VS/MSBuild版本。
- 不以“最新版”或浮动NuGet范围作为发布配置；restore锁文件与发布记录保存准确版本。
- 在干净Windows10 1809 x64虚拟机实测该锁定组合：安装、bootstrap、窗口、控件、托盘、退出、卸载。
- 实测同时验证所选.NET与App SDK的官方支持范围；能偶然启动但不受支持不能算门禁通过。
- 若组合不支持17763，先换经验证且可维护的版本组合；无法满足时报告阻断，不能默改最低OS。
- Windows11开发机、兼容模式和API存在检查均不能代替1809门禁；SDK声明与运行矩阵同时满足。
- ARM64若单独发布须验证其实际支持OS与架构，不用x64仿真结果冒充原生支持。
- 所有高版本API通过ApiInformation/明确版本门禁隔离；普通应用不要求管理员身份启动。

## 2. 计划源码文件与主要接口

| 文件 | 职责 | 主要类型/接口 |
|---|---|---|
| `App.xaml` / `App.xaml.cs` | 资源、启动依赖、单会话、退出协调 | App.OnLaunched; RequestQuitAsync() |
| `MainWindow.xaml` / `.xaml.cs` | 单窗口宿主、关闭隐藏、激活 | ShowPage(PageId); ActivateExisting(); OnClosing |
| `Views/ShellPage.xaml` / `.xaml.cs` | NavigationView和内容切换 | SelectedPage; Navigate(PageId) |
| `Views/RulesPage.xaml` / `.xaml.cs` | 一排模式条、窄组列表、编辑器与应用栏 | Bind(RulesViewModel); RestoreEditorFocus() |
| `Views/ModeSettingsDialog.xaml` / `.xaml.cs` | 单模式端口/CORS/（A）系统代理与证书 | ShowAsync(mode) |
| `Views/RuntimePage.xaml` / `.xaml.cs` | 服务状态、最近请求原生列表 | Bind(RuntimeViewModel) |
| `Views/LogsPage.xaml` / `.xaml.cs` | 虚拟日志列表、跟随、清空 | Bind(LogsViewModel); ScrollToLatest() |
| `Views/CertificateDialog.xaml` / `.xaml.cs` | CA指纹、五态和授权进度 | ShowAsync(CertificateViewModel) |
| `Views/ConflictDialog.xaml` / `.xaml.cs` | 外部/本地差异与重建基准 | ShowAsync(base, local, remote) |
| `ViewModels/AppStore.cs` | UI线程归并全部不可变状态 | Dispatch(Action); StateChanged |
| `ViewModels/RulesViewModel.cs` | 草稿generation、validate、应用 | EditText(); ValidateAsync(); ApplyAsync() |
| `ViewModels/ModeViewModel.cs` | enabled意图、phase与模式动作 | SetEnabledAsync(mode, value) |
| `ViewModels/RuntimeViewModel.cs` | 状态和请求标识归并 | ApplySnapshot(); UpdateRequest() |
| `ViewModels/LogsViewModel.cs` | 有界列表、过滤与清空 | Append(); ClearAsync(); IsFollowing |
| `ViewModels/CertificateViewModel.cs` | 证书状态和operation跟踪 | RefreshAsync(); InstallAsync(); UninstallAsync() |
| `Models/ControlDtos.cs` | 07的System.Text.Json DTO | ConfigV2; ulong Revision; EventEnvelope; ApiError |
| `Models/UiState.cs` | 草稿、连接阶段、焦点与显示模型 | DraftState; PendingCommand; PageId |
| `Services/DiscoveryService.cs` | 当前用户发现、ACL/地址校验 | DiscoverAsync(CancellationToken) |
| `Services/KernelLauncher.cs` | 内核启动、发现等待、启动失败 | EnsureStartedAsync() |
| `Services/ControlClient.cs` | HttpClient、Bearer、Envelope | SendAsync<T>(Endpoint, CancellationToken) |
| `Services/EventStreamClient.cs` | SSE连接、退避、cursor | ConnectAsync(cursor); StopAsync() |
| `Services/SseParser.cs` | 增量UTF8和SSE行解析 | Feed(ReadOnlySpan<byte>); Complete() |
| `Services/SessionCoordinator.cs` | 握手、快照/事件边界和实例更新 | ConnectAsync(); ResyncAsync() |
| `Services/CommandQueue.cs` | 串行写、revision、幂等和超时结果 | ExecuteAsync(Command) |
| `Services/UrlComposer.cs` | 已应用规则的后端拼URL | ComposeAsync(ruleId, revision, path, query) |
| `Services/LaunchAtLoginService.cs` | 登录项状态与配置命令适配 | ReadStatusAsync(); RequestChangeAsync(bool) |
| `Controls/RuleEditor.xaml` / `.xaml.cs` | RichEditBox纯文本包装与事件 | Text; Diagnostics; RevealRange(start, length) |
| `Controls/LineGutter.cs` | 可见行号、严重度和滚动同步 | UpdateLayoutMetrics(); HitTestDiagnostic() |
| `Controls/DiagnosticList.xaml` / `.xaml.cs` | 可访问诊断列表、定位动作 | ItemsSource; DiagnosticInvoked |
| `Controls/RulePreview.xaml` / `.xaml.cs` | 预览、路径和查询输入、复制 | SelectedRule; ComposeRequested |
| `Controls/ModeCard.xaml` / `.xaml.cs` | 完整卡片（可复用）；规则页顶栏改为紧凑芯片 + 设置 Dialog | Render(ModeViewState); IntentChanged |
| `Platform/SingleInstanceService.cs` | 单实例锁及当前用户激活IPC | AcquireOrActivateAsync() |
| `Platform/TrayIconService.cs` | Shell_NotifyIcon、回调HWND与原生菜单 | Create(); Update(); Dispose() |
| `Platform/WindowLifetimeService.cs` | HWND、关闭拦截、显示和退出 | Hide(); ShowAndActivate(); BeginQuitAsync() |
| `Platform/UiDispatcher.cs` | DispatcherQueue显式派发与销毁检查 | TryPost(Action); InvokeAsync(Func<Task>) |
| `Platform/ClipboardService.cs` | 复制结果和脱敏行、失败反馈 | CopyTextAsync(string) |
| `Services/I18nCatalog.cs` | 加载内置/导入 JSON 语言包、系统语言、`prefs.ui_locale` | `Bootstrap()`；`T(key)`；`ImportPack`；`SetLocale` |
| `Resources/i18n/zh-CN.json` / `en.json` | 内置语言包（与 macOS / 仓库 `i18n/` 同键） | 不把错误码当文案；优先服务端 message |
| 语言设置 | Dialog：切换 / 导入语言包 | 包目录 `%LOCALAPPDATA%\FlashProxy\i18n\packs\` |

- 文件接口为客户端内部设计，不新增API字段；XAML声明布局，code-behind只处理焦点/布局等视图职责。
- Service不访问XAML控件；ViewModel不调用Shell_NotifyIcon或直接读写注册表。
- UI不写config、不修改系统代理，不调用certutil；平台副作用统一由内核受控路径执行。
- 类型revision用ulong，序列化保留精度；未知事件能跳过，未知配置schema不能悄悄降级。

## 3. XAML布局与单窗口导航

- NavigationView 左侧三项为“规则 / 运行状态 / 连接日志”，窄窗口可收起；`PageId` 为 `Rules|Runtime|Logs`。
- 页面缓存保留选区、滚动、undo与未保存草稿；切页不重建HTTP/SSE会话。
- 「规则」单页：顶栏一排 A/B（phase+开关+设置）；左侧窄规则组；右侧编辑器占高；端口/CORS/证书进设置 Dialog；底行固定草稿状态与手动应用（提交完整 config，含全部组）。
- B 页在编辑器上方突出“本地监听端口”：固定主机 `127.0.0.1 :` 与相邻的原生 TextBox。保留键入原文（含暂时非法的值），只接受 1024–65535 的整数；失焦或回车只整理本地草稿，不提交。实际监听地址与候选端口分开显示。
- A的证书原位置放状态文字和按钮；CORS使用两个独立CheckBox绑定各自inject_cors。
- 证书 ContentDialog：状态徽章 + 名称/指纹信息卡（可复制），主操作「安装并信任」用 Accent，生成/导出/移除次要；避免扁平行排布与大块留白。
- 状态页使用原生ListView/GridView式列模板，日志ListView启用项目虚拟化，不引入不必要第三方表格。
- 使用x:Bind/INotifyPropertyChanged并抑制程序赋值触发命令，防止状态回填造成启停循环。
- 错误、进行中、结果待确认和陈旧快照用文字共同表达，不只改变开关颜色。
- 深浅主题、高对比、缩放200%和不同DPI显示器间拖动均需布局验收。
- 文件选择器/ContentDialog设置所属窗口HWND/XamlRoot；无owner时不弹悬空授权或导出对话框。

## 4. 编辑器、行号与UTF-16诊断

1. RuleEditor内部使用RichEditBox，限制为纯文本存取，不加载RTF和HTML，不把诊断写入Document。
2. 从ITextDocument取文本后处理控件必需的终止段落符；不能无条件TrimEnd删掉用户真实尾部空行。
3. SetText期间抑制TextChanged回路，保留选区和撤销语义；禁止每次诊断回包重设全文。
4. 输入及 IME 组合只更新本地草稿；不轮询、不随后台事件回填编辑框。仅点击“应用”才校验并提交，过期回包不覆盖或追提新草稿，遵循08。
5. 协议行列为1-based Unicode code point，end_column不包含末尾；C# string和编辑范围按UTF-16换算。
6. 通过Rune枚举原行计算UTF-16起止；不能直接用column作为string索引，也不能把文本元素数当code point。
7. CRLF/CR与控件段落符建立位置映射；提交LF后重建索引，诊断必须绑定对应原文快照。
8. 使用ITextRange.GetRect等原生文本布局能力确定可见物理行baseline，gutter Canvas只绘制可见行。
9. 富文本引擎的内部range位置与GetText结果差异须由适配器归一化，覆盖末段符和CRLF测试。
10. 诊断通过独立列表和非文本叠层标识；点击列表选中对应ITextRange并滚动，禁止塞入错误说明字符。

- 行号随字体、软换行、DPI、缩放与ScrollViewer偏移更新，不复用HTML固定22.1px行高。
- 若软换行下无法稳定取得布局坐标，采用经测试的无软换行+水平滚动模式，不能发布错位gutter。
- 该控件适配在1809上先做原型门禁，实测IME、GetRect、滚动同步和5000行性能再进入完整页面实现。
- gutter不是编辑器的唯一诊断入口；Narrator用户通过诊断列表Enter定位。
- 停止模式仍可编辑、校验、应用；错误草稿不覆盖当前运行规则。
- B端口输入完成时替换可解析入口中的旧端口，保留空白/注释并显示行数，和端口字段组成同一撤销与提交单元。
- 语法损坏行不做字符串全局替换，保留后由validate定位；不改后端端口或注释中的数字。
- 5000条规则与1MiB边界遵循01；超限显示结构错误，不截断用户文本后提交。

## 5. 启动、HTTP与SSE数据流

1. SingleInstanceService先确定是否已有UI；第二进程通过当前用户IPC请求激活后退出。
2. 首实例发现已有内核，失效时交由KernelLauncher启动打包内核并异步等待发现记录。
3. 不以陈旧PID证明服务归属；discovery校验当前用户访问权限和127.0.0.1地址，token不传argv。
4. ControlClient使用专用HttpClientHandler：UseProxy=false、UseCookies=false、禁重定向和不必要缓存。
5. 普通请求携Bearer，不携Origin，health核验协议/版本与instance_id；不接受控制面跨主机跳转。
6. SessionCoordinator按07取得原子state快照及cursor，再读取/对齐config和cert，订阅 `/v1/events?after=...`。
7. SSE专用HttpClient使用ResponseHeadersRead；请求取消由会话令牌管理，不设会中途截断的短总超时。
8. 解析器增量解UTF8、CRLF、多行data、空行事件和注释心跳，保留跨ReadAsync边界残留字节。
9. 事件先校验实例、cursor和revision，再经UiDispatcher按序送AppStore。
10. 状态/操作事件及时更新；请求/日志可批量刷新显示，但队列有界且不能无声丢失状态终态。

- 断线退避加抖动，保持唯一订阅；网络通知只触发一次重试，不同时创建多个流。
- 401停止旧token，重新发现；持续失败显示unavailable，不能重试风暴。
- 实例变化使旧cursor和操作归属失效，保留草稿，重新取权威快照；不因此回填或提交编辑框。
- resync_required按07重取快照并在新cursor上回放，不能靠本地时间戳补齐事件。
- SSE断流只标记状态陈旧，不能自动设A/B stopped；用户仍可能有活动流量。
- 最近请求和日志分别通过 `/v1/requests?limit=50`、`/v1/logs?limit=200`初始化并与事件去重。
- HTTP错误只显示安全message、code、request_id，禁止记录Bearer、查询值和完整候选配置。

## 6. 写操作、冲突与证书

- CommandQueue串行提交全量config与模式命令；提交规则用草稿自己的 base_revision，不借用最新状态 revision 绕过冲突，revision 由内核分配。
- 每次用户写意图生成Idempotency-Key；超时进入待确认，按07查询操作/同key重试恢复结果。
- 同key恢复不得生成新副作用；409读取新config并打开冲突对话框，本地文本继续保存。
- validate只产生草稿预览；compose仅用已应用rule_id与config_revision，草稿须先应用。
- A/B启停使用 `/v1/modes/{a|b}/start|stop`，不维护另一份持久化开关真值。
- pending禁重复命令但允许编辑；启停只操作已保存配置，不捎带规则草稿。
- B端口占用失败保留旧revision、旧监听和草稿，不静默换端口，不停止控制面。
- A备份/应用失败展示实际补偿结果；recovery_required保持错误并引导恢复，不能假报已停止。
- certificate状态完整保留not_created/untrusted/trusted/unknown/error，unknown不可当trusted。
- install/uninstall/export走控制面，202后追踪operation_id，终态后重新检测证书，取消/拒绝不改为成功。
- 默认信任操作范围和管理员需求按05；系统可能显示UAC，UI不预判无需权限，也不整体提权。
- 导出公共证书使用有owner的文件选择器，遵循07交付方式；没有私钥导出入口。
- A系统代理开启需trusted、监听ready与恢复守护ready；B不依赖CA授权。
- 网络切换使A停止并提示重新开启；不能因Windows网络通知自动再改代理。
- launch_at_login经配置事务协调实际平台注册，注册失败显示差异，不只切换本地CheckBox。

## 7. 托盘、派发线程和生命周期

- TrayIconService采用Shell_NotifyIcon与受控回调HWND，图标、字符串和原生句柄具备明确Dispose顺序。
- 托盘菜单含：显示窗口、复制 Shell 代理命令、启停系统代理、A/B 真实状态及启停、退出；命令复用同一 ViewModel/CommandQueue。Shell 命令与 macOS 相同 export 形式；系统代理切换语义同 09/04。
- 处理TaskbarCreated：Explorer重启后重新注册图标；不能依赖托盘图标永远存在。
- AppWindow/窗口消息关闭拦截后隐藏已有窗口；重新打开复用原HWND和会话，不生成第二个窗口。
- DispatcherQueue只负责UI；异步HTTP、SSE解析、IPC和进程等待运行在后台，不用.Wait/.Result阻塞UI。
- TryEnqueue失败表示窗口/队列已销毁，安全放弃视图刷新；不得捕获失效XAML对象跨线程访问。
- Win32托盘回调到达后显式派发UI，再显示窗口/菜单；不能假定回调总在XAML线程。
- 显式退出调用 `/v1/app/quit`，等待系统代理恢复和终止确认，再移除托盘及释放窗口资源。
- 恢复失败或结果不明时保留界面显示错误，不直接Kill内核以完成退出。
- Windows注销/关机通知在有限时间内发出受控终止；恢复守护与持久日志负责UI无法执行的路径。
- UI被强杀不结束独立恢复守护；内核生命周期不绑定MainWindow.Closed。
- IPC使用当前用户受限命名管道/锁，激活消息不携token；确切名称和ACL与11章保持一致。
- 睡眠/唤醒重新核验实例及cursor；未确认写命令只查明原结果，不重放新的启动命令。

## 8. 测试文件与验收

| 计划测试文件 | 验证目标 |
|---|---|
| `Tests/DiagnosticRangeTests.cs` | Rune→UTF16、emoji、组合符、CRLF、末段符、结束开区间 |
| `Tests/RuleEditorTests.cs` | 输入与停顿不提交、显式应用、IME组合、单次撤销联动端口、停止可编辑、gutter滚动与DPI |
| `Tests/SseParserTests.cs` | 逐字节分块、UTF8截断、CRLF、多行data、心跳、EOF与未知事件 |
| `Tests/SessionCoordinatorTests.cs` | 401、重启、cursor过期、快照回放、唯一订阅与最终状态一致 |
| `Tests/CommandQueueTests.cs` | 409不丢草稿、超时同key一次副作用、旧校验回包被拒绝 |
| `Tests/CertificateFlowTests.cs` | 授权取消/UAC拒绝/unknown/202失败均不假显示trusted |
| `UITests/NativeWindowTests.cs` | 三页、纯原生控件、单窗口、托盘重建、Narrator与键盘完整路径 |
| `UITests/LifecycleTests.cs` | 退出先恢复、UI强杀、Explorer重启、唤醒、登录启动与第二实例 |

- 发布记录必须列出准确.NET/App SDK/Windows SDK/OS build/架构、安装方式和实际测试结果。
- Windows10 1809干净机执行依赖缺失、冷启动、标准用户、安装卸载门禁；未通过不得声明1809支持。
- Windows11与高DPI多屏补充测试，不能替代最低系统；MSIX/非打包形态按实际发布选择分别测。
- Narrator读取控件名称、phase、诊断和证书状态；高对比与缩放下保存/授权/恢复错误可见。
- A动态端口、B默认10087、CORS独立、B无需CA、远端后端无无端告警均有端到端断言。
- 真实UAC、证书库和系统代理恢复需平台集成测试，不能仅凭mock通过发布。
- 请求/日志复制内容不含正文、认证头、cookie和查询值；缓存与SSE显示队列有界。
- 长时流式与窗口反复隐藏/打开后保持单HTTP事件会话，无HWND、托盘资源和订阅泄漏。
- 清空日志失败保留当前列表，logs.cleared同步全部客户端；OPTIONS204明确显示未请求后端。
- 强杀内核后的代理恢复按06独立守护实测，GUI显示的恢复结果必须与实际系统设置一致。
