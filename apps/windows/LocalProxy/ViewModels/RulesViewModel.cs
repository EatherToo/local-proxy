using System.Globalization;
using LocalProxy.Models;
using LocalProxy.Services;

namespace LocalProxy.ViewModels;

public sealed class RulesViewModel : Observable
{
    private ConfigV2? _baseline;
    private RuleConfigService? _service;
    private CommandQueue? _queue;
    private Command? _unconfirmed;
    private string? _notice;
    private (ushort Port, string Rules)? _portUndo;
    private ushort? _proxyPortUndo;
    private ushort? _occupiedPort;
    private ushort? _occupiedProxyPort;
    public DraftState Draft { get; } = new();
    public ConfigV2? ConflictRemote { get; private set; }
    public bool IsReady => _baseline != null;
    public ushort? AppliedProxyPort => _baseline?.ModeA.ProxyPort;
    public ConfigV2? AppliedConfig => _baseline?.Copy();
    public bool IsApplying { get; private set; }
    public string PortText { get; private set; } = "";
    public string ProxyPortText { get; private set; } = "";
    public bool CanUndoPort => _portUndo != null && PortText == FormatPort(Draft.Candidate.ModeB.LocalPort);
    public bool CanUndoProxyPort => _proxyPortUndo != null && ProxyPortText == FormatPort(Draft.Candidate.ModeA.ProxyPort);
    public bool CanRestore => Draft.Dirty && !IsApplying && _unconfirmed == null && ConflictRemote == null;
    public bool CanApply => IsReady && !IsApplying && ((_unconfirmed != null || ConflictRemote != null) ||
        (Draft.Dirty && ParsePort(out var local) && ParseProxyPort(out var proxy) && local != proxy));
    public string? PortIssue => !IsReady ? null : !ParsePort(out var port) ? "本地端口必须是 1024–65535 的整数。" :
        ParseProxyPort(out var proxy) && port == proxy ? "A/B 端口不能相同。" :
        _occupiedPort == port ? $"端口 {port} 已被占用（port_in_use）。草稿已保留，可修改端口或释放后重试。" : null;
    public string? ProxyPortIssue => !IsReady ? null : !ParseProxyPort(out var port) ? "代理端口必须是 1024–65535 的整数。" :
        ParsePort(out var local) && port == local ? "A/B 端口不能相同。" :
        _occupiedProxyPort == port ? $"端口 {port} 已被占用（port_in_use）。草稿已保留，可修改端口或释放后重试。" : null;
    public string Status => !IsReady ? "等待读取已保存配置" : IsApplying ? "正在应用…" :
        _unconfirmed != null ? "结果待确认，点击应用重试原请求" : ConflictRemote != null ? "配置冲突，点击应用处理" :
        ProxyPortIssue ?? PortIssue ?? _notice ?? (Draft.Dirty ? "有未应用的修改" : "已应用");

    public void Initialize(ConfigV2 saved, RuleConfigService service)
    {
        if (IsReady) return; // A runtime refresh is not a request to reload the editors.
        _service = service;
        _queue = new CommandQueue(service);
        SetBaseline(saved, saved.Copy());
        Raise(nameof(Draft));
    }

    public void EditText(ProxyMode mode, string text, bool composing)
    {
        if (!IsReady) return;
        var cfg = Draft.Candidate;
        if ((mode == ProxyMode.A ? cfg.ModeA.RulesText : cfg.ModeB.RulesText) == text) return;
        if (mode == ProxyMode.A) cfg.ModeA.RulesText = text;
        else
        {
            cfg.ModeB.RulesText = text;
            _portUndo = null; // Undo must not discard a later manual edit of these rules.
            Draft.PortAffectedLines = 0;
        }
        Edited();
    }

    public void EditPort(string text)
    {
        if (!IsReady || PortText == text) return;
        PortText = text;
        _occupiedPort = null;
        Edited();
    }

    public void EditProxyPort(string text)
    {
        if (!IsReady || ProxyPortText == text) return;
        ProxyPortText = text;
        _occupiedProxyPort = null;
        Edited();
    }

    private bool ParsePort(out ushort port) =>
        ushort.TryParse(PortText, NumberStyles.None, CultureInfo.InvariantCulture, out port) &&
        port >= 1024 && PortText.All(char.IsAsciiDigit);

    private bool ParseProxyPort(out ushort port) =>
        ushort.TryParse(ProxyPortText, NumberStyles.None, CultureInfo.InvariantCulture, out port) &&
        port >= 1024 && ProxyPortText.All(char.IsAsciiDigit);

