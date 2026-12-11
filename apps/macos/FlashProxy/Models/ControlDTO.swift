import Foundation
import Security

/// Redacts its value in `print` / `String(describing:)`. The raw token stays in memory only.
public struct SessionToken: Equatable, Sendable {
    public let value: String

    public init(_ value: String) {
        self.value = value
    }
}

extension SessionToken: CustomStringConvertible, CustomDebugStringConvertible {
    public var description: String { "«redacted»" }
    public var debugDescription: String { "«redacted»" }
}

public struct APIError: Codable, Equatable, Sendable {
    public var code: String
    public var message: String
    public var details: JSONValue?

    public init(code: String, message: String, details: JSONValue? = nil) {
        self.code = code
        self.message = message
        self.details = details
    }
}

public struct Envelope<T: Codable>: Codable {
    public var data: T?
    public var error: APIError?
    public var requestID: String

    enum CodingKeys: String, CodingKey {
        case data
        case error
        case requestID = "request_id"
    }
}

public struct HealthData: Codable, Equatable, Sendable {
    public var protocolVersion: Int
    public var kernelVersion: String
    public var instanceID: String
    public var startedAt: String

    enum CodingKeys: String, CodingKey {
        case protocolVersion = "protocol_version"
        case kernelVersion = "kernel_version"
        case instanceID = "instance_id"
        case startedAt = "started_at"
    }

    public init(protocolVersion: Int, kernelVersion: String, instanceID: String, startedAt: String) {
        self.protocolVersion = protocolVersion
        self.kernelVersion = kernelVersion
        self.instanceID = instanceID
        self.startedAt = startedAt
    }
}

public struct RuleGroup: Codable, Equatable, Sendable, Identifiable {
    public var id: String
    public var name: String
    public var enabled: Bool
    public var rulesText: String

    enum CodingKeys: String, CodingKey {
        case id
        case name
        case enabled
        case rulesText = "rules_text"
    }

    public init(id: String, name: String, enabled: Bool, rulesText: String) {
        self.id = id
        self.name = name
        self.enabled = enabled
        self.rulesText = rulesText
    }

    public static func newID() -> String {
        var bytes = [UInt8](repeating: 0, count: 8)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        return bytes.map { String(format: "%02x", $0) }.joined()
    }
}

public struct ModeAConfig: Codable, Equatable, Sendable {
    public static let defaultProxyPort: UInt16 = 10088

    public var enabled: Bool
    public var injectCORS: Bool
    public var systemProxyEnabled: Bool
    public var proxyPort: UInt16

    enum CodingKeys: String, CodingKey {
        case enabled
        case injectCORS = "inject_cors"
        case systemProxyEnabled = "system_proxy_enabled"
        case proxyPort = "proxy_port"
    }

    public init(enabled: Bool, injectCORS: Bool, systemProxyEnabled: Bool, proxyPort: UInt16 = Self.defaultProxyPort) {
        self.enabled = enabled
        self.injectCORS = injectCORS
        self.systemProxyEnabled = systemProxyEnabled
        self.proxyPort = proxyPort
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        enabled = try c.decode(Bool.self, forKey: .enabled)
        injectCORS = try c.decode(Bool.self, forKey: .injectCORS)
        systemProxyEnabled = try c.decode(Bool.self, forKey: .systemProxyEnabled)
        proxyPort = try c.decodeIfPresent(UInt16.self, forKey: .proxyPort) ?? Self.defaultProxyPort
    }
}

public struct ModeBConfig: Codable, Equatable, Sendable {
    public var enabled: Bool
    public var injectCORS: Bool
    public var localPort: UInt16

    enum CodingKeys: String, CodingKey {
        case enabled
        case injectCORS = "inject_cors"
        case localPort = "local_port"
    }

    public init(enabled: Bool, injectCORS: Bool, localPort: UInt16) {
        self.enabled = enabled
        self.injectCORS = injectCORS
        self.localPort = localPort
    }
}

