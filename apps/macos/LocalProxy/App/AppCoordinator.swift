import AppKit

@MainActor
final class AppCoordinator {
    let store: AppStore
    let rules: RulesViewModel
    let modes = ModeViewModel()
    let runtime = RuntimeViewModel()
    let logs = LogsViewModel()
    let certificates = CertificateViewModel()
    let window: MainWindowController
    let status = StatusItemController()
    let announcer = AccessibilityAnnouncer()
    private let single = SingleInstanceClient()
    private let transport: ClosureTransport
    private let queue: CommandQueue
    private var session: SessionCoordinator?
    private var control: ControlClient?
    private var controlInstance: String?
    private var languageSheet: LanguageSheetController?
    var onMenuNeedsReload: (() -> Void)?

    init() {
        let transport = ClosureTransport()
        self.transport = transport
        let queue = CommandQueue(transport: transport)
        self.queue = queue
        let store = AppStore()
        self.store = store
        let rules = RulesViewModel(config: ConfigV2.firstRun())
        self.rules = rules
        window = MainWindowController(
            store: store,
            rules: rules,
            modes: modes,
            runtime: runtime,
            logs: logs,
            certificates: certificates
        )
        window.shell.onOpenLanguage = { [weak self] in self?.openLanguage() }
        rules.applyHandler = { command in
            await queue.execute(command)
        }
        rules.validateHandler = { [weak self] body in
            guard let client = self?.control else { return nil }
            return try? await client.send(Endpoint.validate(body))
        }
        rules.reloadHandler = { [weak self] in
            guard let client = self?.control else { return nil }
            let envelope: ConfigEnvelope? = try? await client.send(.config)
            return envelope?.config
        }
        logs.clearHandler = { [weak self] in
            guard let self else { return false }
            let outcome = await self.queue.execute(Command(kind: .clearLogs, bodyHash: "logs"))
            if case .succeeded = outcome { return true }
            return false
        }
        modes.submit = { [weak self] mode, value in
            guard let self else { return }
            await self.applyMode(mode, enabled: value)
        }
        certificates.statusProvider = { [weak self] in
            guard let control = self?.control else { return nil }
            return try? await control.send(.certStatus)
        }
        certificates.exportProvider = { [weak self] in
            guard let control = self?.control else {
                return .failure(ControlFailure(status: 0, code: "unavailable"))
            }
            do {
                let result: CertExportResult = try await control.send(.certExport())
                return .success(result)
            } catch let error as ControlFailure {
                return .failure(error)
            } catch {
                return .failure(ControlFailure(status: 0, code: "bad_response"))
            }
        }
        certificates.installProvider = { [weak self] fingerprint in
            guard let control = self?.control else {
                return .failure(ControlFailure(status: 0, code: "unavailable"))
            }
            do {
                let result: OperationData = try await control.send(
                    .certInstall(CertActionBody(expectedFingerprint: fingerprint)),
                    idempotencyKey: UUID().uuidString.lowercased()
                )
                return .success(result)
            } catch let error as ControlFailure {
                return .failure(error)
            } catch {
                return .failure(ControlFailure(status: 0, code: "bad_response"))
            }
        }
        certificates.uninstallProvider = { [weak self] fingerprint in
            guard let control = self?.control else {
                return .failure(ControlFailure(status: 0, code: "unavailable"))
            }
            do {
                let result: OperationData = try await control.send(
                    .certUninstall(CertActionBody(expectedFingerprint: fingerprint)),
                    idempotencyKey: UUID().uuidString.lowercased()
                )
                return .success(result)
            } catch let error as ControlFailure {
                return .failure(error)
            } catch {
                return .failure(ControlFailure(status: 0, code: "bad_response"))
            }
        }
        transport.handler = { [weak self] key, _, kind in
            guard let self else { return .failed(code: "unavailable") }
            return await self.perform(key: key, kind: kind)
        }
        store.onChange = { [weak self] state in
            self?.refreshStatusItem(with: state)
            if state.connection == .reconnecting {
                self?.announcer.announce(L10n.text("connection.reconnecting"))
            }
        }
    }

    func start() async {
        let disposition = await single.acquireOrActivate()
        if case .activatedExisting = disposition {
            NSApp.terminate(nil)
            return
        }
        single.onActivate = { [weak self] in
            self?.showMainWindow()
        }
        status.install(
            onOpen: { [weak self] in self?.showMainWindow() },
            onCopyShell: { [weak self] in self?.copyShellCommand() },
            onToggleSystemProxy: { [weak self] in
                Task { await self?.toggleSystemProxyPreference() }
            },
            onQuit: { [weak self] in self?.requestQuit() },
            onToggle: { [weak self] mode in
                Task { await self?.toggle(mode) }
            }
        )
        refreshStatusItem(with: store.state)
        showMainWindow()
        NSApp.activate(ignoringOtherApps: true)
        await connectKernel()
    }

