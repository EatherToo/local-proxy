import Foundation

public struct SessionStatus: Equatable, Sendable {
    public var phase: ConnectionPhase
    public var instanceID: String?
    public var cursor: String?
    public var configRevision: UInt64?
    public var draftRetained: Bool
    public var resyncCount: Int
    public var activeSubscriptions: Int
    public var appliedRequestIDs: [String]
    public var discoveryAttempts: Int
    public var lastErrorCode: String?
    public var certificateState: String?

    public init(
        phase: ConnectionPhase,
        instanceID: String? = nil,
        cursor: String? = nil,
        configRevision: UInt64? = nil,
        draftRetained: Bool = false,
        resyncCount: Int = 0,
        activeSubscriptions: Int = 0,
        appliedRequestIDs: [String] = [],
        discoveryAttempts: Int = 0,
        lastErrorCode: String? = nil,
        certificateState: String? = nil
    ) {
        self.phase = phase
        self.instanceID = instanceID
        self.cursor = cursor
        self.configRevision = configRevision
        self.draftRetained = draftRetained
        self.resyncCount = resyncCount
        self.activeSubscriptions = activeSubscriptions
        self.appliedRequestIDs = appliedRequestIDs
        self.discoveryAttempts = discoveryAttempts
        self.lastErrorCode = lastErrorCode
        self.certificateState = certificateState
    }
}

