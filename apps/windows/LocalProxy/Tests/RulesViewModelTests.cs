using System.Text.Json;
using LocalProxy.Models;
using LocalProxy.Services;
using LocalProxy.ViewModels;
using Xunit;

namespace LocalProxy.Tests;

public class RulesViewModelTests
{
    private static string GroupRules(JsonElement candidate) =>
        candidate.GetProperty("rule_groups")[0].GetProperty("rules_text").GetString()!;

    [Fact]
    public async Task TypingAndPortChangesNeverSubmitAfterIdle()
    {
        var wire = new RuleWire();
        using var client = wire.Client();
        var vm = wire.Load(client);
        vm.EditSelectedRules("", false);
        Assert.Equal("", vm.SelectedGroup!.RulesText);
        vm.EditSelectedRules("# 编辑中", true);
        vm.EditSelectedRules("# 已输入", false);
        vm.EditPort("10088");
        await Task.Delay(1050);
        Assert.Empty(wire.Calls);
        await vm.ApplyAsync();
        Assert.Equal(new[] { "POST", "PUT" }, wire.Calls.Select(r => r.Method));
        var put = wire.Calls[1];
        Assert.Equal(7UL, put.Body.GetProperty("base_revision").GetUInt64());
        Assert.Equal("# 已输入", GroupRules(put.Body.GetProperty("candidate")));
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
        vm.EditSelectedRules("local", false);
        await vm.ApplyAsync();
        Assert.NotNull(vm.ConflictRemote);
        Assert.Equal("local", vm.SelectedGroup!.RulesText);
        Assert.Equal(7UL, vm.Draft.BaseRevision);
        Assert.Equal(conflictAtWrite ? 1 : 0, wire.Calls.Count(r => r.Method == "PUT"));
        vm.ResolveConflict(keepEdits: true);
        Assert.True(vm.Draft.Dirty);
        Assert.Equal(9UL, vm.Draft.BaseRevision);
        Assert.True(vm.Draft.Candidate.Platform.LaunchAtLogin);
        Assert.Equal("local", vm.SelectedGroup!.RulesText);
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
        vm.EditSelectedRules("first", false);
        var applying = vm.ApplyAsync();
        await wire.Paused.Task.WaitAsync(TimeSpan.FromSeconds(5));
        vm.EditSelectedRules("second", false);
        await vm.ApplyAsync();
        wire.Resume.SetResult();
        await applying;
        Assert.Equal("second", vm.SelectedGroup!.RulesText);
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
        var saved = ConfigV2.FirstRun();
        saved.Revision = 7;
        saved.SetSingleGroupRules("old");
        var service = new RuleConfigService(client);
        vm.Initialize(saved, service);
        vm.Initialize(ConfigV2.FirstRun(), service);
        Assert.False(vm.Draft.Dirty);
        Assert.Equal("old", vm.SelectedGroup!.RulesText);
        vm.EditSelectedRules("", false);
        vm.Initialize(new ConfigV2 { Revision = 9 }, service);
        Assert.Equal(7UL, vm.Draft.BaseRevision);
        Assert.Equal("old", saved.RuleGroups[0].RulesText);
        Assert.Empty(wire.Calls);
        await vm.ApplyAsync();
        Assert.Equal("", GroupRules(wire.Calls[1].Body.GetProperty("candidate")));
        Assert.False(vm.Draft.Dirty);
    }

    [Fact]
    public async Task UnconfirmedWriteRetriesOnlyThatCandidateAndKeepsLaterEdits()
    {
        var wire = new RuleWire { LostResponses = 2 };
        using var client = wire.Client();
        var vm = wire.Load(client);
        vm.EditSelectedRules("first", false);
        await vm.ApplyAsync();
        Assert.True(vm.CanApply);
        Assert.Equal(7UL, vm.Draft.BaseRevision);
        vm.EditSelectedRules("later", false);
        await vm.ApplyAsync();
        var writes = wire.Calls.Where(r => r.Method == "PUT").ToList();
        Assert.Equal(3, writes.Count);
        Assert.Single(writes.Select(w => w.Key).Distinct());
        Assert.All(writes, w => Assert.Equal("first", GroupRules(w.Body.GetProperty("candidate"))));
        Assert.Equal("later", vm.SelectedGroup!.RulesText);
        Assert.Equal(8UL, vm.Draft.BaseRevision);
        Assert.True(vm.Draft.Dirty);
    }

