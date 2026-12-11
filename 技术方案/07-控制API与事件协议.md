# 07 控制 API 与事件协议

> 本文是 native UI、Go 内核与 CLI 的统一实现契约，尚未实现。配置语义见 [01](01-配置存储与规则解析.md)，界面见 [08](08-原生UI交互与状态模型.md)。实现阶段据此生成 OpenAPI 与事件 JSON Schema，并纳入契约测试。

## 1. 传输与鉴权

控制面监听 `tcp4 127.0.0.1:0`，与 A/B 数据面分离。每次启动生成 256bit CSPRNG session token，base64url 编码；原生客户端请求带 `Authorization: Bearer <token>`。包括 health 在内所有端点认证，不用 cookie/query token。仅明文 loopback HTTP，不对外网开放。

Host 必须为精确 `127.0.0.1:<实际控制端口>`，客户端也固定使用这个地址。拒绝所有携带 Origin 的请求（包括 null），拒绝浏览器跨站 Fetch Metadata；不返回控制面 CORS 头。无 Origin 的本机恶意客户端仍可能伪造请求，文件 ACL/token 是主要边界，不能把 Origin 校验写成完整身份认证。

发现文件包含 `protocol_version,instance_id,pid,process_start_time,port,token`，目录/文件仅当前用户可读；先绑定端口再原子发布。UI 校验 PID 启动时间、文件所有者和 health 的 instance_id；不把 token 放 argv、环境长期全局变量、URL 或日志。启动握手详细见 [11](11-进程平台集成与打包发布.md)。

## 2. 公共响应、限制与源码

```json
{"data": {}, "request_id": "01J..."}
```

```json
{"error":{"code":"config_invalid","message":"配置包含错误","details":{"diagnostics":[]}},"request_id":"01J..."}
```

request_id 服务端生成，可由客户端 X-Request-ID 提供合法有限长度 ID；不得包含敏感信息。时间统一 RFC3339 UTC，UI 按系统时区格式化；日志排序依据事件 id，不依赖本地时钟单调性。uint64 JSON 数字在 Swift/C# 中按 UInt64/ulong 读取。

| 计划文件 | 职责 |
|---|---|
| internal/control/server.go | 路由注册、body/header 限制、shutdown |
| internal/control/auth.go | Bearer 恒时比较、Host/Origin/metadata 校验 |
| internal/control/dto.go | 显式公开字段，不直接编码内部对象 |
| internal/control/config.go | get/validate/apply 与 revision |
| internal/control/modes.go | start/stop 转成配置事务 |
| internal/control/certs.go | 公共证书和授权 operation |
| internal/control/operations.go | 幂等写操作、结果查询、超时恢复 |
| internal/control/events.go | SSE、游标和回放 |
| internal/control/logs.go | 请求元数据、日志清理与读取 |
| internal/logx/{event,ring,redact,rotate}.go | 内部事件、限量缓存、脱敏、轮转 |

请求 JSON body 上限 2MiB，Content-Type application/json；未知顶层字段拒绝。查询 limit 默认 50，最大 200（logs 默认 200，最大 1,000）。读接口超时 5s，validate 10s，写操作用 operation 模型；SSE 无总时长限制。控制写并发有限且串行协调，不在 HTTP handler 锁内等待用户授权。

## 3. 状态快照

GET `/v1/health`：data `{protocol_version:1,kernel_version,instance_id,started_at}`。GET `/v1/state` 返回权威状态与一个原子事件边界：

```json
{
  "data": {
    "instance_id": "boot-uuid", "config_revision": 12, "cursor": "boot-uuid:781",
    "kernel": {"phase":"running","version":"1.0.0"},
    "modes": {
      "a": {"phase":"running","enabled":true,"listen_address":"127.0.0.1:53124",
            "system_proxy_state":"on","last_error":null},
      "b": {"phase":"running","enabled":true,"listen_address":"127.0.0.1:7890",
            "draining_addresses":[],"last_error":null}
    },
    "certificate": {"state":"trusted","fingerprint_sha256":"...","not_after":"2036-12-10T00:00:00Z"},
    "counters": {"active_connections":3,"active_requests":2,"total_requests":128,"total_direct_tunnels":5},
    "recovery": {"phase":"ready","pending_transaction":false}
  }, "request_id":"..."
}
```

