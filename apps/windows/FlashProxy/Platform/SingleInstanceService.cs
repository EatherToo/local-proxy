using System.IO.Pipes;
using System.Text;

namespace FlashProxy.Platform;

public enum InstanceDisposition
{
    Acquired,
    ActivatedExisting,
}

/// <summary>
/// One UI process per user. The second process sends "activate" and exits.
/// The pipe carries no session token.
/// </summary>
public sealed class SingleInstanceService : IDisposable
{
    public const string PipeName = "flashproxy.ui";

    private NamedPipeServerStream? _server;
    private CancellationTokenSource? _listen;
    public event EventHandler? Activated;
    public Func<Action, bool>? Post { get; set; }

    public async Task<InstanceDisposition> AcquireOrActivateAsync(CancellationToken cancellationToken = default)
    {
        try
        {
            using var client = new NamedPipeClientStream(".", PipeName, PipeDirection.Out);
            using var timeout = new CancellationTokenSource(250);
            using var linked = CancellationTokenSource.CreateLinkedTokenSource(timeout.Token, cancellationToken);
            await client.ConnectAsync(linked.Token).ConfigureAwait(false);
            var payload = Encoding.UTF8.GetBytes("activate\n");
            await client.WriteAsync(payload, cancellationToken).ConfigureAwait(false);
            return InstanceDisposition.ActivatedExisting;
        }
        catch (OperationCanceledException)
        {
        }
        catch (TimeoutException)
        {
        }
        catch (IOException)
        {
        }

        _listen = new CancellationTokenSource();
        _server = new NamedPipeServerStream(PipeName, PipeDirection.In, 1, PipeTransmissionMode.Byte, PipeOptions.Asynchronous);
        _ = AcceptLoop(_listen.Token);
        return InstanceDisposition.Acquired;
    }

    public void Dispose()
    {
        _listen?.Cancel();
        _server?.Dispose();
        _server = null;
    }

    private async Task AcceptLoop(CancellationToken cancellationToken)
    {
        while (!cancellationToken.IsCancellationRequested && _server != null)
        {
            try
            {
                await _server.WaitForConnectionAsync(cancellationToken).ConfigureAwait(false);
                var buffer = new byte[32];
                var count = await _server.ReadAsync(buffer, cancellationToken).ConfigureAwait(false);
                var text = Encoding.UTF8.GetString(buffer, 0, count);
                if (text.Contains("activate", StringComparison.Ordinal))
                {
                    var handler = Activated;
                    if (Post != null)
                    {
                        Post(() => handler?.Invoke(this, EventArgs.Empty));
                    }
                    else
                    {
                        handler?.Invoke(this, EventArgs.Empty);
                    }
                }
                _server.Disconnect();
            }
            catch (OperationCanceledException)
            {
                return;
            }
            catch (IOException)
            {
                return;
            }
        }
    }
}
