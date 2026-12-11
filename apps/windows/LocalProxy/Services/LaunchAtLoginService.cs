using System.Text.Json;
using LocalProxy.Models;

namespace LocalProxy.Services;

public sealed class LaunchAtLoginService
{
    public bool Requested { get; private set; }
    public bool Applied { get; private set; }

    public Task<(bool Requested, bool Applied)> ReadStatusAsync(ConfigV2 config)
    {
        Requested = config.Platform.LaunchAtLogin;
        Applied = false;
        return Task.FromResult((Requested, Applied && Requested));
    }

    public async Task<CommandOutcome> RequestChangeAsync(bool enabled, ConfigV2 config, CommandQueue queue, CancellationToken cancellationToken = default)
    {
        var candidate = JsonSerializer.Deserialize<ConfigV2>(JsonSerializer.Serialize(config, ControlJson.Options), ControlJson.Options)
            ?? ConfigV2.FirstRun();
        candidate.Platform.LaunchAtLogin = enabled;
        var hash = Convert.ToHexString(System.Security.Cryptography.SHA256.HashData(
            System.Text.Encoding.UTF8.GetBytes(JsonSerializer.Serialize(candidate, ControlJson.Options))));
        return await queue.ExecuteAsync(new Command(CommandKind.ApplyConfig, hash, config.Revision), cancellationToken).ConfigureAwait(false);
    }
}