public struct PlatformConfig: Codable, Equatable, Sendable {
    public var launchAtLogin: Bool

    enum CodingKeys: String, CodingKey {
        case launchAtLogin = "launch_at_login"
    }

    public init(launchAtLogin: Bool) {
        self.launchAtLogin = launchAtLogin
    }
}

/// Config schema v2. JSON keys are snake_case; `revision` is an unsigned 64-bit integer.
public struct ConfigV2: Codable, Equatable, Sendable {
    public static let schemaVersion = 2

    public var version: Int
    public var revision: UInt64
    public var ruleGroups: [RuleGroup]
    public var modeA: ModeAConfig
    public var modeB: ModeBConfig
    public var platform: PlatformConfig

    enum CodingKeys: String, CodingKey {
        case version
        case revision
        case ruleGroups = "rule_groups"
        case modeA = "mode_a"
        case modeB = "mode_b"
        case platform
    }

    public init(
        version: Int = schemaVersion,
        revision: UInt64,
        ruleGroups: [RuleGroup],
        modeA: ModeAConfig,
        modeB: ModeBConfig,
        platform: PlatformConfig
    ) {
        self.version = version
        self.revision = revision
        self.ruleGroups = ruleGroups
        self.modeA = modeA
        self.modeB = modeB
        self.platform = platform
    }

    public static func firstRun() -> ConfigV2 {
        ConfigV2(
            revision: 1,
            ruleGroups: [
                RuleGroup(
                    id: "default",
                    name: "Default",
                    enabled: true,
                    rulesText: "# 后端  HTTPS入口\n# https://openai.com  https://custom-api.example.com\n\n" +
                        "# 后端  本地入口\n# https://openai.com  127.0.0.1:10087/openai\n# https://baidu.com  127.0.0.1:10087/baidu\n"
                ),
            ],
            modeA: ModeAConfig(
                enabled: false,
                injectCORS: true,
                systemProxyEnabled: true,
                proxyPort: ModeAConfig.defaultProxyPort
            ),
            modeB: ModeBConfig(
                enabled: true,
                injectCORS: true,
                localPort: 10087
            ),
            platform: PlatformConfig(launchAtLogin: false)
        )
    }

    public func withRevision(_ revision: UInt64) -> ConfigV2 {
        var copy = self
        copy.revision = revision
        return copy
    }

    /// Test helper: replace all groups with one enabled group.
    public mutating func setSingleGroupRules(_ text: String, id: String = "default", name: String = "Default") {
        ruleGroups = [RuleGroup(id: id, name: name, enabled: true, rulesText: text)]
    }

    public func indexOfGroup(id: String) -> Int? {
        ruleGroups.firstIndex(where: { $0.id == id })
    }
}

public struct ConfigEnvelope: Codable, Equatable, Sendable {
    public var config: ConfigV2
    public var revision: UInt64

    public init(config: ConfigV2, revision: UInt64) {
        self.config = config
        self.revision = revision
    }
}

public struct DiagnosticDTO: Codable, Equatable, Sendable, Identifiable {
    public var mode: String?
    public var groupID: String?
    public var line: Int?
    public var column: Int?
    public var endColumn: Int?
    public var severity: String
    public var code: String
    public var message: String
    public var relatedLine: Int?

    enum CodingKeys: String, CodingKey {
        case mode
        case groupID = "group_id"
        case line
        case column
        case endColumn = "end_column"
        case severity
        case code
        case message
        case relatedLine = "related_line"
        case columnStartCompat = "column_start"
        case columnEndCompat = "column_end"
    }

    public var id: String {
        "\(groupID ?? "-"):\(mode ?? "-"):\(line ?? 0):\(column ?? 0):\(code)"
    }

