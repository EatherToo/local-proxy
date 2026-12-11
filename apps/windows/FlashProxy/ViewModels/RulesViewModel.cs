using System.Globalization;
using FlashProxy.Models;
using FlashProxy.Services;

namespace FlashProxy.ViewModels;

public sealed class RulesViewModel : Observable
{
    private ConfigV2? _baseline;
    private RuleConfigService? _service;
    private CommandQueue? _queue;
    private Command? _unconfirmed;
    private string? _notice;
    private (ushort Port, List<RuleGroup> Groups)? _portUndo;
    private ushort? _proxyPortUndo;
    private ushort? _occupiedPort;
    private ushort? _occupiedProxyPort;
    public DraftState Draft { get; } = new();
    public string SelectedGroupId { get; private set; } = "default";
    public ConfigV2? ConflictRemote { get; private set; }
    public bool IsReady => _baseline != null;
    public ushort? AppliedProxyPort => _baseline?.ModeA.ProxyPort;
    public ConfigV2? AppliedConfig => _baseline?.Copy();
    public bool IsApplying { get; private set; }
    public string PortText { get; private set; } = "";
    public string ProxyPortText { get; private set; } = "";
    public RuleGroup? SelectedGroup => Draft.Candidate.RuleGroups.FirstOrDefault(g => g.Id == SelectedGroupId);
    public bool CanUndoPort => _portUndo != null && PortText == FormatPort(Draft.Candidate.ModeB.LocalPort);
    public bool CanUndoProxyPort => _proxyPortUndo != null && ProxyPortText == FormatPort(Draft.Candidate.ModeA.ProxyPort);
    public bool CanRestore => Draft.Dirty && !IsApplying && _unconfirmed == null && ConflictRemote == null;
    public bool CanApply => IsReady && !IsApplying && ((_unconfirmed != null || ConflictRemote != null) ||
        (Draft.Dirty && ParsePort(out var local) && ParseProxyPort(out var proxy) && local != proxy));
    public string? PortIssue
    {
        get
        {
            if (!IsReady) return null;
            var i18n = Services.I18nCatalog.Shared;
            if (!ParsePort(out var port)) return i18n.T("rules.port_issue_local");
            if (ParseProxyPort(out var proxy) && port == proxy) return i18n.T("rules.port_same");
            return _occupiedPort == port ? i18n.Format("rules.port_occupied_detail", port) : null;
        }
    }
    public string? ProxyPortIssue
    {
        get
        {
            if (!IsReady) return null;
            var i18n = Services.I18nCatalog.Shared;
            if (!ParseProxyPort(out var port)) return i18n.T("rules.port_issue_proxy");
            if (ParsePort(out var local) && port == local) return i18n.T("rules.port_same");
            return _occupiedProxyPort == port ? i18n.Format("rules.port_occupied_detail", port) : null;
        }
    }
    public string Status
    {
        get
        {
            var i18n = Services.I18nCatalog.Shared;
            if (!IsReady) return i18n.T("rules.waiting_config");
            if (IsApplying) return i18n.T("rules.applying");
            if (_unconfirmed != null) return i18n.T("rules.unconfirmed");
            if (ConflictRemote != null) return i18n.T("rules.conflict_status");
            return ProxyPortIssue ?? PortIssue ?? _notice ?? (Draft.Dirty ? i18n.T("rules.has_edits") : i18n.T("save.applied"));
        }
    }

    public void Initialize(ConfigV2 saved, RuleConfigService service)
    {
        if (IsReady) return;
        _service = service;
        _queue = new CommandQueue(service);
        SetBaseline(saved, saved.Copy());
        SelectedGroupId = saved.RuleGroups.FirstOrDefault()?.Id ?? "default";
        Raise(nameof(Draft));
    }

    public void SelectGroup(string id)
    {
        if (!IsReady || Draft.Candidate.RuleGroups.All(g => g.Id != id) || SelectedGroupId == id) return;
        SelectedGroupId = id;
        Raise(nameof(Draft));
    }

    public void EditSelectedRules(string text, bool composing)
    {
        _ = composing;
        if (!IsReady) return;
        var group = SelectedGroup;
        if (group == null || group.RulesText == text) return;
        group.RulesText = text;
        _portUndo = null;
        Draft.PortAffectedLines = 0;
        Edited();
    }

    public void EditText(ProxyMode mode, string text, bool composing)
    {
        _ = mode;
        EditSelectedRules(text, composing);
    }

