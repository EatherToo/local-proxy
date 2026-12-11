# 03 HTTP 转发、CORS 与流式传输

> 设计状态：待实现。双入口复用同一转发器；不解析业务 JSON，不持久化正文，不提供抓包调试功能。

## 1. 文件职责与调用契约

| 计划源码文件 | 职责 | 接口/重点 |
|---|---|---|
| internal/forward/transport.go | 出站连接池与超时 | NewTransport、CloseIdleConnections；不读系统代理 |
| internal/forward/rewrite.go | 目标 URL、Host、逐跳头与转发头 | Rewrite(match, incoming) |
| internal/forward/cors.go | 预检判断、响应头、Vary | IsPreflight、ApplyCORS |
| internal/forward/stream.go | 流式写回、取消、flush | CopyResponse(ctx, w, response) |
| internal/forward/errors.go | 错误到 HTTP/事件的映射 | WriteGatewayError |
| internal/logx/request.go | 请求生命周期元数据 | Begin、Headers、End；无正文采样 |

统一入口 `Forward(w http.ResponseWriter, r *http.Request, match router.Match)`；match 持有一次请求的配置版本与目标。r.Context 取消必须贯穿 Dial、RoundTrip 和流式复制，浏览器关闭 tab 不应留下无主出站请求。

实现优先使用 Go 标准库 `httputil.ReverseProxy` 的 Rewrite、ModifyResponse、ErrorHandler 和 FlushInterval，再补应用级 CORS；不要重新实现完整 HTTP 代理语义。Go 工具链实现时选受支持版本，基线至少覆盖 Rewrite 和 ResponseController 所需版本，并锁定在 go.mod/CI。

## 2. 出站 Transport

| 参数 | 设计值 | 说明 |
|---|---|---|
| Proxy | nil | 不用 ProxyFromEnvironment，避免再次进入本机系统代理 |
| DialContext | 专用 net.Dialer | 拨号 10s，KeepAlive 30s；取消可中断 |
| TLSHandshakeTimeout | 10s | TLS 握手超时独立于流式正文 |
| TLSClientConfig | 系统信任库、MinVersion TLS1.2 | 禁止 InsecureSkipVerify；共享配置不写每路由 ServerName |
| ResponseHeaderTimeout | 30s | 只约束收到最终响应头之前；不约束 SSE 事件间隔 |
| ExpectContinueTimeout | 1s | 避免上传 100-continue 长时间卡住 |
| MaxIdleConns / PerHost | 256 / 32 | 实现后按并发基准调整 |
| MaxConnsPerHost | 128 | 请求取消/超时及时释放；总体另限 512 个出站请求 |
| IdleConnTimeout | 90s | 仅空闲池，不是活跃 SSE 超时 |
| DisableCompression | true | 禁止 Transport 自动添加 gzip 或透明解压 |
| ForceAttemptHTTP2 | true | 出站可协商 h2；入口 TLS 一期仅 h1 |
| 总 Client.Timeout | 不设置 | 不用总超时截断 SSE |

使用 URL.Host 自动确定 HTTPS 的校验名与 SNI。域名目标发对应域名 SNI；IP 字面量目标按 IP SAN 校验，通常不发 DNS SNI。非默认端口只在 authority/Host 中，不进入证书名。一个 Transport 可安全按 origin 分池，不能并发修改 TLSClientConfig.ServerName。

后端自签证书不默认信任，不提供“一键忽略校验”；一期需要用户在系统正常信任后端 CA。TLS 错误返回 502，UI 日志给 `upstream_tls_failed`，不输出证书私密字段或请求凭据。

## 3. 请求重写

