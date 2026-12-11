using LocalProxy.Models;

namespace LocalProxy.Platform;

public sealed record TrayMenuItem(
    string Id,
    string Title,
    bool Enabled = true,
    bool Checked = false,
    bool Separator = false);

/// <summary>Portable tray menu labels/state. TrayIconService renders these via Win32.</summary>
public static class TrayMenuModel
{
    public const string IdOpen = "open";
    public const string IdCopyShell = "copy_shell";
    public const string IdSystemProxy = "system_proxy";
    public const string IdModeA = "mode_a";
    public const string IdModeB = "mode_b";
    public const string IdQuit = "quit";

    public static IReadOnlyList<TrayMenuItem> Build(
        RuntimePhase phaseA,
        RuntimePhase phaseB,
        SystemProxyState proxy,
        ushort? shellPort,
        bool systemProxyBusy)
    {
        var proxyOn = proxy == SystemProxyState.On;
        var proxyTitle = proxyOn ? "关闭系统代理" : "开启系统代理";
        return new[]
        {
            new TrayMenuItem(IdOpen, "显示窗口"),
            new TrayMenuItem(IdCopyShell, "复制 Shell 代理命令", Enabled: shellPort != null),
            new TrayMenuItem(IdSystemProxy, proxyTitle, Enabled: !systemProxyBusy, Checked: proxyOn),
            new TrayMenuItem("", "", Separator: true),
            new TrayMenuItem(IdModeA, "域名转发（A） · " + PhaseText.Title(phaseA, proxy)),
            new TrayMenuItem(IdModeB, "本地服务转发（B） · " + PhaseText.Title(phaseB)),
            new TrayMenuItem("", "", Separator: true),
            new TrayMenuItem(IdQuit, "退出"),
        };
    }
}
