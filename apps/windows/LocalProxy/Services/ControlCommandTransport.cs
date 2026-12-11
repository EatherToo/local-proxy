using System.Text.Json;
using LocalProxy.Models;

namespace LocalProxy.Services;

/// <summary>Shared control-plane writes for tray / mode actions (ApplyConfig + SetMode).</summary>
public sealed class ControlCommandTransport(ControlClient client) : ICommandTransport
{
    private readonly RuleConfigService _rules = new(client);

    public async Task<TransportResult> PerformAsync(string key, string bodyHash, Command command, CancellationToken cancellationToken)
    {
        switch (command.Kind)
        {
            case CommandKind.ApplyConfig:
                return await _rules.PerformAsync(key, bodyHash, command, cancellationToken).ConfigureAwait(false);
            case CommandKind.SetMode:
                try
                {
                    var action = command.Enabled ? "start" : "stop";
                    await client.SendAsync<JsonElement>(
                        HttpMethod.Post,
                        $"/v1/modes/{command.Mode}/{action}",
                        new { base_revision = command.BaseRevision },
                        key,
                        cancellationToken).ConfigureAwait(false);
                    return new TransportResult(TransportStatus.Ok, command.BaseRevision);
                }
                catch (ControlFailure e) when (e.Code == "revision_conflict")
                {
                    return new TransportResult(TransportStatus.Conflict, Code: e.Code, Message: e.Message);
                }
                catch (ControlFailure e) when (e.Code == "timeout")
                {
                    return new TransportResult(TransportStatus.Timeout);
                }
                catch (ControlFailure e)
                {
                    return new TransportResult(TransportStatus.Failed, Code: e.Code, Message: e.Message);
                }
                catch (HttpRequestException)
                {
                    return new TransportResult(TransportStatus.Timeout);
                }
            default:
                return new TransportResult(TransportStatus.Failed, Code: "unsupported");
        }
    }
}
