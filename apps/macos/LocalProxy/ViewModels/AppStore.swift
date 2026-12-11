import Foundation

@MainActor
public final class AppStore {
    public private(set) var state: AppState
    public var onChange: ((AppState) -> Void)? {
        didSet { rebuildObservers() }
    }
    private var observers: [UUID: (AppState) -> Void] = [:]
    private var legacyID: UUID?

    public init(state: AppState = AppState()) {
        self.state = state
    }

    @discardableResult
    public func observe(_ handler: @escaping (AppState) -> Void) -> UUID {
        let id = UUID()
        observers[id] = handler
        return id
    }

    public func removeObserver(_ id: UUID) {
        observers.removeValue(forKey: id)
    }

    private func rebuildObservers() {
        if let legacyID {
            observers.removeValue(forKey: legacyID)
            self.legacyID = nil
        }
        if let onChange {
            let id = UUID()
            legacyID = id
            observers[id] = onChange
        }
    }

    public func dispatch(_ action: AppAction) {
        switch action {
        case let .selectPage(page):
            state.page = page
        case let .connection(phase, stale):
            state.connection = phase
            state.stale = stale
        case let .config(config):
            state.revision = config.revision
            state.enabledA = config.modeA.enabled
            state.enabledB = config.modeB.enabled
        case let .runtime(snapshot):
            state.revision = snapshot.configRevision
            state.phaseA = RuntimePhase(wire: snapshot.modes.a.phase)
            state.phaseB = RuntimePhase(wire: snapshot.modes.b.phase)
            state.enabledA = snapshot.modes.a.enabled
            state.enabledB = snapshot.modes.b.enabled
            state.systemProxyA = SystemProxyState(wire: snapshot.modes.a.systemProxyState)
            state.listenA = snapshot.modes.a.listenAddress
            state.listenB = snapshot.modes.b.listenAddress
            state.certificate = CATrustState(wire: snapshot.certificate.state)
            state.certificateFingerprint = snapshot.certificate.fingerprintSHA256
            state.activeConnections = snapshot.counters.activeConnections
            state.totalRequests = snapshot.counters.totalRequests
            state.kernelVersion = snapshot.kernel.version
            state.stale = false
        case let .certificate(status):
            state.certificate = CATrustState(wire: status.state)
            state.certificateFingerprint = status.fingerprintSHA256
        case let .notice(text):
            state.notice = text
        }
        for handler in observers.values {
            handler(state)
        }
    }
}

public enum AppAction: Equatable, Sendable {
    case selectPage(PageID)
    case connection(ConnectionPhase, stale: Bool)
    case config(ConfigV2)
    case runtime(StateSnapshot)
    case certificate(CertificateStatus)
    case notice(String)
}
