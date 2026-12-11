import Foundation

@MainActor
public final class ModeViewModel {
    public private(set) var phaseA: RuntimePhase = .stopped
    public private(set) var phaseB: RuntimePhase = .stopped
    public private(set) var enabledA = false
    public private(set) var enabledB = false
    public private(set) var pendingA = false
    public private(set) var pendingB = false
    public private(set) var systemProxyA: SystemProxyState = .off
    public private(set) var listenA: String?
    public private(set) var listenB: String?
    public private(set) var lastErrorA: ModeErrorInfo?
    public private(set) var lastErrorB: ModeErrorInfo?
    public var submit: ((ProxyMode, Bool) async -> Void)?
    public var onChange: (() -> Void)? {
        didSet { rebuildObservers() }
    }
    private var observers: [UUID: () -> Void] = [:]
    private var legacyID: UUID?

    public init() {}

    @discardableResult
    public func observe(_ handler: @escaping () -> Void) -> UUID {
        let id = UUID()
        observers[id] = handler
        return id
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

    private func notify() {
        for handler in observers.values {
            handler()
        }
    }

    public func phase(for mode: ProxyMode) -> RuntimePhase {
        mode == .a ? phaseA : phaseB
    }

    public func isPending(_ mode: ProxyMode) -> Bool {
        mode == .a ? pendingA : pendingB
    }

    public func intent(for mode: ProxyMode) -> Bool {
        mode == .a ? enabledA : enabledB
    }

    public func lastError(for mode: ProxyMode) -> ModeErrorInfo? {
        mode == .a ? lastErrorA : lastErrorB
    }

    public func faultText(for mode: ProxyMode) -> String? {
        let err = lastError(for: mode)
        if let text = PhaseText.modeFault(code: err?.code, message: err?.message) {
            return text
        }
        let phase = phase(for: mode)
        if phase == .error || phase == .recoveryRequired {
            return PhaseText.title(phase, systemProxy: mode == .a ? systemProxyA : nil)
        }
        return nil
    }

    /// Optimistic UI intent — switch should stay flipped while waiting for kernel phase.
    public func setIntent(_ mode: ProxyMode, enabled: Bool) {
        switch mode {
        case .a: enabledA = enabled
        case .b: enabledB = enabled
        }
        notify()
    }

    public func setEnabled(
        mode: ProxyMode,
        value: Bool,
        performer: @escaping (Command) async -> CommandOutcome
    ) async {
        if isPending(mode) { return }
        let current = phase(for: mode)
        if current == .starting || current == .stopping { return }
        setIntent(mode, enabled: value)
        setPending(mode, true)
        let command = Command(
            kind: .setMode(mode: mode.rawValue, enabled: value, baseRevision: revision),
            bodyHash: "mode:\(mode.rawValue):\(value)"
        )
        _ = await performer(command)
        setPending(mode, false)
    }

    private var revision: UInt64 = 0

    public func setEnabled(
        mode: ProxyMode,
        value: Bool,
        baseRevision: UInt64,
        queue: CommandQueue
    ) async -> CommandOutcome {
        if isPending(mode) {
            return .failed(code: "busy", key: "", preservedBodyHash: "")
        }
        let current = phase(for: mode)
        // Starting a mode while already transitioning is busy; stopping must always be allowed
        // so optimistic / stuck UI can recover.
        if value && (current == .starting || current == .stopping) {
            return .failed(code: "busy", key: "", preservedBodyHash: "")
        }
        revision = baseRevision
        setIntent(mode, enabled: value)
        if value {
            switch mode {
            case .a: phaseA = .starting
            case .b: phaseB = .starting
            }
        } else {
            switch mode {
            case .a: phaseA = .stopping
            case .b: phaseB = .stopping
            }
        }
        notify()
        setPending(mode, true)
        let hash = "mode:\(mode.rawValue):\(value):\(baseRevision)"
        let outcome = await queue.execute(
            Command(
                kind: .setMode(mode: mode.rawValue, enabled: value, baseRevision: baseRevision),
                bodyHash: hash
            )
        )
        setPending(mode, false)
        switch outcome {
        case let .failed(code, _, _, message), let .conflict(code, _, _, message):
            // Revert optimistic flip; keep error phase + reason when start failed.
            setIntent(mode, enabled: !value)
            if value {
                let info = ModeErrorInfo(code: code, message: message)
                switch mode {
                case .a:
                    if phaseA == .starting || phaseA == .stopped { phaseA = .error }
                    if lastErrorA == nil || (lastErrorA?.message.isEmpty ?? true) { lastErrorA = info }
                case .b:
                    if phaseB == .starting || phaseB == .stopped { phaseB = .error }
                    if lastErrorB == nil || (lastErrorB?.message.isEmpty ?? true) { lastErrorB = info }
                }
            } else {
                let restored = current == .unknown ? RuntimePhase.stopped : current
                switch mode {
                case .a: phaseA = restored
                case .b: phaseB = restored
                }
            }
            notify()
        case .pendingConfirmation:
            setIntent(mode, enabled: !value)
            if value {
                switch mode {
                case .a: phaseA = current == .unknown ? .stopped : current
                case .b: phaseB = current == .unknown ? .stopped : current
                }
            }
            notify()
        case .succeeded:
            break
        }
        return outcome
    }

    public func consume(mode: ProxyMode, phase: String, enabled: Bool, systemProxy: String?, listenAddress: String?, lastError: ModeErrorInfo? = nil) {
        switch mode {
        case .a:
            phaseA = RuntimePhase(wire: phase)
            enabledA = enabled
            systemProxyA = SystemProxyState(wire: systemProxy)
            listenA = listenAddress
            lastErrorA = lastError
        case .b:
            phaseB = RuntimePhase(wire: phase)
            enabledB = enabled
            listenB = listenAddress
            lastErrorB = lastError
        }
        notify()
    }

    public func consume(_ snapshot: StateSnapshot) {
        consume(
            mode: .a,
            phase: snapshot.modes.a.phase,
            enabled: snapshot.modes.a.enabled,
            systemProxy: snapshot.modes.a.systemProxyState,
            listenAddress: snapshot.modes.a.listenAddress,
            lastError: snapshot.modes.a.lastError
        )
        consume(
            mode: .b,
            phase: snapshot.modes.b.phase,
            enabled: snapshot.modes.b.enabled,
            systemProxy: nil,
            listenAddress: snapshot.modes.b.listenAddress,
            lastError: snapshot.modes.b.lastError
        )
    }

    public func consume(modes pair: ModePair) {
        consume(
            mode: .a,
            phase: pair.a.phase,
            enabled: pair.a.enabled,
            systemProxy: pair.a.systemProxyState,
            listenAddress: pair.a.listenAddress,
            lastError: pair.a.lastError
        )
        consume(
            mode: .b,
            phase: pair.b.phase,
            enabled: pair.b.enabled,
            systemProxy: nil,
            listenAddress: pair.b.listenAddress,
            lastError: pair.b.lastError
        )
    }

    private func setPending(_ mode: ProxyMode, _ value: Bool) {
        switch mode {
        case .a: pendingA = value
        case .b: pendingB = value
        }
        notify()
    }
}
