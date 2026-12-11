# 09 macOS 原生界面实施

> 本文是设计，非实现；源码路径、接口和测试均为计划，不代表已有程序或通过验收。
> 基线：[00 总览](00-总览与设计决策.md)、[08 共享交互](08-原生UI交互与状态模型.md)；对端见 [10 Windows](10-Windows原生界面实施.md)。
> 原生 Swift + AppKit，部署目标 macOS 12.0；不嵌入 HTML、WKWebView 或跨平台网页壳。

## 1. 工程与兼容基线

- 计划工程根为 `apps/macos/LocalProxy/`，下文路径均相对该目录。
- 使用程序式 Auto Layout 构建主窗口；必要资源放 Asset Catalog 和本地化字符串目录。
- macOS 12 为运行最低版本；Swift编译器、Xcode、macOS SDK准确版本在实现时锁定到构建清单。
- 发布以最低系统实际启动、授权和恢复测试为门禁，不能把 SDK 编译成功当作兼容证明。
- 同时构建 Apple Silicon / Intel；若发布 Universal 包，分别验证各架构内核与 helper 匹配。
- macOS 13+ 登录项API需 `#available` 分支，12使用11章确定的兼容路径；不直接调用新API崩溃。
- 主界面坚持 AppKit；依赖采用系统 Foundation/AppKit，SSE自行增量解析，不引入浏览器运行时。
- 网络、磁盘发现、进程管理和平台授权均离开主线程；所有 NSView/NSWindow 访问在主线程。
- UI只调用控制面，不直接写 config、改系统代理、安装CA或持有CA私钥。

## 2. 计划源码文件与主要接口

