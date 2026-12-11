using FlashProxy.Models;

namespace FlashProxy.Services;

public sealed class SessionStatus
{
    public ConnectionPhase Phase { get; set; } = ConnectionPhase.Discovering;
    public string? InstanceId { get; set; }
    public string? Cursor { get; set; }
    public ulong? ConfigRevision { get; set; }
    public bool DraftRetained { get; set; }
    public int ResyncCount { get; set; }
    public int ActiveSubscriptions { get; set; }
    public string? LastErrorCode { get; set; }
    public string? CertificateState { get; set; }
}

/// <summary>
/// Handshake, snapshot boundary, and a single SSE subscription.
/// A dropped stream does not mark modes stopped.
/// </summary>
public sealed class SessionCoordinator
{
    private readonly DiscoveryService _discovery;
    private readonly Func<SessionDescriptor, ControlClient> _clients;
    private int _subscriptions;
    public SessionDescriptor? ConnectedSession { get; private set; }
    private CancellationTokenSource? _stream;

    public SessionStatus Status { get; } = new();
    public StateSnapshot? LatestState { get; private set; }
    public ConfigEnvelope? LatestConfig { get; private set; }
    public Func<EventEnvelope, Task>? OnEvent { get; set; }

    public SessionCoordinator(DiscoveryService? discovery = null, Func<SessionDescriptor, ControlClient>? clients = null)
    {
        _discovery = discovery ?? new DiscoveryService();
        _clients = clients ?? (session => new ControlClient(session.Host, session.Port, session.Token));
    }

    public async Task ConnectAsync(CancellationToken cancellationToken = default)
    {
        Status.Phase = ConnectionPhase.Discovering;
        SessionDescriptor session;
        try
        {
            session = await _discovery.DiscoverAsync(cancellationToken).ConfigureAwait(false);
        }
        catch
        {
            Status.Phase = ConnectionPhase.Unavailable;
            Status.LastErrorCode = "discovery_failed";
            return;
        }
        if (session.ProtocolVersion != 1)
        {
            Status.Phase = ConnectionPhase.Incompatible;
            Status.LastErrorCode = "incompatible";
            return;
        }
        await HandshakeAsync(session, allowAuthRetry: true, cancellationToken).ConfigureAwait(false);
    }

    public async Task ResyncAsync(CancellationToken cancellationToken = default)
    {
        Status.ResyncCount++;
        Status.Phase = ConnectionPhase.Reconnecting;
        try
        {
            var session = await _discovery.DiscoverAsync(cancellationToken).ConfigureAwait(false);
            await LoadAsync(session, cancellationToken).ConfigureAwait(false);
            Status.Phase = ConnectionPhase.Ready;
        }
        catch (ControlFailure failure) when (failure.Status == 401)
        {
            Status.Phase = ConnectionPhase.Unavailable;
            Status.LastErrorCode = "unauthorized";
        }
        catch
        {
            Status.Phase = ConnectionPhase.Unavailable;
            Status.LastErrorCode = "resync_failed";
        }
    }

    public void Disconnect()
    {
        _stream?.Cancel();
        _subscriptions = 0;
        Status.ActiveSubscriptions = 0;
    }

    private async Task HandshakeAsync(SessionDescriptor session, bool allowAuthRetry, CancellationToken cancellationToken)
    {
        Status.Phase = ConnectionPhase.Connecting;
        using var client = _clients(session);
        try
        {
            var health = await client.SendAsync<HealthData>(HttpMethod.Get, "/v1/health", null, null, cancellationToken).ConfigureAwait(false);
            if (health.ProtocolVersion != 1)
            {
                Status.Phase = ConnectionPhase.Incompatible;
                Status.LastErrorCode = "incompatible";
                return;
            }
            if (health.InstanceId != session.InstanceId)
            {
                Status.DraftRetained = true;
                Status.Phase = ConnectionPhase.Unavailable;
                Status.LastErrorCode = "instance_mismatch";
                return;
            }
            await LoadAsync(session, cancellationToken).ConfigureAwait(false);
            Status.Phase = ConnectionPhase.Ready;
        }
        catch (ControlFailure failure) when (failure.Status == 401)
        {
            if (!allowAuthRetry)
            {
                Status.Phase = ConnectionPhase.Unavailable;
                Status.LastErrorCode = "unauthorized";
                return;
            }
            try
            {
                var refreshed = await _discovery.DiscoverAsync(cancellationToken).ConfigureAwait(false);
                await HandshakeAsync(refreshed, allowAuthRetry: false, cancellationToken).ConfigureAwait(false);
            }
            catch
            {
                Status.Phase = ConnectionPhase.Unavailable;
                Status.LastErrorCode = "unauthorized";
            }
        }
        catch
        {
            Status.Phase = ConnectionPhase.Unavailable;
            Status.LastErrorCode = "connect_failed";
        }
    }

    private async Task LoadAsync(SessionDescriptor session, CancellationToken cancellationToken)
    {
        using var client = _clients(session);
        var state = await client.SendAsync<StateSnapshot>(HttpMethod.Get, "/v1/state", null, null, cancellationToken).ConfigureAwait(false);
        var config = await client.SendAsync<ConfigEnvelope>(HttpMethod.Get, "/v1/config", null, null, cancellationToken).ConfigureAwait(false);
        if (config.Revision != state.ConfigRevision || config.Config.Revision != state.ConfigRevision)
        {
            config = await client.SendAsync<ConfigEnvelope>(HttpMethod.Get, "/v1/config", null, null, cancellationToken).ConfigureAwait(false);
        }
        var cert = await client.SendAsync<CertificateStatus>(HttpMethod.Get, "/v1/cert/status", null, null, cancellationToken).ConfigureAwait(false);
        LatestState = state;
        LatestConfig = config;
        ConnectedSession = session;
        Status.InstanceId = state.InstanceId;
        Status.Cursor = state.Cursor;
        Status.ConfigRevision = state.ConfigRevision;
        Status.CertificateState = cert.State;
        ReplaceSubscription(session, state.Cursor, cancellationToken);
    }

    private void ReplaceSubscription(SessionDescriptor session, string cursor, CancellationToken cancellationToken)
    {
        _stream?.Cancel();
        _stream = CancellationTokenSource.CreateLinkedTokenSource(cancellationToken);
        _subscriptions = 1;
        Status.ActiveSubscriptions = 1;
        var token = _stream.Token;
        var client = new EventStreamClient();
        _ = Task.Run(async () =>
        {
            try
            {
                await client.PumpAsync(session, cursor, async envelope =>
                {
                    if (OnEvent != null)
                    {
                        await OnEvent(envelope).ConfigureAwait(false);
                    }
                }, token).ConfigureAwait(false);
            }
            finally
            {
                await client.DisposeAsync().ConfigureAwait(false);
            }
        }, token);
    }
}
