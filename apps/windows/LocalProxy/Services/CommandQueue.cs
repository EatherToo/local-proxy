using LocalProxy.Models;

namespace LocalProxy.Services;

public enum CommandKind
{
    ApplyConfig,
    SetMode,
    Certificate,
    ClearLogs,
    Quit,
}

public sealed record Command(
    CommandKind Kind,
    string BodyHash,
    ulong BaseRevision = 0,
    string Mode = "",
    bool Enabled = false,
    string Action = "",
    string Fingerprint = "",
    string? IdempotencyKey = null,
    ConfigV2? Candidate = null);

public enum TransportStatus
{
    Ok,
    Conflict,
    Timeout,
    Failed,
}

public sealed record TransportResult(TransportStatus Status, ulong Revision = 0, string Code = "", string Message = "", ConfigV2? Saved = null);

public enum OutcomeKind
{
    Succeeded,
    Conflict,
    PendingConfirmation,
    Failed,
}

public sealed record CommandOutcome(OutcomeKind Kind, ulong Revision, string Key, string Code, string PreservedBodyHash, ConfigV2? Saved = null, string Message = "");

public interface ICommandTransport
{
    Task<TransportResult> PerformAsync(string key, string bodyHash, Command command, CancellationToken cancellationToken);
}

/// <summary>Serializes writes. A timeout retries the same Idempotency-Key once.</summary>
public sealed class CommandQueue
{
    public const string IdempotencyHeader = "Idempotency-Key";

    private readonly ICommandTransport _transport;
    private readonly SemaphoreSlim _gate = new(1, 1);
    private ulong _draftGeneration;

    public CommandQueue(ICommandTransport transport)
    {
        _transport = transport;
    }

    public void NoteDraftEdit(ulong generation)
    {
        if (generation >= _draftGeneration)
        {
            _draftGeneration = generation;
        }
    }

    public bool AcceptValidation(ulong generation) => generation == _draftGeneration;

    public async Task<CommandOutcome> ExecuteAsync(Command command, CancellationToken cancellationToken = default)
    {
        await _gate.WaitAsync(cancellationToken).ConfigureAwait(false);
        try
        {
            return await PerformAsync(command, cancellationToken).ConfigureAwait(false);
        }
        finally
        {
            _gate.Release();
        }
    }

    private async Task<CommandOutcome> PerformAsync(Command command, CancellationToken cancellationToken)
    {
        var key = string.IsNullOrEmpty(command.IdempotencyKey)
            ? Guid.NewGuid().ToString("D")
            : command.IdempotencyKey!;
        var attempt = 0;
        while (true)
        {
            attempt++;
            var result = await _transport.PerformAsync(key, command.BodyHash, command, cancellationToken).ConfigureAwait(false);
            switch (result.Status)
            {
                case TransportStatus.Ok:
                    return new CommandOutcome(OutcomeKind.Succeeded, result.Revision, key, "", command.BodyHash, result.Saved);
                case TransportStatus.Conflict:
                    return new CommandOutcome(OutcomeKind.Conflict, 0, key, result.Code, command.BodyHash, Message: result.Message);
                case TransportStatus.Failed:
                    return new CommandOutcome(OutcomeKind.Failed, 0, key, result.Code, command.BodyHash, Message: result.Message);
                case TransportStatus.Timeout when attempt >= 2:
                    return new CommandOutcome(OutcomeKind.PendingConfirmation, 0, key, "timeout", command.BodyHash);
            }
        }
    }
}