    public init(
        mode: String? = nil,
        groupID: String? = nil,
        line: Int? = nil,
        column: Int? = nil,
        endColumn: Int? = nil,
        severity: String,
        code: String,
        message: String,
        relatedLine: Int? = nil
    ) {
        self.mode = mode
        self.groupID = groupID
        self.line = line
        self.column = column
        self.endColumn = endColumn
        self.severity = severity
        self.code = code
        self.message = message
        self.relatedLine = relatedLine
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        mode = try c.decodeIfPresent(String.self, forKey: .mode)
        groupID = try c.decodeIfPresent(String.self, forKey: .groupID)
        line = try c.decodeIfPresent(Int.self, forKey: .line)
        if let col = try c.decodeIfPresent(Int.self, forKey: .column) {
            column = col
        } else {
            column = try c.decodeIfPresent(Int.self, forKey: .columnStartCompat)
        }
        if let end = try c.decodeIfPresent(Int.self, forKey: .endColumn) {
            endColumn = end
        } else {
            endColumn = try c.decodeIfPresent(Int.self, forKey: .columnEndCompat)
        }
        severity = try c.decode(String.self, forKey: .severity)
        code = try c.decode(String.self, forKey: .code)
        message = try c.decode(String.self, forKey: .message)
        relatedLine = try c.decodeIfPresent(Int.self, forKey: .relatedLine)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encodeIfPresent(mode, forKey: .mode)
        try c.encodeIfPresent(groupID, forKey: .groupID)
        try c.encodeIfPresent(line, forKey: .line)
        try c.encodeIfPresent(column, forKey: .column)
        try c.encodeIfPresent(endColumn, forKey: .endColumn)
        try c.encode(severity, forKey: .severity)
        try c.encode(code, forKey: .code)
        try c.encode(message, forKey: .message)
        try c.encodeIfPresent(relatedLine, forKey: .relatedLine)
    }
}

public struct RulePreview: Codable, Equatable, Sendable, Identifiable {
    public var ruleID: String
    public var mode: String
    public var sourceLine: Int
    public var entryURL: String
    public var backendURL: String
    public var prefix: String
    public var effective: Bool

    enum CodingKeys: String, CodingKey {
        case ruleID = "rule_id"
        case mode
        case sourceLine = "source_line"
        case entryURL = "entry_url"
        case backendURL = "backend_url"
        case prefix
        case effective
    }

    public var id: String { ruleID }

    public init(ruleID: String, mode: String, sourceLine: Int, entryURL: String, backendURL: String, prefix: String, effective: Bool) {
        self.ruleID = ruleID
        self.mode = mode
        self.sourceLine = sourceLine
        self.entryURL = entryURL
        self.backendURL = backendURL
        self.prefix = prefix
        self.effective = effective
    }
}

public struct OverriddenRule: Codable, Equatable, Sendable {
    public var mode: String
    public var sourceLine: Int
    public var winnerLine: Int

    enum CodingKeys: String, CodingKey {
        case mode
        case sourceLine = "source_line"
        case winnerLine = "winner_line"
        case line
        case relatedLine = "related_line"
    }

    public init(mode: String, sourceLine: Int, winnerLine: Int) {
        self.mode = mode
        self.sourceLine = sourceLine
        self.winnerLine = winnerLine
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        mode = try c.decodeIfPresent(String.self, forKey: .mode) ?? ""
        if let source = try c.decodeIfPresent(Int.self, forKey: .sourceLine) {
            sourceLine = source
        } else {
            sourceLine = try c.decodeIfPresent(Int.self, forKey: .line) ?? 0
        }
        if let winner = try c.decodeIfPresent(Int.self, forKey: .winnerLine) {
            winnerLine = winner
        } else {
            winnerLine = try c.decodeIfPresent(Int.self, forKey: .relatedLine) ?? 0
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(mode, forKey: .mode)
        try c.encode(sourceLine, forKey: .sourceLine)
        try c.encode(winnerLine, forKey: .winnerLine)
    }
}

public struct ValidateBody: Codable, Equatable, Sendable {
    public var baseRevision: UInt64
    public var draftID: String
    public var candidate: ConfigV2

