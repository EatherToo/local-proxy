import Foundation

public enum KernelLaunchError: Error, Equatable {
    case binaryNotFound
    case spawnFailed
    case timedOut
}

public final class KernelLauncher {
    public var discovery: DiscoveryService
    public var binaryURL: URL?
    public var readyTimeout: TimeInterval

    public init(discovery: DiscoveryService = DiscoveryService(), binaryURL: URL? = nil, readyTimeout: TimeInterval = 10) {
        self.discovery = discovery
        self.binaryURL = binaryURL
        self.readyTimeout = readyTimeout
    }

    public func ensureStarted() async throws -> SessionDescriptor {
        if let existing = try? await discovery.discover() {
            return existing
        }
        guard let binary = Self.resolveBinary(explicit: binaryURL) else {
            throw KernelLaunchError.binaryNotFound
        }
        let dataDir = discovery.fileURL
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let process = Process()
        process.executableURL = binary
        process.arguments = ["--data-dir", dataDir.path]
        do {
            try process.run()
        } catch {
            throw KernelLaunchError.spawnFailed
        }
        let deadline = Date().addingTimeInterval(readyTimeout)
        while Date() < deadline {
            if let found = try? await discovery.discover() {
                return found
            }
            try await Task.sleep(nanoseconds: 200_000_000)
        }
        throw KernelLaunchError.timedOut
    }

    public static func resolveBinary(explicit: URL? = nil) -> URL? {
        if let explicit, FileManager.default.isExecutableFile(atPath: explicit.path) {
            return explicit
        }
        var candidates: [URL] = [
            Bundle.main.bundleURL.appendingPathComponent("Contents/MacOS/localproxyd"),
            Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/localproxyd"),
        ]
        if let argv0 = CommandLine.arguments.first {
            candidates.append(URL(fileURLWithPath: argv0).deletingLastPathComponent().appendingPathComponent("localproxyd"))
        }
        return candidates.first { FileManager.default.isExecutableFile(atPath: $0.path) }
    }
}