    [Fact]
    public async Task InvalidInputKeepsTextAndDisplaysDiagnosticWithoutWrite()
    {
        var wire = new RuleWire { Valid = false };
        using var client = wire.Client();
        var vm = wire.Load(client);
        vm.EditSelectedRules("incomplete", false);
        await vm.ApplyAsync();
        Assert.Single(wire.Calls);
        Assert.Single(vm.Draft.Diagnostics);
        Assert.Equal("incomplete", vm.SelectedGroup!.RulesText);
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
        vm.EditSelectedRules("up.test:2\tlocalhost:10087/api", false);
        vm.EditPort(raw);
        vm.FinishPortEdit();
        await vm.ApplyAsync();
        Assert.Empty(wire.Calls);
        Assert.True(vm.Draft.Dirty);
        Assert.Equal(7UL, vm.Draft.BaseRevision);
        Assert.Equal("up.test:2\tlocalhost:10087/api", vm.SelectedGroup!.RulesText);
        Assert.Equal(raw, vm.PortText);
        Assert.Contains("端口", vm.Status);
    }

    [Fact]
    public async Task OccupiedPortRetainsWholeDraftAndDoesNotTriggerConflictOrRetry()
    {
        var wire = new RuleWire { Occupied = true };
        using var client = wire.Client();
        var vm = wire.Load(client);
        vm.EditSelectedRules("up.test:2  localhost:10087/api", false);
        vm.EditPort("12000");
        await vm.ApplyAsync();
        Assert.Equal(new[] { "POST", "PUT" }, wire.Calls.Select(r => r.Method));
        Assert.Null(vm.ConflictRemote);
        Assert.True(vm.Draft.Dirty);
        Assert.Equal(7UL, vm.Draft.BaseRevision);
        Assert.Equal((ushort)12000, vm.Draft.Candidate.ModeB.LocalPort);
        Assert.Equal("up.test:2  localhost:12000/api", vm.SelectedGroup!.RulesText);
        Assert.Contains("port_in_use", vm.Status);
        vm.EditPort("65535");
        Assert.Equal(2, wire.Calls.Count);
        wire.Occupied = false;
        await vm.ApplyAsync();
        Assert.False(vm.Draft.Dirty);
        Assert.Equal("up.test:2  localhost:65535/api", vm.SelectedGroup!.RulesText);
    }

    [Fact]
    public void FinishingPortAndUndoChangeOnlyTheIntendedFieldAndEntries()
    {
        var wire = new RuleWire();
        using var client = wire.Client();
        var vm = wire.Load(client);
        const string text = "# :10087\r\nup.test:2\tlocalhost:10087/api\nup.test:2\tlocalhost:1024/";
        vm.EditSelectedRules(text, false);
        vm.EditPort("1024");
        vm.FinishPortEdit();
        Assert.Equal(1, vm.Draft.PortAffectedLines);
        Assert.Equal(text.Replace("10087/api", "1024/api"), vm.SelectedGroup!.RulesText);
        vm.UndoPortEdit();
        Assert.Equal("10087", vm.PortText);
        Assert.Equal(text, vm.SelectedGroup!.RulesText);
        Assert.Empty(wire.Calls);
        vm.RestoreDraft();
        Assert.False(vm.Draft.Dirty);
        Assert.Empty(wire.Calls);
    }

    [Fact]
    public void GroupSwitchKeepsUnappliedDraft()
    {
        var wire = new RuleWire();
        using var client = wire.Client();
        var vm = wire.Load(client);
        vm.EditSelectedRules("# group-a", false);
        var first = vm.SelectedGroupId;
        vm.AddGroup(name: "Second");
        Assert.NotEqual(first, vm.SelectedGroupId);
        Assert.Equal("", vm.SelectedGroup!.RulesText);
        vm.SelectGroup(first);
        Assert.Equal("# group-a", vm.SelectedGroup!.RulesText);
        Assert.True(vm.Draft.Dirty);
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
        vm.EditSelectedRules("up.test:2 localhost:10087/x", false);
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
        Assert.Equal("up.test:2 localhost:12000/x", vm.SelectedGroup!.RulesText);
        Assert.Equal(2, wire.Calls.Count);
    }
}
