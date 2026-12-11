using LocalProxy.Models;
using LocalProxy.Services;

namespace LocalProxy.ViewModels;

public sealed class LogsViewModel : Observable
{
    public const int MaxRows = 1000;
    public bool IsFollowing { get; set; } = true;
    public int PendingNew { get; private set; }
    public bool Stale { get; private set; }
    public IReadOnlyList<LogRecord> Records => _records;
    private readonly List<LogRecord> _records = new();
    private ulong _generation;

    public void Append(LogRecord record)
    {
        if (record.Generation > 0 && record.Generation < _generation)
        {
            return;
        }
        if (record.Generation > _generation)
        {
            _generation = record.Generation;
        }
        _records.Add(record);
        if (_records.Count > MaxRows)
        {
            _records.RemoveRange(0, _records.Count - MaxRows);
        }
        if (IsFollowing) PendingNew = 0; else PendingNew++;
        Raise(nameof(Records));
    }

    public async Task<bool> ClearAsync(CommandQueue queue, CancellationToken cancellationToken = default)
    {
        var outcome = await queue.ExecuteAsync(new Command(CommandKind.ClearLogs, "logs"), cancellationToken).ConfigureAwait(false);
        if (outcome.Kind != OutcomeKind.Succeeded)
        {
            return false;
        }
        _records.Clear();
        PendingNew = 0;
        Raise(nameof(Records));
        return true;
    }

    public void Cleared(ulong generation)
    {
        _generation = generation;
        _records.Clear();
        PendingNew = 0;
        Raise(nameof(Records));
    }
}