phase 枚举与 [00](00-总览与设计决策.md) 一致；错误 `{code,message}`，不含私钥或完整路径。stopped 时 listen_address=null；starting 不填猜测端口。A 独有 system_proxy_state；B 不伪造此字段。counters 语义见 [04](04-双模式入口与连接生命周期.md)。

snapshot 与 cursor 在同一状态/事件锁的短临界区取得：先应用状态并分配事件序号，然后释放；GET 返回的状态包括且仅包括 cursor 之前的状态更新。网络写不能持该锁。UI 取 state 后订阅 after=cursor，防止请求与订阅之间漏事件。

## 4. 配置接口

GET `/v1/config`：data `{config:<v2完整配置>,revision:12}`。revision 在 config 内与外层一致，重复字段用于通用条件写；实现契约测试断言一致。v2 根字段为 `version,revision,rule_groups,mode_a,mode_b,platform`（见 [01](01-配置存储与规则解析.md)）：规则原文在 `rule_groups[]`，`mode_*` 不再持久化 `rules_text`；入口语法归类 A/B，生效条件为 `group.enabled ∧ mode.enabled`。

POST `/v1/config/validate`：body `{base_revision:12,draft_id:"ui-session:42",candidate:<v2完整候选>}`。无副作用，不 bind、不生成 CA、不改变登录项。过期 base_revision 仍可语法校验，但返回 current_revision 和 stale_base=true，禁止假定可直接 apply。对**所有组**做语法/归类诊断；preview 行可带 `effective`（双开关皆开才 true）。

响应 data：

```json
{
  "draft_id":"ui-session:42", "content_hash":"sha256...",
  "valid":true, "current_revision":12, "stale_base":false,
  "diagnostics":[{"mode":"b","group_id":"default","line":3,"column":1,"end_column":20,
    "severity":"warning","code":"duplicate_overridden","message":"入口被后续行覆盖","related_line":5}],
  "preview":[{"rule_id":"<64hex>","mode":"b","source_line":5,
    "entry_url":"http://127.0.0.1:7890/openai","backend_url":"https://openai.com",
    "prefix":"/openai","effective":true}],
  "overridden":[{"mode":"b","source_line":3,"winner_line":5}]
}
```

诊断 line/column/end_column 为 1-based Unicode code point，末列 exclusive，mode 为 a/b；配置级错误 mode=null、line=null。客户端转换 UTF-16 后定位；不能以 byte offset 直接选中文本。只接受与最新 draft_id/content_hash 匹配的响应，较慢旧响应必须丢弃。preview 的 ID 可展示但草稿尚未 apply 时不能调用 compose，避免使用旧规则。

PUT `/v1/config`：body `{base_revision:12,candidate:<config>}`，带 Idempotency-Key。候选 revision 必须等于 base_revision，服务端提交后变 13；validation errors 返回 422 并携带 diagnostics。冲突返回 409 details `{current_revision:13}`，客户端拉最新配置并显式解决同字段冲突，不静默覆盖。

成功 200 data `{config:<已提交配置>,revision:13,operation_id:"op-uuid",warnings:[],state:<最新状态>}`；不因 warnings 阻止提交。运行期 prepare 失败可能是 409 port_in_use 或 503 platform_unavailable，错误包含当前 revision，不能假设文件已经更新。

## 5. 启停与退出

POST `/v1/modes/a/start`、`/stop` 和 B 同形；body `{base_revision:12}`。启动等价于配置事务 enabled=true，停止等价于 enabled=false；幂等且与全量保存串行。返回格式同配置写入，UI 要更新 revision。

若 A 开启前需要安装根证书，start 返回 409 ca_not_trusted 和可执行建议，不由 HTTP handler 默默提权。UI 在用户明确的启动意图中引导安装，操作完成重新读取 config/revision 再启动。A 系统代理复选框与托盘「启停系统代理」均通过完整配置提交 `system_proxy_enabled`；不能新增一份 UI 私有开关。A 监听端口字段为 `mode_a.proxy_port`（默认 10088），与 `mode_b.local_port` 冲突时返回 `config_invalid`/`ports_conflict`；占用返回 `port_in_use`。