    enum CodingKeys: String, CodingKey {
        case baseRevision = "base_revision"
        case draftID = "draft_id"
        case candidate
    }
}

public struct ValidateResult: Codable, Equatable, Sendable {
    public var draftID: String
    public var contentHash: String
    public var valid: Bool
    public var currentRevision: UInt64
    public var staleBase: Bool
    public var diagnostics: [DiagnosticDTO]
    public var preview: [RulePreview]
    public var overridden: [OverriddenRule]

    enum CodingKeys: String, CodingKey {
        case draftID = "draft_id"
        case contentHash = "content_hash"
        case valid
        case currentRevision = "current_revision"
        case staleBase = "stale_base"
        case diagnostics
        case preview
        case overridden
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        draftID = try c.decode(String.self, forKey: .draftID)
        contentHash = try c.decode(String.self, forKey: .contentHash)
        valid = try c.decode(Bool.self, forKey: .valid)
        currentRevision = try c.decode(UInt64.self, forKey: .currentRevision)
        staleBase = try c.decodeIfPresent(Bool.self, forKey: .staleBase) ?? false
        diagnostics = try c.decodeIfPresent([DiagnosticDTO].self, forKey: .diagnostics) ?? []
        preview = try c.decodeIfPresent([RulePreview].self, forKey: .preview) ?? []
        overridden = try c.decodeIfPresent([OverriddenRule].self, forKey: .overridden) ?? []
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(draftID, forKey: .draftID)
        try c.encode(contentHash, forKey: .contentHash)
        try c.encode(valid, forKey: .valid)
        try c.encode(currentRevision, forKey: .currentRevision)
        try c.encode(staleBase, forKey: .staleBase)
        try c.encode(diagnostics, forKey: .diagnostics)
        try c.encode(preview, forKey: .preview)
        try c.encode(overridden, forKey: .overridden)
    }
}

public struct ApplyBody: Codable, Equatable, Sendable {
    public var baseRevision: UInt64
    public var candidate: ConfigV2

    public init(baseRevision: UInt64, candidate: ConfigV2) {
        self.baseRevision = baseRevision
        self.candidate = candidate
    }

    enum CodingKeys: String, CodingKey {
        case baseRevision = "base_revision"
        case candidate
    }
}

public struct ApplyResult: Codable, Equatable, Sendable {
    public var config: ConfigV2
    public var revision: UInt64
    public var operationID: String?
    public var warnings: [DiagnosticDTO]?

    enum CodingKeys: String, CodingKey {
        case config
        case revision
        case operationID = "operation_id"
        case warnings
    }
}

/// Response from POST /v1/modes/{a|b}/start|stop
public struct ModeActionResult: Codable, Equatable, Sendable {
    public var modes: ModePair
    public var revision: UInt64?

    enum CodingKeys: String, CodingKey {
        case modes
        case revision
    }
}

public struct ModeActionBody: Codable, Equatable, Sendable {
    public var baseRevision: UInt64

    enum CodingKeys: String, CodingKey {
        case baseRevision = "base_revision"
    }
}

public struct ComposeBody: Codable, Equatable, Sendable {
    public var ruleID: String
    public var configRevision: UInt64
    public var path: String
    public var query: String

    enum CodingKeys: String, CodingKey {
        case ruleID = "rule_id"
        case configRevision = "config_revision"
        case path
        case query
    }
}

public struct ComposeResponse: Codable, Equatable, Sendable {
    public var entryURL: String
    public var backendURL: String
    public var ruleID: String
    public var configRevision: UInt64
    public var available: Bool
    public var requirements: [String]

