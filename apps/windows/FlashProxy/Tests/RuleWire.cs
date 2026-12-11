using System.Net;
using System.Text;
using System.Text.Json;
using FlashProxy.Models;
using FlashProxy.Services;
using FlashProxy.ViewModels;
using Xunit;

namespace FlashProxy.Tests;

internal sealed class RuleWire : HttpMessageHandler
{
    public List<(string Method, JsonElement Body, string? Key)> Calls { get; } = new();
    public bool ConflictAtWrite { get; init; }
    public bool Stale { get; init; }
    public bool Valid { get; init; } = true;
    public bool Occupied { get; set; }
    public int LostResponses { get; set; }
    public string? Pause { get; init; }
    public TaskCompletionSource Paused { get; } = new(TaskCreationOptions.RunContinuationsAsynchronously);
    public TaskCompletionSource Resume { get; } = new(TaskCreationOptions.RunContinuationsAsynchronously);

    public ControlClient Client() => new("127.0.0.1", 10101, "test", this);
    public RulesViewModel Load(ControlClient client)
    {
        var vm = new RulesViewModel();
        var cfg = ConfigV2.FirstRun();
        cfg.Revision = 7;
        vm.Initialize(cfg, new RuleConfigService(client));
        return vm;
    }

    protected override async Task<HttpResponseMessage> SendAsync(HttpRequestMessage req, CancellationToken ct)
    {
        var body = req.Content == null ? default : JsonSerializer.Deserialize<JsonElement>(await req.Content.ReadAsStringAsync(ct));
        var method = req.Method.Method;
        Calls.Add((method, body, req.Headers.TryGetValues("Idempotency-Key", out var keys) ? keys.Single() : null));
        if (method == Pause) { Paused.TrySetResult(); await Resume.Task.WaitAsync(ct); }
        object result;
        var status = HttpStatusCode.OK;
        if (method == "POST")
        {
            Assert.Equal("/v1/config/validate", req.RequestUri!.AbsolutePath);
            result = new { data = new { draft_id = body.GetProperty("draft_id").GetString(), valid = Valid, stale_base = Stale,
                current_revision = Stale ? 9 : 7, content_hash = "test-hash",
                diagnostics = Valid ? null : new[] { new { severity = "error", message = "无效规则" } } } };
        }
        else if (method == "PUT" && LostResponses > 0)
        {
            LostResponses--;
            throw new HttpRequestException("response unavailable");
        }
        else if (method == "PUT" && ConflictAtWrite)
        {
            status = HttpStatusCode.Conflict;
            result = new { error = new { code = "revision_conflict" } };
        }
        else if (method == "PUT" && Occupied)
        {
            status = HttpStatusCode.Conflict;
            result = new { error = new { code = "port_in_use" } };
        }
        else
        {
            Assert.Equal("/v1/config", req.RequestUri!.AbsolutePath);
            var cfg = method == "PUT" ? body.GetProperty("candidate").Deserialize<ConfigV2>()! :
                new ConfigV2
                {
                    RuleGroups = new List<RuleGroup> { new() { Id = "default", Name = "Default", Enabled = true, RulesText = "external A" } },
                    Platform = new() { LaunchAtLogin = true },
                };
            cfg.Revision = method == "PUT" ? 8UL : 9UL;
            result = new { data = new { config = cfg, revision = cfg.Revision } };
        }
        return new HttpResponseMessage(status) { Content = new StringContent(JsonSerializer.Serialize(result), Encoding.UTF8, "application/json") };
    }
}