| 文件 | 职责 | 主要类型/接口 |
|---|---|---|
| `App/AppDelegate.swift` | 组装依赖、启动、激活、显式退出协调 | applicationDidFinishLaunching; requestQuit() |
| `App/AppCoordinator.swift` | 单会话、窗口/菜单共享生命周期 | start(); showMainWindow(); shutdown() |
| `App/SingleInstanceClient.swift` | 连接平台单实例激活通道 | acquireOrActivate() async -> InstanceDisposition |
| `App/MainWindowController.swift` | 主窗口、关闭隐藏、焦点恢复 | show(page:); windowShouldClose |
| `Controllers/ShellViewController.swift` | NSSplitViewController导航与内容宿主 | selectPage(PageID) |
| `Controllers/RulesViewController.swift` | 一排模式条、窄组列表、编辑器、保存栏 | render(RulesViewState); dispatch(RulesAction) |
| `Controllers/ModeSettingsSheetController.swift` | 单模式端口/CORS/（A）系统代理与证书入口 | present(mode:) |
| `Controllers/RuntimeViewController.swift` | 状态字段和最近请求NSTableView | render(RuntimeViewState) |
| `Controllers/LogsViewController.swift` | 日志虚拟表、清空和跟随滚动 | render(LogViewState); clearRequested() |
| `Controllers/CertificateSheetController.swift` | 指纹、证书动作及授权进度 | present(CertificateViewState) |
| `Controllers/ConflictSheetController.swift` | 冲突差异与明确的保留/重载选择 | present(base:local:remote:) |
| `ViewModels/AppStore.swift` | MainActor状态归并和订阅 | dispatch(Action); state: AppState |
| `ViewModels/RulesViewModel.swift` | 本地草稿、显式应用时的校验与提交 | edit(mode:text:); validate(); apply() async |
| `ViewModels/ModeViewModel.swift` | 启停与偏好、phase与意图分开 | setEnabled(mode:value:); setSystemProxyPreference() |
| `ViewModels/RuntimeViewModel.swift` | 权威状态与请求元数据投影 | consume(snapshot:); consume(request:) |
| `ViewModels/LogsViewModel.swift` | 有界日志、清空和筛选 | append(); clear() async; setFollowing(Bool) |
| `ViewModels/CertificateViewModel.swift` | 五态信任及operation进度 | refresh() async; install(); uninstall(); export() |
| `Models/ControlDTO.swift` | 07响应、config v2、错误、事件DTO | Codable DTO; UInt64 revision; unknown event fallback |
| `Models/PresentationState.swift` | 仅UI的草稿/焦点/加载状态 | DraftState; RequestOutcome; PageID |
| `Services/DiscoveryService.swift` | 当前用户发现、loopback校验、凭据更新 | discover() async throws -> SessionDescriptor |
| `Services/KernelLauncher.swift` | 缺失内核时启动打包二进制与等待发现 | ensureStarted() async throws |
| `Services/ControlClient.swift` | URLSession鉴权HTTP、响应包与错误 | send<T>(Endpoint) async throws -> Envelope<T> |
| `Services/EventStreamClient.swift` | SSE连接、解析、cursor和重连 | connect(after:); cancel(); events: AsyncStream |
| `Services/SSEParser.swift` | 独立字节/行解析器，不触碰UI | feed(Data) -> [ServerEvent]; finish() |
| `Services/SessionCoordinator.swift` | 握手、快照边界、实例变化和重同步 | connect() async; resync() async; disconnect() |
| `Services/CommandQueue.swift` | 串行写、revision、幂等键与结果查明 | execute(Command) async -> CommandOutcome |
| `Services/URLComposer.swift` | 已应用rule_id的服务端拼接与失效 | compose(ruleID:revision:path:query:) async |
| `Services/LaunchAtLoginService.swift` | 读取/呈现登录项状态、协调配置操作 | status() async; requestChange(Bool) async |
| `Controls/RuleTextView.swift` | 纯文本NSTextView、IME、撤销、诊断属性 | textChanged; setDiagnostics(); reveal(NSRange) |
| `Controls/LineNumberRulerView.swift` | NSRulerView gutter、行号与命中定位 | drawHashMarksAndLabels; diagnosticAt(point:) |
| `Controls/DiagnosticListView.swift` | 可访问的诊断列表和跳转 | diagnostics; onSelect(DiagnosticID) |
| `Controls/RulePreviewView.swift` | 归一化规则表、选中与拼URL输入 | render(PreviewState); onCompose |
| `Controls/ModeToolbarChip.swift` | 顶栏单模式：名称、phase、开关、「设置…」 | updateRuntime; onIntent; onSettings |
| `Controls/ModeCardView.swift` | 完整卡片（测试/烟雾宿主）；规则页改用顶栏芯片 | configure(mode:); onIntentChange |
| `Platform/StatusItemController.swift` | NSStatusItem与原生菜单 | 显示窗口；复制 Shell 代理命令；启停系统代理；A/B 启停；退出 |
| `Platform/AccessibilityAnnouncer.swift` | 节流状态播报和焦点恢复 | announce(ResultNotice); restoreFocus() |
| `Services/I18nCatalog.swift` | 加载内置/导入 JSON 语言包、解析系统语言、读写 `prefs.ui_locale` | `bootstrap()`；`t(key)`；`importPack`；`setLocale` |
| `Resources/i18n/zh-CN.json` / `en.json` | 内置语言包（由仓库 `i18n/` 同步） | 点分键；与 Windows 共用键表 |
| 语言设置 | 应用菜单「语言…」Sheet | 切换内置/已导入；导入 `.json` 到 `Application Support/LocalProxy/i18n/packs/` |

- 文件表中的方法是Swift内部边界，不改变07的HTTP字段与路径。
- Controllers只发用户Action与渲染，不内联URLSession和系统命令；Services不依赖AppKit视图。
- CommandQueue只保留当前会话的token引用，不把请求详情持久化到普通偏好或崩溃日志。
- ViewModel暴露值状态和动作闭包，避免controller与service形成强引用环。
- `Tests/`的计划测试文件与责任见第10节；项目与资源文件属于实现阶段创建。

## 3. 窗口、导航和布局

