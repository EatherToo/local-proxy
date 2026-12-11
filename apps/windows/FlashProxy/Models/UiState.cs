using FlashProxy.Models;

namespace FlashProxy.Models;

public enum ProxyMode
{
    A,
    B,
}

public enum PageId
{
    Rules,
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
        var i18n = Services.I18nCatalog.Shared;
        if (phase == RuntimePhase.Running && proxy == SystemProxyState.Off)
        {
            return i18n.T("phase.running_proxy_off");
        }
        return phase switch
        {
            RuntimePhase.Stopped => i18n.T("phase.stopped"),
            RuntimePhase.Starting => i18n.T("phase.starting"),
            RuntimePhase.Running => i18n.T("phase.running"),
            RuntimePhase.Stopping => i18n.T("phase.stopping"),
            RuntimePhase.Error => i18n.T("phase.error"),
            RuntimePhase.RecoveryRequired => i18n.T("phase.recovery_required"),
            _ => i18n.T("phase.unknown"),
        };
    }

    public static string TrustTitle(CaTrustState state)
    {
        var i18n = Services.I18nCatalog.Shared;
        return state switch
        {
            CaTrustState.NotCreated => i18n.T("cert.state.not_created"),
            CaTrustState.Untrusted => i18n.T("cert.state.untrusted"),
            CaTrustState.Trusted => i18n.T("cert.state.trusted"),
            CaTrustState.Error => i18n.T("cert.state.error"),
            _ => i18n.T("cert.state.unknown"),
        };
    }

    public static string Error(string code, string message = "")
    {
        var i18n = Services.I18nCatalog.Shared;
        var detail = (message ?? "").Trim();
        var key = "error." + code;
        var localized = i18n.T(key);
        if (localized == key) localized = "";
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
        return string.IsNullOrEmpty(localized)
            ? (string.IsNullOrEmpty(code) ? i18n.T("error.operation_failed") : code)
            : localized;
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
    public PageId Page { get; set; } = PageId.Rules;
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
