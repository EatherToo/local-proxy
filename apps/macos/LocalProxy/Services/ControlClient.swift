import Foundation

public struct ControlFailure: Error, Equatable, Sendable {
    public var status: Int
    public var code: String
    public var message: String

    public init(status: Int, code: String, message: String = "") {
        self.status = status
        self.code = code
        self.message = message
    }
}

public enum ControlClientError: Error, Equatable {
    case notLoopback
    case invalidPort
}

public struct Endpoint: Sendable {
    public var method: String
    public var path: String
    public var query: [URLQueryItem]
    public var body: Data?
    public var timeout: TimeInterval

    public init(method: String, path: String, query: [URLQueryItem] = [], body: Data? = nil, timeout: TimeInterval = 5) {
        self.method = method
        self.path = path
        self.query = query
        self.body = body
        self.timeout = timeout
    }

    public static var health: Endpoint { Endpoint(method: "GET", path: "/v1/health") }
    public static var state: Endpoint { Endpoint(method: "GET", path: "/v1/state") }
    public static var config: Endpoint { Endpoint(method: "GET", path: "/v1/config") }
    public static var certStatus: Endpoint { Endpoint(method: "GET", path: "/v1/cert/status") }

    public static func validate(_ body: ValidateBody) throws -> Endpoint {
        Endpoint(method: "POST", path: "/v1/config/validate", body: try ControlJSON.encoder.encode(body), timeout: 10)
    }

    public static func apply(_ body: ApplyBody) throws -> Endpoint {
        Endpoint(method: "PUT", path: "/v1/config", body: try ControlJSON.encoder.encode(body))
    }

    public static func mode(_ mode: ProxyMode, start: Bool, body: ModeActionBody) throws -> Endpoint {
        let action = start ? "start" : "stop"
        return Endpoint(method: "POST", path: "/v1/modes/\(mode.rawValue)/\(action)", body: try ControlJSON.encoder.encode(body))
    }

    public static func compose(_ body: ComposeBody) throws -> Endpoint {
        Endpoint(method: "POST", path: "/v1/urls/compose", body: try ControlJSON.encoder.encode(body))
    }

    public static func certInstall(_ body: CertActionBody) throws -> Endpoint {
        Endpoint(method: "POST", path: "/v1/cert/install", body: try ControlJSON.encoder.encode(body), timeout: 30)
    }

    public static func certUninstall(_ body: CertActionBody) throws -> Endpoint {
        Endpoint(method: "POST", path: "/v1/cert/uninstall", body: try ControlJSON.encoder.encode(body), timeout: 30)
    }

    public static func certExport() throws -> Endpoint {
        Endpoint(method: "POST", path: "/v1/cert/export", body: try ControlJSON.encoder.encode(CertExportBody(format: "pem")))
    }

    public static func events(after: String?) -> Endpoint {
        var query: [URLQueryItem] = []
        if let after, !after.isEmpty {
            query.append(URLQueryItem(name: "after", value: after))
        }
        return Endpoint(method: "GET", path: "/v1/events", query: query, timeout: 86_400)
    }

    public static func requests(limit: Int) -> Endpoint {
        Endpoint(method: "GET", path: "/v1/requests", query: [URLQueryItem(name: "limit", value: String(limit))])
    }

    public static func logs(limit: Int) -> Endpoint {
        Endpoint(method: "GET", path: "/v1/logs", query: [URLQueryItem(name: "limit", value: String(limit))])
    }

    public static var deleteLogs: Endpoint {
        Endpoint(method: "DELETE", path: "/v1/logs", body: Data("{}".utf8))
    }

    public static var quit: Endpoint {
        Endpoint(method: "POST", path: "/v1/app/quit", body: Data("{}".utf8), timeout: 20)
    }

    public static func operation(_ id: String) -> Endpoint {
        Endpoint(method: "GET", path: "/v1/operations/\(id)")
    }
}

