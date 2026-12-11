import Foundation

public struct ComposeOutcome: Equatable, Sendable {
    public var entryURL: String
    public var backendURL: String
    public var ruleID: String
    public var configRevision: UInt64
    public var available: Bool
    public var requirements: [String]
    public var expired: Bool

    public init(
        entryURL: String,
        backendURL: String,
        ruleID: String,
        configRevision: UInt64,
        available: Bool,
        requirements: [String],
        expired: Bool
    ) {
        self.entryURL = entryURL
        self.backendURL = backendURL
        self.ruleID = ruleID
        self.configRevision = configRevision
        self.available = available
        self.requirements = requirements
        self.expired = expired
    }
}

public enum ComposeError: Error, Equatable {
    case draftNotApplied
    case notLoopback
    case expired
}

/// Compose calls the control plane for an already-applied rule id. The UI does not build the URL itself.
public final class URLComposer {
    private let client: ControlClient
    public private(set) var result: ComposeOutcome?
    private var instanceID: String?

    public init(client: ControlClient) {
        self.client = client
    }

    public func bind(instanceID: String) {
        if self.instanceID != instanceID {
            invalidate()
            self.instanceID = instanceID
        }
    }

    public func invalidate() {
        if var current = result {
            current.expired = true
            result = current
        }
    }

    public func compose(ruleID: String, revision: UInt64, path: String, query: String, applied: Bool) async throws -> ComposeOutcome {
        guard applied else { throw ComposeError.draftNotApplied }
        guard client.host == "127.0.0.1" else { throw ComposeError.notLoopback }
        let response: ComposeResponse = try await client.send(
            .compose(ComposeBody(ruleID: ruleID, configRevision: revision, path: path, query: query))
        )
        let outcome = ComposeOutcome(
            entryURL: response.entryURL,
            backendURL: response.backendURL,
            ruleID: response.ruleID,
            configRevision: response.configRevision,
            available: response.available,
            requirements: response.requirements,
            expired: false
        )
        result = outcome
        return outcome
    }
}
