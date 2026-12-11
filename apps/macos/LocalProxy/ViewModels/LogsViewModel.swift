import Foundation

@MainActor
public final class LogsViewModel {
    public static let maxRows = 1000
    public private(set) var records: [LogRecord] = []
    public private(set) var following = true
    public private(set) var pendingNew = 0
    public private(set) var generation: UInt64 = 0
    public private(set) var stale = false
    public var onChange: (() -> Void)?
    public var clearHandler: (() async -> Bool)?

    public init() {}

    public func replace(_ items: [LogRecord], generation: UInt64) {
        self.generation = generation
        records = Array(items.suffix(Self.maxRows))
        pendingNew = 0
        stale = false
        onChange?()
    }

    public func append(_ record: LogRecord) {
        guard record.generation == 0 || record.generation >= generation else { return }
        if record.generation > generation {
            generation = record.generation
        }
        records.append(record)
        if records.count > Self.maxRows {
            records.removeFirst(records.count - Self.maxRows)
        }
        if following {
            pendingNew = 0
        } else {
            pendingNew += 1
        }
        onChange?()
    }

    public func setFollowing(_ value: Bool) {
        following = value
        if value { pendingNew = 0 }
        onChange?()
    }

    public func markStale() {
        stale = true
        onChange?()
    }

    public func clear() async {
        let ok = await clearHandler?() ?? false
        guard ok else { return }
        records.removeAll()
        pendingNew = 0
        onChange?()
    }

    public func cleared(generation: UInt64) {
        self.generation = generation
        records.removeAll()
        pendingNew = 0
        onChange?()
    }
}
