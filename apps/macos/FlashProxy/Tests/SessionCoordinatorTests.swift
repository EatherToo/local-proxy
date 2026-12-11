import XCTest
import FlashProxyKit

final class SessionCoordinatorTests: XCTestCase {
    func testUnauthorizedRediscoversOnce() async {
        let discovery = ScriptedDiscovery(results: [
            .success(descriptor(token: "old")),
            .success(descriptor(token: "new")),
        ])
        let plane = ScriptedPlane()
        plane.healthHandler = { session in
            if session.token.value == "old" {
                throw ControlFailure(status: 401, code: "unauthorized")
            }
            return sampleHealth(instance: "inst")
        }
        let events = RecordingConnector()
        let coordinator = SessionCoordinator(discovery: discovery, control: plane, events: events)
        await coordinator.connect()
        let status = await coordinator.status()
        XCTAssertEqual(status.phase, .ready)
        XCTAssertEqual(status.discoveryAttempts, 2)
        XCTAssertEqual(discovery.calls, 2)
        XCTAssertEqual(events.maxActive, 1)
    }

    func testRepeatedUnauthorizedDoesNotLoop() async {
        let discovery = ScriptedDiscovery(results: [
            .success(descriptor(token: "old")),
            .success(descriptor(token: "old")),
            .success(descriptor(token: "new")),
        ])
        let plane = ScriptedPlane()
        plane.healthHandler = { _ in throw ControlFailure(status: 401, code: "unauthorized") }
        let events = RecordingConnector()
        let coordinator = SessionCoordinator(discovery: discovery, control: plane, events: events)
        await coordinator.connect()
        let status = await coordinator.status()
        XCTAssertEqual(status.phase, .unavailable)
        XCTAssertEqual(status.lastErrorCode, "unauthorized")
        XCTAssertEqual(discovery.calls, 2)
        XCTAssertEqual(events.maxActive, 0)
    }

    func testIncompatibleProtocolDoesNotSubscribe() async {
        let discovery = ScriptedDiscovery(results: [.success(descriptor(token: "tok"))])
        let plane = ScriptedPlane()
        plane.healthHandler = { _ in
            HealthData(protocolVersion: 99, kernelVersion: "0", instanceID: "inst", startedAt: "2026-12-10T00:00:00Z")
        }
        let events = RecordingConnector()
        let coordinator = SessionCoordinator(discovery: discovery, control: plane, events: events)
        await coordinator.connect()
        let status = await coordinator.status()
        XCTAssertEqual(status.phase, .incompatible)
        XCTAssertEqual(events.maxActive, 0)
        XCTAssertEqual(events.opened.count, 0)
    }

    func testSnapshotBoundaryDropsEventsAtOrBeforeListCursor() async {
        let discovery = ScriptedDiscovery(results: [.success(descriptor(token: "tok"))])
        let plane = ScriptedPlane()
        let events = RecordingConnector()
        let coordinator = SessionCoordinator(discovery: discovery, control: plane, events: events)
        plane.requestsHandler = { _ in
            await coordinator.ingest(requestEvent(id: "inst:11", requestID: "r11"))
            await coordinator.ingest(requestEvent(id: "inst:12", requestID: "r12"))
            await coordinator.ingest(requestEvent(id: "inst:13", requestID: "r13"))
            return RequestPage(items: [], nextCursor: nil, generation: 1, cursor: "inst:12")
        }
        await coordinator.connect()
        let status = await coordinator.status()
        XCTAssertEqual(status.phase, .ready)
        XCTAssertEqual(status.appliedRequestIDs, ["r13"])
        XCTAssertEqual(status.configRevision, 2)
        XCTAssertEqual(plane.configCalls, 2)
        XCTAssertEqual(events.maxActive, 1)
        XCTAssertEqual(events.opened, ["inst:10"])
    }

    func testInstanceChangeKeepsDraftAndResyncsASingleSubscription() async {
        let discovery = ScriptedDiscovery(results: [.success(descriptor(token: "tok"))])
        let plane = ScriptedPlane()
        let events = RecordingConnector()
        let coordinator = SessionCoordinator(discovery: discovery, control: plane, events: events)
        await coordinator.connect()
        await coordinator.ingest(
            EventEnvelope(
                id: "other:1",
                instanceID: "other",
                type: "state.changed",
                time: "2026-12-10T00:00:00Z",
                configRevision: 2,
                data: .object([:])
            )
        )
        let status = await coordinator.status()
        XCTAssertTrue(status.draftRetained)
        XCTAssertEqual(status.phase, .ready)
        XCTAssertEqual(status.cursor, "inst:10")
        XCTAssertEqual(events.maxActive, 1)
        XCTAssertEqual(events.active, 1)
        XCTAssertEqual(events.opened.count, 2)
        XCTAssertGreaterThanOrEqual(status.resyncCount, 1)
    }