    private static string FormatPort(ushort port) => port.ToString(CultureInfo.InvariantCulture);

    // Completing a field edit (including Apply while focused) changes only the local candidate.
    public void FinishPortEdit()
    {
        if (!IsReady || !ParsePort(out var port)) return;
        var b = Draft.Candidate.ModeB;
        if (b.LocalPort == port && PortText == FormatPort(port)) return;
        PortText = FormatPort(port);
        if (b.LocalPort != port)
        {
            _portUndo = (b.LocalPort, b.RulesText);
            (b.RulesText, Draft.PortAffectedLines) = DiagnosticRange.ReplaceLoopbackPort(b.RulesText, b.LocalPort, port);
            b.LocalPort = port;
        }
        Edited();
    }

    /// <summary>Mode A proxy port is a bind preference only — never rewrite rules text.</summary>
    public void FinishProxyPortEdit()
    {
        if (!IsReady || !ParseProxyPort(out var port)) return;
        var a = Draft.Candidate.ModeA;
        if (a.ProxyPort == port && ProxyPortText == FormatPort(port)) return;
        ProxyPortText = FormatPort(port);
        if (a.ProxyPort != port)
        {
            _proxyPortUndo = a.ProxyPort;
            a.ProxyPort = port;
        }
        Edited();
    }

    public void UndoPortEdit()
    {
        if (_portUndo is not { } before) return;
        _portUndo = null;
        Draft.Candidate.ModeB.LocalPort = before.Port;
        Draft.Candidate.ModeB.RulesText = before.Rules;
        PortText = FormatPort(before.Port);
        Draft.PortAffectedLines = 0;
        _occupiedPort = null;
        Edited();
    }

    public void UndoProxyPortEdit()
    {
        if (_proxyPortUndo is not { } before) return;
        _proxyPortUndo = null;
        Draft.Candidate.ModeA.ProxyPort = before;
        ProxyPortText = FormatPort(before);
        _occupiedProxyPort = null;
        Edited();
    }

    public void RestoreDraft()
    {
        if (!CanRestore || _baseline == null) return;
        SetBaseline(_baseline, _baseline.Copy());
        Edited();
    }

    /// <summary>Tray / external apply of system_proxy_enabled: sync revision + preference, keep other dirty fields.</summary>
    public void IncorporateApplied(ConfigV2 saved)
    {
        if (!IsReady) return;
        _baseline = saved.Copy();
        Draft.BaseRevision = saved.Revision;
        Draft.Candidate.Revision = saved.Revision;
        Draft.Candidate.ModeA.SystemProxyEnabled = saved.ModeA.SystemProxyEnabled;
        Draft.Dirty = Draft.Candidate != _baseline ||
            PortText != FormatPort(Draft.Candidate.ModeB.LocalPort) ||
            ProxyPortText != FormatPort(Draft.Candidate.ModeA.ProxyPort);
        ConflictRemote = null;
        _unconfirmed = null;
        if (!Draft.Dirty) _notice = null;
        Raise(nameof(Draft));
    }

    private void Edited()
    {
        Draft.Generation++;
        Draft.Dirty = Draft.Candidate != _baseline ||
            PortText != FormatPort(Draft.Candidate.ModeB.LocalPort) ||
            ProxyPortText != FormatPort(Draft.Candidate.ModeA.ProxyPort);
        Draft.Valid = null;
        Draft.Diagnostics.Clear();
        Draft.Preview.Clear();
        _notice = null;
        Raise(nameof(Draft));
    }