    public void SetGroupEnabled(string id, bool enabled)
    {
        var group = Draft.Candidate.RuleGroups.FirstOrDefault(g => g.Id == id);
        if (group == null || group.Enabled == enabled) return;
        group.Enabled = enabled;
        Edited();
    }

    public void AddGroup(string? name = null)
    {
        if (!IsReady) return;
        var n = 1;
        var candidate = name ?? $"Group {n}";
        var existing = Draft.Candidate.RuleGroups.Select(g => g.Name).ToHashSet();
        while (existing.Contains(candidate))
        {
            n++;
            candidate = name ?? $"Group {n}";
        }
        var group = new RuleGroup { Id = RuleGroup.NewId(), Name = candidate, Enabled = true, RulesText = "" };
        Draft.Candidate.RuleGroups.Add(group);
        SelectedGroupId = group.Id;
        Edited();
    }

    public bool RenameGroup(string id, string name)
    {
        var trimmed = name.Trim();
        if (string.IsNullOrEmpty(trimmed)) return false;
        var group = Draft.Candidate.RuleGroups.FirstOrDefault(g => g.Id == id);
        if (group == null) return false;
        if (Draft.Candidate.RuleGroups.Any(g => g.Id != id && g.Name == trimmed)) return false;
        if (group.Name == trimmed) return true;
        group.Name = trimmed;
        Edited();
        return true;
    }