    enum CodingKeys: String, CodingKey {
        case entryURL = "entry_url"
        case backendURL = "backend_url"
        case ruleID = "rule_id"
        case configRevision = "config_revision"
        case available
        case requirements
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        entryURL = try c.decode(String.self, forKey: .entryURL)
        backendURL = try c.decode(String.self, forKey: .backendURL)
        ruleID = try c.decode(String.self, forKey: .ruleID)
        configRevision = try c.decode(UInt64.self, forKey: .configRevision)
        available = try c.decode(Bool.self, forKey: .available)
        requirements = try c.decodeIfPresent([String].self, forKey: .requirements) ?? []
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(entryURL, forKey: .entryURL)
        try c.encode(backendURL, forKey: .backendURL)
        try c.encode(ruleID, forKey: .ruleID)
        try c.encode(configRevision, forKey: .configRevision)
        try c.encode(available, forKey: .available)
        try c.encode(requirements, forKey: .requirements)
    }
}

public struct ModeErrorInfo: Codable, Equatable, Sendable {
    public var code: String
    public var message: String

    public init(code: String, message: String) {
        self.code = code
        self.message = message
    }
}

public struct ModeRuntime: Codable, Equatable, Sendable {
    public var phase: String
    public var enabled: Bool
    public var listenAddress: String?
    public var systemProxyState: String?
    public var drainingAddresses: [String]?
    public var lastError: ModeErrorInfo?

    enum CodingKeys: String, CodingKey {
        case phase
        case enabled
        case listenAddress = "listen_address"
        case systemProxyState = "system_proxy_state"
        case drainingAddresses = "draining_addresses"
        case lastError = "last_error"
    }

    public init(
        phase: String,
        enabled: Bool,
        listenAddress: String? = nil,
        systemProxyState: String? = nil,
        drainingAddresses: [String]? = nil,
        lastError: ModeErrorInfo? = nil
    ) {
        self.phase = phase
        self.enabled = enabled
        self.listenAddress = listenAddress
        self.systemProxyState = systemProxyState
        self.drainingAddresses = drainingAddresses
        self.lastError = lastError
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        phase = try c.decode(String.self, forKey: .phase)
        enabled = try c.decode(Bool.self, forKey: .enabled)
        listenAddress = try c.decodeIfPresent(String.self, forKey: .listenAddress)
        systemProxyState = try c.decodeIfPresent(String.self, forKey: .systemProxyState)
        drainingAddresses = try c.decodeIfPresent([String].self, forKey: .drainingAddresses)
        if let obj = try? c.decodeIfPresent(ModeErrorInfo.self, forKey: .lastError) {
            lastError = obj
        } else if let raw = try c.decodeIfPresent(String.self, forKey: .lastError), !raw.isEmpty {
            lastError = ModeErrorInfo(code: raw, message: raw)
        } else {
            lastError = nil
        }
    }
}

public struct ModePair: Codable, Equatable, Sendable {
    public var a: ModeRuntime
    public var b: ModeRuntime

    public init(a: ModeRuntime, b: ModeRuntime) {
        self.a = a
        self.b = b
    }
}

public struct KernelState: Codable, Equatable, Sendable {
    public var phase: String
    public var version: String

    public init(phase: String, version: String) {
        self.phase = phase
        self.version = version
    }
}

public struct Counters: Codable, Equatable, Sendable {
    public var activeConnections: Int
    public var activeRequests: Int
    public var totalRequests: Int
    public var totalDirectTunnels: Int

    enum CodingKeys: String, CodingKey {
        case activeConnections = "active_connections"
        case activeRequests = "active_requests"
        case totalRequests = "total_requests"
        case totalDirectTunnels = "total_direct_tunnels"
    }

    public init(activeConnections: Int, activeRequests: Int, totalRequests: Int, totalDirectTunnels: Int) {
        self.activeConnections = activeConnections
        self.activeRequests = activeRequests
        self.totalRequests = totalRequests
        self.totalDirectTunnels = totalDirectTunnels
    }
}

public struct RecoveryState: Codable, Equatable, Sendable {
    public var phase: String
    public var pendingTransaction: Bool

