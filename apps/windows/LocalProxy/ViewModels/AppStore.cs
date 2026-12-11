using System.ComponentModel;
using System.Runtime.CompilerServices;
using LocalProxy.Models;
using LocalProxy.Services;

namespace LocalProxy.ViewModels;

public abstract class Observable : INotifyPropertyChanged
{
    public event PropertyChangedEventHandler? PropertyChanged;
    protected void Raise([CallerMemberName] string? name = null) =>
        PropertyChanged?.Invoke(this, new PropertyChangedEventArgs(name));
}

public sealed class AppStore : Observable
{
    public UiState State { get; } = new();
    public event Action<UiState>? StateChanged;

    public void DispatchRuntime(StateSnapshot snapshot)
    {
        State.Revision = snapshot.ConfigRevision;
        State.PhaseA = PhaseText.ParsePhase(snapshot.Modes.A.Phase);
        State.PhaseB = PhaseText.ParsePhase(snapshot.Modes.B.Phase);
        State.EnabledA = snapshot.Modes.A.Enabled;
        State.EnabledB = snapshot.Modes.B.Enabled;
        State.SystemProxyA = snapshot.Modes.A.SystemProxyState switch
        {
            "off" => SystemProxyState.Off,
            "applying" => SystemProxyState.Applying,
            "on" => SystemProxyState.On,
            "restoring" => SystemProxyState.Restoring,
            "error" => SystemProxyState.Error,
            _ => SystemProxyState.Unknown,
        };
        State.ListenA = snapshot.Modes.A.ListenAddress;
        State.ListenB = snapshot.Modes.B.ListenAddress;
        State.Certificate = PhaseText.ParseTrust(snapshot.Certificate.State);
        State.CertificateFingerprint = snapshot.Certificate.FingerprintSha256;
        State.ActiveConnections = snapshot.Counters.ActiveConnections;
        State.TotalRequests = snapshot.Counters.TotalRequests;
        State.KernelVersion = snapshot.Kernel.Version;
        State.Stale = false;
        Publish();
    }

    public void Select(PageId page)
    {
        State.Page = page;
        Publish();
    }

    public void SetConnection(ConnectionPhase phase, bool stale)
    {
        State.Connection = phase;
        State.Stale = stale;
        Publish();
    }

    public void SetNotice(string text)
    {
        State.Notice = text;
        Publish();
    }

    public void ApplyRuntime(StateSnapshot snapshot) => DispatchRuntime(snapshot);

    private void Publish()
    {
        Raise(nameof(State));
        StateChanged?.Invoke(State);
    }
}