    // Called on the UI context; resume there to publish state to WinUI controls.
    public async Task ApplyAsync(CancellationToken ct = default)
    {
        if (!CanApply || ConflictRemote != null || _service == null || _queue == null) return;
        if (_unconfirmed == null)
        {
            FinishPortEdit();
            FinishProxyPortEdit();
            if (!CanApply) return;
        }
        IsApplying = true;
        Raise(nameof(Draft));
        try
        {
            var command = _unconfirmed;
            if (command == null)
            {
                var generation = Draft.Generation;
                var candidate = Draft.Candidate.Copy();
                var id = Guid.NewGuid().ToString("D");
                var validation = await _service.ValidateAsync(candidate, id, ct);
                if (generation != Draft.Generation) return;
                if (validation.DraftId != id) throw new ControlFailure(0, "bad_response");
                Draft.Valid = validation.Valid;
                Draft.Diagnostics = validation.Diagnostics ?? new();
                Draft.Preview = validation.Preview ?? new();
                if (validation.StaleBase || validation.CurrentRevision != candidate.Revision)
                {
                    ConflictRemote = await _service.ReadAsync(ct);
                    return;
                }
                if (!validation.Valid)
                {
                    _notice = "规则有错误，未应用";
                    return;
                }
                command = new Command(CommandKind.ApplyConfig, validation.ContentHash, candidate.Revision,
                    IdempotencyKey: Guid.NewGuid().ToString("D"), Candidate: candidate);
            }
            _unconfirmed = command;
            var outcome = await _queue.ExecuteAsync(command, ct);
            if (outcome.Kind == OutcomeKind.PendingConfirmation) return;
            _unconfirmed = null;
            if (outcome.Kind == OutcomeKind.Conflict)
                ConflictRemote = await _service.ReadAsync(ct);
            else if (outcome.Saved is { } saved)
            {
                var submitted = command.Candidate!;
                SetBaseline(saved, CarryEdits(submitted, saved), keepRawPort: true,
                    keepPortUndo: submitted.ModeB.LocalPort != Draft.Candidate.ModeB.LocalPort,
                    keepProxyPortUndo: submitted.ModeA.ProxyPort != Draft.Candidate.ModeA.ProxyPort);
                _notice = null;
            }
            else if (outcome.Code == "port_in_use")
            {
                var submitted = command.Candidate!;
                if (_baseline == null || submitted.ModeB.LocalPort != _baseline.ModeB.LocalPort)
                    _occupiedPort = submitted.ModeB.LocalPort;
                if (_baseline == null || submitted.ModeA.ProxyPort != _baseline.ModeA.ProxyPort)
                    _occupiedProxyPort = submitted.ModeA.ProxyPort;
                _notice = "端口已被占用（port_in_use），配置未应用";
            }
            else
                _notice = "未应用：" + outcome.Code;
        }
        catch (ControlFailure e) { _notice = "应用未完成：" + e.Code; }
        catch (HttpRequestException) { _notice = "连接失败，草稿已保留"; }
        catch (System.Text.Json.JsonException) { _notice = "内核响应无效，草稿已保留"; }
        catch (OperationCanceledException) { _notice = "操作中断，草稿已保留"; }
        finally
        {
            IsApplying = false;
            Raise(nameof(Draft));
        }
    }

    public void ResolveConflict(bool keepEdits)
    {
        if (ConflictRemote is not { } remote || _baseline == null) return;
        SetBaseline(remote, keepEdits ? CarryEdits(_baseline, remote) : remote.Copy(), keepRawPort: keepEdits);
        ConflictRemote = null;
        Edited(); // rebasing never submits
    }

    private ConfigV2 CarryEdits(ConfigV2 from, ConfigV2 onto)
    {
        var next = onto.Copy();
        var local = Draft.Candidate;
        if (from.ModeA.RulesText != local.ModeA.RulesText) next.ModeA.RulesText = local.ModeA.RulesText;
        if (from.ModeA.ProxyPort != local.ModeA.ProxyPort) next.ModeA.ProxyPort = local.ModeA.ProxyPort;
        if (from.ModeB.RulesText != local.ModeB.RulesText) next.ModeB.RulesText = local.ModeB.RulesText;
        if (from.ModeB.LocalPort != local.ModeB.LocalPort) next.ModeB.LocalPort = local.ModeB.LocalPort;
        return next;
    }

    private void SetBaseline(ConfigV2 saved, ConfigV2 candidate, bool keepRawPort = false, bool keepPortUndo = false, bool keepProxyPortUndo = false)
    {
        if (!keepRawPort || PortText == FormatPort(Draft.Candidate.ModeB.LocalPort))
            PortText = FormatPort(candidate.ModeB.LocalPort);
        if (!keepRawPort || ProxyPortText == FormatPort(Draft.Candidate.ModeA.ProxyPort))
            ProxyPortText = FormatPort(candidate.ModeA.ProxyPort);
        if (!keepPortUndo)
        {
            _portUndo = null;
            Draft.PortAffectedLines = 0;
        }
        if (!keepProxyPortUndo)
            _proxyPortUndo = null;
        _occupiedPort = null;
        _occupiedProxyPort = null;
        _baseline = saved.Copy();
        Draft.BaseRevision = saved.Revision;
        Draft.Candidate = candidate;
        Draft.Dirty = candidate != saved ||
            PortText != FormatPort(candidate.ModeB.LocalPort) ||
            ProxyPortText != FormatPort(candidate.ModeA.ProxyPort);
    }
}
