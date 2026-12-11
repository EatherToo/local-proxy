using System.Text.Json;
using LocalProxy.Models;

namespace LocalProxy.Services;

public sealed record SessionDescriptor(
    string InstanceId,
    string Host,
    int Port,
    string Token,
    int ProtocolVersion,
    int Pid,
    string ProcessStartTime);

public sealed class DiscoveryFile
{
    [System.Text.Json.Serialization.JsonPropertyName("protocol_version")] public int ProtocolVersion { get; set; }
    [System.Text.Json.Serialization.JsonPropertyName("instance_id")] public string InstanceId { get; set; } = "";
    [System.Text.Json.Serialization.JsonPropertyName("pid")] public int Pid { get; set; }
    [System.Text.Json.Serialization.JsonPropertyName("process_start_time")] public string ProcessStartTime { get; set; } = "";
    [System.Text.Json.Serialization.JsonPropertyName("port")] public int Port { get; set; }
    [System.Text.Json.Serialization.JsonPropertyName("token")] public string Token { get; set; } = "";
}

public enum DiscoveryError
{
    NotFound,
    Unreadable,
    InvalidPermission,
    NotLoopback,
    InvalidPort,
    StaleInstance,
}

public sealed class DiscoveryService
{
    public string FilePath { get; }

    public DiscoveryService(string? filePath = null)
    {
        FilePath = filePath ?? Path.Combine(
            Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),
            "LocalProxy", "run", "discovery.json");
    }

    public async Task<SessionDescriptor> DiscoverAsync(CancellationToken cancellationToken = default)
    {
        if (!File.Exists(FilePath))
        {
            throw new InvalidOperationException(DiscoveryError.NotFound.ToString());
        }
        var info = new FileInfo(FilePath);
        if (info.Attributes.HasFlag(FileAttributes.ReparsePoint))
        {
            throw new InvalidOperationException(DiscoveryError.InvalidPermission.ToString());
        }
        DiscoveryFile file;
        try
        {
            await using var stream = File.OpenRead(FilePath);
            file = await JsonSerializer.DeserializeAsync<DiscoveryFile>(stream, ControlJson.Options, cancellationToken)
                ?? throw new InvalidOperationException(DiscoveryError.Unreadable.ToString());
        }
        catch (JsonException)
        {
            throw new InvalidOperationException(DiscoveryError.Unreadable.ToString());
        }
        if (file.Port is <= 0 or > 65535)
        {
            throw new InvalidOperationException(DiscoveryError.InvalidPort.ToString());
        }
        if (string.IsNullOrEmpty(file.Token) || string.IsNullOrEmpty(file.InstanceId))
        {
            throw new InvalidOperationException(DiscoveryError.Unreadable.ToString());
        }
        try
        {
            var alive = ProcessExists(file.Pid);
            if (!alive)
            {
                throw new InvalidOperationException(DiscoveryError.StaleInstance.ToString());
            }
        }
        catch (InvalidOperationException)
        {
            throw;
        }
        catch
        {
            throw new InvalidOperationException(DiscoveryError.StaleInstance.ToString());
        }
        return new SessionDescriptor(file.InstanceId, "127.0.0.1", file.Port, file.Token, file.ProtocolVersion, file.Pid, file.ProcessStartTime);
    }

    private static bool ProcessExists(int pid)
    {
        try
        {
            var process = System.Diagnostics.Process.GetProcessById(pid);
            return !process.HasExited;
        }
        catch
        {
            return false;
        }
    }
}
