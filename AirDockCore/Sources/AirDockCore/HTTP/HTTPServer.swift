import Foundation
import Network

/// `ByteTransport` di atas `NWConnection`.
final class NWTransport: ByteTransport, @unchecked Sendable {
    let connection: NWConnection

    init(connection: NWConnection) {
        self.connection = connection
    }

    func receive() async throws -> Data? {
        try await withCheckedThrowingContinuation { cont in
            connection.receive(minimumIncompleteLength: 1, maximumLength: 1 << 20) { data, _, isComplete, error in
                if let data, !data.isEmpty {
                    cont.resume(returning: data)
                } else if let error {
                    cont.resume(throwing: error)
                } else if isComplete {
                    cont.resume(returning: nil)
                } else {
                    cont.resume(returning: Data())
                }
            }
        }
    }

    func send(_ data: Data) async throws {
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            connection.send(content: data, completion: .contentProcessed { error in
                if let error { cont.resume(throwing: error) } else { cont.resume() }
            })
        }
    }

    func close() {
        connection.cancel()
    }
}

/// Server TCP yang hanya menerima koneksi dari jaringan lokal / Tailscale.
public final class HTTPServer: @unchecked Sendable {
    public enum ServerError: Error, LocalizedError {
        case failed(String)

        public var errorDescription: String? {
            switch self {
            case .failed(let msg): return msg
            }
        }
    }

    private let handler: HTTPHandler
    private let requestedPort: UInt16
    private let queue = DispatchQueue(label: "airdock.http.listener")
    private let lock = NSLock()
    private var listener: NWListener?
    private var tasks: [ObjectIdentifier: (NWConnection, Task<Void, Never>)] = [:]
    /// Dipanggil untuk koneksi yang ditolak (misalnya alamat publik).
    public var onRejectedConnection: (@Sendable (String) -> Void)?
    /// Dipanggil kalau listener mati setelah berjalan (misalnya jaringan berubah).
    public var onFailure: (@Sendable (String) -> Void)?
    /// Saklar untuk tes: izinkan semua alamat.
    public var allowAllAddresses = false

    public private(set) var port: UInt16 = 0

    public init(port: UInt16, handler: HTTPHandler) {
        self.requestedPort = port
        self.handler = handler
    }

    /// Mulai mendengarkan. Kembali setelah listener siap, dengan port aktual.
    @discardableResult
    public func start() async throws -> UInt16 {
        let params = NWParameters.tcp
        params.allowLocalEndpointReuse = true
        let nwPort: NWEndpoint.Port = requestedPort == 0 ? .any : NWEndpoint.Port(rawValue: requestedPort)!
        let listener: NWListener
        do {
            listener = try NWListener(using: params, on: nwPort)
        } catch {
            throw ServerError.failed("Tidak bisa membuka port \(requestedPort): \(error.localizedDescription)")
        }
        listener.newConnectionHandler = { [weak self] conn in
            self?.accept(conn)
        }
        lock.withLock { self.listener = listener }

        let port: UInt16 = try await withCheckedThrowingContinuation { cont in
            let resumed = LockedFlag()
            listener.stateUpdateHandler = { [weak self, weak listener] state in
                switch state {
                case .ready:
                    if resumed.setOnce() {
                        cont.resume(returning: listener?.port?.rawValue ?? 0)
                    }
                case .failed(let error):
                    if resumed.setOnce() {
                        cont.resume(throwing: ServerError.failed(Self.describe(error, port: self?.requestedPort ?? 0)))
                    } else {
                        self?.onFailure?(Self.describe(error, port: self?.requestedPort ?? 0))
                    }
                    listener?.cancel()
                case .waiting(let error):
                    if resumed.setOnce() {
                        cont.resume(throwing: ServerError.failed(Self.describe(error, port: self?.requestedPort ?? 0)))
                        listener?.cancel()
                    }
                case .cancelled:
                    if resumed.setOnce() {
                        cont.resume(throwing: ServerError.failed("Server dihentikan"))
                    }
                default:
                    break
                }
            }
            listener.start(queue: queue)
        }
        self.port = port
        return port
    }

    private static func describe(_ error: NWError, port: UInt16) -> String {
        if case .posix(let code) = error, code == .EADDRINUSE {
            return "Port \(port) sudah dipakai aplikasi lain. Ganti port di Pengaturan."
        }
        return error.localizedDescription
    }

    public func stop() {
        let (listener, tasks) = lock.withLock { () -> (NWListener?, [(NWConnection, Task<Void, Never>)]) in
            let l = self.listener
            self.listener = nil
            let t = Array(self.tasks.values)
            self.tasks.removeAll()
            return (l, t)
        }
        listener?.cancel()
        for (conn, task) in tasks {
            task.cancel()
            conn.cancel()
        }
    }

    public var activeConnectionCount: Int {
        lock.withLock { tasks.count }
    }

    private func accept(_ conn: NWConnection) {
        let remote = AddressFilter.host(of: conn.endpoint)
        if !allowAllAddresses && !AddressFilter.isAllowed(remote) {
            onRejectedConnection?(remote)
            conn.cancel()
            return
        }
        let id = ObjectIdentifier(conn)
        let transport = NWTransport(connection: conn)
        let http = HTTPConnection(transport: transport, handler: handler, remoteAddress: remote)
        conn.stateUpdateHandler = { [weak conn] state in
            switch state {
            case .failed, .cancelled:
                conn?.cancel()
            default:
                break
            }
        }
        conn.start(queue: DispatchQueue(label: "airdock.http.conn"))
        // Task dibuat di dalam lock supaya penghapusan di akhir selalu terjadi setelah penyisipan.
        lock.withLock {
            let task = Task { [weak self] in
                await http.run()
                guard let self else { return }
                self.lock.withLock { _ = self.tasks.removeValue(forKey: id) }
            }
            tasks[id] = (conn, task)
        }
    }
}

final class LockedFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false

    /// `true` hanya pada panggilan pertama.
    func setOnce() -> Bool {
        lock.withLock {
            if value { return false }
            value = true
            return true
        }
    }
}