1. 从 match 构建独立 URL：scheme/host 使用规范后端；path/rawpath 使用 [02](02-路由引擎与地址拼接.md) 的结果；RawQuery/ForceQuery 保留。
2. 清空 RequestURI，设置出站 Host 为后端 authority，路径不能通过字符串拼接整条 URL。
3. Authorization、Content-Type、Cookie、Origin、Accept-Encoding 等端到端头透传；不读不缓存正文。Authorization 不写入任何结构化日志。
4. 删除逐跳头，先解析 Connection 列出的动态头名，再移除 Connection、Proxy-Connection、Keep-Alive、Proxy-Authenticate、Proxy-Authorization、TE、Trailer、Transfer-Encoding、Upgrade。Go Transport 决定出站 framing。
5. 不把 `X-Forwarded-*` / `Forwarded` 的客户端值当可信事实；一期删除并不生成这些头，避免把本机信息误传后端。
6. 保留 Origin 可能触发后端自身校验；应用只解决浏览器 CORS，不保证后端的 CSRF、鉴权与来源限制通过。不擅自删除 Origin 来绕过后端业务规则。

Accept-Encoding 不需要为了加响应头而删除。浏览器提供压缩接受能力时原样转发，后端的压缩 body 也原样写回。DisableCompression 防止 Go 在客户端未提供时自行变换响应，Content-Encoding/Length 保持一致。

WebSocket/Upgrade 一期不支持：匹配规则的 Upgrade 请求返回 501 `upgrade_unsupported`；未命中 A 的 CONNECT 仍是透明字节隧道，里面是什么协议应用不解析。

## 4. CORS 策略

CORS 以每条 route 固化的模式开关为准，同一请求不在响应中途读新配置。关闭时不处理预检、不改上游 CORS 头；应用自生错误也不额外开放 CORS。

只有同时满足 `method=OPTIONS`、存在合法 `Origin`、存在 `Access-Control-Request-Method` 的请求视为浏览器预检。普通业务 OPTIONS 仍发后端；这是对原文“所有 OPTIONS 都 204”的精化，避免吞掉业务方法。已匹配规则的预检直接返回 204 且不建立上游连接。

### 4.1 Origin

接受合法单一 `http://` / `https://` 序列化 origin（带可选端口、无路径/凭据），或浏览器的字面 `null`。不接受 CRLF、多个值或超长 Origin。`null` 表示文件/沙盒来源，CORS 开启时可回显；文档说明凭据场景的风险。

有 Origin：`Access-Control-Allow-Origin` 精确回显合法值，`Access-Control-Allow-Credentials: true`；无 Origin：`Access-Control-Allow-Origin: *`，移除 Allow-Credentials。无效 Origin 返回 400，不回显任意字符串。保留并合并 `Vary: Origin`，预检另加 `Access-Control-Request-Method, Access-Control-Request-Headers`，不覆盖上游已有 Vary（含 `*` 时保持）。

这是本地开发工具的宽松策略，规则本身才是可访问目标边界；任何网页可能调用已配置的本地服务，应在首启说明。控制接口与数据接口使用不同监听器和鉴权策略，不能复用宽松 CORS。

### 4.2 预检响应

- `Allow-Methods` 返回请求方法加固定常用集 GET、HEAD、POST、PUT、PATCH、DELETE、OPTIONS，去重；请求方法不是合法 token 则 400。
- `Allow-Headers` 回显经 token 校验的请求头名，并补 authorization、content-type。对带凭据请求不能指望 `*` 自动包含 Authorization。
- `Access-Control-Max-Age: 600`，规则调试变化可能受浏览器预检缓存影响，UI 帮助给刷新说明。
- 204 不携带正文，不设置不一致 Content-Length。
- 存在 `Access-Control-Request-Private-Network: true` 时，对已配置规则可以回 `Access-Control-Allow-Private-Network: true`，但该扩展不替代新版浏览器的本地网络访问授权。独立浏览器许可/安全上下文限制仍可能阻止请求。

### 4.3 正常响应与错误

注入前删除上游全部 Access-Control-Allow-*、Expose-Headers、Max-Age 等相关字段，再统一生成，避免多值 Allow-Origin 导致浏览器拒绝。上游其他端到端头尽量保留。

Expose-Headers 由实际响应头名生成，排除逐跳字段、Set-Cookie/Set-Cookie2 和 CORS 自身字段；凭据场景不使用 wildcard。对请求匹配后的 404、502、504、503 等应用错误也采用同一合法 Origin 规则，便于页面读取错误原因；未匹配 B 错误使用模式级设置。

