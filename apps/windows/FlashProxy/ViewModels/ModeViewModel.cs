using FlashProxy.Models;
using FlashProxy.Services;

namespace FlashProxy.ViewModels;

public sealed class ModeViewModel : Observable
{
    public RuntimePhase PhaseA { get; private set; } = RuntimePhase.Unknown;
    public RuntimePhase PhaseB { get; private set; } = RuntimePhase.Unknown;
    public bool EnabledA { get; private set; }
    public bool EnabledB { get; private set; }
    public bool PendingA { get; private set; }
    public bool PendingB { get; private set; }
    public SystemProxyState SystemProxyA { get; private set; } = SystemProxyState.Unknown;
    public string? ListenA { get; private set; }
    public string? ListenB { get; private set; }
    public ApiError? LastErrorA { get; private set; }
    public ApiError? LastErrorB { get; private set; }

    public RuntimePhase Phase(ProxyMode mode) => mode == ProxyMode.A ? PhaseA : PhaseB;
    public bool IsPending(ProxyMode mode) => mode == ProxyMode.A ? PendingA : PendingB;
    public bool Intent(ProxyMode mode) => mode == ProxyMode.A ? EnabledA : EnabledB;
    public ApiError? LastError(ProxyMode mode) => mode == ProxyMode.A ? LastErrorA : LastErrorB;

    public string? FaultText(ProxyMode mode)
    {
        var err = LastError(mode);
        var text = PhaseText.ModeFault(err?.Code, err?.Message);
        if (!string.IsNullOrEmpty(text)) return text;
        var phase = Phase(mode);
        if (phase is RuntimePhase.Error or RuntimePhase.RecoveryRequired)
            return PhaseText.Title(phase, mode == ProxyMode.A ? SystemProxyA : null);
        return null;
    }

    public void ApplySnapshot(StateSnapshot snapshot)
    {
        PhaseA = PhaseText.ParsePhase(snapshot.Modes.A.Phase);
        PhaseB = PhaseText.ParsePhase(snapshot.Modes.B.Phase);
        EnabledA = snapshot.Modes.A.Enabled;
        EnabledB = snapshot.Modes.B.Enabled;
        ListenA = snapshot.Modes.A.ListenAddress;
        ListenB = snapshot.Modes.B.ListenAddress;
        SystemProxyA = ParseProxy(snapshot.Modes.A.SystemProxyState);
        LastErrorA = snapshot.Modes.A.LastError;
        LastErrorB = snapshot.Modes.B.LastError;
        Raise(nameof(PhaseA));
    }

    public void NoteStartFailure(ProxyMode mode, string code, string message)
    {
        var info = new ApiError { Code = code, Message = message };
        if (mode == ProxyMode.A)
        {
            if (PhaseA is not RuntimePhase.Error) PhaseA = RuntimePhase.Error;
            if (LastErrorA == null || string.IsNullOrWhiteSpace(LastErrorA.Message)) LastErrorA = info;
            EnabledA = false;
        }
        else
        {
            if (PhaseB is not RuntimePhase.Error) PhaseB = RuntimePhase.Error;
            if (LastErrorB == null || string.IsNullOrWhiteSpace(LastErrorB.Message)) LastErrorB = info;
            EnabledB = false;
        }
        Raise(nameof(PhaseA));
    }

    /// <summary>Sends start/stop. Phase stays on the last snapshot until the kernel reports a new one.</summary>
    public async Task<CommandOutcome> SetEnabledAsync(ProxyMode mode, bool value, ulong revision, CommandQueue queue, CancellationToken cancellationToken = default)
    {
        var phase = Phase(mode);
        if (IsPending(mode) || phase is RuntimePhase.Starting or RuntimePhase.Stopping)
        {
            return new CommandOutcome(OutcomeKind.Failed, 0, "", "busy", "");
        }
        if (mode == ProxyMode.A) PendingA = true; else PendingB = true;
        Raise(nameof(PendingA));
        var outcome = await queue.ExecuteAsync(
            new Command(CommandKind.SetMode, $"mode:{mode}:{value}:{revision}", revision, mode.ToString().ToLowerInvariant(), value),
            cancellationToken).ConfigureAwait(false);
        if (mode == ProxyMode.A) PendingA = false; else PendingB = false;
        if (value && (outcome.Kind is OutcomeKind.Failed or OutcomeKind.Conflict) && outcome.Code is not ("" or "busy"))
            NoteStartFailure(mode, outcome.Code, outcome.Message);
        Raise(nameof(PendingA));
        return outcome;
    }

    private static SystemProxyState ParseProxy(string? wire) => wire switch
    {
        "off" => SystemProxyState.Off,
        "applying" => SystemProxyState.Applying,
        "on" => SystemProxyState.On,
        "restoring" => SystemProxyState.Restoring,
        "error" => SystemProxyState.Error,
        _ => SystemProxyState.Unknown,
    };
}
