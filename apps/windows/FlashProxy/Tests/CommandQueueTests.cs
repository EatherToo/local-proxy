using System.Text.Json;
using FlashProxy.Models;
using FlashProxy.Services;
using Xunit;

namespace FlashProxy.Tests;

public class CommandQueueTests
{
    [Fact]
    public async Task WritesAreSerialAndUseDistinctIdempotencyKeys()
    {
        var transport = new ScriptTransport(new[]
        {
            new TransportResult(TransportStatus.Ok, 1),
            new TransportResult(TransportStatus.Ok, 2),
        });
        var queue = new CommandQueue(transport);
        var first = queue.ExecuteAsync(new Command(CommandKind.ClearLogs, "logs"));
        var second = queue.ExecuteAsync(new Command(CommandKind.Quit, "quit"));
        var outcomes = await Task.WhenAll(first, second);
        Assert.False(transport.Overlapped);
        Assert.Equal(2, transport.Calls.Count);
        Assert.NotEqual(transport.Calls[0].Key, transport.Calls[1].Key);
        Assert.Equal(36, transport.Calls[0].Key.Length);
        Assert.Equal(OutcomeKind.Succeeded, outcomes[0].Kind);
        Assert.Equal(1UL, outcomes[0].Revision);
    }

    [Fact]
    public async Task TimeoutRetriesTheSameKeyOnce()
    {
        var transport = new ScriptTransport(new[]
        {
            new TransportResult(TransportStatus.Timeout),
            new TransportResult(TransportStatus.Ok, 9),
        });
        var queue = new CommandQueue(transport);
        var outcome = await queue.ExecuteAsync(new Command(CommandKind.ApplyConfig, "h", 3));
        Assert.Equal(2, transport.Calls.Count);
        Assert.Equal(transport.Calls[0].Key, transport.Calls[1].Key);
        Assert.Equal(OutcomeKind.Succeeded, outcome.Kind);
        Assert.Equal(9UL, outcome.Revision);
        Assert.Equal(transport.Calls[0].Key, outcome.Key);
    }

    [Fact]
    public async Task SecondTimeoutStaysPendingWithoutANewKey()
    {
        var transport = new ScriptTransport(new[]
        {
            new TransportResult(TransportStatus.Timeout),
            new TransportResult(TransportStatus.Timeout),
        });
        var queue = new CommandQueue(transport);
        var outcome = await queue.ExecuteAsync(new Command(CommandKind.ApplyConfig, "draft", 4));
        Assert.Equal(2, transport.Calls.Count);
        Assert.Equal(transport.Calls[0].Key, transport.Calls[1].Key);
        Assert.Equal(OutcomeKind.PendingConfirmation, outcome.Kind);
        Assert.Equal("draft", outcome.PreservedBodyHash);
    }

    [Fact]
    public async Task ConflictPreservesDraftHashAndDoesNotRetry()
    {
        var transport = new ScriptTransport(new[]
        {
            new TransportResult(TransportStatus.Conflict, Code: "revision_conflict"),
        });
        var queue = new CommandQueue(transport);
        var outcome = await queue.ExecuteAsync(new Command(CommandKind.ApplyConfig, "draft-hash", 8));
        Assert.Single(transport.Calls);
        Assert.Equal(OutcomeKind.Conflict, outcome.Kind);
        Assert.Equal("revision_conflict", outcome.Code);
        Assert.Equal("draft-hash", outcome.PreservedBodyHash);
    }

    [Fact]
    public void StaleValidationCannotReplaceTheCurrentDraft()
    {
        var queue = new CommandQueue(new ScriptTransport(new[] { new TransportResult(TransportStatus.Ok, 1) }));
        queue.NoteDraftEdit(2);
        Assert.False(queue.AcceptValidation(1));
        Assert.True(queue.AcceptValidation(2));
        queue.NoteDraftEdit(3);
        Assert.False(queue.AcceptValidation(2));
    }

    [Fact]
    public void ConfigV2UsesSnakeCaseAndUnknownPhaseIsNotRunning()
    {
        var json = """
        {"version":2,"revision":1,"rule_groups":[{"id":"default","name":"Default","enabled":true,"rules_text":"# a\n"}],"mode_a":{"enabled":false,"inject_cors":true,"system_proxy_enabled":true},"mode_b":{"enabled":true,"inject_cors":false,"local_port":10087},"platform":{"launch_at_login":false}}
        """;
        var config = JsonSerializer.Deserialize<ConfigV2>(json, ControlJson.Options);
        Assert.NotNull(config);
        Assert.Equal(2, config!.Version);
        Assert.Equal(1UL, config.Revision);
        Assert.False(config.ModeA.Enabled);
        Assert.Equal((ushort)10088, config.ModeA.ProxyPort);
        Assert.False(config.ModeB.InjectCors);
        Assert.Equal((ushort)10087, config.ModeB.LocalPort);
        Assert.Equal("# a\n", config.RuleGroups[0].RulesText);
        var encoded = JsonSerializer.Serialize(config, ControlJson.Options);
        Assert.Contains("\"mode_a\"", encoded);
        Assert.Contains("\"rule_groups\"", encoded);
        Assert.Contains("\"rules_text\"", encoded);
        Assert.Contains("\"inject_cors\"", encoded);
        Assert.Contains("\"system_proxy_enabled\"", encoded);
        Assert.Contains("\"proxy_port\"", encoded);
        Assert.Contains("\"local_port\"", encoded);
        Assert.Contains("\"launch_at_login\"", encoded);
        Assert.DoesNotContain("ModeA", encoded);
        Assert.Equal(RuntimePhase.Unknown, PhaseText.ParsePhase("nope"));
        Assert.NotEqual(RuntimePhase.Running, PhaseText.ParsePhase("nope"));
        Assert.False(PhaseText.IsTrusted(PhaseText.ParseTrust("unknown")));
        Assert.Equal(CaTrustState.Unknown, PhaseText.ParseTrust("unknown"));
        Assert.True(PhaseText.IsTrusted(PhaseText.ParseTrust("trusted")));
    }
}

file sealed class ScriptTransport : ICommandTransport
{
    private readonly TransportResult[] _results;
    private int _index;
    public List<(string Key, string Body)> Calls { get; } = new();
    public bool Overlapped { get; private set; }
    private int _inFlight;

    public ScriptTransport(TransportResult[] results) => _results = results;

    public async Task<TransportResult> PerformAsync(string key, string bodyHash, Command command, CancellationToken cancellationToken)
    {
        if (Interlocked.CompareExchange(ref _inFlight, 1, 0) != 0)
        {
            Overlapped = true;
        }
        Calls.Add((key, bodyHash));
        await Task.Delay(20, cancellationToken);
        Interlocked.Exchange(ref _inFlight, 0);
        var result = _results[Math.Min(_index, Math.Max(_results.Length - 1, 0))];
        _index++;
        return result;
    }
}
