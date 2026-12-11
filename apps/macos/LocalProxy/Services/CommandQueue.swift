import Foundation

public enum CommandKind: Equatable, Sendable {
    case applyConfig(ApplyBody)
    case setMode(mode: String, enabled: Bool, baseRevision: UInt64)
    case certificate(action: String, fingerprint: String)
    case clearLogs
    case quit
}

public struct Command: Equatable, Sendable {
    public var kind: CommandKind
    public var bodyHash: String
    public var idempotencyKey: String?

    public init(kind: CommandKind, bodyHash: String, idempotencyKey: String? = nil) {
        self.kind = kind
        self.bodyHash = bodyHash
        self.idempotencyKey = idempotencyKey
    }
}

public enum TransportResult: Equatable, Sendable {
    case ok(revision: UInt64)
    case conflict(code: String, message: String = "")
    case timeout
    case failed(code: String, message: String = "")
}

public enum CommandOutcome: Equatable, Sendable {
    case succeeded(revision: UInt64, key: String)
    case conflict(code: String, key: String, preservedBodyHash: String, message: String = "")
    case pendingConfirmation(key: String, preservedBodyHash: String)
    case failed(code: String, key: String, preservedBodyHash: String, message: String = "")
}

public protocol CommandTransport: AnyObject {
    func perform(key: String, bodyHash: String, kind: CommandKind) async -> TransportResult
}

/// Serializes write intents. A timeout retries the same Idempotency-Key once and never mints a second key.
///
/// Enqueue is synchronous on the actor (no await before chaining `tail`) so FIFO matches call order
/// even when callers race with `async let`.
public actor CommandQueue {
    private let transport: any CommandTransport
    private var tail: Task<Void, Never>?
    private var draftGeneration: UInt64 = 0

    public init(transport: any CommandTransport) {
        self.transport = transport
    }

    public func noteDraftEdit(generation: UInt64) {
        if generation >= draftGeneration {
            draftGeneration = generation
        }
    }

    /// Stale validate responses must not replace the current draft.
    public func acceptValidation(generation: UInt64) -> Bool {
        generation == draftGeneration
    }

    public var currentDraftGeneration: UInt64 { draftGeneration }

    public func execute(_ command: Command) async -> CommandOutcome {
        await withCheckedContinuation { (cont: CheckedContinuation<CommandOutcome, Never>) in
            let previous = tail
            let transport = self.transport
            let work = Task {
                await previous?.value
                let outcome = await Self.perform(command, transport: transport)
                cont.resume(returning: outcome)
            }
            tail = Task { _ = await work.value }
        }
    }

    private static func perform(_ command: Command, transport: any CommandTransport) async -> CommandOutcome {
        let key = command.idempotencyKey ?? UUID().uuidString.lowercased()
        var attempt = 0
        while true {
            attempt += 1
            let result = await transport.perform(key: key, bodyHash: command.bodyHash, kind: command.kind)
            switch result {
            case let .ok(revision):
                return .succeeded(revision: revision, key: key)
            case let .conflict(code, message):
                return .conflict(code: code, key: key, preservedBodyHash: command.bodyHash, message: message)
            case let .failed(code, message):
                return .failed(code: code, key: key, preservedBodyHash: command.bodyHash, message: message)
            case .timeout:
                if attempt >= 2 {
                    return .pendingConfirmation(key: key, preservedBodyHash: command.bodyHash)
                }
            }
        }
    }
}
