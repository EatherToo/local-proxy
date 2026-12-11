import Foundation

@MainActor
public final class CertificateViewModel {
    public private(set) var state: CATrustState = .notCreated
    public private(set) var fingerprint: String?
    public private(set) var subject: String?
    public private(set) var notAfter: String?
    public private(set) var reasonCode: String?
    public private(set) var operationPhase: String?
    public private(set) var exportedPEM: String?
    public private(set) var exportedFilename: String?
    public private(set) var lastError: String?
    public var onChange: (() -> Void)?

    /// Injected by AppCoordinator — talks to control plane.
    public var statusProvider: (() async -> CertificateStatus?)?
    public var exportProvider: (() async -> Result<CertExportResult, ControlFailure>)?
    public var installProvider: ((String) async -> Result<OperationData, ControlFailure>)?
    public var uninstallProvider: ((String) async -> Result<OperationData, ControlFailure>)?

    public var isTrusted: Bool { state.isTrusted }

    public init() {}

    public func apply(status: CertificateStatus) {
        state = CATrustState(wire: status.state)
        fingerprint = status.fingerprintSHA256
        subject = status.subject
        notAfter = status.notAfter
        reasonCode = status.reasonCode
        lastError = nil
        onChange?()
    }

    public func rememberExport(pem: String, filename: String) {
        exportedPEM = pem
        exportedFilename = filename
        onChange?()
    }

    public func noteOperation(phase: String) {
        operationPhase = phase
        onChange?()
    }

    public func noteError(_ message: String) {
        lastError = message
        operationPhase = "failed"
        onChange?()
    }

    public func refreshStatus() async {
        guard let status = await statusProvider?() else { return }
        apply(status: status)
    }

    /// Generate CA if missing (via export endpoint which EnsureCA), then refresh status.
    public func ensureGenerated() async -> CommandOutcome {
        operationPhase = "running"
        lastError = nil
        onChange?()
        guard let exportProvider else {
            return .failed(code: "unavailable", key: "", preservedBodyHash: "")
        }
        let result = await exportProvider()
        switch result {
        case let .success(exported):
            rememberExport(pem: exported.certificatePEM, filename: exported.filename.isEmpty ? "FlashProxy-root.crt" : exported.filename)
            if !exported.fingerprintSHA256.isEmpty {
                fingerprint = exported.fingerprintSHA256
            }
            await refreshStatus()
            if state == .notCreated, fingerprint != nil {
                state = .untrusted
            }
            operationPhase = "succeeded"
            onChange?()
            return .succeeded(revision: 0, key: "")
        case let .failure(error):
            operationPhase = "failed"
            lastError = error.message.isEmpty ? error.code : error.message
            onChange?()
            return .failed(code: error.code, key: "", preservedBodyHash: "")
        }
    }

    public func install() async -> CommandOutcome {
        // Ensure CA exists first.
        if fingerprint == nil || fingerprint?.isEmpty == true {
            let gen = await ensureGenerated()
            if case .failed = gen { return gen }
        }
        guard let fingerprint, !fingerprint.isEmpty else {
            return .failed(code: "ca_not_created", key: "", preservedBodyHash: "")
        }
        operationPhase = "running"
        lastError = nil
        onChange?()
        guard let installProvider else {
            return .failed(code: "unavailable", key: "", preservedBodyHash: "")
        }
        let result = await installProvider(fingerprint)
        switch result {
        case let .success(op):
            noteOperation(phase: op.phase.isEmpty ? "succeeded" : op.phase)
            await refreshStatus()
            if state != .trusted {
                state = .trusted
            }
            onChange?()
            return .succeeded(revision: 0, key: "")
        case let .failure(error):
            operationPhase = "failed"
            lastError = error.message.isEmpty ? error.code : error.message
            onChange?()
            return .failed(code: error.code, key: "", preservedBodyHash: "")
        }
    }

    public func uninstall() async -> CommandOutcome {
        let fp = fingerprint ?? ""
        operationPhase = "running"
        lastError = nil
        onChange?()
        guard let uninstallProvider else {
            return .failed(code: "unavailable", key: "", preservedBodyHash: "")
        }
        let result = await uninstallProvider(fp)
        switch result {
        case let .success(op):
            noteOperation(phase: op.phase.isEmpty ? "succeeded" : op.phase)
            await refreshStatus()
            if state == .trusted {
                state = .untrusted
            }
            onChange?()
            return .succeeded(revision: 0, key: "")
        case let .failure(error):
            operationPhase = "failed"
            lastError = error.message.isEmpty ? error.code : error.message
            onChange?()
            return .failed(code: error.code, key: "", preservedBodyHash: "")
        }
    }

    public func exportPublicKey() async -> CommandOutcome {
        await ensureGenerated()
    }

    // Legacy queue-based APIs kept for tests.
    public func install(fingerprint: String, queue: CommandQueue) async -> CommandOutcome {
        self.fingerprint = fingerprint
        return await install()
    }

    public func uninstall(fingerprint: String, queue: CommandQueue) async -> CommandOutcome {
        self.fingerprint = fingerprint
        return await uninstall()
    }

    public func export(queue: CommandQueue) async -> CommandOutcome {
        await exportPublicKey()
    }
}
