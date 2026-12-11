import AppKit
import Darwin

enum InstanceDisposition: Equatable {
    case acquired
    case activatedExisting
}

final class SingleInstanceClient {
    var onActivate: (@MainActor () -> Void)?
    private var fd: Int32 = -1
    private var source: DispatchSourceRead?

    func acquireOrActivate() async -> InstanceDisposition {
        let path = Self.socketPath()
        if Self.ping(path) {
            return .activatedExisting
        }
        unlink(path)
        if !bindAndListen(path) {
            return .acquired
        }
        return .acquired
    }

    private func bindAndListen(_ path: String) -> Bool {
        guard var address = Self.address(path) else { return false }
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return false }
        let bound = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard bound == 0, listen(fd, 4) == 0 else {
            close(fd)
            return false
        }
        self.fd = fd
        let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: .global())
        source.setEventHandler { [weak self] in
            self?.acceptClient()
        }
        source.resume()
        self.source = source
        return true
    }

    private func acceptClient() {
        let client = accept(fd, nil, nil)
        guard client >= 0 else { return }
        var buffer = [UInt8](repeating: 0, count: 32)
        let count = read(client, &buffer, buffer.count)
        close(client)
        guard count > 0, let text = String(bytes: buffer.prefix(count), encoding: .utf8), text.contains("activate") else {
            return
        }
        Task { @MainActor in
            self.onActivate?()
        }
    }

    private static func ping(_ path: String) -> Bool {
        guard var address = address(path) else { return false }
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return false }
        defer { close(fd) }
        let rc = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard rc == 0 else { return false }
        let message = "activate\n"
        _ = message.withCString { send(fd, $0, strlen($0), 0) }
        return true
    }

    private static func socketPath() -> String {
        let url = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/LocalProxy/run", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url.appendingPathComponent("ui.sock").path
    }

    private static func address(_ path: String) -> sockaddr_un? {
        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8CString)
        guard bytes.count <= MemoryLayout.size(ofValue: addr.sun_path) else { return nil }
        withUnsafeMutableBytes(of: &addr.sun_path) { raw in
            for (index, byte) in bytes.enumerated() {
                raw[index] = UInt8(bitPattern: byte)
            }
        }
        return addr
    }
}
