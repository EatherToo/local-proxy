import Foundation

@MainActor
public final class RuntimeViewModel {
    public static let maxRows = 200
    public private(set) var phaseA: RuntimePhase = .unknown
    public private(set) var phaseB: RuntimePhase = .unknown
    public private(set) var listenA: String?
    public private(set) var listenB: String?
    public private(set) var systemProxyA: SystemProxyState = .unknown
    public private(set) var activeConnections = 0
    public private(set) var totalRequests = 0
    public private(set) var requests: [RequestMeta] = []
    public private(set) var stale = false
    public var onChange: (() -> Void)?

    public init() {}

    public func consume(snapshot: StateSnapshot) {
        phaseA = RuntimePhase(wire: snapshot.modes.a.phase)
        phaseB = RuntimePhase(wire: snapshot.modes.b.phase)
        listenA = snapshot.modes.a.listenAddress
        listenB = snapshot.modes.b.listenAddress
        systemProxyA = SystemProxyState(wire: snapshot.modes.a.systemProxyState)
        activeConnections = snapshot.counters.activeConnections
        totalRequests = snapshot.counters.totalRequests
        stale = false
        onChange?()
    }

    public func consume(modePair: ModePair) {
        phaseA = RuntimePhase(wire: modePair.a.phase)
        phaseB = RuntimePhase(wire: modePair.b.phase)
        listenA = modePair.a.listenAddress
        listenB = modePair.b.listenAddress
        systemProxyA = SystemProxyState(wire: modePair.a.systemProxyState)
        stale = false
        onChange?()
    }

    public func replace(requests items: [RequestMeta]) {
        requests = Array(items.suffix(Self.maxRows))
        onChange?()
    }

    public func consume(request: RequestMeta) {
        if let index = requests.firstIndex(where: { $0.requestID == request.requestID }) {
            requests[index] = request
        } else {
            requests.append(request)
            if requests.count > Self.maxRows {
                requests.removeFirst(requests.count - Self.maxRows)
            }
        }
        onChange?()
    }

    public func markStale() {
        stale = true
        onChange?()
    }
}
