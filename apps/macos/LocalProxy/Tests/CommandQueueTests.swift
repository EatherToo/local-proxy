import XCTest
import LocalProxyKit

final class CommandQueueTests: XCTestCase {
    func testWritesAreSerialAndUseDistinctIdempotencyKeys() async {
        let transport = ScriptTransport(results: [.ok(revision: 1), .ok(revision: 2)])
        let queue = CommandQueue(transport: transport)
        // Enqueue on the actor in a defined order, then wait concurrently for completion.
        let firstTask = Task { await queue.execute(Command(kind: .clearLogs, bodyHash: "logs")) }
        // Yield until the first command has been chained onto the queue.
        for _ in 0..<20 where transport.calls.isEmpty {
            await Task.yield()
            try? await Task.sleep(nanoseconds: 1_000_000)
        }
        let secondTask = Task { await queue.execute(Command(kind: .quit, bodyHash: "quit")) }
        let first = await firstTask.value
        let second = await secondTask.value
        XCTAssertFalse(transport.overlapped)
        XCTAssertEqual(transport.calls.count, 2)
        XCTAssertNotEqual(transport.calls[0].key, transport.calls[1].key)
        XCTAssertEqual(transport.calls[0].key.count, 36)
        XCTAssertEqual(transport.calls[0].body, "logs")
        XCTAssertEqual(transport.calls[1].body, "quit")
        guard case .succeeded(let revision, _) = first else {
            return XCTFail("expected success")
        }
        XCTAssertEqual(revision, 1)
        guard case .succeeded = second else {
            return XCTFail("expected second success")
        }
    }

    func testTimeoutRetriesTheSameKeyOnce() async {
        let transport = ScriptTransport(results: [.timeout, .ok(revision: 9)])
        let queue = CommandQueue(transport: transport)
        let outcome = await queue.execute(
            Command(kind: .applyConfig(ApplyBody(baseRevision: 3, candidate: .firstRun())), bodyHash: "h")
        )
        XCTAssertEqual(transport.calls.count, 2)
        XCTAssertEqual(transport.calls[0].key, transport.calls[1].key)
        guard case let .succeeded(revision, key) = outcome else {
            return XCTFail("expected recovered success")
        }
        XCTAssertEqual(revision, 9)
        XCTAssertEqual(key, transport.calls[0].key)
    }

    func testSecondTimeoutStaysPendingWithoutANewKey() async {
        let transport = ScriptTransport(results: [.timeout, .timeout])
        let queue = CommandQueue(transport: transport)
        let outcome = await queue.execute(
            Command(kind: .applyConfig(ApplyBody(baseRevision: 4, candidate: .firstRun())), bodyHash: "draft")
        )
        XCTAssertEqual(transport.calls.count, 2)
        XCTAssertEqual(transport.calls[0].key, transport.calls[1].key)
        guard case let .pendingConfirmation(key, hash) = outcome else {
            return XCTFail("expected pending confirmation")
        }
        XCTAssertEqual(key, transport.calls[0].key)
        XCTAssertEqual(hash, "draft")
    }

    func testConflictPreservesDraftHashAndDoesNotRetry() async {
        let transport = ScriptTransport(results: [.conflict(code: "revision_conflict")])
        let queue = CommandQueue(transport: transport)
        let outcome = await queue.execute(
            Command(kind: .applyConfig(ApplyBody(baseRevision: 8, candidate: .firstRun())), bodyHash: "draft-hash")
        )
        XCTAssertEqual(transport.calls.count, 1)
        guard case let .conflict(code, _, hash, _) = outcome else {
            return XCTFail("expected conflict")
        }
        XCTAssertEqual(code, "revision_conflict")
        XCTAssertEqual(hash, "draft-hash")
    }