    enum CodingKeys: String, CodingKey {
        case phase
        case pendingTransaction = "pending_transaction"
    }

    public init(phase: String, pendingTransaction: Bool) {
        self.phase = phase
        self.pendingTransaction = pendingTransaction
    }
}

public struct CertificateStatus: Codable, Equatable, Sendable {
    public var state: String
    public var fingerprintSHA256: String?
    public var subject: String?
    public var notAfter: String?
    public var storeScope: String?
    public var reasonCode: String?

    enum CodingKeys: String, CodingKey {
        case state
        case fingerprintSHA256 = "fingerprint_sha256"
        case subject
        case notAfter = "not_after"
        case storeScope = "store_scope"
        case reasonCode = "reason_code"
    }

    public init(
        state: String,
        fingerprintSHA256: String? = nil,
        subject: String? = nil,
        notAfter: String? = nil,
        storeScope: String? = nil,
        reasonCode: String? = nil
    ) {
        self.state = state
        self.fingerprintSHA256 = fingerprintSHA256
        self.subject = subject
        self.notAfter = notAfter
        self.storeScope = storeScope
        self.reasonCode = reasonCode
    }
}

public struct StateSnapshot: Codable, Equatable, Sendable {
    public var instanceID: String
    public var configRevision: UInt64
    public var cursor: String
    public var kernel: KernelState
    public var modes: ModePair
    public var certificate: CertificateStatus
    public var counters: Counters
    public var recovery: RecoveryState

    enum CodingKeys: String, CodingKey {
        case instanceID = "instance_id"
        case configRevision = "config_revision"
        case cursor
        case kernel
        case modes
        case certificate
        case counters
        case recovery
    }

    public init(
        instanceID: String,
        configRevision: UInt64,
        cursor: String,
        kernel: KernelState,
        modes: ModePair,
        certificate: CertificateStatus,
        counters: Counters,
        recovery: RecoveryState
    ) {
        self.instanceID = instanceID
        self.configRevision = configRevision
        self.cursor = cursor
        self.kernel = kernel
        self.modes = modes
        self.certificate = certificate
        self.counters = counters
        self.recovery = recovery
    }
}

public struct RequestMeta: Codable, Equatable, Sendable, Identifiable {
    public var requestID: String
    public var time: String
    public var mode: String
    public var method: String
    public var entryHost: String
    public var pathDisplay: String
    public var backendHost: String?
    public var status: Int?
    public var phase: String
    public var streaming: Bool
    public var durationMS: Int64?
    public var bytesIn: Int64?
    public var bytesOut: Int64?
    public var configRevision: UInt64?

    enum CodingKeys: String, CodingKey {
        case requestID = "request_id"
        case time
        case mode
        case method
        case entryHost = "entry_host"
        case pathDisplay = "path_display"
        case backendHost = "backend_host"
        case status
        case phase
        case streaming
        case durationMS = "duration_ms"
        case bytesIn = "bytes_in"
        case bytesOut = "bytes_out"
        case configRevision = "config_revision"
    }

    public var id: String { requestID }
}

public struct RequestPage: Codable, Equatable, Sendable {
    public var items: [RequestMeta]
    public var nextCursor: String?
    public var generation: UInt64?
    public var cursor: String

    enum CodingKeys: String, CodingKey {
        case items
        case nextCursor = "next_cursor"
        case generation
        case cursor
    }

    public init(items: [RequestMeta], nextCursor: String?, generation: UInt64?, cursor: String) {
        self.items = items
        self.nextCursor = nextCursor
        self.generation = generation
        self.cursor = cursor
    }
}

public struct LogRecord: Codable, Equatable, Sendable, Identifiable {
    public var id: String
    public var generation: UInt64
    public var time: String
    public var level: String
    public var mode: String?
    public var code: String?
    public var message: String
    public var fields: [String: JSONValue]?

