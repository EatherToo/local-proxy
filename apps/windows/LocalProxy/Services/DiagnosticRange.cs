using System.Globalization;
using System.Text;
using System.Text.RegularExpressions;

namespace LocalProxy.Services;

public readonly record struct Utf16Span(int Location, int Length, bool DegradedToLine);

/// <summary>
/// Maps 1-based Unicode scalar columns to UTF-16 ranges. endColumn is exclusive.
/// </summary>
public static class DiagnosticRange
{
    public static Utf16Span Span(string text, int line, int column, int endColumn)
    {
        var lines = MapLines(text);
        if (line < 1 || line > lines.Count)
        {
            return new Utf16Span(0, 0, true);
        }
        var item = lines[line - 1];
        var start = Boundary(item.Content, column);
        var end = Boundary(item.Content, endColumn);
        if (!start.Valid || !end.Valid || end.Offset < start.Offset)
        {
            return new Utf16Span(item.Utf16Start, item.ContentUtf16, true);
        }
        return new Utf16Span(item.Utf16Start + start.Offset, end.Offset - start.Offset, false);
    }

    public static (string Text, int Affected) ReplaceLoopbackPort(string text, int oldPort, int newPort)
    {
        if (oldPort == newPort) return (text, 0);
        var replacement = newPort.ToString(CultureInfo.InvariantCulture);
        var affected = 0;
        var output = new StringBuilder(text.Length);
        var start = text.StartsWith('\uFEFF') ? 1 : 0;
        output.Append(text, 0, start);
        while (start < text.Length)
        {
            var end = text.IndexOfAny(['\r', '\n'], start);
            if (end < 0) end = text.Length;
            var line = text[start..end];
            var match = EntryLine.Match(line);
            var port = match.Groups["port"];
            var prefix = match.Groups["prefix"].Value;
            if (match.Success && ushort.TryParse(port.Value, NumberStyles.None, CultureInfo.InvariantCulture, out var number)
                && number == oldPort && !prefix.Contains("//") && !prefix.Split('/').Any(s => s is "." or "..")
                && IsBackendOrigin(match.Groups["backend"].Value))
            {
                output.Append(line, 0, port.Index).Append(replacement).Append(line.AsSpan(port.Index + port.Length));
                affected++;
            }
            else output.Append(line);
            start = end;
            while (start < text.Length && text[start] is '\r' or '\n') output.Append(text[start++]);
        }
        return (affected == 0 ? text : output.ToString(), affected);
    }

    // Locate the port inside token 2 only. The kernel's /validate remains the authority.
    private static readonly Regex EntryLine = new(
        @"\A[ \t]*(?<backend>[^#\s]+)[ \t]+(?:127\.0\.0\.1|(?i:localhost)):(?<port>[0-9]+)(?<prefix>/[a-zA-Z0-9._~/-]*)?[ \t]*\z",
        RegexOptions.CultureInvariant | RegexOptions.NonBacktracking);

    private static bool IsBackendOrigin(string token)
    {
        var scheme = token.IndexOf("://", StringComparison.Ordinal);
        string authority = scheme < 0 ? token : token[(scheme + 3)..];
        if (scheme >= 0 && authority.EndsWith('/')) authority = authority[..^1];
        if (authority.Length == 0 || authority.IndexOfAny(['/', '\\', '@', '%', '?', '#']) >= 0
            || authority.EndsWith(':')) return false;
        if (scheme < 0 && (!authority.Contains(':') || authority.EndsWith(']'))) return false;
        return Uri.TryCreate(scheme < 0 ? "http://" + token : token, UriKind.Absolute, out var uri)
            && uri.Scheme is "http" or "https" && uri.Host.Length > 0 && uri.Port is > 0 and <= 65535;
    }

    private readonly record struct LineMap(int Utf16Start, int ContentUtf16, string Content);

    private static List<LineMap> MapLines(string text)
    {
        var lines = new List<LineMap>();
        var content = new StringBuilder();
        var contentUtf16 = 0;
        var lineStart = 0;
        var cursor = 0;
        var runes = text.EnumerateRunes().ToArray();
        for (var i = 0; i < runes.Length; i++)
        {
            var scalar = runes[i];
            if (scalar.Value == '\r' || scalar.Value == '\n')
            {
                var width = scalar.Utf16SequenceLength;
                if (scalar.Value == '\r' && i + 1 < runes.Length && runes[i + 1].Value == '\n')
                {
                    width += runes[i + 1].Utf16SequenceLength;
                    i++;
                }
                lines.Add(new LineMap(lineStart, contentUtf16, content.ToString()));
                cursor += width;
                lineStart = cursor;
                content.Clear();
                contentUtf16 = 0;
            }
            else
            {
                var width = scalar.Utf16SequenceLength;
                content.Append(scalar.ToString());
                contentUtf16 += width;
                cursor += width;
            }
        }
        lines.Add(new LineMap(lineStart, contentUtf16, content.ToString()));
        return lines;
    }

    private static (int Offset, bool Valid) Boundary(string line, int column)
    {
        if (column < 1)
        {
            return (0, false);
        }
        var seen = 1;
        var utf16 = 0;
        foreach (var scalar in line.EnumerateRunes())
        {
            if (seen == column)
            {
                return (utf16, true);
            }
            utf16 += scalar.Utf16SequenceLength;
            seen++;
        }
        if (column == seen)
        {
            return (utf16, true);
        }
        return (utf16, false);
    }

}
