using System.Net;
using System.Text;
using System.Text.Json;
using FlashProxy.Models;
using FlashProxy.Platform;
using FlashProxy.Services;
using FlashProxy.ViewModels;
using Xunit;

namespace FlashProxy.Tests;

public class ProxyPortAndTrayTests
{
    [Fact]
    public void ModeAProxyPortDefaultsWhenJsonOmitsField()
    {
        var json = """
        {"version":2,"revision":1,"rule_groups":[{"id":"default","name":"Default","enabled":true,"rules_text":"# a\n"}],"mode_a":{"enabled":false,"inject_cors":true,"system_proxy_enabled":true},"mode_b":{"enabled":true,"inject_cors":false,"local_port":10087},"platform":{"launch_at_login":false}}
        """;
        var config = JsonSerializer.Deserialize<ConfigV2>(json, ControlJson.Options);
        Assert.NotNull(config);
        Assert.Equal((ushort)10088, config!.ModeA.ProxyPort);
        Assert.Equal((ushort)10088, ConfigV2.FirstRun().ModeA.ProxyPort);
        var encoded = JsonSerializer.Serialize(ConfigV2.FirstRun(), ControlJson.Options);
        Assert.Contains("\"proxy_port\":10088", encoded);
    }

    [Fact]
    public async Task ProxyPortEditDoesNotRewriteRulesAndEnablesApply()
    {
        var wire = new RuleWire();
        using var client = wire.Client();
        var vm = wire.Load(client);
        const string rules = "https://api.test  https://backend.test";
        vm.EditText(ProxyMode.A, rules, false);
        foreach (var raw in new[] { "", "1", "1023", "65536", "x" })
        {
            vm.EditProxyPort(raw);
            vm.FinishProxyPortEdit();
            await vm.ApplyAsync();
            Assert.Empty(wire.Calls);
            Assert.True(vm.Draft.Dirty);
            Assert.Equal(rules, vm.SelectedGroup!.RulesText);
            Assert.Equal(raw, vm.ProxyPortText);
        }
        vm.EditProxyPort("10088");
        Assert.Equal((ushort)10088, vm.Draft.Candidate.ModeA.ProxyPort);
        Assert.Equal(rules, vm.SelectedGroup!.RulesText);
        await vm.ApplyAsync();
        Assert.Equal(new[] { "POST", "PUT" }, wire.Calls.Select(r => r.Method));
        var candidate = wire.Calls[1].Body.GetProperty("candidate").GetProperty("mode_a");
        Assert.Equal(10088, candidate.GetProperty("proxy_port").GetInt32());
        Assert.Equal(rules, candidate.GetProperty("rules_text").GetString());
        Assert.False(vm.Draft.Dirty);
    }

    [Fact]
    public void FinishingProxyPortAndUndoLeaveRulesUntouched()
    {
        var wire = new RuleWire();
        using var client = wire.Client();
        var vm = wire.Load(client);
        const string rules = "https://api.test  https://backend.test";
        vm.EditText(ProxyMode.A, rules, false);
        vm.EditProxyPort("11086");
        vm.FinishProxyPortEdit();
        Assert.Equal(0, vm.Draft.PortAffectedLines);
        Assert.Equal((ushort)11086, vm.Draft.Candidate.ModeA.ProxyPort);
        Assert.Equal(rules, vm.SelectedGroup!.RulesText);
        Assert.True(vm.CanUndoProxyPort);
        vm.UndoProxyPortEdit();
        Assert.Equal("10088", vm.ProxyPortText);
        Assert.Equal((ushort)10088, vm.Draft.Candidate.ModeA.ProxyPort);
        Assert.Equal(rules, vm.SelectedGroup!.RulesText);
        Assert.Empty(wire.Calls);
    }

    [Fact]
    public async Task ProxyPortConflictWithLocalPortBlocksApply()
    {
        var wire = new RuleWire();
        using var client = wire.Client();
        var vm = wire.Load(client);
        vm.EditProxyPort("10087");
        vm.FinishProxyPortEdit();
        await vm.ApplyAsync();
        Assert.Empty(wire.Calls);
        Assert.Contains("相同", vm.Status);
        Assert.True(vm.Draft.Dirty);
    }