    func testStaleValidationCannotReplaceTheCurrentDraft() async {
        let queue = CommandQueue(transport: ScriptTransport(results: [.ok(revision: 1)]))
        await queue.noteDraftEdit(generation: 2)
        let stale = await queue.acceptValidation(generation: 1)
        let current = await queue.acceptValidation(generation: 2)
        await queue.noteDraftEdit(generation: 3)
        let outdated = await queue.acceptValidation(generation: 2)
        XCTAssertFalse(stale)
        XCTAssertTrue(current)
        XCTAssertFalse(outdated)
    }

    @MainActor
    func testEditingNeverSendsValidationOrWritesBeforeApply() async throws {
        var config = ConfigV2.firstRun()
        config.modeA.rulesText = ""
        let model = RulesViewModel(config: config)
        XCTAssertEqual(model.draft.candidate.modeA.rulesText, "")
        XCTAssertFalse(model.draft.dirty)
        var validations = 0
        var writes = 0
        model.validateHandler = { _ in validations += 1; return nil }
        model.applyHandler = { _ in writes += 1; return .succeeded(revision: 2, key: "k") }
        model.edit(mode: .a, text: "# 本地草稿", composing: false)
        model.edit(mode: .b, text: "", composing: false)
        try await Task.sleep(nanoseconds: 1_000_000_000)
        XCTAssertEqual(validations, 0)
        XCTAssertEqual(writes, 0)
        XCTAssertTrue(model.draft.dirty)
    }

    func testControlRequestCarriesBearerAndIdempotencyKeyWithoutOrigin() throws {
        let request = try ControlClient.makeRequest(
            host: "127.0.0.1",
            port: 9,
            token: "sekret",
            endpoint: .quit,
            idempotencyKey: "abc"
        )
        XCTAssertEqual(request.value(forHTTPHeaderField: "Idempotency-Key"), "abc")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer sekret")
        XCTAssertNil(request.value(forHTTPHeaderField: "Origin"))
        XCTAssertEqual(request.url?.host, "127.0.0.1")
        XCTAssertFalse(request.url?.absoluteString.contains("sekret") ?? true)
        XCTAssertThrowsError(
            try ControlClient.makeRequest(host: "example.com", port: 9, token: "sekret", endpoint: .health, idempotencyKey: nil)
        )
    }

    @MainActor
    func testEnableDoesNotOptimisticallyReportRunning() async {
        let viewModel = ModeViewModel()
        XCTAssertEqual(viewModel.phase(for: .a), .stopped)
        await viewModel.setEnabled(mode: .a, value: true) { _ in
            .succeeded(revision: 2, key: "k")
        }
        // Intent may flip and phase may show starting, but never jump straight to running.
        XCTAssertNotEqual(viewModel.phase(for: .a), .running)
        XCTAssertTrue(viewModel.intent(for: .a))
        XCTAssertFalse(viewModel.isPending(.a))
        viewModel.consume(mode: .a, phase: "weird", enabled: true, systemProxy: "off", listenAddress: nil)
        XCTAssertEqual(viewModel.phase(for: .a), .unknown)
        viewModel.consume(mode: .a, phase: "starting", enabled: true, systemProxy: "applying", listenAddress: nil)
        var calls = 0
        await viewModel.setEnabled(mode: .a, value: false) { _ in
            calls += 1
            return .succeeded(revision: 3, key: "k2")
        }
        XCTAssertEqual(calls, 0)
        XCTAssertEqual(viewModel.phase(for: .a), .starting)
    }
}

final class ScriptTransport: CommandTransport {
    var results: [TransportResult]
    var calls: [(key: String, body: String)] = []
    var inFlight = false
    var overlapped = false
    private var index = 0

    init(results: [TransportResult]) {
        self.results = results
    }

    func perform(key: String, bodyHash: String, kind: CommandKind) async -> TransportResult {
        if inFlight { overlapped = true }
        inFlight = true
        calls.append((key, bodyHash))
        try? await Task.sleep(nanoseconds: 20_000_000)
        inFlight = false
        let result = results[min(index, max(results.count - 1, 0))]
        index += 1
        return result
    }
}