    public bool DeleteGroup(string id)
    {
        if (Draft.Candidate.RuleGroups.Count <= 1) return false;
        var idx = Draft.Candidate.RuleGroups.FindIndex(g => g.Id == id);
        if (idx < 0) return false;
        Draft.Candidate.RuleGroups.RemoveAt(idx);
        if (SelectedGroupId == id)
            SelectedGroupId = Draft.Candidate.RuleGroups[Math.Min(idx, Draft.Candidate.RuleGroups.Count - 1)].Id;
        Edited();
        return true;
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

    public void SetCors(ProxyMode mode, bool enabled)
    {
        if (!IsReady) return;
        if (mode == ProxyMode.A)
        {
            if (Draft.Candidate.ModeA.InjectCors == enabled) return;
            Draft.Candidate.ModeA.InjectCors = enabled;
        }
        else
        {
            if (Draft.Candidate.ModeB.InjectCors == enabled) return;
            Draft.Candidate.ModeB.InjectCors = enabled;
        }
        Edited();
    }

    public void SetSystemProxy(bool enabled)
    {
        if (!IsReady) return;
        if (Draft.Candidate.ModeA.SystemProxyEnabled == enabled) return;
        Draft.Candidate.ModeA.SystemProxyEnabled = enabled;
        Edited();
    }

    private bool ParsePort(out ushort port) =>
        ushort.TryParse(PortText, NumberStyles.None, CultureInfo.InvariantCulture, out port) &&
        port >= 1024 && PortText.All(char.IsAsciiDigit);

    private bool ParseProxyPort(out ushort port) =>
        ushort.TryParse(ProxyPortText, NumberStyles.None, CultureInfo.InvariantCulture, out port) &&
        port >= 1024 && ProxyPortText.All(char.IsAsciiDigit);

    private static string FormatPort(ushort port) => port.ToString(CultureInfo.InvariantCulture);

    public void FinishPortEdit()
    {
        if (!IsReady || !ParsePort(out var port)) return;
        var b = Draft.Candidate.ModeB;
        if (b.LocalPort == port && PortText == FormatPort(port)) return;
        PortText = FormatPort(port);
        if (b.LocalPort != port)
        {
            _portUndo = (b.LocalPort, Draft.Candidate.RuleGroups.Select(g => g with { }).ToList());
            var affected = 0;
            foreach (var group in Draft.Candidate.RuleGroups)
            {
                var result = DiagnosticRange.ReplaceLoopbackPort(group.RulesText, b.LocalPort, port);
                group.RulesText = result.Text;
                affected += result.Affected;
            }
            Draft.PortAffectedLines = affected;
            b.LocalPort = port;
        }
        Edited();
    }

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
        Draft.Candidate.RuleGroups = before.Groups.Select(g => g with { }).ToList();
        PortText = FormatPort(before.Port);
        Draft.PortAffectedLines = 0;
        _occupiedPort = null;
        EnsureSelection();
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

    public void IncorporateApplied(ConfigV2 saved)
    {
        if (!IsReady) return;
        _baseline = saved.Copy();
        Draft.BaseRevision = saved.Revision;
        Draft.Candidate.Revision = saved.Revision;
        Draft.Candidate.ModeA.SystemProxyEnabled = saved.ModeA.SystemProxyEnabled;
        Draft.Dirty = !ConfigEquals(Draft.Candidate, _baseline) ||
            PortText != FormatPort(Draft.Candidate.ModeB.LocalPort) ||
            ProxyPortText != FormatPort(Draft.Candidate.ModeA.ProxyPort);
        ConflictRemote = null;
        _unconfirmed = null;
        if (!Draft.Dirty) _notice = null;
        EnsureSelection();
        Raise(nameof(Draft));
    }

    private void Edited()
    {
        Draft.Generation++;
        Draft.Dirty = !ConfigEquals(Draft.Candidate, _baseline) ||
            PortText != FormatPort(Draft.Candidate.ModeB.LocalPort) ||
            ProxyPortText != FormatPort(Draft.Candidate.ModeA.ProxyPort);
        Draft.Valid = null;
        Draft.Diagnostics.Clear();
        Draft.Preview.Clear();
        _notice = null;
        Raise(nameof(Draft));
    }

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
                    _notice = Services.I18nCatalog.Shared.T("rules.invalid_not_applied");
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
                _notice = Services.I18nCatalog.Shared.T("rules.port_occupied");
            }
            else
                _notice = Services.I18nCatalog.Shared.Format("rules.apply_failed_code", outcome.Code ?? "");
        }
        catch (ControlFailure e) { _notice = Services.I18nCatalog.Shared.Format("rules.apply_incomplete", e.Code); }
        catch (HttpRequestException) { _notice = Services.I18nCatalog.Shared.T("rules.connect_failed"); }
        catch (System.Text.Json.JsonException) { _notice = Services.I18nCatalog.Shared.T("rules.bad_response"); }
        catch (OperationCanceledException) { _notice = Services.I18nCatalog.Shared.T("rules.cancelled"); }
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
        Edited();
    }

    private ConfigV2 CarryEdits(ConfigV2 from, ConfigV2 onto)
    {
        var next = onto.Copy();
        var local = Draft.Candidate;
        if (!RuleGroupsEqual(from.RuleGroups, local.RuleGroups))
            next.RuleGroups = local.RuleGroups.Select(g => g with { }).ToList();
        if (from.ModeA.ProxyPort != local.ModeA.ProxyPort) next.ModeA.ProxyPort = local.ModeA.ProxyPort;
        if (from.ModeB.LocalPort != local.ModeB.LocalPort) next.ModeB.LocalPort = local.ModeB.LocalPort;
        if (from.ModeA.InjectCors != local.ModeA.InjectCors) next.ModeA.InjectCors = local.ModeA.InjectCors;
        if (from.ModeB.InjectCors != local.ModeB.InjectCors) next.ModeB.InjectCors = local.ModeB.InjectCors;
        return next;
    }

    private static bool RuleGroupsEqual(List<RuleGroup> a, List<RuleGroup> b)
    {
        if (a.Count != b.Count) return false;
        for (var i = 0; i < a.Count; i++)
        {
            if (a[i].Id != b[i].Id || a[i].Name != b[i].Name || a[i].Enabled != b[i].Enabled || a[i].RulesText != b[i].RulesText)
                return false;
        }
        return true;
    }

    private void EnsureSelection()
    {
        if (Draft.Candidate.RuleGroups.Any(g => g.Id == SelectedGroupId)) return;
        SelectedGroupId = Draft.Candidate.RuleGroups.FirstOrDefault()?.Id ?? "default";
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
        Draft.Dirty = !ConfigEquals(candidate, saved) ||
            PortText != FormatPort(candidate.ModeB.LocalPort) ||
            ProxyPortText != FormatPort(candidate.ModeA.ProxyPort);
        EnsureSelection();
    }

    private static bool ConfigEquals(ConfigV2? a, ConfigV2? b)
    {
        if (ReferenceEquals(a, b)) return true;
        if (a is null || b is null) return false;
        return a.Version == b.Version && a.Revision == b.Revision &&
               a.ModeA == b.ModeA && a.ModeB == b.ModeB && a.Platform == b.Platform &&
               RuleGroupsEqual(a.RuleGroups, b.RuleGroups);
    }
}