public final class ControlClient: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    public let host: String
    public let port: Int
    public let token: SessionToken
    private var httpSession: URLSession!

    public init(host: String, port: Int, token: SessionToken) {
        self.host = host
        self.port = port
        self.token = token
        super.init()
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.httpCookieAcceptPolicy = .never
        config.urlCache = nil
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.timeoutIntervalForRequest = 5
        config.timeoutIntervalForResource = 60 * 60
        config.connectionProxyDictionary = [
            kCFNetworkProxiesHTTPEnable as String: NSNumber(value: 0),
        ]
        httpSession = URLSession(configuration: config, delegate: self, delegateQueue: nil)
    }

    public static func makeRequest(
        host: String,
        port: Int,
        token: String,
        endpoint: Endpoint,
        idempotencyKey: String?,
        requestID: String = UUID().uuidString
    ) throws -> URLRequest {
        guard host == "127.0.0.1" else { throw ControlClientError.notLoopback }
        guard (1...65535).contains(port) else { throw ControlClientError.invalidPort }
        var components = URLComponents()
        components.scheme = "http"
        components.host = host
        components.port = port
        components.path = endpoint.path
        if !endpoint.query.isEmpty {
            components.queryItems = endpoint.query
        }
        guard let url = components.url, url.host == "127.0.0.1" else {
            throw ControlClientError.notLoopback
        }
        var request = URLRequest(url: url)
        request.httpMethod = endpoint.method
        request.httpBody = endpoint.body
        request.timeoutInterval = endpoint.timeout
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue(requestID, forHTTPHeaderField: "X-Request-ID")
        if endpoint.body != nil {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        if let idempotencyKey {
            request.setValue(idempotencyKey, forHTTPHeaderField: "Idempotency-Key")
        }
        return request
    }

    public func send<T: Codable>(_ endpoint: Endpoint, idempotencyKey: String? = nil) async throws -> T {
        let request = try Self.makeRequest(
            host: host,
            port: port,
            token: token.value,
            endpoint: endpoint,
            idempotencyKey: idempotencyKey
        )
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await httpSession.data(for: request)
        } catch let error as URLError where error.code == .timedOut {
            throw ControlFailure(status: 0, code: "timeout", message: "timeout")
        }
        guard let http = response as? HTTPURLResponse else {
            throw ControlFailure(status: -1, code: "bad_response")
        }
        if http.statusCode == 401 {
            throw ControlFailure(status: 401, code: "unauthorized")
        }
        let envelope: Envelope<T>
        do {
            envelope = try ControlJSON.decoder.decode(Envelope<T>.self, from: data)
        } catch {
            throw ControlFailure(status: http.statusCode, code: "bad_response")
        }
        if let error = envelope.error {
            throw ControlFailure(status: http.statusCode, code: error.code, message: error.message)
        }
        if (200..<300).contains(http.statusCode), let value = envelope.data {
            return value
        }
        throw ControlFailure(status: http.statusCode, code: "bad_response")
    }

    public func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        completionHandler(nil)
    }
}

public protocol ControlPlane: AnyObject {
    func health(_ session: SessionDescriptor) async throws -> HealthData
    func state(_ session: SessionDescriptor) async throws -> StateSnapshot
    func config(_ session: SessionDescriptor) async throws -> ConfigEnvelope
    func certificate(_ session: SessionDescriptor) async throws -> CertificateStatus
    func requests(_ session: SessionDescriptor, limit: Int) async throws -> RequestPage
    func logs(_ session: SessionDescriptor, limit: Int) async throws -> LogPage
}

public final class LiveControlPlane: ControlPlane {
    public init() {}

    public func health(_ session: SessionDescriptor) async throws -> HealthData {
        try await client(session).send(.health)
    }

    public func state(_ session: SessionDescriptor) async throws -> StateSnapshot {
        try await client(session).send(.state)
    }

    public func config(_ session: SessionDescriptor) async throws -> ConfigEnvelope {
        try await client(session).send(.config)
    }

    public func certificate(_ session: SessionDescriptor) async throws -> CertificateStatus {
        try await client(session).send(.certStatus)
    }

    public func requests(_ session: SessionDescriptor, limit: Int) async throws -> RequestPage {
        try await client(session).send(.requests(limit: limit))
    }

    public func logs(_ session: SessionDescriptor, limit: Int) async throws -> LogPage {
        try await client(session).send(.logs(limit: limit))
    }

    private func client(_ session: SessionDescriptor) throws -> ControlClient {
        guard session.host == "127.0.0.1" else { throw ControlClientError.notLoopback }
        return ControlClient(host: session.host, port: session.port, token: session.token)
    }
}
