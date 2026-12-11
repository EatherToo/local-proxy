import Foundation

public enum ProxyMode: String, Codable, Equatable, Sendable {
    case a
    case b
}

public enum PageID: String, Equatable, Sendable {
    case rules
    case runtime
    case logs
}

/// UI session phase. This is not the kernel mode phase and is never written back to config.
public enum ConnectionPhase: String, Equatable, Sendable {
    case discovering
    case connecting
    case ready
    case reconnecting
    case incompatible
    case unavailable
}

public enum RuntimePhase: String, Equatable, Sendable {
    case stopped
    case starting
    case running
    case stopping
    case error
    case recoveryRequired = "recovery_required"
    case unknown

    public init(wire: String) {
        self = RuntimePhase(rawValue: wire) ?? .unknown
    }
}

public enum SystemProxyState: String, Equatable, Sendable {
    case off
    case applying
    case on
    case restoring
    case error
    case unknown

    public init(wire: String?) {
        guard let wire else {
            self = .unknown
            return
        }
        self = SystemProxyState(rawValue: wire) ?? .unknown
    }
}

/// Five CA states. `unknown` is never treated as trusted.
public enum CATrustState: String, Equatable, Sendable {
    case notCreated = "not_created"
    case untrusted
    case trusted
    case unknown
    case error

    public init(wire: String) {
        self = CATrustState(rawValue: wire) ?? .unknown
    }

    public var isTrusted: Bool { self == .trusted }
}

public struct DraftState: Equatable, Sendable {
    public var baseRevision: UInt64
    public var candidate: ConfigV2
    public var generation: UInt64
    public var dirty: Bool
    public var contentHash: String?
    public var draftID: String?
    public var diagnostics: [DiagnosticDTO]
    public var preview: [RulePreview]
    public var valid: Bool?
    public var autoApplyPaused: Bool
    public var portAffectedLines: Int

    public init(
        baseRevision: UInt64,
        candidate: ConfigV2,
        generation: UInt64 = 0,
        dirty: Bool = false,
        contentHash: String? = nil,
        draftID: String? = nil,
        diagnostics: [DiagnosticDTO] = [],
        preview: [RulePreview] = [],
        valid: Bool? = nil,
        autoApplyPaused: Bool = false,
        portAffectedLines: Int = 0
    ) {
        self.baseRevision = baseRevision
        self.candidate = candidate
        self.generation = generation
        self.dirty = dirty
        self.contentHash = contentHash
        self.draftID = draftID
        self.diagnostics = diagnostics
        self.preview = preview
        self.valid = valid
        self.autoApplyPaused = autoApplyPaused
        self.portAffectedLines = portAffectedLines
    }
}

public struct AppState: Equatable, Sendable {
    public var page: PageID
    public var connection: ConnectionPhase
    public var stale: Bool
    public var revision: UInt64
    public var phaseA: RuntimePhase
    public var phaseB: RuntimePhase
    public var enabledA: Bool
    public var enabledB: Bool
    public var systemProxyA: SystemProxyState
    public var listenA: String?
    public var listenB: String?
    public var certificate: CATrustState
    public var certificateFingerprint: String?
    public var activeConnections: Int
    public var totalRequests: Int
    public var notice: String
    public var kernelVersion: String

    public init() {
        page = .rules
        connection = .discovering
        stale = false
        revision = 0
        phaseA = .unknown
        phaseB = .unknown
        enabledA = false
        enabledB = false
        systemProxyA = .off
        listenA = nil
        listenB = nil
        certificate = .notCreated
        certificateFingerprint = nil
        activeConnections = 0
        totalRequests = 0
        notice = ""
        kernelVersion = ""
    }
}

public enum L10n {
    /// Lookup via pluggable `I18nCatalog` (builtin + imported JSON packs).
    public static func text(_ key: String) -> String {
        I18nCatalog.shared.t(key)
    }

    public static func format(_ key: String, _ args: CVarArg...) -> String {
        let template = text(key)
        return String(format: template, locale: Locale(identifier: I18nCatalog.shared.locale), arguments: args)
    }
}

public enum PhaseText {
    public static func title(_ phase: RuntimePhase, systemProxy: SystemProxyState? = nil) -> String {
        if phase == .running, systemProxy == .off {
            return L10n.text("phase.running_proxy_off")
        }
        switch phase {
        case .stopped: return L10n.text("phase.stopped")
        case .starting: return L10n.text("phase.starting")
        case .running: return L10n.text("phase.running")
        case .stopping: return L10n.text("phase.stopping")
        case .error: return L10n.text("phase.error")
        case .recoveryRequired: return L10n.text("phase.recovery_required")
        case .unknown: return L10n.text("phase.unknown")
        }
    }

    public static func certificate(_ state: CATrustState) -> String {
        switch state {
        case .notCreated: return L10n.text("cert.state.not_created")
        case .untrusted: return L10n.text("cert.state.untrusted")
        case .trusted: return L10n.text("cert.state.trusted")
        case .unknown: return L10n.text("cert.state.unknown")
        case .error: return L10n.text("cert.state.error")
        }
    }

    /// Prefer a concrete server/UI message; fall back to the string table; never invent semantics for unknown codes.
    public static func error(code: String, message: String) -> String {
        let detail = message.trimmingCharacters(in: .whitespacesAndNewlines)
        let key = "error.\(code)"
        let localized = L10n.text(key)
        if !detail.isEmpty, detail != code {
            let stripped = detail.hasPrefix(code + ":")
                ? detail.dropFirst(code.count + 1).trimmingCharacters(in: .whitespacesAndNewlines)
                : detail
            if !stripped.isEmpty {
                if localized == key || stripped == localized || stripped.count >= localized.count {
                    return stripped
                }
                return "\(localized)（\(stripped)）"
            }
        }
        if localized == key {
            return code.isEmpty ? L10n.text("error.operation_failed") : code
        }
        return localized
    }

    public static func modeFault(code: String?, message: String?) -> String? {
        let c = (code ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let m = (message ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if c.isEmpty && m.isEmpty { return nil }
        return error(code: c.isEmpty ? "start_failed" : c, message: m)
    }
}