    func testResyncRequiredReplacesTheCursorWithoutStopping() async {
        let discovery = ScriptedDiscovery(results: [.success(descriptor(token: "tok"))])
        let plane = ScriptedPlane()
        let events = RecordingConnector()
        let coordinator = SessionCoordinator(discovery: discovery, control: plane, events: events)
        await coordinator.connect()
        await coordinator.ingest(
            EventEnvelope(
                id: "inst:40",
                instanceID: "inst",
                type: "resync_required",
                time: "2026-12-10T00:00:00Z",
                configRevision: 2,
                data: .object(["reason": .string("expired")])
            )
        )
        let status = await coordinator.status()
        XCTAssertEqual(status.phase, .ready)
        XCTAssertEqual(status.resyncCount, 1)
        XCTAssertEqual(events.maxActive, 1)
        XCTAssertEqual(events.opened.count, 2)
    }

    func testConfigV2UsesSnakeCase() throws {
        let json = """
        {"version":2,"revision":1,"rule_groups":[{"id":"default","name":"Default","enabled":true,"rules_text":"# a\\n"}],"mode_a":{"enabled":false,"inject_cors":true,"system_proxy_enabled":true},"mode_b":{"enabled":true,"inject_cors":false,"local_port":10087},"platform":{"launch_at_login":false}}
        """
        let config = try JSONDecoder().decode(ConfigV2.self, from: Data(json.utf8))
        XCTAssertEqual(config.version, 2)
        XCTAssertEqual(config.revision, 1)
        XCTAssertFalse(config.modeA.enabled)
        XCTAssertTrue(config.modeA.injectCORS)
        XCTAssertFalse(config.modeB.injectCORS)
        XCTAssertEqual(config.modeA.proxyPort, 10088)
        XCTAssertEqual(config.modeB.localPort, 10087)
        XCTAssertEqual(config.ruleGroups.first?.rulesText, "# a\n")
        let encoded = try JSONEncoder().encode(config)
        let text = String(decoding: encoded, as: UTF8.self)
        XCTAssertTrue(text.contains("\"mode_a\""))
        XCTAssertTrue(text.contains("\"rule_groups\""))
        XCTAssertTrue(text.contains("\"rules_text\""))
        XCTAssertTrue(text.contains("\"inject_cors\""))
        XCTAssertTrue(text.contains("\"system_proxy_enabled\""))
        XCTAssertTrue(text.contains("\"proxy_port\""))
        XCTAssertTrue(text.contains("\"local_port\""))
        XCTAssertTrue(text.contains("\"launch_at_login\""))
        XCTAssertFalse(text.contains("modeA"))
        XCTAssertFalse(text.contains("rulesText"))
        XCTAssertFalse(text.contains("ruleGroups"))
    }

    @MainActor
    func testRuntimePushUpdatesModeWithoutFetchingConfigOrChangingDraft() async throws {
        let plane = ScriptedPlane()
        let model = RulesViewModel(config: .firstRun())
        var observed: [String] = []
        let session = SessionCoordinator(
            discovery: ScriptedDiscovery(results: [.success(descriptor(token: "test"))]),
            control: plane, events: RecordingConnector(),
            onRuntime: { state, _ in observed.append(state.modes.a.phase) }
        )
        await session.connect()
        let calls = plane.configCalls
        model.edit(mode: .a, text: "# 保留", composing: false)
        let draft = model.draft
        let json = try ControlJSON.decoder.decode(JSONValue.self, from: ControlJSON.encoder.encode(sampleState(phase: "running")))
        await session.ingest(EventEnvelope(id: "inst:15", instanceID: "inst", type: "state.changed",
                                           time: "2026-12-10T00:00:00Z", configRevision: 2, data: .object(["state": json])))
        XCTAssertEqual(observed, ["stopped", "running"])
        XCTAssertEqual(plane.configCalls, calls)
        XCTAssertEqual(model.draft, draft)
        await session.disconnect()
    }