    private func refreshStatusItem(with state: AppState) {
        let shellPort = StatusItemController.resolveShellPort(
            listenAddress: state.listenA,
            appliedProxyPort: rules.appliedConfig.modeA.proxyPort
        )
        let busy = state.systemProxyA == .applying || state.systemProxyA == .restoring
        status.update(
            phaseA: state.phaseA,
            phaseB: state.phaseB,
            proxy: state.systemProxyA,
            shellPort: shellPort,
            systemProxyBusy: busy
        )
    }

    private func copyShellCommand() {
        let port = StatusItemController.resolveShellPort(
            listenAddress: store.state.listenA,
            appliedProxyPort: rules.appliedConfig.modeA.proxyPort
        )
        guard let port else { return }
        let text = StatusItemController.shellExportCommand(port: port)
        let board = NSPasteboard.general
        board.clearContents()
        board.setString(text, forType: .string)
        store.dispatch(.notice(L10n.text("tray.shell_copied")))
    }

    private func toggleSystemProxyPreference() async {
        let proxy = modes.systemProxyA
        guard proxy != .applying, proxy != .restoring else { return }
        let enable = proxy != .on
        var candidate = rules.appliedConfig
        candidate.modeA.systemProxyEnabled = enable
        let baseRevision = max(candidate.revision, rules.draft.baseRevision, store.state.revision)
        guard let encoded = try? ControlJSON.encoder.encode(candidate) else {
            store.dispatch(.notice(L10n.text("connection.unavailable")))
            return
        }
        let outcome = await queue.execute(
            Command(
                kind: .applyConfig(ApplyBody(baseRevision: baseRevision, candidate: candidate)),
                bodyHash: SHA256Hex.of(encoded)
            )
        )
        switch outcome {
        case let .succeeded(revision, _):
            let saved = candidate.withRevision(revision)
            if rules.draft.dirty {
                rules.incorporateApplied(saved)
            } else {
                rules.acceptRemote(saved)
            }
            store.dispatch(.config(saved))
            if let snapshot: StateSnapshot = try? await control?.send(.state) {
                modes.consume(snapshot)
                runtime.consume(snapshot: snapshot)
                store.dispatch(.runtime(snapshot))
            }
            window.render()
        case let .conflict(code, _, _, message):
            store.dispatch(.notice(PhaseText.error(code: code, message: message)))
            showMainWindow()
        case let .failed(code, _, _, message) where !code.isEmpty:
            store.dispatch(.notice(PhaseText.error(code: code, message: message)))
            showMainWindow()
        case .pendingConfirmation:
            store.dispatch(.notice(L10n.text("mode.pending_open")))
            showMainWindow()
        case .failed:
            store.dispatch(.notice(L10n.text("connection.unavailable")))
        }
    }

    var mainWindow: NSWindow? { window.window }

    func showMainWindow() {
        // Just raise the existing window — do not re-selectPage (view teardown) on reopen.
        window.show()
        if let version = store.state.kernelVersion.nilIfEmpty {
            window.window?.title = "\(L10n.text("app.title")) \(version)"
        } else {
            window.window?.title = L10n.text("app.title")
        }
    }

    /// Refresh visible chrome after a language pack change.
    func reloadLocalization() {
        window.window?.title = store.state.kernelVersion.nilIfEmpty.map { "\(L10n.text("app.title")) \($0)" } ?? L10n.text("app.title")
        window.shell.applyLocalization()
        window.render()
        refreshStatusItem(with: store.state)
        onMenuNeedsReload?()
    }

    func openLanguage() {
        // Tear down any previous sheet so a stuck reference cannot block reopen.
        if let existing = languageSheet {
            if let sheetWindow = existing.window, let parent = sheetWindow.sheetParent {
                parent.endSheet(sheetWindow)
            } else {
                existing.window?.close()
            }
            languageSheet = nil
        }
        guard let host = window.window else {
            showMainWindow()
            guard let host = window.window else { return }
            presentLanguage(over: host)
            return
        }
        presentLanguage(over: host)
    }

    private func presentLanguage(over host: NSWindow) {
        // AppKit only allows one sheet per window; end any foreign sheet first.
        if let attached = host.attachedSheet {
            host.endSheet(attached)
        }
        let sheet = LanguageSheetController()
        languageSheet = sheet
        sheet.onChanged = { [weak self] in
            self?.reloadLocalization()
        }
        sheet.onDismiss = { [weak self] in
            if self?.languageSheet === sheet {
                self?.languageSheet = nil
            }
        }
        sheet.present(over: host)
    }

