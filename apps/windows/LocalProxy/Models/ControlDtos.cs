using System.Text.Json;
using System.Text.Json.Serialization;
using System.Linq;

namespace LocalProxy.Models;

public sealed class ApiError
{
    [JsonPropertyName("code")] public string Code { get; set; } = "";
    [JsonPropertyName("message")] public string Message { get; set; } = "";
    [JsonPropertyName("details")] public JsonElement? Details { get; set; }
}

public sealed class HealthData
{
    [JsonPropertyName("protocol_version")] public int ProtocolVersion { get; set; }
    [JsonPropertyName("kernel_version")] public string KernelVersion { get; set; } = "";
    [JsonPropertyName("instance_id")] public string InstanceId { get; set; } = "";
    [JsonPropertyName("started_at")] public string StartedAt { get; set; } = "";
}

public sealed record RuleGroup
{
    [JsonPropertyName("id")] public string Id { get; set; } = "";
    [JsonPropertyName("name")] public string Name { get; set; } = "";
    [JsonPropertyName("enabled")] public bool Enabled { get; set; } = true;
    [JsonPropertyName("rules_text")] public string RulesText { get; set; } = "";

    public static string NewId() => Guid.NewGuid().ToString("N")[..16];
}

public sealed record ModeAConfig
{
    public const ushort DefaultProxyPort = 10088;

    [JsonPropertyName("enabled")] public bool Enabled { get; set; }
    [JsonPropertyName("inject_cors")] public bool InjectCors { get; set; }
    [JsonPropertyName("system_proxy_enabled")] public bool SystemProxyEnabled { get; set; }
    [JsonPropertyName("proxy_port")] public ushort ProxyPort { get; set; } = DefaultProxyPort;
}

public sealed record ModeBConfig
{
    [JsonPropertyName("enabled")] public bool Enabled { get; set; }
    [JsonPropertyName("inject_cors")] public bool InjectCors { get; set; }
    [JsonPropertyName("local_port")] public ushort LocalPort { get; set; } = 10087;
}

public sealed record PlatformConfig
{
    [JsonPropertyName("launch_at_login")] public bool LaunchAtLogin { get; set; }
}

public sealed record ConfigV2
{
    public const int SchemaVersion = 2;

    [JsonPropertyName("version")] public int Version { get; set; } = SchemaVersion;
    [JsonPropertyName("revision")] public ulong Revision { get; set; }
    [JsonPropertyName("rule_groups")] public List<RuleGroup> RuleGroups { get; set; } = new();
    [JsonPropertyName("mode_a")] public ModeAConfig ModeA { get; set; } = new();
    [JsonPropertyName("mode_b")] public ModeBConfig ModeB { get; set; } = new();
    [JsonPropertyName("platform")] public PlatformConfig Platform { get; set; } = new();

    public ConfigV2 Copy() => this with
    {
        RuleGroups = RuleGroups.Select(g => g with { }).ToList(),
        ModeA = ModeA with { },
        ModeB = ModeB with { },
        Platform = Platform with { },
    };

    public void SetSingleGroupRules(string text, string id = "default", string name = "Default") =>
        RuleGroups = new List<RuleGroup> { new() { Id = id, Name = name, Enabled = true, RulesText = text } };

    public static ConfigV2 FirstRun() => new()
    {
        Revision = 1,
        RuleGroups = new List<RuleGroup>
        {
            new()
            {
                Id = "default",
                Name = "Default",
                Enabled = true,
                RulesText = "# 后端  HTTPS入口\n# https://openai.com  https://custom-api.example.com\n\n" +
                    "# 后端  本地入口\n# https://openai.com  127.0.0.1:10087/openai\n# https://baidu.com  127.0.0.1:10087/baidu\n",
            },
        },
        ModeA = new ModeAConfig
        {
            Enabled = false,
            InjectCors = true,
            SystemProxyEnabled = true,
            ProxyPort = ModeAConfig.DefaultProxyPort,
        },
        ModeB = new ModeBConfig
        {
            Enabled = true,
            InjectCors = true,
            LocalPort = 10087,
        },
        Platform = new PlatformConfig { LaunchAtLogin = false },
    };
}

public sealed class ConfigEnvelope
{
    [JsonPropertyName("config")] public ConfigV2 Config { get; set; } = new();
    [JsonPropertyName("revision")] public ulong Revision { get; set; }
}

