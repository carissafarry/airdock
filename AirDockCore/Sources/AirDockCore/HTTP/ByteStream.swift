import Foundation

public enum HTTPError: Error, Equatable {
    case connectionClosed
    case headerTooLarge
    case malformedRequest(String)
    case malformedChunk
    case lineTooLong
}

/// Sumber byte dua arah (koneksi TCP, atau tiruan di tes).
public protocol ByteTransport: AnyObject, Sendable {
    /// `nil` artinya koneksi sudah ditutup oleh klien.
    func receive() async throws -> Data?
    func send(_ data: Data) async throws
    func close()
}

/// Pembaca berpenyangga di atas `ByteTransport`.
public final class ByteStream: @unchecked Sendable {
    let transport: ByteTransport
    private var buffer = Data()
    private static let crlf = Data([13, 10])
    private static let crlfcrlf = Data([13, 10, 13, 10])

    public init(transport: ByteTransport) {
        self.transport = transport
    }

    /// Ambil data baru dari transport ke buffer. `false` kalau EOF.
    private func fill() async throws -> Bool {
        guard let chunk = try await transport.receive() else { return false }
        buffer.append(chunk)
        return true
    }

    /// Baca kepala request sampai `\r\n\r\n`. `nil` kalau koneksi ditutup rapi sebelum ada request.
    public func readHead(limit: Int = 64 * 1024) async throws -> Data? {
        while true {
            // Abaikan CRLF kosong di antara request (diizinkan RFC 9112).
            while buffer.starts(with: Self.crlf) {
                buffer = Data(buffer.dropFirst(2))
            }
            if let r = buffer.range(of: Self.crlfcrlf) {
                let head = Data(buffer[buffer.startIndex..<r.lowerBound])
                buffer = Data(buffer[r.upperBound...])
                return head
            }
            if buffer.count > limit { throw HTTPError.headerTooLarge }
            if try await !fill() {
                if buffer.isEmpty { return nil }
                throw HTTPError.connectionClosed
            }
        }
    }

    /// Baca satu baris (tanpa CRLF).
    public func readLine(limit: Int = 8 * 1024) async throws -> String {
        while true {
            if let r = buffer.range(of: Self.crlf) {
                let line = String(decoding: buffer[buffer.startIndex..<r.lowerBound], as: UTF8.self)
                buffer = Data(buffer[r.upperBound...])
                return line
            }
            if buffer.count > limit { throw HTTPError.lineTooLong }
            if try await !fill() { throw HTTPError.connectionClosed }
        }
    }

    /// Baca paling banyak `maxCount` byte (minimal 1). Melempar kalau EOF.
    public func read(upTo maxCount: Int) async throws -> Data {
        if buffer.isEmpty {
            guard let chunk = try await transport.receive() else { throw HTTPError.connectionClosed }
            if chunk.count <= maxCount { return chunk }
            buffer = chunk
        }
        if buffer.count <= maxCount {
            let out = buffer
            buffer = Data()
            return out
        }
        let out = Data(buffer.prefix(maxCount))
        buffer = Data(buffer.dropFirst(maxCount))
        return out
    }
}

/// Body request yang dibaca bertahap, supaya file besar langsung mengalir ke disk.
public final class HTTPBodyReader: @unchecked Sendable {
    enum Kind {
        case none
        case length(UInt64)
        case chunked
    }

    private let stream: ByteStream?
    private let kind: Kind
    private var remaining: UInt64 = 0
    private var chunkRemaining: UInt64 = 0
    private var needChunkCRLF = false
    private var started = false
    public private(set) var isComplete: Bool
    public private(set) var bytesRead: UInt64 = 0
    /// Dipanggil sekali sebelum pembacaan pertama (untuk `Expect: 100-continue`).
    var onFirstRead: (() async throws -> Void)?

    static let maxChunk = 1 << 20

    init(stream: ByteStream?, kind: Kind) {
        self.stream = stream
        self.kind = kind
        switch kind {
        case .none:
            isComplete = true
        case .length(let n):
            remaining = n
            isComplete = n == 0
        case .chunked:
            isComplete = false
        }
    }

    /// Body kosong (untuk tes atau request tanpa body).
    public static var empty: HTTPBodyReader { HTTPBodyReader(stream: nil, kind: .none) }

    /// Body dari data di memori (untuk pembungkus handler, misalnya logging).
    public static func buffered(_ data: Data) -> HTTPBodyReader {
        let r = HTTPBodyReader(stream: nil, kind: data.isEmpty ? .none : .length(UInt64(data.count)))
        r.preloaded = data.isEmpty ? nil : data
        return r
    }
    private var preloaded: Data?

    /// Ukuran body kalau diketahui (Content-Length).
    public var declaredLength: UInt64? {
        if case .length(let n) = kind { return n }
        return nil
    }

