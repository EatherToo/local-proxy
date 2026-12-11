using FlashProxy.Services;
using Xunit;

namespace FlashProxy.Tests;

public class DiagnosticRangeTests
{
    [Fact]
    public void ChineseCodePointMapsToUtf16()
    {
        var span = DiagnosticRange.Span("中文", 1, 2, 3);
        Assert.Equal(new Utf16Span(1, 1, false), span);
    }

    [Fact]
    public void EmojiUsesScalarNotGrapheme()
    {
        var span = DiagnosticRange.Span("a😀b", 1, 2, 3);
        Assert.Equal(1, span.Location);
        Assert.Equal(2, span.Length);
        Assert.False(span.DegradedToLine);
    }

    [Fact]
    public void CombiningCharacterIsTwoScalars()
    {
        var text = "e\u0301x";
        var span = DiagnosticRange.Span(text, 1, 1, 3);
        Assert.Equal(0, span.Location);
        Assert.Equal(2, span.Length);
        Assert.True(text.Length > span.Length);
    }

    [Fact]
    public void ZwjSequenceCountsScalars()
    {
        var text = "\U0001F468\u200D\U0001F469";
        var span = DiagnosticRange.Span(text, 1, 1, 2);
        Assert.Equal(2, span.Length);
        Assert.True(span.Length < text.Length);
    }

    [Fact]
    public void CrlfLineAndExclusiveEnd()
    {
        Assert.Equal(new Utf16Span(4, 1, false), DiagnosticRange.Span("ab\r\ncd", 2, 1, 2));
        Assert.Equal(new Utf16Span(0, 2, false), DiagnosticRange.Span("abcd", 1, 1, 3));
    }

    [Fact]
    public void TabAndOutOfRange()
    {
        Assert.Equal(new Utf16Span(1, 1, false), DiagnosticRange.Span("a\tb", 1, 2, 3));
        Assert.Equal(new Utf16Span(0, 2, true), DiagnosticRange.Span("ab", 1, 1, 99));
        var missing = DiagnosticRange.Span("ab", 4, 1, 2);
        Assert.True(missing.DegradedToLine);
        Assert.Equal(0, missing.Length);
    }

    [Fact]
    public void LoopbackPortRewriteSkipsComments()
    {
        var text = "# 127.0.0.1:7890 stay\nhttps://ex.com  127.0.0.1:7890/x\n";
        var (rewritten, affected) = DiagnosticRange.ReplaceLoopbackPort(text, 7890, 7900);
        Assert.Equal(1, affected);
        Assert.Contains("# 127.0.0.1:7890 stay", rewritten);
        Assert.Contains("127.0.0.1:7900/x", rewritten);
    }

    [Theory]
    [InlineData("\uFEFF  https://例子.test\tLOCALHOST:010087/api  \r\n", "\uFEFF  https://例子.test\tLOCALHOST:12000/api  \r\n", 1)]
    [InlineData("127.0.0.1:10087  127.0.0.1:10087\r\n", "127.0.0.1:10087  127.0.0.1:12000\r\n", 1)]
    [InlineData("https://[::1]:10087\tlocalhost:10087/", "https://[::1]:10087\tlocalhost:12000/", 1)]
    [InlineData("127.0.0.1:10087 localhost:10088", null, 0)]
    [InlineData("up.test:2  127.0.0.1:100870/x", null, 0)]
    [InlineData("up.test:2  http://127.0.0.1:10087/api", null, 0)]
    [InlineData("up.test:2  127.0.0.1:10087/x # 127.0.0.1:10087", null, 0)]
    [InlineData("up.test:2  127.0.0.1:10087/../x", null, 0)]
    [InlineData("up.test:2  127.0.0.1:10087/x?tag=1", null, 0)]
    [InlineData("https://up.test/path  127.0.0.1:10087/x", null, 0)]
    [InlineData("broken  127.0.0.1:10087", null, 0)]
    [InlineData("127.0.0.1:10087", null, 0)]
    public void PortRewriteOnlyChangesParsedEntryPort(string input, string? expected, int count) =>
        Assert.Equal((expected ?? input, count), DiagnosticRange.ReplaceLoopbackPort(input, 10087, 12000));
}