    public init(
        id: String,
        generation: UInt64,
        time: String,
        level: String,
        mode: String? = nil,
        code: String? = nil,
        message: String,
        fields: [String: JSONValue]? = nil
    ) {
        self.id = id
        self.generation = generation
        self.time = time
        self.level = level
        self.mode = mode
        self.code = code
        self.message = message
        self.fields = fields
    }
}

public struct LogPage: Codable, Equatable, Sendable {
    public var items: [LogRecord]
    public var generation: UInt64
    public var cursor: String

    public init(items: [LogRecord], generation: UInt64, cursor: String) {
        self.items = items
        self.generation = generation
        self.cursor = cursor
    }
}

public struct OperationData: Codable, Equatable, Sendable {
    public var operationID: String
    public var phase: String
    public var kind: String?
    public var result: JSONValue?
    public var error: APIError?

    enum CodingKeys: String, CodingKey {
        case operationID = "operation_id"
        case phase
        case kind
        case result
        case error
        case state
    }

    public init(operationID: String, phase: String, kind: String? = nil, result: JSONValue? = nil, error: APIError? = nil) {
        self.operationID = operationID
        self.phase = phase
        self.kind = kind
        self.result = result
        self.error = error
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        operationID = try c.decodeIfPresent(String.self, forKey: .operationID) ?? ""
        if let phase = try c.decodeIfPresent(String.self, forKey: .phase) {
            self.phase = phase
        } else if let state = try c.decodeIfPresent(String.self, forKey: .state) {
            // Older install responses used "state":"trusted"
            self.phase = state == "trusted" || state == "ok" ? "succeeded" : state
        } else {
            self.phase = "succeeded"
        }
        kind = try c.decodeIfPresent(String.self, forKey: .kind)
        result = try c.decodeIfPresent(JSONValue.self, forKey: .result)
        error = try c.decodeIfPresent(APIError.self, forKey: .error)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(operationID, forKey: .operationID)
        try c.encode(phase, forKey: .phase)
        try c.encodeIfPresent(kind, forKey: .kind)
        try c.encodeIfPresent(result, forKey: .result)
        try c.encodeIfPresent(error, forKey: .error)
    }
}

/// POST /v1/app/quit returns 202 with operation_id (+ optional phase).
public struct QuitAccepted: Codable, Equatable, Sendable {
    public var operationID: String
    public var phase: String?

    enum CodingKeys: String, CodingKey {
        case operationID = "operation_id"
        case phase
    }
}

public struct CertActionBody: Codable, Equatable, Sendable {
    public var expectedFingerprint: String

    enum CodingKeys: String, CodingKey {
        case expectedFingerprint = "expected_fingerprint"
    }
}

public struct CertExportBody: Codable, Equatable, Sendable {
    public var format: String
}

public struct CertExportResult: Codable, Equatable, Sendable {
    public var filename: String
    public var format: String
    public var certificatePEM: String
    public var fingerprintSHA256: String

    enum CodingKeys: String, CodingKey {
        case filename
        case format
        case certificatePEM = "certificate_pem"
        case pem
        case fingerprintSHA256 = "fingerprint_sha256"
    }