应用不改 Set-Cookie 的 Domain、Path、SameSite 或 Secure，不承诺登录态自动从后端迁移到入口；浏览器第三方 cookie 策略仍生效。模式 B 把指回后端同一站点（含去掉或加上 `www`）的 `Location` 改写回本地入口，并把 301/308 降为 302、加上 `Cache-Control: no-store`，避免浏览器把这次跳转永久记在 `127.0.0.1` 上。指向其他站点的 `Location` 保持原样。响应不在内核自动跟随重定向。

## 5. 流式响应与请求上传

转发必须边读边写，不用 ReadAll，不把 SSE 事件解析为业务对象，不以收到完整响应作为 UI“成功”的条件。请求上传同样流式；Content-Length 未知时由 Go 正确处理 chunked，不为估算长度缓存 body。

ReverseProxy `FlushInterval=-1` 强制及时 flush，特别是 text/event-stream 和未知长度响应；实际 TCP/TLS 包合并仍由系统决定。若自行复制，使用有限大小 buffer（例如 32KiB），每次写入后 Flush，不能写成“io.Copy 自动每次 flush”。HEAD/204/304 不复制正文。

收到响应头时发 request.updated `phase=headers`，标注 status、streaming；SSE 连着时显示“200 · SSE（进行中）”；正常 EOF 发 phase=completed，浏览器取消发 cancelled，复制失败发 failed。统计只包含字节数和时间，不包含事件文本，不每个数据块广播日志。HTTP chunk 数不等于 SSE 事件数，Demo 的“收到 42 块”只可改成节流后的传输字节指标，不能暗示解析正文。

浏览器取消后关闭 upstream body；内核停止按 [04](04-双模式入口与连接生命周期.md) 排空，超时关闭所有请求。响应已经写出后出错，不能再回一个 502 或 JSON 拼入 SSE，只关闭流并记录结束原因。

## 6. 异常映射与资源边界

| 情况 | HTTP | code | 处理 |
|---|---|---|---|
| 后端 DNS/连接失败 | 502 | upstream_connect_failed | 小型 JSON，无底层敏感细节 |
| TLS 校验/握手失败 | 502 | upstream_tls_failed | 不降级明文或跳过证书 |
| 响应头超过 30s | 504 | upstream_header_timeout | 取消后端请求 |
| 并发达到上限 | 503 | capacity_exceeded | Retry-After: 1，拒绝排无限队 |
| 非法 path/header | 400 | invalid_request | 不拨号 |
| 客户端断开 | 不再写 | client_cancelled | 清理连接，不重复 error 刷屏 |
| 响应中途失败 | 保留已发状态 | upstream_stream_failed | 截断并发终态事件 |

限制请求头 64KiB、响应头 1MiB；不设请求体总长度硬限制，靠流式和并发上限控制内存。慢客户端写入需可取消；一期每次实际阻塞写超过 30s 可关闭该连接，等待 SSE 上游新数据的静默期间不计客户端写超时。若所选 ReverseProxy/ResponseController 无法可靠实现该区别，先采用无全局 WriteTimeout + 退出强制关闭，验收列为慢消费者专项，不能加整体 30s 超时破坏 SSE。

## 7. 验收

- HTTPS mock 后端校验收到的 SNI/Host 与自身名称一致，HTTP 与 IP HTTPS 按预期工作；共享 Transport 并发无 ServerName 数据竞争。
- 预检不触达后端；普通 OPTIONS 触达；credentials 时 Origin 回显且没有 wildcard 冲突。
- 上游自带冲突 CORS、Vary、gzip、重定向、多个 Set-Cookie，逐一断言处理结果。
- 含 Authorization 的 POST 和大上传逐块转发；日志、事件、错误体均无凭据与正文。
- SSE 首块可在上游结束前到达；静默超过响应头超时仍保持；客户端取消及时停止上游。
- 响应前错误能被浏览器通过 CORS 读取；响应后错误不注入 JSON。
- Chrome/Edge/Firefox 实测 loopback 和本地网络限制，区分“HTTP 已成功转发”与“页面获浏览器许可后可读”。
