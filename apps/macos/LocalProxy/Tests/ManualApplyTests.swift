import AppKit
import XCTest
@testable import LocalProxyKit

@MainActor
final class ManualApplyTests: XCTestCase {
    func testSubmitUsesOneSnapshotAndNeverClearsNewEdits() async throws {
        let vm = RulesViewModel(config: .firstRun())
        var submissions: [ApplyBody] = []
        vm.validateHandler = { body in self.validation(body) }
        vm.applyHandler = { command in
            guard case let .applyConfig(body) = command.kind else { return .failed(code: "wrong_command", key: "", preservedBodyHash: "") }
            submissions.append(body)
            vm.edit(mode: .a, text: "# 下一稿", composing: false)
            await vm.applyNow() // duplicate click during the same submission
            return .succeeded(revision: 2, key: "test")
        }
        vm.edit(mode: .a, text: "# 第一稿", composing: false)
        vm.edit(mode: .b, text: "", composing: false)
        await vm.applyNow()
        XCTAssertEqual(submissions.count, 1)
        XCTAssertEqual(submissions.first?.candidate.modeA.rulesText, "# 第一稿")
        XCTAssertEqual(submissions.first?.candidate.modeB.rulesText, "")
        XCTAssertEqual(vm.draft.baseRevision, 2)
        XCTAssertEqual(vm.draft.candidate.modeA.rulesText, "# 下一稿")
        XCTAssertTrue(vm.draft.dirty)
    }

    func testIMEInvalidPortAndStaleBaseCannotCommit() async {
        let vm = RulesViewModel(config: .firstRun())
        var requests = 0
        vm.validateHandler = { body in requests += 1; return self.validation(body, stale: true) }
        vm.applyHandler = { _ in XCTFail("不应提交"); return .succeeded(revision: 7, key: "") }
        vm.edit(mode: .a, text: "输入中", composing: true)
        await vm.applyNow()
        vm.edit(mode: .a, text: "# 已确认", composing: false)
        vm.editPort("x")
        await vm.applyNow()
        XCTAssertEqual(requests, 0)
        vm.editPort("10087")
        await vm.applyNow()
        XCTAssertEqual(requests, 1)
        XCTAssertTrue(vm.needsReload)
        XCTAssertTrue(vm.draft.dirty)
        XCTAssertEqual(vm.draft.candidate.modeA.rulesText, "# 已确认")
        var remote = ConfigV2.firstRun().withRevision(12)
        remote.modeB.rulesText = "# 外部规则"
        vm.reloadHandler = { remote }
        await vm.reloadAfterConflict(keepingEdits: true)
        XCTAssertFalse(vm.needsReload)
        XCTAssertEqual(vm.draft.baseRevision, 12)
        XCTAssertEqual(vm.draft.candidate.modeA.rulesText, "# 已确认")
        XCTAssertEqual(vm.draft.candidate.modeB.rulesText, "# 外部规则")
        XCTAssertTrue(vm.canApply)
        XCTAssertEqual(requests, 1)
    }

    func testLostWriteReplyIsConfirmedWithoutOverwritingLaterTyping() async {
        let vm = RulesViewModel(config: .firstRun())
        var submitted: ApplyBody?
        var writes = 0
        vm.validateHandler = { self.validation($0) }
        vm.applyHandler = { command in
            writes += 1
            if case let .applyConfig(body) = command.kind { submitted = body }
            return .pendingConfirmation(key: "original-key", preservedBodyHash: command.bodyHash)
        }
        vm.reloadHandler = { submitted?.candidate.withRevision(2) }
        vm.edit(mode: .a, text: "# clicked", composing: false)
        await vm.applyNow()
        vm.edit(mode: .a, text: "# newer", composing: false)
        await vm.applyNow()
        XCTAssertEqual(writes, 1)
        XCTAssertEqual(vm.draft.baseRevision, 2)
        XCTAssertTrue(vm.draft.dirty)
        XCTAssertEqual(vm.draft.candidate.modeA.rulesText, "# newer")
    }

    private func validation(_ body: ValidateBody, stale: Bool = false) -> ValidateResult {
        let json = """
        {"draft_id":"\(body.draftID)","content_hash":"test","valid":true,"current_revision":\(body.baseRevision),"stale_base":\(stale)}
        """
        return try! JSONDecoder().decode(ValidateResult.self, from: Data(json.utf8))
    }