public sealed class DiagnosticDto
{
    [JsonPropertyName("mode")] public string? Mode { get; set; }
    [JsonPropertyName("group_id")] public string? GroupId { get; set; }
    [JsonPropertyName("line")] public int? Line { get; set; }
    [JsonPropertyName("column")] public int? Column { get; set; }
    [JsonPropertyName("end_column")] public int? EndColumn { get; set; }
    [JsonPropertyName("severity")] public string Severity { get; set; } = "";
    [JsonPropertyName("code")] public string Code { get; set; } = "";
    [JsonPropertyName("message")] public string Message { get; set; } = "";
    [JsonPropertyName("related_line")] public int? RelatedLine { get; set; }
}

public sealed class RulePreviewDto
{
    [JsonPropertyName("rule_id")] public string RuleId { get; set; } = "";
    [JsonPropertyName("mode")] public string Mode { get; set; } = "";
    [JsonPropertyName("source_line")] public int SourceLine { get; set; }
    [JsonPropertyName("entry_url")] public string EntryUrl { get; set; } = "";
    [JsonPropertyName("backend_url")] public string BackendUrl { get; set; } = "";
    [JsonPropertyName("prefix")] public string Prefix { get; set; } = "";
    [JsonPropertyName("effective")] public bool Effective { get; set; }
}

public sealed class ValidateResult
{
    [JsonPropertyName("draft_id")] public string DraftId { get; set; } = "";
    [JsonPropertyName("content_hash")] public string ContentHash { get; set; } = "";
    [JsonPropertyName("valid")] public bool Valid { get; set; }
    [JsonPropertyName("current_revision")] public ulong CurrentRevision { get; set; }
    [JsonPropertyName("stale_base")] public bool StaleBase { get; set; }
    [JsonPropertyName("diagnostics")] public List<DiagnosticDto> Diagnostics { get; set; } = new();
    [JsonPropertyName("preview")] public List<RulePreviewDto> Preview { get; set; } = new();
}

public sealed class ModeRuntime
{
    [JsonPropertyName("phase")] public string Phase { get; set; } = "stopped";
    [JsonPropertyName("enabled")] public bool Enabled { get; set; }
    [JsonPropertyName("listen_address")] public string? ListenAddress { get; set; }
    [JsonPropertyName("system_proxy_state")] public string? SystemProxyState { get; set; }
    [JsonPropertyName("draining_addresses")] public List<string>? DrainingAddresses { get; set; }
    [JsonPropertyName("last_error")] public ApiError? LastError { get; set; }
}

public sealed class ModePair
{
    [JsonPropertyName("a")] public ModeRuntime A { get; set; } = new();
    [JsonPropertyName("b")] public ModeRuntime B { get; set; } = new();
}

public sealed class CertificateStatus
{
    [JsonPropertyName("state")] public string State { get; set; } = "not_created";
    [JsonPropertyName("fingerprint_sha256")] public string? FingerprintSha256 { get; set; }
    [JsonPropertyName("subject")] public string? Subject { get; set; }
    [JsonPropertyName("not_after")] public string? NotAfter { get; set; }
    [JsonPropertyName("store_scope")] public string? StoreScope { get; set; }
    [JsonPropertyName("reason_code")] public string? ReasonCode { get; set; }
}

public sealed class Counters
{
    [JsonPropertyName("active_connections")] public int ActiveConnections { get; set; }
    [JsonPropertyName("active_requests")] public int ActiveRequests { get; set; }
    [JsonPropertyName("total_requests")] public int TotalRequests { get; set; }
    [JsonPropertyName("total_direct_tunnels")] public int TotalDirectTunnels { get; set; }
}

public sealed class StateSnapshot
{
    [JsonPropertyName("instance_id")] public string InstanceId { get; set; } = "";
    [JsonPropertyName("config_revision")] public ulong ConfigRevision { get; set; }
    [JsonPropertyName("cursor")] public string Cursor { get; set; } = "";
    [JsonPropertyName("kernel")] public KernelState Kernel { get; set; } = new();
    [JsonPropertyName("modes")] public ModePair Modes { get; set; } = new();
    [JsonPropertyName("certificate")] public CertificateStatus Certificate { get; set; } = new();
    [JsonPropertyName("counters")] public Counters Counters { get; set; } = new();
    [JsonPropertyName("recovery")] public RecoveryState Recovery { get; set; } = new();
}

public sealed class KernelState
{
    [JsonPropertyName("phase")] public string Phase { get; set; } = "";
    [JsonPropertyName("version")] public string Version { get; set; } = "";
}

public sealed class RecoveryState
{
    [JsonPropertyName("phase")] public string Phase { get; set; } = "";
    [JsonPropertyName("pending_transaction")] public bool PendingTransaction { get; set; }
}

