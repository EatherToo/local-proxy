namespace LocalProxy.Platform;

/// <summary>Portable Shell export helpers shared by tray wiring and unit tests.</summary>
public static class ProxyShellCommand
{
    public static string Format(ushort port) =>
        $"export http_proxy=http://127.0.0.1:{port} https_proxy=http://127.0.0.1:{port} ALL_PROXY=http://127.0.0.1:{port}";

    public static ushort? ResolvePort(string? listenAddress, ushort? appliedProxyPort)
    {
        if (!string.IsNullOrEmpty(listenAddress))
        {
            var colon = listenAddress.LastIndexOf(':');
            if (colon >= 0 &&
                ushort.TryParse(listenAddress.AsSpan(colon + 1), out var listenPort) &&
                listenPort >= 1024)
            {
                return listenPort;
            }
        }
        if (appliedProxyPort is ushort port && port >= 1024)
        {
            return port;
        }
        return null;
    }
}
