using System.Text;
using LocalProxy.Services;
using Xunit;

namespace LocalProxy.Tests;

public class SseParserTests
{
    [Fact]
    public void MultiEventStreamPreservesOrderAndJoinsData()
    {
        var parser = new SseParser();
        var events = new List<ServerEvent>();
        events.AddRange(parser.Feed(Encoding.UTF8.GetBytes(Sample())));
        events.AddRange(parser.Complete());
        Assert.Equal(3, events.Count);
        Assert.Equal("state.changed", events[0].Event);
        Assert.Equal("inst:1", events[0].Id);
        Assert.Equal("{\"n\":1}", events[0].Data);
        Assert.Equal("log.appended", events[1].Event);
        Assert.Equal("hello\nworld", events[1].Data);
        Assert.Equal("not.a.known.type", events[2].Event);
        Assert.Equal("tail", events[2].Data);
    }

    [Fact]
    public void ByteChunksMatchWholeBuffer()
    {
        var payload = Encoding.UTF8.GetBytes(Sample());
        var whole = new SseParser();
        var expected = new List<ServerEvent>();
        expected.AddRange(whole.Feed(payload));
        expected.AddRange(whole.Complete());

        var chunked = new SseParser();
        var actual = new List<ServerEvent>();
        foreach (var b in payload)
        {
            actual.AddRange(chunked.Feed(new[] { b }));
        }
        actual.AddRange(chunked.Complete());
        Assert.Equal(expected, actual);
    }

    [Fact]
    public void CrlfAndSplitCarriageReturn()
    {
        var crlf = Sample().Replace("\n", "\r\n");
        var parser = new SseParser();
        var events = new List<ServerEvent>();
        events.AddRange(parser.Feed(Encoding.UTF8.GetBytes(crlf)));
        events.AddRange(parser.Complete());
        Assert.Equal(3, events.Count);
        Assert.Equal("hello\nworld", events[1].Data);

        var marker = Encoding.UTF8.GetBytes("data: {\"n\":1}\r\n\r\n");
        var prefixCount = Encoding.UTF8.GetBytes("data: {\"n\":1}\r").Length;
        var split = new SseParser();
        Assert.Empty(split.Feed(marker.AsSpan(0, prefixCount)));
        var tail = new List<ServerEvent>();
        tail.AddRange(split.Feed(marker.AsSpan(prefixCount)));
        tail.AddRange(split.Complete());
        Assert.Single(tail);
        Assert.Equal("{\"n\":1}", tail[0].Data);
    }

    [Fact]
    public void HalfUtf8SequenceIsHeld()
    {
        var parser = new SseParser();
        var first = new List<byte>();
        first.AddRange(Encoding.UTF8.GetBytes("data: "));
        first.Add(0xE4);
        first.Add(0xB8);
        Assert.Empty(parser.Feed(first.ToArray()));
        var second = new List<byte> { 0xAD };
        second.AddRange(Encoding.UTF8.GetBytes("\n\n"));
        var events = parser.Feed(second.ToArray());
        Assert.Single(events);
        Assert.Equal("中", events[0].Data);
    }

    [Fact]
    public void EofFlushesEventWithoutBlankLine()
    {
        var parser = new SseParser();
        Assert.Empty(parser.Feed(Encoding.UTF8.GetBytes("event: log.appended\ndata: last")));
        var events = parser.Complete();
        Assert.Single(events);
        Assert.Equal("log.appended", events[0].Event);
        Assert.Equal("last", events[0].Data);
    }

    [Fact]
    public void CommentAndDataLessEventAreSkipped()
    {
        var text = "event: ping\n\n: keep-alive\n\nevent: log.appended\ndata: x\n\n";
        var parser = new SseParser();
        var events = parser.Feed(Encoding.UTF8.GetBytes(text));
        Assert.Single(events);
        Assert.Equal("x", events[0].Data);
    }

    [Fact]
    public void UnknownEventEnvelopeDecodes()
    {
        var raw = """
        {"id":"boot:1","instance_id":"boot","type":"future.event","time":"2026-12-10T00:00:00Z","config_revision":3,"data":{"x":1}}
        """;
        var ev = System.Text.Json.JsonSerializer.Deserialize<Models.EventEnvelope>(raw, Models.ControlJson.Options);
        Assert.NotNull(ev);
        Assert.Equal(Models.KnownEventType.Unknown, ev!.KnownType);
        Assert.Equal(3UL, ev.ConfigRevision);
    }

    private static string Sample() => string.Join('\n', new[]
    {
        "id: inst:1",
        "event: state.changed",
        "data: {\"n\":1}",
        "",
        "event: log.appended",
        "data: hello",
        "data: world",
        "",
        ": heartbeat",
        "",
        "event: not.a.known.type",
        "data: tail",
        "",
    });
}
