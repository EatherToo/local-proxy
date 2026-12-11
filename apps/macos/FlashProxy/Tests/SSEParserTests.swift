import XCTest
import FlashProxyKit

final class SSEParserTests: XCTestCase {
    func testMultiEventStreamPreservesOrderAndJoinsData() {
        let payload = sampleStream()
        var parser = SSEParser()
        let events = parser.feed(Data(payload.utf8)) + parser.finish()
        XCTAssertEqual(events.count, 3)
        XCTAssertEqual(events[0].event, "state.changed")
        XCTAssertEqual(events[0].id, "inst:1")
        XCTAssertEqual(events[0].data, "{\"n\":1}")
        XCTAssertEqual(events[1].event, "log.appended")
        XCTAssertEqual(events[1].data, "hello\nworld")
        XCTAssertEqual(events[1].id, "inst:1")
        XCTAssertEqual(events[2].event, "not.a.known.type")
        XCTAssertEqual(events[2].data, "tail")
    }

    func testByteChunksMatchWholeBuffer() {
        let payload = Data(sampleStream().utf8)
        var whole = SSEParser()
        let expected = whole.feed(payload) + whole.finish()
        var chunked = SSEParser()
        var actual: [ServerEvent] = []
        for byte in payload {
            actual.append(contentsOf: chunked.feed(Data([byte])))
        }
        actual.append(contentsOf: chunked.finish())
        XCTAssertEqual(actual, expected)
        XCTAssertEqual(actual.map(\.event), ["state.changed", "log.appended", "not.a.known.type"])
    }

    func testCRLFAndSplitCarriageReturn() {
        let lf = sampleStream()
        let crlf = lf.replacingOccurrences(of: "\n", with: "\r\n")
        var parser = SSEParser()
        let events = parser.feed(Data(crlf.utf8)) + parser.finish()
        XCTAssertEqual(events.count, 3)
        XCTAssertEqual(events[1].data, "hello\nworld")

        let marker = Data("data: {\"n\":1}\r\n\r\n".utf8)
        let prefixCount = Data("data: {\"n\":1}\r".utf8).count
        var split = SSEParser()
        let head = split.feed(marker.prefix(prefixCount))
        XCTAssertTrue(head.isEmpty)
        let tail = split.feed(marker.suffix(from: prefixCount)) + split.finish()
        XCTAssertEqual(tail.count, 1)
        XCTAssertEqual(tail[0].data, "{\"n\":1}")
    }

    func testHalfUTF8SequenceIsHeld() {
        var parser = SSEParser()
        var first = Data("data: ".utf8)
        first.append(contentsOf: [0xE4, 0xB8])
        XCTAssertEqual(parser.feed(first), [])
        var second = Data([0xAD])
        second.append(contentsOf: Data("\n\n".utf8))
        let events = parser.feed(second)
        XCTAssertEqual(events.count, 1)
        XCTAssertEqual(events[0].data, "中")
    }

    func testEOFFlushesEventWithoutBlankLine() {
        var parser = SSEParser()
        let partial = Data("event: log.appended\ndata: last".utf8)
        XCTAssertEqual(parser.feed(partial), [])
        let events = parser.finish()
        XCTAssertEqual(events.count, 1)
        XCTAssertEqual(events[0].event, "log.appended")
        XCTAssertEqual(events[0].data, "last")
    }

    func testCommentAndDataLessEventAreSkipped() {
        let text = "event: ping\n\n: keep-alive\n\nevent: log.appended\ndata: x\n\n"
        var parser = SSEParser()
        let events = parser.feed(Data(text.utf8))
        XCTAssertEqual(events.count, 1)
        XCTAssertEqual(events[0].data, "x")
    }

    func testUnknownEventEnvelopeDecodes() throws {
        let raw = """
        {"id":"boot:1","instance_id":"boot","type":"future.event","time":"2026-12-10T00:00:00Z","config_revision":3,"data":{"x":1}}
        """
        let event = try JSONDecoder().decode(EventEnvelope.self, from: Data(raw.utf8))
        XCTAssertEqual(event.knownType, .unknown("future.event"))
        XCTAssertEqual(event.configRevision, 3)
        XCTAssertEqual(event.instanceID, "boot")
    }

    private func sampleStream() -> String {
        [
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
        ].joined(separator: "\n")
    }
}