    public init(filename: String, format: String, certificatePEM: String, fingerprintSHA256: String) {
        self.filename = filename
        self.format = format
        self.certificatePEM = certificatePEM
        self.fingerprintSHA256 = fingerprintSHA256
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        filename = try c.decodeIfPresent(String.self, forKey: .filename) ?? "FlashProxy-root.crt"
        format = try c.decodeIfPresent(String.self, forKey: .format) ?? "pem"
        if let pem = try c.decodeIfPresent(String.self, forKey: .certificatePEM) {
            certificatePEM = pem
        } else {
            certificatePEM = try c.decodeIfPresent(String.self, forKey: .pem) ?? ""
        }
        fingerprintSHA256 = try c.decodeIfPresent(String.self, forKey: .fingerprintSHA256) ?? ""
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(filename, forKey: .filename)
        try c.encode(format, forKey: .format)
        try c.encode(certificatePEM, forKey: .certificatePEM)
        try c.encode(fingerprintSHA256, forKey: .fingerprintSHA256)
    }
}

public enum KnownEventType: Equatable, Sendable {
    case stateChanged
    case configApplied
    case configRejected
    case certificateChanged
    case operationChanged
    case requestUpdated
    case logAppended
    case logsCleared
    case resyncRequired
    case unknown(String)

    public init(wire: String) {
        switch wire {
        case "state.changed": self = .stateChanged
        case "config.applied": self = .configApplied
        case "config.rejected": self = .configRejected
        case "certificate.changed": self = .certificateChanged
        case "operation.changed": self = .operationChanged
        case "request.updated": self = .requestUpdated
        case "log.appended": self = .logAppended
        case "logs.cleared": self = .logsCleared
        case "resync_required": self = .resyncRequired
        default: self = .unknown(wire)
        }
    }
}

public struct EventEnvelope: Codable, Equatable, Sendable {
    public var id: String
    public var instanceID: String
    public var type: String
    public var time: String
    public var configRevision: UInt64
    public var data: JSONValue

    enum CodingKeys: String, CodingKey {
        case id
        case instanceID = "instance_id"
        case type
        case time
        case configRevision = "config_revision"
        case data
    }

    public var knownType: KnownEventType { KnownEventType(wire: type) }

    public init(id: String, instanceID: String, type: String, time: String, configRevision: UInt64, data: JSONValue) {
        self.id = id
        self.instanceID = instanceID
        self.type = type
        self.time = time
        self.configRevision = configRevision
        self.data = data
    }
}

public enum JSONValue: Equatable, Sendable {
    case null
    case bool(Bool)
    case number(Double)
    case string(String)
    case array([JSONValue])
    case object([String: JSONValue])

    public var stringValue: String? {
        if case let .string(value) = self { return value }
        return nil
    }

    public subscript(key: String) -> JSONValue? {
        if case let .object(object) = self { return object[key] }
        return nil
    }
}

extension JSONValue: Codable {
    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self = .null
        } else if let value = try? container.decode(Bool.self) {
            self = .bool(value)
        } else if let value = try? container.decode(Double.self) {
            self = .number(value)
        } else if let value = try? container.decode(String.self) {
            self = .string(value)
        } else if let value = try? container.decode([JSONValue].self) {
            self = .array(value)
        } else if let value = try? container.decode([String: JSONValue].self) {
            self = .object(value)
        } else {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "unsupported JSON")
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .null:
            try container.encodeNil()
        case let .bool(value):
            try container.encode(value)
        case let .number(value):
            try container.encode(value)
        case let .string(value):
            try container.encode(value)
        case let .array(value):
            try container.encode(value)
        case let .object(value):
            try container.encode(value)
        }
    }
}

public enum ControlJSON {
    public static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return encoder
    }()

    public static let decoder = JSONDecoder()
}

public enum EventCursor {
    public static func sequence(_ cursor: String) -> (instance: String, seq: UInt64)? {
        guard let index = cursor.lastIndex(of: ":") else { return nil }
        let instance = String(cursor[..<index])
        let raw = String(cursor[cursor.index(after: index)...])
        guard !instance.isEmpty, let seq = UInt64(raw) else { return nil }
        return (instance, seq)
    }

    /// True when `id` is the same instance and a strictly newer sequence than `cursor`.
    public static func isAfter(_ id: String, cursor: String) -> Bool {
        guard let event = sequence(id), let boundary = sequence(cursor) else { return false }
        return event.instance == boundary.instance && event.seq > boundary.seq
    }
}