    @MainActor
    func testUnknownCertificateIsNotTrusted() {
        let viewModel = CertificateViewModel()
        viewModel.apply(status: CertificateStatus(state: "unknown", fingerprintSHA256: "abc"))
        XCTAssertEqual(viewModel.state, .unknown)
        XCTAssertFalse(viewModel.isTrusted)
        viewModel.apply(status: CertificateStatus(state: "not_created"))
        XCTAssertEqual(viewModel.state, .notCreated)
        XCTAssertFalse(viewModel.isTrusted)
        viewModel.apply(status: CertificateStatus(state: "trusted", fingerprintSHA256: "abc"))
        XCTAssertTrue(viewModel.isTrusted)
        let store = AppStore()
        store.dispatch(.runtime(sampleState(phase: "nope")))
        XCTAssertEqual(store.state.phaseA, .unknown)
        XCTAssertNotEqual(store.state.phaseA, .running)
    }
}

private func descriptor(token: String) -> SessionDescriptor {
    SessionDescriptor(
        instanceID: "inst",
        port: 43111,
        token: SessionToken(token),
        protocolVersion: 1,
        pid: 10,
        processStartTime: "2026-12-10T00:00:00Z"
    )
}

private func sampleHealth(instance: String) -> HealthData {
    HealthData(protocolVersion: 1, kernelVersion: "1.0.0", instanceID: instance, startedAt: "2026-12-10T00:00:00Z")
}

private func sampleState(phase: String = "stopped") -> StateSnapshot {
    StateSnapshot(
        instanceID: "inst",
        configRevision: 2,
        cursor: "inst:10",
        kernel: KernelState(phase: "running", version: "1.0.0"),
        modes: ModePair(
            a: ModeRuntime(phase: phase, enabled: false, listenAddress: nil, systemProxyState: "off"),
            b: ModeRuntime(phase: "stopped", enabled: true, listenAddress: "127.0.0.1:7890")
        ),
        certificate: CertificateStatus(state: "untrusted"),
        counters: Counters(activeConnections: 0, activeRequests: 0, totalRequests: 0, totalDirectTunnels: 0),
        recovery: RecoveryState(phase: "ready", pendingTransaction: false)
    )
}

private func requestEvent(id: String, requestID: String) -> EventEnvelope {
    EventEnvelope(
        id: id,
        instanceID: "inst",
        type: "request.updated",
        time: "2026-12-10T00:00:00Z",
        configRevision: 2,
        data: .object([
            "request": .object(["request_id": .string(requestID)]),
        ])
    )
}

private final class ScriptedDiscovery: DiscoveryProviding {
    var results: [Result<SessionDescriptor, Error>]
    var calls = 0

    init(results: [Result<SessionDescriptor, Error>]) {
        self.results = results
    }

    func discover() async throws -> SessionDescriptor {
        let index = min(calls, results.count - 1)
        calls += 1
        return try results[index].get()
    }
}

private final class ScriptedPlane: ControlPlane {
    var healthHandler: (SessionDescriptor) async throws -> HealthData = { session in
        sampleHealth(instance: session.instanceID)
    }
    var requestsHandler: (SessionDescriptor) async throws -> RequestPage = { _ in
        RequestPage(items: [], nextCursor: nil, generation: 1, cursor: "inst:12")
    }
    var configCalls = 0

    func health(_ session: SessionDescriptor) async throws -> HealthData {
        try await healthHandler(session)
    }

    func state(_ session: SessionDescriptor) async throws -> StateSnapshot {
        sampleState()
    }

    func config(_ session: SessionDescriptor) async throws -> ConfigEnvelope {
        configCalls += 1
        var config = ConfigV2.firstRun()
        config.revision = configCalls == 1 ? 1 : 2
        return ConfigEnvelope(config: config, revision: config.revision)
    }

    func certificate(_ session: SessionDescriptor) async throws -> CertificateStatus {
        CertificateStatus(state: "untrusted")
    }

    func requests(_ session: SessionDescriptor, limit: Int) async throws -> RequestPage {
        try await requestsHandler(session)
    }

    func logs(_ session: SessionDescriptor, limit: Int) async throws -> LogPage {
        LogPage(items: [], generation: 1, cursor: "inst:12")
    }
}

private final class RecordingConnector: EventConnecting {
    let lock = NSLock()
    var active = 0
    var maxActive = 0
    var opened: [String] = []

    func open(session: SessionDescriptor, after cursor: String) -> EventSubscription {
        lock.lock()
        active += 1
        maxActive = max(maxActive, active)
        opened.append(cursor)
        lock.unlock()
        return EventSubscription { [weak self] in
            guard let self else { return }
            self.lock.lock()
            self.active -= 1
            self.lock.unlock()
        }
    }
}