    /// Runs the real rules page against a separate kernel with both modes stopped.
    /// No user discovery file, network proxy, trust store or rules are touched.
    func testRulesWindowApplyButtonCommitsOnlyOnClick() async throws {
        guard let binary = ProcessInfo.processInfo.environment["LOCALPROXY_TEST_KERNEL"] else {
            throw XCTSkip("Set LOCALPROXY_TEST_KERNEL to an absolute localproxyd path for the UI/control integration test")
        }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        var config = ConfigV2.firstRun()
        config.modeA.enabled = false
        config.modeB.enabled = false
        try ControlJSON.encoder.encode(config).write(to: dir.appendingPathComponent("config.json"))
        let process = Process()
        process.executableURL = URL(fileURLWithPath: binary)
        process.arguments = ["--data-dir", dir.path]
        try process.run()
        defer { if process.isRunning { process.terminate(); process.waitUntilExit() } }
        let discovery = DiscoveryService(fileURL: dir.appendingPathComponent("run/discovery.json"))
        var found: SessionDescriptor?
        for _ in 0..<100 {
            if let d = try? await discovery.discover() { found = d; break }
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        let d = try XCTUnwrap(found)
        let client = ControlClient(host: d.host, port: d.port, token: d.token)
        let original: ConfigEnvelope = try await client.send(.config)
        let state: StateSnapshot = try await client.send(.state)
        let events = LiveEventConnector().open(session: d, after: state.cursor)
        let pushed = expectation(description: "内核在应用后推送新 revision，无需轮询配置")
        let listening = Task {
            for await event in events.stream {
                if event.knownType == .resyncRequired {
                    XCTFail("刚读取的游标不应要求重同步")
                    break
                }
                if event.knownType == .stateChanged, event.configRevision == original.revision + 1 {
                    pushed.fulfill()
                    break
                }
            }
        }
        defer { events.cancel(); listening.cancel() }
        let vm = RulesViewModel(config: original.config)
        var validations = 0
        vm.validateHandler = { body in
            validations += 1
            return try? await client.send(.validate(body))
        }
        vm.applyHandler = { command in
            guard case let .applyConfig(body) = command.kind,
                  let result: ApplyResult = try? await client.send(.apply(body), idempotencyKey: UUID().uuidString) else {
                return .failed(code: "apply_failed", key: "", preservedBodyHash: "")
            }
            return .succeeded(revision: result.revision, key: "")
        }
        _ = NSApplication.shared
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 720),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.orderOut(nil); window.close() }
        let modes = ModeViewModel()
        let shell = ShellViewController(store: AppStore(), rules: vm, modes: modes,
                                       runtime: RuntimeViewModel(), logs: LogsViewModel(),
                                       certificates: CertificateViewModel())
        window.contentViewController = shell
        window.makeKeyAndOrderFront(nil)
        window.layoutIfNeeded()
        func views(_ root: NSView) -> [NSView] { [root] + root.subviews.flatMap(views) }
        func applyButton() throws -> NSButton {
            try XCTUnwrap(views(shell.view).compactMap { $0 as? NSButton }.first { $0.identifier?.rawValue == "ApplyRules" })
        }
        func editor(on page: RulesViewController) throws -> NSTextView {
            let card = try XCTUnwrap(views(page.view).compactMap { $0 as? ModeCardView }.first)
            return card.editor.test_textView
        }
        shell.selectPage(.modeA)
        window.layoutIfNeeded()
        let a = try editor(on: shell.modeAPage)
        XCTAssertTrue(window.makeFirstResponder(a))
        a.selectAll(nil as Any?)
        a.insertText("# 中文草稿", replacementRange: a.selectedRange())
        shell.selectPage(.modeB)
        window.layoutIfNeeded()
        let b = try editor(on: shell.modeBPage)
        XCTAssertTrue(window.makeFirstResponder(b))
        b.selectAll(nil as Any?)
        b.deleteBackward(nil as Any?)
        modes.consume(mode: .a, phase: "stopped", enabled: false, systemProxy: "off", listenAddress: nil)
        try await Task.sleep(nanoseconds: 1_100_000_000)
        let before: ConfigEnvelope = try await client.send(.config)
        XCTAssertEqual(before, original)
        XCTAssertEqual(validations, 0)
        XCTAssertEqual(a.string, "# 中文草稿")
        XCTAssertEqual(b.string, "")
        var button = try applyButton()
        XCTAssertTrue(button.isEnabled)
        button.performClick(nil as Any?)
        for _ in 0..<100 where vm.draft.dirty {
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        let after: ConfigEnvelope = try await client.send(.config)
        XCTAssertEqual(validations, 1)
        XCTAssertEqual(after.revision, original.revision + 1, vm.message)
        XCTAssertEqual(after.config.modeA.rulesText, "# 中文草稿")
        XCTAssertEqual(after.config.modeB.rulesText, "")
        XCTAssertFalse(vm.draft.dirty, vm.message)
        await fulfillment(of: [pushed], timeout: 3)
        shell.selectPage(.modeA)
        window.layoutIfNeeded()
        XCTAssertTrue(window.makeFirstResponder(a))
        a.selectAll(nil as Any?)
        a.insertText("invalid one token", replacementRange: a.selectedRange())
        button = try applyButton()
        button.performClick(nil as Any?)
        for _ in 0..<100 where vm.draft.valid == nil {
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        XCTAssertEqual(vm.draft.valid, false, vm.message)
        XCTAssertFalse(vm.message.isEmpty)
        XCTAssertTrue(vm.draft.dirty)
        let unchanged: ConfigEnvelope = try await client.send(.config)
        XCTAssertEqual(after, unchanged)
        // A port-only change also enables Apply before the field loses focus.
        vm.acceptRemote(after.config)
        shell.selectPage(.modeB)
        window.layoutIfNeeded()
        let port = try XCTUnwrap(views(shell.modeBPage.view).compactMap { $0 as? NSTextField }.first { $0.isEditable && $0.stringValue == "10087" })
        XCTAssertTrue(window.makeFirstResponder(port))
        let fieldEditor = try XCTUnwrap(port.currentEditor() as? NSTextView)
        fieldEditor.selectAll(nil as Any?)
        fieldEditor.insertText("10088", replacementRange: fieldEditor.selectedRange())
        button = try applyButton()
        XCTAssertTrue(button.isEnabled)
        button.performClick(nil as Any?)
        for _ in 0..<100 {
            if vm.draft.baseRevision > after.revision { break }
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        let portResult: ConfigEnvelope = try await client.send(.config)
        XCTAssertEqual(portResult.config.modeB.localPort, 10088, vm.message)
        XCTAssertEqual(portResult.revision, after.revision + 1)
    }
}
