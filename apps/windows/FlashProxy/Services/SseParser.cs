using System.Text;

namespace FlashProxy.Services;

public sealed record ServerEvent(string? Id, string? Event, string Data);

/// <summary>Incremental SSE parser. Unknown event names are preserved and do not stop the stream.</summary>
public sealed class SseParser
{
    private List<byte> _leftover = new();
    private readonly StringBuilder _line = new();
    private bool _heldCr;
    private readonly List<string> _dataLines = new();
    private string? _eventName;
    private string? _eventId;
    private bool _sawData;

    public IReadOnlyList<ServerEvent> Feed(ReadOnlySpan<byte> chunk)
    {
        if (!chunk.IsEmpty)
        {
            foreach (var b in chunk)
            {
                _leftover.Add(b);
            }
        }
        var (text, rest) = DecodePrefix(_leftover);
        _leftover = rest;
        return Consume(text);
    }

    public IReadOnlyList<ServerEvent> Complete()
    {
        _leftover.Clear();
        var events = new List<ServerEvent>();
        _heldCr = false;
        if (_line.Length > 0)
        {
            events.AddRange(FinishLine());
        }
        if (_sawData)
        {
            events.AddRange(DispatchIfAny());
        }
        return events;
    }

    private List<ServerEvent> Consume(string text)
    {
        var events = new List<ServerEvent>();
        foreach (var ch in text)
        {
            if (_heldCr)
            {
                _heldCr = false;
                if (ch == '\n')
                {
                    continue;
                }
            }
            if (ch == '\n' || ch == '\r')
            {
                events.AddRange(FinishLine());
                if (ch == '\r')
                {
                    _heldCr = true;
                }
                continue;
            }
            _line.Append(ch);
        }
        return events;
    }

    private List<ServerEvent> FinishLine()
    {
        var current = _line.ToString();
        _line.Clear();
        if (current.Length == 0)
        {
            return DispatchIfAny();
        }
        if (current.StartsWith(':'))
        {
            return new List<ServerEvent>();
        }
        var (field, value) = Split(current);
        switch (field)
        {
            case "data":
                _sawData = true;
                _dataLines.Add(value);
                break;
            case "event":
                _eventName = value;
                break;
            case "id":
                if (!value.Contains('\0'))
                {
                    _eventId = value;
                }
                break;
        }
        return new List<ServerEvent>();
    }

    private List<ServerEvent> DispatchIfAny()
    {
        if (!_sawData)
        {
            _eventName = null;
            _dataLines.Clear();
            return new List<ServerEvent>();
        }
        var payload = string.Join("\n", _dataLines);
        var ev = new ServerEvent(_eventId, _eventName, payload);
        _sawData = false;
        _dataLines.Clear();
        _eventName = null;
        if (payload.Length == 0)
        {
            return new List<ServerEvent>();
        }
        return new List<ServerEvent> { ev };
    }

    private static (string Field, string Value) Split(string line)
    {
        var index = line.IndexOf(':');
        if (index < 0)
        {
            return (line, "");
        }
        var name = line[..index];
        var value = line[(index + 1)..];
        if (value.StartsWith(' '))
        {
            value = value[1..];
        }
        return (name, value);
    }

    private static (string Text, List<byte> Remaining) DecodePrefix(List<byte> bytes)
    {
        if (bytes.Count == 0)
        {
            return ("", new List<byte>());
        }
        var utf8 = new UTF8Encoding(encoderShouldEmitUTF8Identifier: false, throwOnInvalidBytes: true);
        try
        {
            return (utf8.GetString(bytes.ToArray()), new List<byte>());
        }
        catch (DecoderFallbackException)
        {
        }
        var maxTrim = Math.Min(3, bytes.Count);
        for (var trim = 1; trim <= maxTrim; trim++)
        {
            var end = bytes.Count - trim;
            try
            {
                var text = end == 0 ? "" : utf8.GetString(bytes.GetRange(0, end).ToArray());
                return (text, bytes.GetRange(end, bytes.Count - end));
            }
            catch (DecoderFallbackException)
            {
            }
            catch (ArgumentException)
            {
            }
        }
        return ("", bytes.GetRange(1, bytes.Count - 1));
    }
}