POST `/v1/app/quit` body `{}`，同样接受 Idempotency-Key；先恢复代理，恢复成功才进入进程退出。一般返回 202 operation_id，控制面保留到终态事件发送或短暂宽限结束。客户端连接断开不是退出成功的充分证据，应结合进程与发现文件；恢复失败时 operation failed，内核继续运行并报告 recovery_required。

## 6. 长操作与幂等

所有有副作用 POST/PUT/DELETE 要求 `Idempotency-Key: <客户端UUID>`，key 作用域为当前 instance_id。服务端在执行前生成 operation_id，保存 key+方法+路径+body hash；相同 key 同内容重试返回原结果/202，不重复系统授权。相同 key 不同内容返回 409 idempotency_conflict。

超过 5s 尚未完成的写操作返回 202 data `{operation_id,phase:"running"}`。GET `/v1/operations/{id}`：data `{operation_id,kind,phase,created_at,updated_at,result,error}`；phase 为 queued/running/succeeded/failed/cancelled。完成结果包含新 revision 等对应端点 data，失败携带标准 error。

UI 请求超时但未获得 operation_id：用同 key 和同 body 重试，从而获得原操作；不能换新 key 连续点开关。结果保留至少 30 分钟或最近 1,024 个，运行中操作不淘汰。内核重启后 key 作用域结束，UI 必须重新读 state/config，不跨实例盲目重放旧写；持久配置/恢复日志负责系统事实恢复，内存 operation 不作为事务真值。

GET health/config/state/operations 和 validate/compose 为无副作用，可不带 Idempotency-Key；export 生成 CA 可能有副作用，因此仍要求 key。

## 7. 证书与地址

GET `/v1/cert/status`：data `{state,fingerprint_sha256,subject,not_after,store_scope,reason_code}`；未生成字段为 null。

POST `/v1/cert/export` body `{format:"pem"}`，data `{filename:"FlashProxy-root.crt",format:"pem",certificate_pem:"-----BEGIN CERTIFICATE-----...",fingerprint_sha256}`。客户端保存面板负责写文件；API 不接受任意服务端路径，不暴露私钥。

POST `/v1/cert/install`、`/uninstall` body `{expected_fingerprint:"..."}`，返回 202 operation_id；实际授权走平台 native/helper，完成后事件通知并重新读 status。not_created 时 UI 的“生成并安装”先调用 export 生成公共根、取得指纹（无需另存文件），展示指纹后按同一明确安装意图调用 install；不向 install 传空指纹。卸载需要先安全停止 A，按同一协调器串行化；A 正在运行则 operation result 中包含新 config_revision，UI 必须刷新配置。

POST `/v1/urls/compose` 参数和结果见 [02](02-路由引擎与地址拼接.md)，只支持已应用 ID + revision；不触发后端请求。路径/query 不写日志。

## 8. SSE 事件

GET `/v1/events?after=boot-uuid:781`；headers 包含 Bearer 与 Accept:text/event-stream。无 after 则从当前边界开始，不自动发全量历史。客户端重连优先用 query after；如用 Last-Event-ID，两者必须一致。所有游标按 instance_id 加单调 sequence，不按 timestamp 排序。

```text
id: boot-uuid:782
event: state.changed
data: {"id":"boot-uuid:782","instance_id":"boot-uuid","type":"state.changed","time":"2026-12-10T05:00:00Z","config_revision":13,"data":{"state":{...}}}

```

SSE UTF-8，客户端按空行帧边界解析并支持任意网络 chunk 分割、多行 data；不能一块 bytes 当一个事件。服务器每 15s 发注释心跳，不分配业务序号。state.changed 的 data.state 是完整状态快照（含 cursor），先实现全量而非容易漏字段的 delta；config.applied data `{revision}`，客户端需要时 GET config。

| type | data | 客户端处理 |
|---|---|---|
| state.changed | state | 覆盖实际状态，保留本地草稿 |
| config.applied | revision | 刷新生效预览；有草稿时提示外部变更 |
| config.rejected | source、code、diagnostics | 旧状态继续服务，显示校验问题 |
| certificate.changed | status | 更新证书真实状态 |
| operation.changed | operation_id、phase、result/error | 结束 spinner，必要时 GET operation |
| request.updated | request | 按 request_id upsert 最近请求 |
| log.appended | record | 按序追加有界列表 |
| logs.cleared | generation | 清空产品日志视图 |
| resync_required | reason | 关闭当前流并重新获取全量快照 |

