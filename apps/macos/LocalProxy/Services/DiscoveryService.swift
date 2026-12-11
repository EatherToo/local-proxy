import Darwin
import Foundation

public struct SessionDescriptor: Equatable, Sendable {
    public var instanceID: String
    public var host: String
    public var port: Int
    public var token: SessionToken
    public var protocolVersion: Int
    public var pid: Int
    public var processStartTime: String

    public init(
        instanceID: String,
        host: String = "127.0.0.1",
        port: Int,
        token: SessionToken,
        protocolVersion: Int,
        pid: Int,
        processStartTime: String
    ) {
        self.instanceID = instanceID
        self.host = host
        self.port = port
        self.token = token
        self.protocolVersion = protocolVersion
        self.pid = pid
        self.processStartTime = processStartTime
    }
}

public struct DiscoveryFile: Codable, Equatable, Sendable {
    public var protocolVersion: Int
    public var instanceID: String
    public var pid: Int
    public var processStartTime: String
    public var port: Int
    public var token: String

    enum CodingKeys: String, CodingKey {
        case protocolVersion = "protocol_version"
        case instanceID = "instance_id"
        case pid
        case processStartTime = "process_start_time"
        case port
        case token
    }
}

public enum DiscoveryError: Error, Equatable {
    case notFound
    case unreadable
    case invalidPermission
    case notLoopback
    case invalidPort
    case staleInstance
    case symlinkRejected
}

public protocol DiscoveryProviding: AnyObject {
    func discover() async throws -> SessionDescriptor
}

public final class DiscoveryService: DiscoveryProviding {
    public let fileURL: URL

    public init(fileURL: URL? = nil) {
        if let fileURL {
            self.fileURL = fileURL
        } else {
            let base = FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent("Library/Application Support/LocalProxy/run/discovery.json")
            self.fileURL = base
        }
    }

    public func discover() async throws -> SessionDescriptor {
        let path = fileURL.path
        guard FileManager.default.fileExists(atPath: path) else { throw DiscoveryError.notFound }
        let values = try fileURL.resourceValues(forKeys: [.isSymbolicLinkKey])
        if values.isSymbolicLink == true { throw DiscoveryError.symlinkRejected }
        let attrs = try FileManager.default.attributesOfItem(atPath: path)
        if let owner = attrs[.ownerAccountID] as? NSNumber, owner.uint32Value != getuid() {
            throw DiscoveryError.invalidPermission
        }
        let mode = (attrs[.posixPermissions] as? NSNumber)?.uint16Value ?? 0o777
        if mode & 0o077 != 0 { throw DiscoveryError.invalidPermission }
        let data: Data
        do {
            data = try Data(contentsOf: fileURL)
        } catch {
            throw DiscoveryError.unreadable
        }
        let file = try JSONDecoder().decode(DiscoveryFile.self, from: data)
        guard file.port > 0, file.port <= 65535 else { throw DiscoveryError.invalidPort }
        guard !file.instanceID.isEmpty, !file.token.isEmpty, !file.processStartTime.isEmpty else {
            throw DiscoveryError.unreadable
        }
        if kill(pid_t(file.pid), 0) != 0 {
            throw DiscoveryError.staleInstance
        }
        return SessionDescriptor(
            instanceID: file.instanceID,
            host: "127.0.0.1",
            port: file.port,
            token: SessionToken(file.token),
            protocolVersion: file.protocolVersion,
            pid: file.pid,
            processStartTime: file.processStartTime
        )
    }
}
