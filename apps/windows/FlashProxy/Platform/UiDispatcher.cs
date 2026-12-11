using Microsoft.UI.Dispatching;

namespace FlashProxy.Platform;

public sealed class UiDispatcher
{
    private readonly DispatcherQueue _queue;

    public UiDispatcher(DispatcherQueue queue)
    {
        _queue = queue ?? throw new ArgumentNullException(nameof(queue));
    }

    public static UiDispatcher ForCurrentThread()
    {
        var queue = DispatcherQueue.GetForCurrentThread()
            ?? throw new InvalidOperationException("no_dispatcher");
        return new UiDispatcher(queue);
    }

    public void Post(Action action) => TryPost(action);

    public bool TryPost(Action action)
    {
        if (_queue.HasThreadAccess)
        {
            action();
            return true;
        }
        return _queue.TryEnqueue(() => action());
    }

    public Task InvokeAsync(Func<Task> action)
    {
        var done = new TaskCompletionSource();
        if (!TryPost(async () =>
        {
            try
            {
                await action().ConfigureAwait(true);
                done.TrySetResult();
            }
            catch (Exception ex)
            {
                done.TrySetException(ex);
            }
        }))
        {
            done.TrySetException(new InvalidOperationException("dispatcher_gone"));
        }
        return done.Task;
    }
}
