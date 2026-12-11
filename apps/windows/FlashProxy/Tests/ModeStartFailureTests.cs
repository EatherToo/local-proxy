using FlashProxy.Models;
using FlashProxy.Services;
using FlashProxy.ViewModels;
using Xunit;

namespace FlashProxy.Tests;

public class ModeStartFailureTests
{
    [Fact]
    public void PhaseTextPrefersConcreteServerMessage()
    {
        _ = I18nCatalog.Shared.Bootstrap();
        _ = I18nCatalog.Shared.SetLocale("zh-CN");
        Assert.Equal(
            "端口 10086 已被占用，请更换端口或关闭占用进程后重试",
            PhaseText.Error("port_in_use", "端口 10086 已被占用，请更换端口或关闭占用进程后重试"));
        Assert.Contains("根证书", PhaseText.Error("ca_not_trusted"));
        Assert.Equal("监听器启动异常", PhaseText.Error("start_failed", "监听器启动异常"));
    }

    [Fact]
    public async Task SetEnabledFailureKeepsFaultText()
    {
        var modes = new ModeViewModel();
        var queue = new CommandQueue(new FixedTransport(
            new TransportResult(TransportStatus.Failed, Code: "port_in_use",
                Message: "端口 10086 已被占用，请更换端口或关闭占用进程后重试")));
        var outcome = await modes.SetEnabledAsync(ProxyMode.A, true, 1, queue);
        Assert.Equal(OutcomeKind.Failed, outcome.Kind);
        Assert.Equal("port_in_use", outcome.Code);
        Assert.Equal(RuntimePhase.Error, modes.Phase(ProxyMode.A));
        Assert.False(modes.Intent(ProxyMode.A));
        Assert.Equal(
            "端口 10086 已被占用，请更换端口或关闭占用进程后重试",
            modes.FaultText(ProxyMode.A));
    }

    private sealed class FixedTransport(TransportResult result) : ICommandTransport
    {
        public Task<TransportResult> PerformAsync(string key, string bodyHash, Command command, CancellationToken cancellationToken) =>
            Task.FromResult(result);
    }
}
