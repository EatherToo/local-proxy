using LocalProxy.Models;
using LocalProxy.Services;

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
        var i18n = I18nCatalog.Shared;
        var proxyOn = proxy == SystemProxyState.On;
        var proxyTitle = proxyOn ? i18n.T("tray.proxy_on") : i18n.T("tray.proxy_off");
        return new[]
        {
            new TrayMenuItem(IdOpen, i18n.T("tray.show_window")),
            new TrayMenuItem(IdCopyShell, i18n.T("tray.copy_shell"), Enabled: shellPort != null),
            new TrayMenuItem(IdSystemProxy, proxyTitle, Enabled: !systemProxyBusy, Checked: proxyOn),
            new TrayMenuItem("", "", Separator: true),
            new TrayMenuItem(IdModeA, i18n.Format("tray.mode_a", PhaseText.Title(phaseA, proxy))),
            new TrayMenuItem(IdModeB, i18n.Format("tray.mode_b", PhaseText.Title(phaseB))),
            new TrayMenuItem("", "", Separator: true),
            new TrayMenuItem(IdQuit, i18n.T("menu.quit")),
        };
    }
}
