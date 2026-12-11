using System.Text.Json;
using LocalProxy.Models;
using LocalProxy.Services;
using LocalProxy.ViewModels;
using Xunit;

namespace LocalProxy.Tests;

public class RulesViewModelTests
{
    [Fact]
    public async Task TypingAndPortChangesNeverSubmitAfterIdle()
    {
        var wire = new RuleWire();
        using var client = wire.Client();
        var vm = wire.Load(client);
        Assert.Equal("", vm.Draft.Candidate.ModeB.RulesText);
        vm.EditText(ProxyMode.A, "# 编辑中", true);
        vm.EditText(ProxyMode.A, "# 已输入", false);
        vm.EditPort("10088");
        await Task.Delay(1050); // longer than the old delayed apply
        Assert.Empty(wire.Calls);
        await vm.ApplyAsync();
        Assert.Equal(new[] { "POST", "PUT" }, wire.Calls.Select(r => r.Method));
        var put = wire.Calls[1];
        Assert.Equal(7UL, put.Body.GetProperty("base_revision").GetUInt64());
        Assert.Equal("# 已输入", put.Body.GetProperty("candidate").GetProperty("mode_a").GetProperty("rules_text").GetString());
        Assert.Equal("", put.Body.GetProperty("candidate").GetProperty("mode_b").GetProperty("rules_text").GetString());
        Assert.Equal(10088, put.Body.GetProperty("candidate").GetProperty("mode_b").GetProperty("local_port").GetInt32());
        Assert.True(Guid.TryParse(put.Key, out _));
        Assert.False(vm.Draft.Dirty);
        Assert.Equal(8UL, vm.Draft.BaseRevision);
        await vm.ApplyAsync();
        Assert.Equal(2, wire.Calls.Count);
    }

    [Theory]
    [InlineData(true)]
    [InlineData(false)]
    public async Task ExternalRuleChangeNeverOverwritesDraftOrRetriesSilently(bool conflictAtWrite)
    {
        var wire = new RuleWire { ConflictAtWrite = conflictAtWrite, Stale = !conflictAtWrite };
        using var client = wire.Client();
        var vm = wire.Load(client);
        vm.EditText(ProxyMode.B, "local", false);
        await vm.ApplyAsync();
        Assert.NotNull(vm.ConflictRemote);
        Assert.Equal("local", vm.Draft.Candidate.ModeB.RulesText);
        Assert.Equal(7UL, vm.Draft.BaseRevision);
        Assert.Equal(conflictAtWrite ? 1 : 0, wire.Calls.Count(r => r.Method == "PUT"));
        vm.ResolveConflict(keepEdits: true);
        Assert.True(vm.Draft.Dirty);
        Assert.Equal(9UL, vm.Draft.BaseRevision);
        Assert.True(vm.Draft.Candidate.Platform.LaunchAtLogin);
        Assert.Equal("external A", vm.Draft.Candidate.ModeA.RulesText);
        Assert.Equal("local", vm.Draft.Candidate.ModeB.RulesText);
        Assert.Equal(conflictAtWrite ? 1 : 0, wire.Calls.Count(r => r.Method == "PUT"));
    }

    [Theory]
    [InlineData("POST", 0, 7)]
    [InlineData("PUT", 1, 8)]
    public async Task NewInputWhileApplyingRemainsLocal(string pausedMethod, int puts, ulong expectedBase)
    {
        var wire = new RuleWire { Pause = pausedMethod };
        using var client = wire.Client();
        var vm = wire.Load(client);
        vm.EditText(ProxyMode.A, "first", false);
        var applying = vm.ApplyAsync();
        await wire.Paused.Task.WaitAsync(TimeSpan.FromSeconds(5));
        vm.EditText(ProxyMode.A, "second", false);
        await vm.ApplyAsync(); // no second in-flight submit
        wire.Resume.SetResult();
        await applying;
        Assert.Equal("second", vm.Draft.Candidate.ModeA.RulesText);
        Assert.True(vm.Draft.Dirty);
        Assert.Equal(expectedBase, vm.Draft.BaseRevision);
        Assert.Equal(puts, wire.Calls.Count(r => r.Method == "PUT"));
    }

