import Foundation

public struct UTF16Span: Equatable, Sendable {
    public var location: Int
    public var length: Int
    public var degradedToLine: Bool

    public init(location: Int, length: Int, degradedToLine: Bool) {
        self.location = location
        self.length = length
        self.degradedToLine = degradedToLine
    }

    public var nsRange: NSRange { NSRange(location: location, length: length) }
}

/// Maps 1-based Unicode scalar columns onto UTF-16 ranges.
/// `endColumn` is exclusive. Grapheme clusters are not used as columns.
public enum DiagnosticRange {
    public static func span(in text: String, line: Int, column: Int, endColumn: Int) -> UTF16Span {
        lookup(in: text)(line, column, endColumn)
    }

    /// Resolve a batch against one immutable draft without rebuilding the
    /// document's entire UTF-16 line map for every diagnostic.
    static func lookup(in text: String) -> (_ line: Int, _ column: Int, _ endColumn: Int) -> UTF16Span {
        let lines = mapLines(text)
        return { span(in: lines, line: $0, column: $1, endColumn: $2) }
    }

    private static func span(in lines: [LineMap], line: Int, column: Int, endColumn: Int) -> UTF16Span {
        guard line >= 1, line <= lines.count else {
            return UTF16Span(location: 0, length: 0, degradedToLine: true)
        }
        let item = lines[line - 1]
        let start = boundary(in: item.content, column: column)
        let end = boundary(in: item.content, column: endColumn)
        if !start.valid || !end.valid || end.offset < start.offset {
            return UTF16Span(location: item.utf16Start, length: item.contentUTF16, degradedToLine: true)
        }
        return UTF16Span(
            location: item.utf16Start + start.offset,
            length: end.offset - start.offset,
            degradedToLine: false
        )
    }

    /// Edit only the decimal port span in the second token of a B rule. Keep
    /// original host spelling, backend, whitespace, comments and line endings.
    public static func replaceLoopbackPort(in text: String, from oldPort: Int, to newPort: Int) -> (text: String, affected: Int) {
        guard oldPort != newPort else { return (text, 0) }
        var cursor = text.startIndex
        var affected = 0
        var output = ""
        for raw in text.split(whereSeparator: { $0 == "\n" || $0 == "\r" || $0 == "\r\n" }) {
            let line = raw.startIndex == text.startIndex && raw.first == "\u{FEFF}" ? raw.dropFirst() : raw
            guard line.utf8.count <= 8 * 1024, !line.drop(while: \.isWhitespace).hasPrefix("#") else { continue }
            let fields = line.split(maxSplits: 2, whereSeparator: { $0 == " " || $0 == "\t" })
            guard fields.count == 2,
                  let digits = entryPort(in: fields[1]), Int(digits) == oldPort else { continue }
            output += text[cursor..<digits.startIndex]
            output += String(newPort)
            cursor = digits.endIndex
            affected += 1
        }
        guard affected != 0 else { return (text, 0) }
        output += text[cursor...]
        return (output, affected)
    }

    private static func entryPort(in entry: Substring) -> Substring? {
        let hostPort = entry.prefix { $0 != "/" }
        guard let colon = hostPort.firstIndex(of: ":") else { return nil }
        let host = hostPort[..<colon].lowercased()
        guard host == "localhost" || host == "127.0.0.1" else { return nil }
        let digits = hostPort[hostPort.index(after: colon)...]
        guard !digits.isEmpty, digits.utf8.allSatisfy({ (48...57).contains($0) }) else { return nil }
        let path = entry[hostPort.endIndex...]
        guard !path.contains("//"), path.utf8.allSatisfy({
            (65...90).contains($0) || (97...122).contains($0) || (48...57).contains($0) ||
                [45, 46, 47, 95, 126].contains($0) // - . / _ ~
        }), !path.split(separator: "/").contains(where: { $0 == "." || $0 == ".." }) else { return nil }
        return digits
    }

    private struct LineMap {
        var utf16Start: Int
        var contentUTF16: Int
        var content: String
    }

    private static func mapLines(_ text: String) -> [LineMap] {
        var lines: [LineMap] = []
        var content = ""
        var contentUTF16 = 0
        var lineStart = 0
        var cursor = 0
        let scalars = Array(text.unicodeScalars)
        var index = 0
        while index < scalars.count {
            let scalar = scalars[index]
            if scalar == "\r" || scalar == "\n" {
                var width = utf16Width(scalar)
                if scalar == "\r", index + 1 < scalars.count, scalars[index + 1] == "\n" {
                    width += utf16Width(scalars[index + 1])
                    index += 1
                }
                lines.append(LineMap(utf16Start: lineStart, contentUTF16: contentUTF16, content: content))
                cursor += width
                lineStart = cursor
                content = ""
                contentUTF16 = 0
            } else {
                let width = utf16Width(scalar)
                content.unicodeScalars.append(scalar)
                contentUTF16 += width
                cursor += width
            }
            index += 1
        }
        lines.append(LineMap(utf16Start: lineStart, contentUTF16: contentUTF16, content: content))
        return lines
    }

    private static func boundary(in line: String, column: Int) -> (offset: Int, valid: Bool) {
        if column < 1 { return (0, false) }
        var seen = 1
        var utf16 = 0
        for scalar in line.unicodeScalars {
            if seen == column {
                return (utf16, true)
            }
            utf16 += utf16Width(scalar)
            seen += 1
        }
        if column == seen {
            return (utf16, true)
        }
        return (utf16, false)
    }

    private static func utf16Width(_ scalar: Unicode.Scalar) -> Int {
        scalar.value > 0xFFFF ? 2 : 1
    }

}
