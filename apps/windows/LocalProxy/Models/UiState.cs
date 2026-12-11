using LocalProxy.Models;

namespace LocalProxy.Models;

public enum ProxyMode
{
    A,
    B,
}

public enum PageId
{
    ModeA,
    ModeB,
    Runtime,
    Logs,
}

public enum ConnectionPhase
{
    Discovering,
    Connecting,
    Ready,
    Reconnecting,
    Incompatible,
    Unavailable,
}

public enum RuntimePhase
{
    Stopped,
    Starting,
    Running,
    Stopping,
    Error,
    RecoveryRequired,
    Unknown,
}

public enum SystemProxyState
{
    Off,
    Applying,
    On,
    Restoring,
    Error,
    Unknown,
}

public enum CaTrustState
{
    NotCreated,
    Untrusted,
    Trusted,
    Unknown,
    Error,
}

public static class PhaseText
{
    public static RuntimePhase ParsePhase(string? wire) => wire switch
    {
        "stopped" => RuntimePhase.Stopped,
        "starting" => RuntimePhase.Starting,
        "running" => RuntimePhase.Running,
        "stopping" => RuntimePhase.Stopping,
        "error" => RuntimePhase.Error,
        "recovery_required" => RuntimePhase.RecoveryRequired,
        _ => RuntimePhase.Unknown,
    };

    public static CaTrustState ParseTrust(string? wire) => wire switch
    {
        "not_created" => CaTrustState.NotCreated,
        "untrusted" => CaTrustState.Untrusted,
        "trusted" => CaTrustState.Trusted,
        "error" => CaTrustState.Error,
        _ => CaTrustState.Unknown,
    };

    public static bool IsTrusted(CaTrustState state) => state == CaTrustState.Trusted;

    public static string Title(RuntimePhase phase, SystemProxyState? proxy = null)
    {
        if (phase == RuntimePhase.Running && proxy == SystemProxyState.Off)
        {
            return "监听中 · 系统代理未开启";
        }
        return phase switch
        {
            RuntimePhase.Stopped => "已停止",
            RuntimePhase.Starting => "正在启动",
            RuntimePhase.Running => "运行中",
            RuntimePhase.Stopping => "正在停止",
            RuntimePhase.Error => "错误",
            RuntimePhase.RecoveryRequired => "需要恢复系统代理",
            _ => "状态待确认",
        };
    }

    public static string TrustTitle(CaTrustState state) => state switch
    {
        CaTrustState.NotCreated => "尚未生成",
        CaTrustState.Untrusted => "未信任",
        CaTrustState.Trusted => "已信任",
        CaTrustState.Error => "检测失败",
        _ => "无法确认",
    };

    public static string Error(string code, string message = "")
    {
        var detail = (message ?? "").Trim();
        var localized = code switch
        {
            "port_in_use" => "端口已被占用",
            "ca_not_trusted" => "根证书尚未受信任，请先安装并信任根证书",
            "ca_error" => "根证书准备失败",
            "listen_failed" => "无法监听本机端口",
            "start_failed" => "服务启动失败",
            "system_proxy_failed" => "系统代理设置失败",
            "proxy_restore_failed" => "系统代理还原失败",
            "platform_unavailable" => "平台能力不可用",
            "recovery_required" => "系统代理需要恢复",
            "busy" => "正在切换状态，请稍候",
            "revision_conflict" => "配置已在别处更新，请处理冲突",
            _ => "",
        };
        if (!string.IsNullOrEmpty(detail) && detail != code)
        {
            var stripped = detail.StartsWith(code + ":", StringComparison.Ordinal)
                ? detail[(code.Length + 1)..].Trim()
                : detail;
            if (!string.IsNullOrEmpty(stripped))
            {
                if (string.IsNullOrEmpty(localized) || stripped == localized || stripped.Length >= localized.Length)
                    return stripped;
                return $"{localized}（{stripped}）";
            }
        }
        return string.IsNullOrEmpty(localized) ? (string.IsNullOrEmpty(code) ? "操作失败" : code) : localized;
    }

    public static string? ModeFault(string? code, string? message)
    {
        var c = (code ?? "").Trim();
        var m = (message ?? "").Trim();
        if (c.Length == 0 && m.Length == 0) return null;
        return Error(string.IsNullOrEmpty(c) ? "start_failed" : c, m);
    }
}

public sealed class DraftState
{
    public ulong BaseRevision { get; set; }
    public ConfigV2 Candidate { get; set; } = new();
    public ulong Generation { get; set; }
    public bool Dirty { get; set; }
    public string? ContentHash { get; set; }
    public string? DraftId { get; set; }
    public List<DiagnosticDto> Diagnostics { get; set; } = new();
    public List<RulePreviewDto> Preview { get; set; } = new();
    public bool? Valid { get; set; }
    public int PortAffectedLines { get; set; }
}

public sealed class UiState
{
    public PageId Page { get; set; } = PageId.ModeA;
    public ConnectionPhase Connection { get; set; } = ConnectionPhase.Discovering;
    public bool Stale { get; set; }
    public ulong Revision { get; set; }
    public RuntimePhase PhaseA { get; set; } = RuntimePhase.Unknown;
    public RuntimePhase PhaseB { get; set; } = RuntimePhase.Unknown;
    public bool EnabledA { get; set; }
    public bool EnabledB { get; set; }
    public SystemProxyState SystemProxyA { get; set; } = SystemProxyState.Unknown;
    public string? ListenA { get; set; }
    public string? ListenB { get; set; }
    public CaTrustState Certificate { get; set; } = CaTrustState.NotCreated;
    public string? CertificateFingerprint { get; set; }
    public int ActiveConnections { get; set; }
    public int TotalRequests { get; set; }
    public string Notice { get; set; } = "";
    public string KernelVersion { get; set; } = "";
}