- 主窗口采用系统标题栏和工具栏语义，初始约1060×720pt；最小尺寸以键盘操作不被遮挡为准。
- 左侧导航采用带 SF Symbols 的原生按钮，显示当前页面和真实内核连接状态；右侧各页使用统一标题层级。
- 右侧三页 controller 只创建一次（`RulesPage` / 运行 / 日志），切换保留文本选区、undoManager、滚动；`PageID` 为 `rules|runtime|logs`。
- 导航文案为「规则 / 运行状态 / 连接日志」；规则页顶栏一排 A/B（phase+开关+设置），左侧窄规则组，右侧当前组编辑器尽量占高；端口等进设置 Sheet。
- B 页明确区分只读的 `127.0.0.1` 与可编辑的监听端口；运行或停止均可编辑，点击“应用”才生效。
- 规则内容在空间不足时纵向滚动，各页应用状态与主按钮固定在下方；支持 ⌘↩ 提交，不占用正文的普通回车。
- 证书状态放A选项原位置，点击详情打开sheet；不采用可勾选“信任根证书”。
- 证书 sheet：顶部状态徽章（五态配色）+ 名称/指纹信息卡（指纹可选中、一键复制），主操作「安装并信任」突出，生成/导出/移除次要；底部完成与进度；内容贴合窗口，避免大片留白。
- 状态页NSTableView按请求标识增量更新；日志页NSTableView使用复用行视图。
- 控件标签与08的DOM映射对应，可访问identifier采用稳定语义名称而非随机布局序号。
- 关窗口调用orderOut并返回不销毁会话；Dock重新打开/菜单“打开 Flash Proxy”激活原窗口。
- 关闭窗口不停止B、不恢复A；明确“退出 Flash Proxy”才执行控制面退出流程。

## 4. NSTextView 编辑器与 UTF-16 定位

1. 每模式使用独立NSScrollView + NSTextView + NSLayoutManager + NSTextStorage。
2. 设置isRichText=false，关闭automaticQuoteSubstitution、智能替换、拼写与语法纠错。
3. 使用等宽字体、可选择文本、undoManager；配置内容不掺入附件或诊断标签。
4. NSTextViewDelegate只更新本地草稿；包括IME输入和停顿在内，均不触发网络请求。用首次配置初始化文本后不轮询、不随后台事件回填；仅点击“应用”才校验并提交，遵循08。
5. 每次编辑更新generation；点击后仍允许继续输入，不能用过期响应覆盖新草稿或追提新编辑。
6. diagnostics不改变string，使用临时绘制属性/下划线和独立诊断表表现。
7. NSTextView的NSRange按UTF-16计数，协议的line/column/end_column按1-based Unicode code point转换。
8. 先建立原文行起点表，再遍历该行unicodeScalars计算起止的UTF-16长度；结束列为开区间。
9. Swift Character是扩展字素簇，不能用其count代替Unicode code point；emoji代理对必须正确。
10. CRLF按原始文本建立对应；提交LF归一化后重建generation与索引，禁止混用旧坐标。

- gutter继承NSRulerView，向layoutManager查询可见glyph/lineFragment，按实际baseline画物理行号。
- 文本软换行的后续视觉行不重复逻辑行号；行高来自layout而非原型22.1px硬编码。
- 监听contentView.boundsDidChange和文本layout变化重绘；缩放字体和窗口变化同样更新。
- gutter宽度依位数和图标区调整；只遍历可见区域，5000行时不每帧重排全部诊断。
- 点击图标定位诊断；键盘可从独立列表Enter调用setSelectedRange和scrollRangeToVisible。
- 越界诊断先校验generation；同代仍越界时退化整行提示并记录安全协议错误，不崩溃。
- 停止模式仅改变容器底色和状态文字，isEditable保持true。
- 应用响应替换草稿前保留选区并限界；外部冲突不以setString静默覆盖用户撤销栈。
- B端口编辑联动替换可解析B入口的旧端口，显示受影响行数，保留注释/空格，作为单次可撤销编辑。
- 已损坏行不猜测替换，保留并让validate指出冲突；端口与文本始终作为同一候选提交。

## 5. URLSession、SSE与启动握手

1. KernelLauncher先连接现有发现记录；不可用时通过11章单实例路径启动打包内核，不shell拼接命令。
2. 启动参数仅放必要路径/标志，token不进argv；异步等发现就绪，超时显示可重试的启动错误。
3. DiscoveryService校验当前用户文件权限、loopback地址、实例信息，不信任陈旧PID就直接发命令。
4. ControlClient使用ephemeral URLSession，禁用cookie、缓存，所有请求携带Bearer且不发送Origin。
5. 控制面请求不经系统代理，拒绝重定向到其他地址；目标限定已验证的127.0.0.1控制端口。
6. health核验实例/版本后，SessionCoordinator按07取得state快照及cursor，建立SSE回放连接。
7. config/cert结果与快照revision交叉检查，必要时重取，避免初始化期间漏掉config.applied。
8. 普通HTTP设置有限超时；SSE使用独立URLSessionDataDelegate会话，接收响应头后持续读，不设短总超时。
9. SSEParser接收任意分块Data，保留未完成UTF-8/行，处理CRLF、多行data、空行提交和注释心跳。
10. event实例/cursor由SessionCoordinator验证，AppStore在MainActor按序归并。