    [Fact]
    public async Task OccupiedProxyPortRetainsDraftWithoutRewritingRules()
    {
        var wire = new RuleWire { Occupied = true };
        using var client = wire.Client();
        var vm = wire.Load(client);
        const string rules = "# 草稿 A";
        vm.EditText(ProxyMode.A, rules, false);
        vm.EditProxyPort("12000");
        await vm.ApplyAsync();
        Assert.Equal(new[] { "POST", "PUT" }, wire.Calls.Select(r => r.Method));
        Assert.True(vm.Draft.Dirty);
        Assert.Equal((ushort)12000, vm.Draft.Candidate.ModeA.ProxyPort);
        Assert.Equal(rules, vm.SelectedGroup!.RulesText);
        Assert.Contains("port_in_use", vm.Status);
    }

    [Fact]
    public void ShellExportUsesListenPortThenAppliedProxyPort()
    {
        Assert.Equal(
            "export http_proxy=http://127.0.0.1:10088 https_proxy=http://127.0.0.1:10088 ALL_PROXY=http://127.0.0.1:10088",
            ProxyShellCommand.Format(10088));
        Assert.Equal((ushort)18086, ProxyShellCommand.ResolvePort("127.0.0.1:18086", 10088));
        Assert.Equal((ushort)10088, ProxyShellCommand.ResolvePort(null, 10088));
        Assert.Null(ProxyShellCommand.ResolvePort(null, null));
    }

    [Fact]
    public void TrayMenuModelIncludesWindowShellProxyModesAndQuit()
    {
        FlashProxy.Services.I18nCatalog.Shared.Bootstrap();
        FlashProxy.Services.I18nCatalog.Shared.SetLocale("zh-CN");
        var items = TrayMenuModel.Build(
            phaseA: RuntimePhase.Running,
            phaseB: RuntimePhase.Stopped,
            proxy: SystemProxyState.On,
            shellPort: 10088,
            systemProxyBusy: false);
        var titles = items.Where(i => !i.Separator).Select(i => i.Title).ToList();
        Assert.Contains(titles, t => t.Contains("显示窗口") || t.Contains("打开"));
        Assert.Contains(titles, t => t.Contains("复制 Shell"));
        Assert.Contains(titles, t => t.Contains("系统代理") && t.Contains("关闭"));
        Assert.Contains(titles, t => t.Contains("域名转发"));
        Assert.Contains(titles, t => t.Contains("本地服务"));
        Assert.Contains(titles, t => t.Contains("退出"));
        var copy = items.Single(i => i.Id == TrayMenuModel.IdCopyShell);
        Assert.True(copy.Enabled);
        var proxy = items.Single(i => i.Id == TrayMenuModel.IdSystemProxy);
        Assert.True(proxy.Checked);
        Assert.True(proxy.Enabled);

        var disabled = TrayMenuModel.Build(
            phaseA: RuntimePhase.Stopped,
            phaseB: RuntimePhase.Stopped,
            proxy: SystemProxyState.Off,
            shellPort: null,
            systemProxyBusy: false);
        Assert.False(disabled.Single(i => i.Id == TrayMenuModel.IdCopyShell).Enabled);
        var offProxy = disabled.Single(i => i.Id == TrayMenuModel.IdSystemProxy);
        Assert.False(offProxy.Checked);
        Assert.Contains("开启", offProxy.Title);

        var busy = TrayMenuModel.Build(
            phaseA: RuntimePhase.Running,
            phaseB: RuntimePhase.Stopped,
            proxy: SystemProxyState.Applying,
            shellPort: 10088,
            systemProxyBusy: true);
        Assert.False(busy.Single(i => i.Id == TrayMenuModel.IdSystemProxy).Enabled);
    }

    [Fact(Skip = "Windows 真机托盘/系统代理：本阶段跳过，不宣称通过")]
    public void NativeTrayAndSystemProxyOnRealDevice()
    {
    }
}
