import Foundation

public final class EventSubscription: @unchecked Sendable {
    public let stream: AsyncStream<EventEnvelope>
    private let continuation: AsyncStream<EventEnvelope>.Continuation
    private let onCancel: () -> Void
    private let lock = NSLock()
    private var cancelled = false

    public init(onCancel: @escaping () -> Void = {}) {
        var held: AsyncStream<EventEnvelope>.Continuation!
        stream = AsyncStream { continuation in
            held = continuation
        }
        continuation = held
        self.onCancel = onCancel
    }

    public func yield(_ event: EventEnvelope) {
        continuation.yield(event)
    }

    public func cancel() {
        lock.lock()
        let should = !cancelled
        cancelled = true
        lock.unlock()
        guard should else { return }
        continuation.finish()
        onCancel()
    }
}

public protocol EventConnecting: AnyObject {
    func open(session: SessionDescriptor, after cursor: String) -> EventSubscription
}

public final class EventStreamClient: @unchecked Sendable {
    private let lock = NSLock()
    private var stopped = false
    private var task: URLSessionDataTask?
    private var session: URLSession?

    public init() {}

    public func stop() {
        lock.lock()
        stopped = true
        task?.cancel()
        session?.invalidateAndCancel()
        lock.unlock()
    }

    public func pump(sessionDescriptor: SessionDescriptor, after cursor: String, subscription: EventSubscription) async {
        var delay: UInt64 = 500_000_000
        var resume = cursor
        while !isStopped {
            do {
                let next = try await readOnce(sessionDescriptor, after: resume, subscription: subscription)
                if let next { resume = next }
                if isStopped { return }
            } catch let error as ControlFailure where error.status == 401 || error.code == "unauthorized" {
                return
            } catch {
                if isStopped { return }
            }
            if isStopped { return }
            let jitter = UInt64.random(in: 0...200_000_000)
            let wait = min(delay, 10_000_000_000) + jitter
            try? await Task.sleep(nanoseconds: wait)
            delay = min(delay * 2, 10_000_000_000)
        }
    }

    private var isStopped: Bool {
        lock.lock()
        defer { lock.unlock() }
        return stopped
    }

    private func readOnce(_ descriptor: SessionDescriptor, after: String, subscription: EventSubscription) async throws -> String? {
        let clientSession = makeSession()
        let endpoint = Endpoint.events(after: after)
        var request = try ControlClient.makeRequest(
            host: descriptor.host,
            port: descriptor.port,
            token: descriptor.token.value,
            endpoint: endpoint,
            idempotencyKey: nil
        )
        request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        let (bytes, response) = try await clientSession.bytes(for: request)
        if let http = response as? HTTPURLResponse, http.statusCode == 401 {
            throw ControlFailure(status: 401, code: "unauthorized")
        }
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw ControlFailure(status: http.statusCode, code: "bad_response")
        }
        var parser = SSEParser()
        var buffer = [UInt8]()
        buffer.reserveCapacity(4096)
        var lastID: String?
        for try await byte in bytes {
            if isStopped { break }
            buffer.append(byte)
            if buffer.count >= 1024 || byte == 0x0A {
                let events = parser.feed(Data(buffer))
                buffer.removeAll(keepingCapacity: true)
                lastID = yield(events, to: subscription) ?? lastID
            }
        }
        if !buffer.isEmpty {
            lastID = yield(parser.feed(Data(buffer)), to: subscription) ?? lastID
        }
        lastID = yield(parser.finish(), to: subscription) ?? lastID
        return lastID
    }

    private func yield(_ events: [ServerEvent], to subscription: EventSubscription) -> String? {
        var last: String?
        for event in events {
            guard let payload = event.data.data(using: .utf8),
                  let envelope = try? ControlJSON.decoder.decode(EventEnvelope.self, from: payload) else {
                continue
            }
            subscription.yield(envelope)
            last = envelope.id
        }
        return last
    }

    private func makeSession() -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.httpCookieAcceptPolicy = .never
        config.urlCache = nil
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.timeoutIntervalForRequest = 86_400
        config.timeoutIntervalForResource = 7 * 24 * 60 * 60
        config.connectionProxyDictionary = [
            kCFNetworkProxiesHTTPEnable as String: NSNumber(value: 0),
        ]
        let session = URLSession(configuration: config)
        lock.lock()
        self.session = session
        lock.unlock()
        return session
    }
}

public final class LiveEventConnector: EventConnecting {
    public init() {}

    public func open(session: SessionDescriptor, after cursor: String) -> EventSubscription {
        let client = EventStreamClient()
        let subscription = EventSubscription(onCancel: { client.stop() })
        Task {
            await client.pump(sessionDescriptor: session, after: cursor, subscription: subscription)
            // An expired session must close the stream so SessionCoordinator
            // can rediscover it. There is no separate runtime polling fallback.
            subscription.cancel()
        }
        return subscription
    }
}
