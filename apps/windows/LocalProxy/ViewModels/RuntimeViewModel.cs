using LocalProxy.Models;

namespace LocalProxy.ViewModels;

public sealed class RuntimeViewModel : Observable
{
    public const int MaxRows = 200;
    public RuntimePhase PhaseA { get; private set; } = RuntimePhase.Unknown;
    public RuntimePhase PhaseB { get; private set; } = RuntimePhase.Unknown;
    public SystemProxyState SystemProxyA { get; private set; } = SystemProxyState.Unknown;
    public string? ListenA { get; private set; }
    public string? ListenB { get; private set; }
    public int ActiveConnections { get; private set; }
    public int TotalRequests { get; private set; }
    public bool Stale { get; private set; }
    public IReadOnlyList<RequestMeta> Requests => _requests;
    private readonly List<RequestMeta> _requests = new();

    public void ApplySnapshot(StateSnapshot snapshot)
    {
        PhaseA = PhaseText.ParsePhase(snapshot.Modes.A.Phase);
        PhaseB = PhaseText.ParsePhase(snapshot.Modes.B.Phase);
        ListenA = snapshot.Modes.A.ListenAddress;
        ListenB = snapshot.Modes.B.ListenAddress;
        ActiveConnections = snapshot.Counters.ActiveConnections;
        TotalRequests = snapshot.Counters.TotalRequests;
        Stale = false;
        Raise(nameof(Requests));
    }

    public void UpdateRequest(RequestMeta request)
    {
        var index = _requests.FindIndex(item => item.RequestId == request.RequestId);
        if (index >= 0)
        {
            _requests[index] = request;
        }
        else
        {
            _requests.Add(request);
            if (_requests.Count > MaxRows)
            {
                _requests.RemoveRange(0, _requests.Count - MaxRows);
            }
        }
        Raise(nameof(Requests));
    }

    public void MarkStale()
    {
        Stale = true;
        Raise(nameof(Stale));
    }
}
