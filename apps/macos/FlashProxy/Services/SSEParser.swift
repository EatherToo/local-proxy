import Foundation

public struct ServerEvent: Equatable, Sendable {
    public var id: String?
    public var event: String?
    public var data: String

    public init(id: String? = nil, event: String? = nil, data: String) {
        self.id = id
        self.event = event
        self.data = data
    }
}

/// Incremental SSE parser. It does not touch UI or interpret event names.
public struct SSEParser {
    private var leftover: [UInt8] = []
    private var line = ""
    private var heldCR = false
    private var dataLines: [String] = []
    private var eventName: String?
    private var eventID: String?
    private var sawData = false

    public init() {}

    public mutating func feed(_ data: Data) -> [ServerEvent] {
        leftover.append(contentsOf: data)
        let (text, rest) = Self.decodePrefix(leftover)
        leftover = rest
        return consume(text)
    }

    /// Flush a trailing event that never received a blank line, without inventing bytes for a partial UTF-8 sequence.
    public mutating func finish() -> [ServerEvent] {
        leftover.removeAll()
        var events: [ServerEvent] = []
        if heldCR {
            heldCR = false
        }
        if !line.isEmpty {
            events.append(contentsOf: finishLine())
        }
        if sawData {
            events.append(contentsOf: dispatchIfAny())
        }
        return events
    }

    private mutating func consume(_ text: String) -> [ServerEvent] {
        var events: [ServerEvent] = []
        for scalar in text.unicodeScalars {
            if heldCR {
                heldCR = false
                if scalar == "\n" {
                    continue
                }
            }
            if scalar == "\n" || scalar == "\r" {
                events.append(contentsOf: finishLine())
                if scalar == "\r" {
                    heldCR = true
                }
                continue
            }
            line.unicodeScalars.append(scalar)
        }
        return events
    }

    private mutating func finishLine() -> [ServerEvent] {
        let current = line
        line = ""
        if current.isEmpty {
            return dispatchIfAny()
        }
        if current.hasPrefix(":") {
            return []
        }
        let (field, value) = Self.split(current)
        switch field {
        case "data":
            sawData = true
            dataLines.append(value)
        case "event":
            eventName = value
        case "id":
            if !value.contains("\u{0000}") {
                eventID = value
            }
        default:
            break
        }
        return []
    }

    private mutating func dispatchIfAny() -> [ServerEvent] {
        guard sawData else {
            eventName = nil
            dataLines.removeAll()
            return []
        }
        let payload = dataLines.joined(separator: "\n")
        let event = ServerEvent(id: eventID, event: eventName, data: payload)
        sawData = false
        dataLines.removeAll()
        eventName = nil
        guard !payload.isEmpty else { return [] }
        return [event]
    }

    private static func split(_ line: String) -> (String, String) {
        guard let index = line.firstIndex(of: ":") else { return (line, "") }
        let name = String(line[..<index])
        var value = line[line.index(after: index)...]
        if value.first == " " {
            value.removeFirst()
        }
        return (name, String(value))
    }

    private static func decodePrefix(_ bytes: [UInt8]) -> (String, [UInt8]) {
        if bytes.isEmpty { return ("", []) }
        if let text = String(bytes: bytes, encoding: .utf8) {
            return (text, [])
        }
        let maxTrim = min(3, bytes.count)
        guard maxTrim > 0 else { return ("", []) }
        for trim in 1...maxTrim {
            let end = bytes.count - trim
            if let text = String(bytes: bytes[..<end], encoding: .utf8) {
                return (text, Array(bytes[end...]))
            }
        }
        return ("", Array(bytes.dropFirst()))
    }
}
