import Foundation
import ServiceManagement

public struct LaunchAtLoginStatus: Equatable, Sendable {
    public var requested: Bool
    public var applied: Bool
    public var needsUserAction: Bool
    public var observable: Bool

    public init(requested: Bool, applied: Bool, needsUserAction: Bool, observable: Bool) {
        self.requested = requested
        self.applied = applied
        self.needsUserAction = needsUserAction
        self.observable = observable
    }
}

public struct LaunchAtLoginService {
    public init() {}

    public func status(config: ConfigV2) async -> LaunchAtLoginStatus {
        let requested = config.platform.launchAtLogin
        if #available(macOS 13.0, *) {
            let registration = SMAppService.mainApp.status
            let applied = registration == .enabled
            let needs = registration == .requiresApproval
            return LaunchAtLoginStatus(
                requested: requested,
                applied: applied && requested,
                needsUserAction: needs,
                observable: true
            )
        }
        return LaunchAtLoginStatus(requested: requested, applied: false, needsUserAction: false, observable: false)
    }

    /// The checkbox follows the config transaction. A failed registration must not look enabled.
    public func requestChange(_ enabled: Bool, base: ConfigV2, queue: CommandQueue) async -> CommandOutcome {
        var candidate = base
        candidate.platform.launchAtLogin = enabled
        let body: Data
        do {
            body = try ControlJSON.encoder.encode(candidate)
        } catch {
            return .failed(code: "config_invalid", key: "", preservedBodyHash: "")
        }
        let hash = SHA256Hex.of(body)
        return await queue.execute(
            Command(
                kind: .applyConfig(ApplyBody(baseRevision: base.revision, candidate: candidate)),
                bodyHash: hash
            )
        )
    }
}

enum SHA256Hex {
    static func of(_ data: Data) -> String {
        // A stable non-cryptographic fingerprint is enough to pair a retry with its body.
        // The kernel still receives the real candidate and hashes it for idempotency.
        var hash: UInt64 = 0xcbf29ce484222325
        for byte in data {
            hash ^= UInt64(byte)
            hash &*= 0x100000001b3
        }
        return String(format: "%016llx", hash)
    }
}
