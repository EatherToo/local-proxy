import XCTest
import FlashProxyKit

final class DiagnosticRangeTests: XCTestCase {
    func testChineseCodePointMapsToUTF16() {
        let span = DiagnosticRange.span(in: "中文", line: 1, column: 2, endColumn: 3)
        XCTAssertEqual(span, UTF16Span(location: 1, length: 1, degradedToLine: false))
    }

    func testEmojiUsesScalarNotGrapheme() {
        let span = DiagnosticRange.span(in: "a😀b", line: 1, column: 2, endColumn: 3)
        XCTAssertEqual(span.location, 1)
        XCTAssertEqual(span.length, 2)
        XCTAssertFalse(span.degradedToLine)
    }

    func testCombiningCharacterIsTwoScalars() {
        let text = "e\u{0301}x"
        let span = DiagnosticRange.span(in: text, line: 1, column: 1, endColumn: 3)
        XCTAssertEqual(span.location, 0)
        XCTAssertEqual(span.length, 2)
        XCTAssertGreaterThan(text.utf16.count, span.length)
    }

    func testZWJSequenceCountsScalars() {
        let text = "\u{1F468}\u{200D}\u{1F469}"
        let span = DiagnosticRange.span(in: text, line: 1, column: 1, endColumn: 2)
        XCTAssertEqual(span.length, 2)
        XCTAssertLessThan(span.length, text.utf16.count)
    }

    func testCRLFLineAndExclusiveEnd() {
        let second = DiagnosticRange.span(in: "ab\r\ncd", line: 2, column: 1, endColumn: 2)
        XCTAssertEqual(second, UTF16Span(location: 4, length: 1, degradedToLine: false))
        let exclusive = DiagnosticRange.span(in: "abcd", line: 1, column: 1, endColumn: 3)
        XCTAssertEqual(exclusive, UTF16Span(location: 0, length: 2, degradedToLine: false))
    }

    func testTabAndOutOfRange() {
        let tab = DiagnosticRange.span(in: "a\tb", line: 1, column: 2, endColumn: 3)
        XCTAssertEqual(tab, UTF16Span(location: 1, length: 1, degradedToLine: false))
        let wide = DiagnosticRange.span(in: "ab", line: 1, column: 1, endColumn: 99)
        XCTAssertEqual(wide, UTF16Span(location: 0, length: 2, degradedToLine: true))
        let missing = DiagnosticRange.span(in: "ab", line: 4, column: 1, endColumn: 2)
        XCTAssertTrue(missing.degradedToLine)
        XCTAssertEqual(missing.length, 0)
    }

    func testLoopbackPortRewriteSkipsComments() {
        let text = "# 127.0.0.1:7890 stay\nhttps://ex.com  127.0.0.1:7890/x\n"
        let result = DiagnosticRange.replaceLoopbackPort(in: text, from: 7890, to: 7900)
        XCTAssertEqual(result.affected, 1)
        XCTAssertTrue(result.text.contains("# 127.0.0.1:7890 stay"))
        XCTAssertTrue(result.text.contains("127.0.0.1:7900/x"))
    }
}