public sealed class RequestMeta
{
    [JsonPropertyName("request_id")] public string RequestId { get; set; } = "";
    [JsonPropertyName("time")] public string Time { get; set; } = "";
    [JsonPropertyName("mode")] public string Mode { get; set; } = "";
    [JsonPropertyName("method")] public string Method { get; set; } = "";
    [JsonPropertyName("entry_host")] public string EntryHost { get; set; } = "";
    [JsonPropertyName("path_display")] public string PathDisplay { get; set; } = "";
    [JsonPropertyName("backend_host")] public string? BackendHost { get; set; }
    [JsonPropertyName("status")] public int? Status { get; set; }
    [JsonPropertyName("phase")] public string Phase { get; set; } = "";
    [JsonPropertyName("streaming")] public bool Streaming { get; set; }
    [JsonPropertyName("duration_ms")] public long? DurationMs { get; set; }
    [JsonPropertyName("bytes_in")] public long? BytesIn { get; set; }
    [JsonPropertyName("bytes_out")] public long? BytesOut { get; set; }
    [JsonPropertyName("config_revision")] public ulong? ConfigRevision { get; set; }
}

public sealed class LogRecord
{
    [JsonPropertyName("id")] public string Id { get; set; } = "";
    [JsonPropertyName("generation")] public ulong Generation { get; set; }
    [JsonPropertyName("time")] public string Time { get; set; } = "";
    [JsonPropertyName("level")] public string Level { get; set; } = "info";
    [JsonPropertyName("mode")] public string? Mode { get; set; }
    [JsonPropertyName("code")] public string? Code { get; set; }
    [JsonPropertyName("message")] public string Message { get; set; } = "";
}

public sealed class EventEnvelope
{
    [JsonPropertyName("id")] public string Id { get; set; } = "";
    [JsonPropertyName("instance_id")] public string InstanceId { get; set; } = "";
    [JsonPropertyName("type")] public string Type { get; set; } = "";
    [JsonPropertyName("time")] public string Time { get; set; } = "";
    [JsonPropertyName("config_revision")] public ulong ConfigRevision { get; set; }
    [JsonPropertyName("data")] public JsonElement Data { get; set; }

    [JsonIgnore]
    public KnownEventType KnownType => KnownEventTypeExtensions.Parse(Type);
}

public enum KnownEventType
{
    StateChanged,
    ConfigApplied,
    ConfigRejected,
    CertificateChanged,
    OperationChanged,
    RequestUpdated,
    LogAppended,
    LogsCleared,
    ResyncRequired,
    Unknown,
}

public static class KnownEventTypeExtensions
{
    public static KnownEventType Parse(string wire) => wire switch
    {
        "state.changed" => KnownEventType.StateChanged,
        "config.applied" => KnownEventType.ConfigApplied,
        "config.rejected" => KnownEventType.ConfigRejected,
        "certificate.changed" => KnownEventType.CertificateChanged,
        "operation.changed" => KnownEventType.OperationChanged,
        "request.updated" => KnownEventType.RequestUpdated,
        "log.appended" => KnownEventType.LogAppended,
        "logs.cleared" => KnownEventType.LogsCleared,
        "resync_required" => KnownEventType.ResyncRequired,
        _ => KnownEventType.Unknown,
    };
}

public sealed class ComposeResponse
{
    [JsonPropertyName("entry_url")] public string EntryUrl { get; set; } = "";
    [JsonPropertyName("backend_url")] public string BackendUrl { get; set; } = "";
    [JsonPropertyName("rule_id")] public string RuleId { get; set; } = "";
    [JsonPropertyName("config_revision")] public ulong ConfigRevision { get; set; }
    [JsonPropertyName("available")] public bool Available { get; set; }
    [JsonPropertyName("requirements")] public List<string> Requirements { get; set; } = new();
}

public sealed class OperationData
{
    [JsonPropertyName("operation_id")] public string OperationId { get; set; } = "";
    [JsonPropertyName("phase")] public string Phase { get; set; } = "";
    [JsonPropertyName("kind")] public string? Kind { get; set; }
    [JsonPropertyName("error")] public ApiError? Error { get; set; }
}

public sealed class CertExportResult
{
    [JsonPropertyName("filename")] public string Filename { get; set; } = "FlashProxy-root.crt";
    [JsonPropertyName("format")] public string Format { get; set; } = "pem";
    [JsonPropertyName("certificate_pem")] public string CertificatePem { get; set; } = "";
    [JsonPropertyName("fingerprint_sha256")] public string FingerprintSha256 { get; set; } = "";
}

public static class ControlJson
{
    public static readonly JsonSerializerOptions Options = new()
    {
        PropertyNameCaseInsensitive = false,
        DefaultIgnoreCondition = JsonIgnoreCondition.Never,
    };
}