- 断线采用有上限指数退避和抖动；网络可达通知只提前触发一次重连，不产生并发订阅。
- 取消URLSessionTask解除旧连接再建新连接；close窗口不取消SSE，显式会话销毁才取消。
- 401重新发现一次新会话；持续失败进入unavailable，避免认证重试风暴。
- instance_id改变使cursor与旧operation归属失效，重新获取完整状态并保留草稿待重校验。
- `resync_required`走权威快照与有限回放流程，不把state和旧事件无边界混合。
- HTTP响应错误统一解析Envelope，显示安全message/request_id；不打印Authorization或URL查询输入。
- SSE断流不改变phase为stopped；状态徽标加“连接中断，运行状态待确认”。
- 开机后网络未就绪不影响本机控制面发现；用户后端网络错误仅由内核元数据呈现。

## 6. 命令、草稿与失败路径

- RulesViewModel维护完整config v2候选，revision由内核分配，UI不自行加一。
- validate返回draft_id/content_hash；预览明确标“草稿”，只有已应用rule_id可调用compose。
- 应用携base_revision与07要求的Idempotency-Key；响应与事件以同一revision收敛。
- 超时保留该key与候选hash，按07查询operation/同key重试取得原结果，不生成新key重复副作用。
- 409读取新config进入ConflictSheet；本地文本继续保留，用户明确选择后才重建基准。
- 启停只操作已保存配置，不捎带规则草稿；要启用新规则先点击“应用”。
- phase为starting/stopping时禁用重复开关，允许编辑；状态确认前显示进度，不提前置running。
- port_in_use定位B端口；旧配置继续运行，输入值和草稿保留，控制会话不重启。
- proxy_apply_failed展示回滚结果；recovery_required保持醒目，不能直接隐藏错误提示后显示已停止。
- 网络变化导致A停止，提示重新开启；菜单栏同步，不能由UI偷偷自动开启。
- 远端HTTP/HTTPS后端合法；诊断表不添加Demo的“后端不是本地地址”。

## 7. 证书、权限与登录项

- 证书ViewModel通过 `/v1/cert/status` 读取五态、指纹和有效期，unknown绝不转换trusted。
- 安装/卸载请求可能202，sheet显示operation阶段；最终结果后重读证书状态。
- 系统授权由内核/helper按 [05](05-证书与信任管理.md)、[06](06-系统代理与崩溃恢复.md)执行，UI不运行security/networksetup。
- 授权取消显示“未完成授权”，保留旧CA状态；不能将点击安装/管理员确认等同信任完成。
- 导出只接受公共证书，使用NSSavePanel选择目的地，按07支持的导出交付方式完成，不复制私钥。
- 当前操作依赖的A开关显示等待，但B编辑/运行不因CA授权而阻塞。
- 系统级helper安装失败显示具体阶段和重试入口；不提升整个GUI权限。
- app sandbox、签名、helper通信权限在11章决定并实测；不凭文档承诺沙盒内一定可改系统代理。
- launch_at_login修改经同一配置事务，平台实际注册失败显示失败或差异，不先显示成功勾选。
- 登录启动默认不抢焦点；需要交互授权时显示待处理状态，由用户显式打开界面操作。
- 安装/卸载CA对Firefox独立信任库的效果按实际检测说明，不能泛化为所有浏览器已完成。

## 8. 菜单栏、线程和生命周期

