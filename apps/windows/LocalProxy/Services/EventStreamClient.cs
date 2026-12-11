using System.Net.Http.Headers;
using System.Text;
using System.Text.Json;
using LocalProxy.Models;

namespace LocalProxy.Services;

public sealed class EventStreamClient : IAsyncDisposable
{
    private readonly CancellationTokenSource _stop = new();

    public async Task PumpAsync(SessionDescriptor session, string cursor, Func<EventEnvelope, Task> onEvent, CancellationToken cancellationToken)
    {
        using var linked = CancellationTokenSource.CreateLinkedTokenSource(_stop.Token, cancellationToken);
        var delay = TimeSpan.FromMilliseconds(500);
        var resume = cursor;
        while (!linked.IsCancellationRequested)
        {
            try
            {
                var next = await ReadOnceAsync(session, resume, onEvent, linked.Token).ConfigureAwait(false);
                if (!string.IsNullOrEmpty(next))
                {
                    resume = next;
                }
            }
            catch (ControlFailure failure) when (failure.Status == 401)
            {
                return;
            }
            catch (OperationCanceledException)
            {
                return;
            }
            catch
            {
                if (linked.IsCancellationRequested)
                {
                    return;
                }
            }
            var jitter = TimeSpan.FromMilliseconds(Random.Shared.Next(0, 200));
            var wait = delay + jitter;
            if (wait > TimeSpan.FromSeconds(10))
            {
                wait = TimeSpan.FromSeconds(10);
            }
            try
            {
                await Task.Delay(wait, linked.Token).ConfigureAwait(false);
            }
            catch (OperationCanceledException)
            {
                return;
            }
            var nextMs = Math.Min(delay.TotalMilliseconds * 2, 10_000);
            delay = TimeSpan.FromMilliseconds(nextMs);
        }
    }

    public ValueTask DisposeAsync()
    {
        _stop.Cancel();
        _stop.Dispose();
        return ValueTask.CompletedTask;
    }

    private static async Task<string?> ReadOnceAsync(SessionDescriptor session, string after, Func<EventEnvelope, Task> onEvent, CancellationToken cancellationToken)
    {
        var handler = new HttpClientHandler { UseProxy = false, UseCookies = false, AllowAutoRedirect = false };
        using var http = new HttpClient(handler, disposeHandler: true) { Timeout = Timeout.InfiniteTimeSpan };
        var path = string.IsNullOrEmpty(after) ? "/v1/events" : "/v1/events?after=" + Uri.EscapeDataString(after);
        using var request = new HttpRequestMessage(HttpMethod.Get, $"http://127.0.0.1:{session.Port}{path}");
        request.Headers.Authorization = new AuthenticationHeaderValue("Bearer", session.Token);
        request.Headers.Accept.Add(new MediaTypeWithQualityHeaderValue("text/event-stream"));
        using var response = await http.SendAsync(request, HttpCompletionOption.ResponseHeadersRead, cancellationToken).ConfigureAwait(false);
        if ((int)response.StatusCode == 401)
        {
            throw new ControlFailure(401, "unauthorized");
        }
        response.EnsureSuccessStatusCode();
        await using var stream = await response.Content.ReadAsStreamAsync(cancellationToken).ConfigureAwait(false);
        var parser = new SseParser();
        var buffer = new byte[1024];
        string? last = null;
        while (true)
        {
            var read = await stream.ReadAsync(buffer, cancellationToken).ConfigureAwait(false);
            if (read == 0)
            {
                break;
            }
            foreach (var ev in parser.Feed(buffer.AsSpan(0, read)))
            {
                last = await YieldAsync(ev, onEvent, last).ConfigureAwait(false);
            }
        }
        foreach (var ev in parser.Complete())
        {
            last = await YieldAsync(ev, onEvent, last).ConfigureAwait(false);
        }
        return last;
    }

    private static async Task<string?> YieldAsync(ServerEvent ev, Func<EventEnvelope, Task> onEvent, string? last)
    {
        var envelope = JsonSerializer.Deserialize<EventEnvelope>(ev.Data, ControlJson.Options);
        if (envelope == null)
        {
            return last;
        }
        await onEvent(envelope).ConfigureAwait(false);
        return envelope.Id;
    }
}
