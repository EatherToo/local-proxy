namespace FlashProxy.Services;

public sealed class KernelLauncher
{
    private readonly DiscoveryService _discovery;
    private readonly string? _binaryPath;

    public KernelLauncher(DiscoveryService? discovery = null, string? binaryPath = null)
    {
        _discovery = discovery ?? new DiscoveryService();
        _binaryPath = binaryPath;
    }

    public async Task<SessionDescriptor> EnsureStartedAsync(CancellationToken cancellationToken = default)
    {
        try
        {
            return await _discovery.DiscoverAsync(cancellationToken).ConfigureAwait(false);
        }
        catch (InvalidOperationException)
        {
        }
        var binary = ResolveBinary(_binaryPath) ?? throw new InvalidOperationException("binary_not_found");
        var dataDir = Path.GetDirectoryName(Path.GetDirectoryName(_discovery.FilePath))
            ?? throw new InvalidOperationException("data_dir");
        var process = new System.Diagnostics.Process
        {
            StartInfo = new System.Diagnostics.ProcessStartInfo
            {
                FileName = binary,
                ArgumentList = { "--data-dir", dataDir },
                UseShellExecute = false,
                CreateNoWindow = true,
            },
        };
        if (!process.Start())
        {
            throw new InvalidOperationException("spawn_failed");
        }
        var deadline = DateTime.UtcNow.AddSeconds(10);
        while (DateTime.UtcNow < deadline)
        {
            cancellationToken.ThrowIfCancellationRequested();
            try
            {
                return await _discovery.DiscoverAsync(cancellationToken).ConfigureAwait(false);
            }
            catch (InvalidOperationException)
            {
                await Task.Delay(200, cancellationToken).ConfigureAwait(false);
            }
        }
        throw new InvalidOperationException("timed_out");
    }

    public static string? ResolveBinary(string? explicitPath)
    {
        if (!string.IsNullOrEmpty(explicitPath) && File.Exists(explicitPath))
        {
            return explicitPath;
        }
        var nextToApp = Path.Combine(AppContext.BaseDirectory, "flashproxyd.exe");
        return File.Exists(nextToApp) ? nextToApp : null;
    }
}