public actor SessionCoordinator {
    private let discovery: any DiscoveryProviding
    private let control: any ControlPlane
    private let events: any EventConnecting
    private let onRuntime: @MainActor (StateSnapshot, SessionDescriptor) -> Void
    private let onCertificate: @MainActor (CertificateStatus) -> Void

    private var phase: ConnectionPhase = .discovering
    private var instanceID: String?
    private var cursor: String?
    private var configRevision: UInt64?
    private var draftRetained = false
    private var resyncCount = 0
    private var activeSubscriptions = 0
    private var appliedRequestIDs: [String] = []
    private var discoveryAttempts = 0
    private var lastErrorCode: String?
    private var certificateState: String?
    private var subscription: EventSubscription?
    private var listenTask: Task<Void, Never>?
    private var listenGeneration = 0
    private var buffered: [EventEnvelope] = []
    private var acceptLive = false
    private var resyncing = false
    private var userStopped = false
    private var latestState: StateSnapshot?
    private var latestConfig: ConfigEnvelope?
    private var descriptor: SessionDescriptor?

    public init(discovery: any DiscoveryProviding, control: any ControlPlane, events: any EventConnecting,
                onRuntime: @escaping @MainActor (StateSnapshot, SessionDescriptor) -> Void = { _, _ in },
                onCertificate: @escaping @MainActor (CertificateStatus) -> Void = { _ in }) {
        self.discovery = discovery
        self.control = control
        self.events = events
        self.onRuntime = onRuntime
        self.onCertificate = onCertificate
    }

    public func status() -> SessionStatus {
        SessionStatus(
            phase: phase,
            instanceID: instanceID,
            cursor: cursor,
            configRevision: configRevision,
            draftRetained: draftRetained,
            resyncCount: resyncCount,
            activeSubscriptions: activeSubscriptions,
            appliedRequestIDs: appliedRequestIDs,
            discoveryAttempts: discoveryAttempts,
            lastErrorCode: lastErrorCode,
            certificateState: certificateState
        )
    }

    public func latestSnapshot() -> StateSnapshot? { latestState }
    public func latestConfiguration() -> ConfigEnvelope? { latestConfig }
    public func currentSession() -> SessionDescriptor? { descriptor }

    public func noteSnapshot(_ snapshot: StateSnapshot) {
        latestState = snapshot
        cursor = snapshot.cursor
        configRevision = snapshot.configRevision
        instanceID = snapshot.instanceID
    }

    public func noteConfiguration(_ envelope: ConfigEnvelope) {
        latestConfig = envelope
        configRevision = envelope.revision
    }

    public func connect() async {
        userStopped = false
        phase = .discovering
        discoveryAttempts += 1
        let session: SessionDescriptor
        do {
            session = try await discovery.discover()
        } catch {
            phase = .unavailable
            lastErrorCode = "discovery_failed"
            return
        }
        if session.protocolVersion != 1 {
            phase = .incompatible
            lastErrorCode = "incompatible"
            return
        }
        await handshake(session, allowAuthRetry: true)
    }

    public func resync() async {
        if resyncing { return }
        resyncing = true
        defer { resyncing = false }
        resyncCount += 1
        phase = .reconnecting
        acceptLive = false
        let session: SessionDescriptor
        do {
            discoveryAttempts += 1
            session = try await discovery.discover()
        } catch {
            phase = .unavailable
            lastErrorCode = "discovery_failed"
            return
        }
        do {
            try await loadSnapshots(session)
            phase = .ready
        } catch let error as ControlFailure where error.status == 401 {
            phase = .unavailable
            lastErrorCode = "unauthorized"
        } catch {
            phase = .unavailable
            lastErrorCode = "resync_failed"
        }
    }

    public func disconnect() {
        userStopped = true
        acceptLive = false
        listenGeneration += 1
        subscription?.cancel()
        subscription = nil
        activeSubscriptions = 0
        listenTask?.cancel()
        listenTask = nil
    }

    public func ingest(_ event: EventEnvelope) async {
        if !acceptLive {
            buffered.append(event)
            return
        }
        await handle(event)
    }

    private func handshake(_ session: SessionDescriptor, allowAuthRetry: Bool) async {
        phase = .connecting
        do {
            let health = try await control.health(session)
            guard health.protocolVersion == 1 else {
                phase = .incompatible
                lastErrorCode = "incompatible"
                return
            }
            guard health.instanceID == session.instanceID else {
                draftRetained = true
                phase = .unavailable
                lastErrorCode = "instance_mismatch"
                return
            }
        instanceID = health.instanceID
        descriptor = session
        try await loadSnapshots(session)
            phase = .ready
        } catch let error as ControlFailure where error.status == 401 {
            guard allowAuthRetry else {
                phase = .unavailable
                lastErrorCode = "unauthorized"
                return
            }
            do {
                discoveryAttempts += 1
                let refreshed = try await discovery.discover()
                await handshake(refreshed, allowAuthRetry: false)
            } catch {
                phase = .unavailable
                lastErrorCode = "unauthorized"
            }
        } catch {
            phase = .unavailable
            lastErrorCode = "connect_failed"
        }
    }

    private func loadSnapshots(_ session: SessionDescriptor) async throws {
        descriptor = session
        let state = try await control.state(session)
        var cfg = try await control.config(session)
        if cfg.revision != state.configRevision || cfg.config.revision != state.configRevision {
            cfg = try await control.config(session)
        }
        let cert = try await control.certificate(session)
        let requests = try await control.requests(session, limit: 50)
        _ = try await control.logs(session, limit: 200)
        latestState = state
        latestConfig = cfg
        certificateState = cert.state
        cursor = state.cursor
        configRevision = state.configRevision
        instanceID = state.instanceID
        appliedRequestIDs = requests.items.map(\.requestID)
        await onRuntime(state, session)
        openEvents(session, after: state.cursor)
        await replay(requestCursor: requests.cursor, stateCursor: state.cursor)
        acceptLive = true
    }

    private func openEvents(_ session: SessionDescriptor, after cursor: String) {
        listenGeneration += 1
        let generation = listenGeneration
        subscription?.cancel()
        subscription = nil
        let opened = events.open(session: session, after: cursor)
        subscription = opened
        activeSubscriptions = 1
        let stream = opened.stream
        listenTask?.cancel()
        listenTask = Task {
            for await event in stream {
                await self.ingest(event)
            }
            await self.streamEnded(generation: generation)
        }
    }

    private func streamEnded(generation: Int) async {
        guard generation == listenGeneration, !userStopped, phase == .ready else { return }
        await resync()
    }

    private func replay(requestCursor: String, stateCursor: String) async {
        let pending = buffered
        buffered.removeAll()
        for event in pending {
            if event.knownType == .requestUpdated {
                guard EventCursor.isAfter(event.id, cursor: requestCursor) else { continue }
            } else if event.knownType != .resyncRequired {
                guard EventCursor.isAfter(event.id, cursor: stateCursor) else { continue }
            }
            await handle(event)
        }
    }

    private func handle(_ event: EventEnvelope) async {
        if let instanceID, event.instanceID != instanceID {
            draftRetained = true
            cursor = nil
            await resync()
            return
        }
        switch event.knownType {
        case .resyncRequired:
            await resync()
        case .requestUpdated:
            if let id = requestID(from: event.data), !appliedRequestIDs.contains(id) {
                appliedRequestIDs.append(id)
            } else if let id = requestID(from: event.data) {
                _ = id
            }
        case .stateChanged:
            if let raw = event.data["state"],
               let data = try? ControlJSON.encoder.encode(raw),
               let snapshot = try? ControlJSON.decoder.decode(StateSnapshot.self, from: data) {
                latestState = snapshot
                cursor = snapshot.cursor
                configRevision = snapshot.configRevision
                if let descriptor { await onRuntime(snapshot, descriptor) }
            }
        case .certificateChanged:
            if let state = event.data["status"]?["state"]?.stringValue ?? event.data["state"]?.stringValue {
                certificateState = state
                if let data = try? ControlJSON.encoder.encode(event.data["status"] ?? event.data),
                   let cert = try? ControlJSON.decoder.decode(CertificateStatus.self, from: data) {
                    await onCertificate(cert)
                }
            }
        case .configApplied:
            if case let .number(value) = event.data["revision"] {
                configRevision = UInt64(value)
            }
        case .unknown:
            break
        default:
            break
        }
    }

    private func requestID(from data: JSONValue) -> String? {
        if let direct = data["request_id"]?.stringValue { return direct }
        return data["request"]?["request_id"]?.stringValue
    }
}
