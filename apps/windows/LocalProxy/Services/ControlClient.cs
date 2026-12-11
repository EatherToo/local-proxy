using System.Net;
using System.Net.Http.Headers;
using System.Text;
using System.Text.Json;
using LocalProxy.Models;

namespace LocalProxy.Services;

public sealed class ControlFailure : Exception
{
    public int Status { get; }
    public string Code { get; }

    public ControlFailure(int status, string code, string message = "") : base(message)
    {
        Status = status;
        Code = code;
    }
}

public sealed class ControlClient : IDisposable
{
    private readonly HttpClient _http;
    public string Host { get; }
    public int Port { get; }
    public string Token { get; }

    public ControlClient(string host, int port, string token)
        : this(host, port, token, new HttpClientHandler { UseProxy = false, UseCookies = false, AllowAutoRedirect = false })
    {
    }

    internal ControlClient(string host, int port, string token, HttpMessageHandler handler)
    {
        if (host != "127.0.0.1")
        {
            throw new ArgumentException("control host must be 127.0.0.1", nameof(host));
        }
        Host = host;
        Port = port;
        Token = token;
        _http = new HttpClient(handler, disposeHandler: true)
        {
            BaseAddress = new Uri($"http://127.0.0.1:{port}"),
            Timeout = TimeSpan.FromSeconds(30),
        };
        _http.DefaultRequestHeaders.Authorization = new AuthenticationHeaderValue("Bearer", token);
        _http.DefaultRequestHeaders.Accept.Add(new MediaTypeWithQualityHeaderValue("application/json"));
    }

    public async Task<T> SendAsync<T>(HttpMethod method, string path, object? body, string? idempotencyKey, CancellationToken cancellationToken = default, TimeSpan? timeout = null)
    {
        using var request = new HttpRequestMessage(method, path);
        request.Headers.TryAddWithoutValidation("X-Request-ID", Guid.NewGuid().ToString("D"));
        if (!string.IsNullOrEmpty(idempotencyKey))
        {
            request.Headers.TryAddWithoutValidation(CommandQueue.IdempotencyHeader, idempotencyKey);
        }
        if (body != null)
        {
            request.Content = new StringContent(JsonSerializer.Serialize(body, ControlJson.Options), Encoding.UTF8, "application/json");
        }
        using var cts = CancellationTokenSource.CreateLinkedTokenSource(cancellationToken);
        cts.CancelAfter(timeout ?? TimeSpan.FromSeconds(path.Contains("validate", StringComparison.Ordinal) ? 10 : 5));
        HttpResponseMessage response;
        try
        {
            response = await _http.SendAsync(request, cts.Token).ConfigureAwait(false);
        }
        catch (TaskCanceledException)
        {
            throw new ControlFailure(0, "timeout", "timeout");
        }
        using var received = response;
        var text = await response.Content.ReadAsStringAsync(cts.Token).ConfigureAwait(false);
        if ((int)response.StatusCode == 401)
        {
            throw new ControlFailure(401, "unauthorized");
        }
        using var doc = JsonDocument.Parse(string.IsNullOrWhiteSpace(text) ? "{}" : text);
        var root = doc.RootElement;
        if (root.TryGetProperty("error", out var error) && error.ValueKind == JsonValueKind.Object)
        {
            var code = error.TryGetProperty("code", out var c) ? c.GetString() ?? "bad_response" : "bad_response";
            var message = error.TryGetProperty("message", out var m) ? m.GetString() ?? "" : "";
            throw new ControlFailure((int)response.StatusCode, code, message);
        }
        if (!response.IsSuccessStatusCode || !root.TryGetProperty("data", out var data))
        {
            throw new ControlFailure((int)response.StatusCode, "bad_response");
        }
        return data.Deserialize<T>(ControlJson.Options) ?? throw new ControlFailure((int)response.StatusCode, "bad_response");
    }

    public void Dispose() => _http.Dispose();
}
