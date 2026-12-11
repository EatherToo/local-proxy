using LocalProxy.Models;

namespace LocalProxy.Services;

public sealed class UrlComposer
{
    private readonly ControlClient _client;
    public ComposeResponse? Result { get; private set; }
    public bool Expired { get; private set; }

    public UrlComposer(ControlClient client)
    {
        _client = client;
    }

    public void Invalidate() => Expired = true;

    public async Task<ComposeResponse> ComposeAsync(string ruleId, ulong revision, string path, string query, bool applied, CancellationToken cancellationToken = default)
    {
        if (!applied)
        {
            throw new InvalidOperationException("draft_not_applied");
        }
        if (_client.Host != "127.0.0.1")
        {
            throw new InvalidOperationException("not_loopback");
        }
        var body = new Dictionary<string, object?>
        {
            ["rule_id"] = ruleId,
            ["config_revision"] = revision,
            ["path"] = path,
            ["query"] = query,
        };
        var response = await _client.SendAsync<ComposeResponse>(HttpMethod.Post, "/v1/urls/compose", body, null, cancellationToken).ConfigureAwait(false);
        Result = response;
        Expired = false;
        return response;
    }
}