- NSStatusItem由StatusItemController持有，显示中性图标及故障徽标，不用颜色作为唯一信号。
- NSMenu含：显示窗口、复制 Shell 命令、启停系统代理、A/B 状态与启停、退出；所有写命令复用CommandQueue。
- “复制 Shell 命令”写入剪贴板：`export http_proxy=http://127.0.0.1:<port> https_proxy=... ALL_PROXY=...`；端口优先实际 listen_address，否则用已应用 `proxy_port`；A 未就绪时禁用并说明原因。
- “启停系统代理”切换已保存配置的 `system_proxy_enabled`：A 未运行时只改偏好；A 运行中按 04 在不停止监听的前提下 Apply/Restore。勾选状态反映真实 `system_proxy_state`，不能把偏好勾选当成已接管。
- 菜单显示实际phase与A恢复错误；系统代理off时不能只显示“代理已开启”。
- AppStore与controller为MainActor；HTTP、SSE解析、发现和进程等待使用独立actor/队列。
- validate任务可取消但取消不证明服务器写操作被取消；写操作不能依赖Task.cancel回滚。
- SSE高频request/log事件批量投递UI，保持事件顺序，有界缓存；state/错误/操作终态及时刷新。
- 应用终止请求转为异步quit流程：发 `/v1/app/quit`，等待代理恢复与内核退出确认。
- applicationShouldTerminate返回terminateLater；完成后reply，恢复失败时留窗口显示原因和继续处理入口。
- UI失联不能证明内核已停止；不得直接强杀内核或helper来满足退出动画。
- 用户只结束GUI、强制退出GUI时恢复守护仍由内核/平台独立维护，不能绑定NSApplication寿命。
- 睡眠/唤醒重新握手和确认cursor；不重放未知的启用命令。
- 第二次启动通过SingleInstanceClient激活现有UI；IPC失效按11章锁/实例验证，不能删除活实例锁抢占。
- 所有observer、Timer、URLSessionTask和订阅具有明确owner，在会话结束移除，防止窗口反复打开泄漏。

## 9. 可访问性与可观测性

- NSButton/NSSwitch/NSTextField采用原生label、help与可访问值，遵循08键盘顺序。
- VoiceOver能读取物理行、诊断严重度、状态及证书真实检测结果；gutter可视标识有列表等价入口。
- 保存、授权结果和冲突通过节流announce播报；日志新增不连续打断读屏。
- 支持系统深浅色、高对比、增大字体；selection与诊断下划线在两种主题均可辨。
- 产品日志只显示内核脱敏元数据；URLSession调试、崩溃breadcrumb也不得记录token、查询值和规则原文。
- 调试指标仅记录队列长度、重连次数、渲染耗时等非内容数据；诊断导出不夹带配置目录。

## 10. 测试文件与发布验收

| 计划测试文件 | 用例与明确断言 |
|---|---|
| `Tests/DiagnosticRangeTests.swift` | Unicode scalar→UTF16、emoji、组合符、CRLF、结束开区间均定位原token |
| `Tests/RuleEditorTests.swift` | IME不拆分提交、撤销恢复端口与文本、停止仍可编辑、5000行滚动gutter对齐 |
| `Tests/SSEParserTests.swift` | 每字节分块、半UTF8、CRLF、多行data、注释、EOF和未知事件不丢序 |
| `Tests/SessionCoordinatorTests.swift` | 401、实例变化、游标过期、快照并发事件均最终收敛且单连接 |
| `Tests/CommandQueueTests.swift` | 409保留草稿；写超时同key查明一次副作用；旧校验不能覆盖新草稿 |
| `Tests/CertificateFlowTests.swift` | 取消、拒绝、unknown、202后失败均不能呈现trusted |
| `UITests/NativeNavigationTests.swift` | 三页、键盘、VoiceOver标签、主窗口隐藏重开、菜单命令与窗口一致 |
| `UITests/LifecycleTests.swift` | 显式退出先恢复；GUI强杀不杀守护；睡眠唤醒与第二实例激活 |

- macOS12 Intel/Apple Silicon测试可得设备组合；缺失组合必须标未验收，不以新系统替代。
- 用真实helper、签名构建与标准用户验证管理员授权、取消、拒绝、恢复失败，不仅mock。
- A系统代理显示实际动态端口；B10087及修改端口成功/占用失败均验证，二者互不抢占。
- 进行A/B CORS独立、B不装CA、远端后端无无端告警、Firefox边界说明验收。
- 原生UI与内核集成验证请求/日志不含正文、认证头、cookie、查询值及私钥。
- 长时SSE/日志压力下窗口可交互，缓存有上限；关闭重开窗口不增长连接数与观察者。
- 签署发布记录包含OS/架构、SDK/编译器、内核版本、helper签名、实际测试结果；未知项阻止兼容声明。