    func requestQuit() {
        NSApp.terminate(nil)
    }

    func shutdown() async -> Bool {
        // Best-effort ask kernel to restore proxy & exit. UI may still quit if the
        // control plane is already gone (connection drop after 202 is success).
        let hasControl = control != nil
        await session?.disconnect()
        session = nil
        guard hasControl else {
            control = nil
            return true
        }
        let outcome = await queue.execute(Command(kind: .quit, bodyHash: "quit"))
        control = nil
        switch outcome {
        case .succeeded, .pendingConfirmation:
            return true
        case let .failed(code, _, _, _):
            if code == "unavailable" || code == "timeout" || code == "bad_response" {
                // Kernel may already be shutting down after accepting quit.
                return true
            }
            if code == "recovery_required" || code == "proxy_restore_failed" {
                store.dispatch(.notice(PhaseText.error(code: code, message: L10n.text("quit.failed"))))
                showMainWindow()
                announcer.announce(L10n.text("quit.failed"))
                return false
            }
            return true
        case .conflict:
            store.dispatch(.notice(L10n.text("quit.failed")))
            showMainWindow()
            return false
        }
    }

    private func connectKernel() async {
        store.dispatch(.connection(.discovering, stale: false))
        let discovery = DiscoveryService()
        let launcher = KernelLauncher(discovery: discovery)
        do {
            _ = try await launcher.ensureStarted()
        } catch {
            store.dispatch(.connection(.unavailable, stale: false))
            store.dispatch(.notice(L10n.text("connection.unavailable")))
            return
        }
        let coordinator = SessionCoordinator(
            discovery: discovery,
            control: LiveControlPlane(),
            events: LiveEventConnector(),
            onRuntime: { [weak self] snapshot, descriptor in
                self?.receiveRuntime(snapshot, from: descriptor)
            },
            onCertificate: { [weak self] value in
                self?.certificates.apply(status: value)
                self?.store.dispatch(.certificate(value))
                self?.window.render()
            }
        )
        session = coordinator
        await coordinator.connect()
        await applySession(coordinator)
    }

    // SSE drives badges/counters only. It never sets editor text.
    private func receiveRuntime(_ snapshot: StateSnapshot, from descriptor: SessionDescriptor) {
        if controlInstance != descriptor.instanceID || control == nil {
            control = ControlClient(host: descriptor.host, port: descriptor.port, token: descriptor.token)
            controlInstance = descriptor.instanceID
        }
        certificates.apply(status: snapshot.certificate)
        rules.noteModeIntent(.a, enabled: snapshot.modes.a.enabled)
        rules.noteModeIntent(.b, enabled: snapshot.modes.b.enabled)
        modes.consume(snapshot)
        runtime.consume(snapshot: snapshot)
        store.dispatch(.runtime(snapshot))
        window.window?.title = "\(L10n.text("app.title")) \(snapshot.kernel.version)"
    }

    private func applySession(_ coordinator: SessionCoordinator) async {
        let status = await coordinator.status()
        let stale = status.phase == .reconnecting || status.phase == .unavailable
        store.dispatch(.connection(status.phase, stale: stale))
        if let envelope = await coordinator.latestConfiguration() {
            rules.loadKeepingEdits(envelope.config)
            store.dispatch(.config(envelope.config))
        }
        window.render()
    }

    private func toggle(_ mode: ProxyMode) async {
        await applyMode(mode, enabled: !modes.intent(for: mode))
    }

    private func applyMode(_ mode: ProxyMode, enabled: Bool) async {
        let revision = max(store.state.revision, rules.draft.baseRevision)
        let outcome = await modes.setEnabled(mode: mode, value: enabled, baseRevision: revision, queue: queue)
        if let snapshot: StateSnapshot = try? await control?.send(.state) {
            modes.consume(snapshot)
            runtime.consume(snapshot: snapshot)
            store.dispatch(.runtime(snapshot))
        }
        window.render()
        let label = mode == .a ? L10n.text("mode.a.short") : L10n.text("mode.b.short")
        switch outcome {
        case let .failed(code, _, _, message) where !code.isEmpty && code != "busy":
            let detail = modes.lastError(for: mode)
            let text = PhaseText.error(code: detail?.code ?? code, message: detail?.message.isEmpty == false ? detail!.message : message)
            let key = enabled ? "mode.start_failed" : "mode.stop_failed"
            store.dispatch(.notice(L10n.format(key, label, text)))
            announcer.announce(text)
            showMainWindow()
            window.show(page: .rules)
        case let .conflict(code, _, _, message):
            let detail = modes.lastError(for: mode)
            let text = PhaseText.error(code: detail?.code ?? code, message: detail?.message.isEmpty == false ? detail!.message : message)
            let key = enabled ? "mode.start_failed" : "mode.stop_failed"
            store.dispatch(.notice(L10n.format(key, label, text)))
            announcer.announce(text)
            showMainWindow()
            window.show(page: .rules)
        case .pendingConfirmation:
            store.dispatch(.notice(L10n.format("mode.pending_confirm", label)))
            showMainWindow()
        default:
            break
        }
    }