    [Fact]
    public async Task SavedEmptyRuleSurvivesFreshSnapshotsAndCanBeSavedAgain()
    {
        var wire = new RuleWire();
        using var client = wire.Client();
        var vm = new RulesViewModel();
        var saved = new ConfigV2 { Revision = 7, ModeA = new() { RulesText = "old" } };
        var service = new RuleConfigService(client);
        vm.Initialize(saved, service);
        vm.Initialize(ConfigV2.FirstRun(), service);
        Assert.False(vm.Draft.Dirty);
        Assert.Equal("", vm.Draft.Candidate.ModeB.RulesText);
        vm.EditText(ProxyMode.A, "", false);
        vm.Initialize(new ConfigV2 { Revision = 9 }, service);
        Assert.Equal(7UL, vm.Draft.BaseRevision);
        Assert.Equal("old", saved.ModeA.RulesText);
        Assert.Empty(wire.Calls);
        await vm.ApplyAsync();
        Assert.Equal("", wire.Calls[1].Body.GetProperty("candidate").GetProperty("mode_a").GetProperty("rules_text").GetString());
        Assert.False(vm.Draft.Dirty);
    }

    [Fact]
    public async Task UnconfirmedWriteRetriesOnlyThatCandidateAndKeepsLaterEdits()
    {
        var wire = new RuleWire { LostResponses = 2 };
        using var client = wire.Client();
        var vm = wire.Load(client);
        vm.EditText(ProxyMode.B, "first", false);
        await vm.ApplyAsync();
        Assert.True(vm.CanApply);
        Assert.Equal(7UL, vm.Draft.BaseRevision);
        vm.EditText(ProxyMode.B, "later", false);
        await vm.ApplyAsync();
        var writes = wire.Calls.Where(r => r.Method == "PUT").ToList();
        Assert.Equal(3, writes.Count);
        Assert.Single(writes.Select(w => w.Key).Distinct());
        Assert.All(writes, w => Assert.Equal("first", w.Body.GetProperty("candidate").GetProperty("mode_b").GetProperty("rules_text").GetString()));
        Assert.Equal("later", vm.Draft.Candidate.ModeB.RulesText);
        Assert.Equal(8UL, vm.Draft.BaseRevision);
        Assert.True(vm.Draft.Dirty);
    }

    [Fact]
    public async Task InvalidInputKeepsTextAndDisplaysDiagnosticWithoutWrite()
    {
        var wire = new RuleWire { Valid = false };
        using var client = wire.Client();
        var vm = wire.Load(client);
        vm.EditText(ProxyMode.B, "incomplete", false);
        await vm.ApplyAsync();
        Assert.Single(wire.Calls);
        Assert.Single(vm.Draft.Diagnostics);
        Assert.Equal("incomplete", vm.Draft.Candidate.ModeB.RulesText);
        Assert.True(vm.Draft.Dirty);
        Assert.False(vm.Draft.Valid);
    }

    [Theory]
    [InlineData("")]
    [InlineData("1023")]
    [InlineData("65536")]
    [InlineData("10087.5")]
    [InlineData("12xx")]
    [InlineData(" 12000")]
    public async Task InvalidPortBlocksWholeDraftWithoutCoercion(string raw)
    {
        var wire = new RuleWire();
        using var client = wire.Client();
        var vm = wire.Load(client);
        vm.EditText(ProxyMode.B, "up.test:2\tlocalhost:10087/api", false);
        vm.EditPort(raw);
        vm.FinishPortEdit();
        await vm.ApplyAsync();
        Assert.Empty(wire.Calls);
        Assert.True(vm.Draft.Dirty);
        Assert.Equal(7UL, vm.Draft.BaseRevision);
        Assert.Equal("up.test:2\tlocalhost:10087/api", vm.Draft.Candidate.ModeB.RulesText);
        Assert.Equal(raw, vm.PortText);
        Assert.Contains("端口", vm.Status);
    }