环形缓冲最多 4,096 条/8MiB（先到为准）；单订阅队列最多 256 条。游标过期、instance 不符：先发送不带可续传 id 的 resync_required 再关闭；客户端 GET state/requests/logs 后用新 cursor 订阅。慢客户端溢出也走 resync_required；不得阻塞数据转发线程。重连退避 0.5/1/2/4/8s，上限 10s，带随机抖动；401 时重新发现实例，不无限重用旧 token。

## 9. 最近请求与日志

GET `/v1/requests?limit=50` data `{items,next_cursor:null,generation,cursor}`；一期只提供最近 N 条，无无限分页。items 和 cursor 必须在请求索引/事件发布的同一短临界区取一致快照。UI 初始化/重同步先取 state 的 cursor，再建立订阅并暂存列表事件，读取列表后仅回放 id 大于该列表 cursor 的对应事件，避免旧列表覆盖新更新；UI 处理日志列表同理。请求缓存最多 200 条，正在运行的请求另有受并发限制的索引，终态后进入环形队列。每条字段：`request_id,time,mode,method,entry_host,path_display,backend_host,status,phase,streaming,duration_ms,bytes_in,bytes_out,config_revision`；phase=started/headers/completed/cancelled/failed；status 在无头时 null。预检 backend_host=null。

path_display 不含 query，长度最多 200，针对 token/key 等明显敏感 path 段做遮盖；URL path 本身仍可能含隐私，状态页面仅本地内存默认不落盘。无正文、头、完整 URL、cookie、Authorization。SSE started/headers/terminal 事件各发一次，流量计数最多每秒汇总，不逐块广播。

GET `/v1/logs?limit=200` data `{items,generation,cursor}`；快照边界与 requests 相同；record `{id,generation,time,level,mode,code,message,fields}`，level=debug/info/warn/error。UI 日志默认 info，连接/路由元数据只在内存，轮转磁盘日志只保留生命周期、平台故障、配置行号/错误码，不记原文。磁盘默认每文件 5MiB、3 份、最长 7 天，以先到为准。

DELETE `/v1/logs` body `{}`，清空内存产品日志、轮转产品日志文件并增加 generation，返回 `{generation}`，广播 logs.cleared。恢复事务 journal、系统日志和请求缓存不属于产品日志，不得清空。正在写日志与清空在 logx 同一锁内切换代际，避免清完旧日志又从排队事件中出现；UI 丢弃旧 generation 的记录。

## 10. 错误与兼容

| HTTP | code | UI 动作 |
|---|---|---|
| 401 | unauthorized | 重新发现，避免显示 token |
| 403 | origin_forbidden/host_forbidden | 客户端配置错误，不自动绕过 |
| 409 | revision_conflict/idempotency_conflict | 刷新与冲突处理 |
| 409 | port_in_use/ca_not_trusted/certificate_changed | 定位端口或证书动作 |
| 422 | config_invalid | 展示逐行 diagnostics |
| 503 | proxy_backup_failed/proxy_apply_failed/platform_unavailable | 保留实际状态并提示重试 |
| 503 | proxy_restore_failed/recovery_required | 显著恢复提示，不能显示已安全退出 |
| 404 | operation_not_found/rule_not_found | 重取状态或预览 |
| 413/429 | payload_too_large/rate_limited | 限制输入或退避 |

API v1 中新增可选响应字段兼容，native 客户端忽略未知响应字段；未知枚举值映射为“未知/需刷新”，不能当 running。破坏性变更使用 /v2；UI/kernel 主协议不兼容时只显示升级/修复，不尝试写操作。不要将 API 的 503 与数据面的 502/504 错误混淆。

## 11. 契约验收

覆盖 Bearer/Host/Origin 全排列、revision 竞争、Idempotency-Key 超时重试、重启后旧 key、SSE 分片/心跳/过期游标/慢消费者、日志代际清理和秘密字段扫描。通过真实 URLSession 和 .NET HttpClient 驱动同一 mock 服务验证两端模型，随后对真实 Go 内核重复关键用例。
