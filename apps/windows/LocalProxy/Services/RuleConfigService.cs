using LocalProxy.Models;

namespace LocalProxy.Services;

/// <summary>Control API operations initiated by the rule page's Apply button.</summary>
public sealed class RuleConfigService(ControlClient client) : ICommandTransport
{
    public Task<ValidateResult> ValidateAsync(ConfigV2 candidate, string draftId, CancellationToken ct) =>
        client.SendAsync<ValidateResult>(HttpMethod.Post, "/v1/config/validate",
            new { base_revision = candidate.Revision, draft_id = draftId, candidate }, null, ct);

    public async Task<ConfigV2> ReadAsync(CancellationToken ct) =>
        Unwrap(await client.SendAsync<ConfigEnvelope>(HttpMethod.Get, "/v1/config", null, null, ct).ConfigureAwait(false));

    public async Task<TransportResult> PerformAsync(string key, string bodyHash, Command command, CancellationToken ct)
    {
        if (command.Kind != CommandKind.ApplyConfig || command.Candidate == null)
            throw new ArgumentException("Expected a complete config candidate", nameof(command));
        try
        {
            var result = await client.SendAsync<ConfigEnvelope>(HttpMethod.Put, "/v1/config",
                new { base_revision = command.BaseRevision, candidate = command.Candidate }, key, ct).ConfigureAwait(false);
            var saved = Unwrap(result);
            return new(TransportStatus.Ok, saved.Revision, Saved: saved);
        }
        catch (ControlFailure e) when (e.Code == "revision_conflict") { return new(TransportStatus.Conflict, Code: e.Code); }
        catch (ControlFailure e) when (e.Code == "timeout") { return new(TransportStatus.Timeout); }
        catch (ControlFailure e) { return new(TransportStatus.Failed, Code: e.Code); }
        catch (HttpRequestException) { return new(TransportStatus.Timeout); } // response may have been lost
    }

    private static ConfigV2 Unwrap(ConfigEnvelope result) =>
        result.Config.Revision != 0 && result.Config.Revision == result.Revision ? result.Config :
            throw new ControlFailure(0, "bad_response");
}