    /// Ada body yang mungkin berisi data.
    public var hasBody: Bool {
        switch kind {
        case .none: return false
        case .length(let n): return n > 0
        case .chunked: return true
        }
    }

    /// Potongan berikutnya, atau `nil` kalau body sudah habis.
    public func next() async throws -> Data? {
        if isComplete { return nil }
        if let data = preloaded {
            preloaded = nil
            isComplete = true
            bytesRead = UInt64(data.count)
            return data
        }
        guard let stream else { return nil }
        if !started {
            started = true
            if let hook = onFirstRead {
                onFirstRead = nil
                try await hook()
            }
        }
        switch kind {
        case .none:
            return nil
        case .length:
            let data = try await stream.read(upTo: Int(min(remaining, UInt64(Self.maxChunk))))
            remaining -= UInt64(data.count)
            bytesRead += UInt64(data.count)
            if remaining == 0 { isComplete = true }
            return data
        case .chunked:
            if chunkRemaining == 0 {
                if needChunkCRLF {
                    let line = try await stream.readLine()
                    guard line.isEmpty else { throw HTTPError.malformedChunk }
                    needChunkCRLF = false
                }
                let sizeLine = try await stream.readLine()
                let hex = sizeLine.split(separator: ";", maxSplits: 1).first.map {
                    $0.trimmingCharacters(in: .whitespaces)
                } ?? ""
                guard let size = UInt64(hex, radix: 16) else { throw HTTPError.malformedChunk }
                if size == 0 {
                    // Lewati trailer sampai baris kosong.
                    while try await !stream.readLine().isEmpty {}
                    isComplete = true
                    return nil
                }
                chunkRemaining = size
            }
            let data = try await stream.read(upTo: Int(min(chunkRemaining, UInt64(Self.maxChunk))))
            chunkRemaining -= UInt64(data.count)
            bytesRead += UInt64(data.count)
            if chunkRemaining == 0 { needChunkCRLF = true }
            return data
        }
    }

    /// Baca seluruh body ke memori (untuk body XML kecil). Melempar kalau melebihi `limit`.
    public func readAll(limit: Int = 1 << 20) async throws -> Data {
        var out = Data()
        while let chunk = try await next() {
            out.append(chunk)
            if out.count > limit { throw HTTPError.malformedRequest("body terlalu besar") }
        }
        return out
    }

    /// Buang sisa body. `false` kalau melebihi `limit` (koneksi sebaiknya ditutup).
    public func drain(limit: UInt64 = .max) async throws -> Bool {
        var total: UInt64 = 0
        while let chunk = try await next() {
            total += UInt64(chunk.count)
            if total > limit { return false }
        }
        return true
    }
}

enum HTTPParser {
    static func parseHead(_ head: Data, remoteAddress: String) throws -> HTTPRequest {
        let text = String(decoding: head, as: UTF8.self)
        var lines = text.components(separatedBy: "\r\n")
        guard !lines.isEmpty else { throw HTTPError.malformedRequest("kosong") }
        let requestLine = lines.removeFirst()
        let parts = requestLine.split(separator: " ", omittingEmptySubsequences: true)
        guard parts.count == 3, parts[2].hasPrefix("HTTP/") else {
            throw HTTPError.malformedRequest("request line: \(requestLine)")
        }
        var headers = HTTPHeaders()
        for line in lines where !line.isEmpty {
            guard let colon = line.firstIndex(of: ":") else {
                throw HTTPError.malformedRequest("header: \(line)")
            }
            let name = line[..<colon].trimmingCharacters(in: .whitespaces)
            let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            headers.add(name, value)
        }
        return HTTPRequest(method: String(parts[0]).uppercased(), target: String(parts[1]),
                           version: String(parts[2]), headers: headers, remoteAddress: remoteAddress)
    }

    static func bodyKind(for request: HTTPRequest) throws -> HTTPBodyReader.Kind {
        if let te = request.headers["Transfer-Encoding"]?.lowercased(), te.contains("chunked") {
            return .chunked
        }
        if let cl = request.headers["Content-Length"] {
            guard let n = UInt64(cl.trimmingCharacters(in: .whitespaces)) else {
                throw HTTPError.malformedRequest("Content-Length: \(cl)")
            }
            return n == 0 ? .none : .length(n)
        }
        return .none
    }

    static func serializeHead(_ response: HTTPResponse, contentLength: UInt64?) -> Data {
        var s = "HTTP/1.1 \(response.status) \(HTTPStatus.reason(response.status))\r\n"
        var headers = response.headers
        if let contentLength {
            headers.set("Content-Length", String(contentLength))
        }
        if response.closeConnection {
            headers.set("Connection", "close")
        }
        for field in headers {
            s += "\(field.name): \(field.value)\r\n"
        }
        s += "\r\n"
        return Data(s.utf8)
    }
}