    private func perform(key: String, kind: CommandKind) async -> TransportResult {
        guard let control else { return .failed(code: "unavailable") }
        do {
            switch kind {
            case let .applyConfig(body):
                let result: ApplyResult = try await control.send(
                    .apply(body),
                    idempotencyKey: key
                )
                store.dispatch(.config(result.config))
                return .ok(revision: result.revision)
            case let .setMode(mode, enabled, revision):
                let proxyMode = ProxyMode(rawValue: mode) ?? .a
                // Prefer live config revision; 0 from a never-synced store causes false conflicts.
                let base = revision == 0 ? max(store.state.revision, rules.draft.baseRevision, 1) : revision
                do {
                    let result: ModeActionResult = try await control.send(
                        .mode(proxyMode, start: enabled, body: ModeActionBody(baseRevision: base)),
                        idempotencyKey: key
                    )
                    modes.consume(modes: result.modes)
                    runtime.consume(modePair: result.modes)
                    if let snapshot: StateSnapshot = try? await control.send(.state) {
                        modes.consume(snapshot)
                        runtime.consume(snapshot: snapshot)
                        store.dispatch(.runtime(snapshot))
                    }
                    rules.noteModeIntent(proxyMode, enabled: enabled)
                    return .ok(revision: result.revision ?? base)
                } catch let error as ControlFailure {
                    if let snapshot: StateSnapshot = try? await control.send(.state) {
                        modes.consume(snapshot)
                        runtime.consume(snapshot: snapshot)
                        store.dispatch(.runtime(snapshot))
                    }
                    if error.status == 409 {
                        return .conflict(code: error.code, message: error.message)
                    }
                    if error.code == "timeout" || error.status == 0 {
                        return .timeout
                    }
                    return .failed(code: error.code, message: error.message)
                }
            case let .certificate(action, fingerprint):
                switch action {
                case "install":
                    let op: OperationData = try await control.send(
                        .certInstall(CertActionBody(expectedFingerprint: fingerprint)),
                        idempotencyKey: key
                    )
                    certificates.noteOperation(phase: op.phase)
                    return .ok(revision: store.state.revision)
                case "uninstall":
                    let op: OperationData = try await control.send(
                        .certUninstall(CertActionBody(expectedFingerprint: fingerprint)),
                        idempotencyKey: key
                    )
                    certificates.noteOperation(phase: op.phase)
                    return .ok(revision: store.state.revision)
                default:
                    let exported: CertExportResult = try await control.send(.certExport(), idempotencyKey: key)
                    certificates.rememberExport(pem: exported.certificatePEM, filename: exported.filename)
                    return .ok(revision: store.state.revision)
                }
            case .clearLogs:
                let _: LogClearResult = try await control.send(.deleteLogs, idempotencyKey: key)
                return .ok(revision: store.state.revision)
            case .quit:
                do {
                    let accepted: QuitAccepted = try await control.send(.quit, idempotencyKey: key)
                    if accepted.phase == "failed" {
                        return .failed(code: "recovery_required")
                    }
                    return .ok(revision: store.state.revision)
                } catch let error as ControlFailure where error.status == 0 || error.code == "timeout" || error.code == "bad_response" {
                    // 202 may be accepted then the socket closes while quitting — treat as success.
                    return .ok(revision: store.state.revision)
                }
            }
        } catch let error as ControlFailure where error.code == "timeout" || error.status == 0 {
            return .timeout
        } catch let error as ControlFailure where error.status == 409 {
            return .conflict(code: error.code, message: error.message)
        } catch let error as ControlFailure {
            return .failed(code: error.code, message: error.message)
        } catch {
            return .failed(code: "bad_response")
        }
    }
}

private struct LogClearResult: Codable {
    var generation: UInt64
}

final class ClosureTransport: CommandTransport {
    var handler: (String, String, CommandKind) async -> TransportResult = { _, _, _ in
        .failed(code: "unavailable")
    }

    func perform(key: String, bodyHash: String, kind: CommandKind) async -> TransportResult {
        await handler(key, bodyHash, kind)
    }
}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