    [Fact]
    public async Task OccupiedPortRetainsWholeDraftAndDoesNotTriggerConflictOrRetry()
    {
        var wire = new RuleWire { Occupied = true };
        using var client = wire.Client();
        var vm = wire.Load(client);
        vm.EditText(ProxyMode.A, "# 本地草稿", false);
        vm.EditText(ProxyMode.B, "up.test:2  localhost:10087/api", false);
        vm.EditPort("12000");
        await vm.ApplyAsync();
        Assert.Equal(new[] { "POST", "PUT" }, wire.Calls.Select(r => r.Method));
        Assert.Null(vm.ConflictRemote);
        Assert.True(vm.Draft.Dirty);
        Assert.Equal(7UL, vm.Draft.BaseRevision);
        Assert.Equal((ushort)12000, vm.Draft.Candidate.ModeB.LocalPort);
        Assert.Equal("# 本地草稿", vm.Draft.Candidate.ModeA.RulesText);
        Assert.Equal("up.test:2  localhost:12000/api", vm.Draft.Candidate.ModeB.RulesText);
        Assert.Contains("port_in_use", vm.Status);
        vm.EditPort("65535");
        Assert.Equal(2, wire.Calls.Count);
        wire.Occupied = false;
        await vm.ApplyAsync();
        Assert.False(vm.Draft.Dirty);
        Assert.Equal("up.test:2  localhost:65535/api", vm.Draft.Candidate.ModeB.RulesText);
    }

    [Fact]
    public void FinishingPortAndUndoChangeOnlyTheIntendedFieldAndEntries()
    {
        var wire = new RuleWire();
        using var client = wire.Client();
        var vm = wire.Load(client);
        const string text = "# :10087\r\nup.test:2\tlocalhost:10087/api\nup.test:2\tlocalhost:1024/";
        vm.EditText(ProxyMode.B, text, false);
        vm.EditPort("1024");
        vm.FinishPortEdit();
        Assert.Equal(1, vm.Draft.PortAffectedLines);
        Assert.Equal(text.Replace("10087/api", "1024/api"), vm.Draft.Candidate.ModeB.RulesText);
        vm.EditText(ProxyMode.A, "# unrelated", false);
        vm.UndoPortEdit();
        Assert.Equal("10087", vm.PortText);
        Assert.Equal(text, vm.Draft.Candidate.ModeB.RulesText);
        Assert.Equal("# unrelated", vm.Draft.Candidate.ModeA.RulesText);
        Assert.Empty(wire.Calls);
        vm.RestoreDraft();
        Assert.False(vm.Draft.Dirty);
        Assert.Equal("", vm.Draft.Candidate.ModeA.RulesText);
        Assert.Empty(wire.Calls);
    }

    [Theory]
    [InlineData("POST", 7)]
    [InlineData("PUT", 8)]
    public async Task InvalidPortTypedDuringApplySurvivesEarlierResult(string pause, ulong revision)
    {
        var wire = new RuleWire { Pause = pause };
        using var client = wire.Client();
        var vm = wire.Load(client);
        vm.EditPort("12000");
        var applying = vm.ApplyAsync();
        await wire.Paused.Task.WaitAsync(TimeSpan.FromSeconds(5));
        vm.EditPort("x");
        wire.Resume.SetResult();
        await applying;
        Assert.Equal("x", vm.PortText);
        Assert.True(vm.Draft.Dirty);
        Assert.Equal(revision, vm.Draft.BaseRevision);
        Assert.Equal(pause == "PUT" ? 1 : 0, wire.Calls.Count(c => c.Method == "PUT"));
    }

    [Fact]
    public async Task LaterCompletedPortEditCanStillBeUndoneAfterEarlierWrite()
    {
        var wire = new RuleWire { Pause = "PUT" };
        using var client = wire.Client();
        var vm = wire.Load(client);
        vm.EditText(ProxyMode.B, "up.test:2 localhost:10087/x", false);
        vm.EditPort("12000");
        var applying = vm.ApplyAsync();
        await wire.Paused.Task.WaitAsync(TimeSpan.FromSeconds(5));
        vm.EditPort("12001");
        vm.FinishPortEdit();
        wire.Resume.SetResult();
        await applying;
        Assert.True(vm.CanUndoPort);
        vm.UndoPortEdit();
        Assert.False(vm.Draft.Dirty);
        Assert.Equal("12000", vm.PortText);
        Assert.Equal("up.test:2 localhost:12000/x", vm.Draft.Candidate.ModeB.RulesText);
        Assert.Equal(2, wire.Calls.Count);
    }
}
