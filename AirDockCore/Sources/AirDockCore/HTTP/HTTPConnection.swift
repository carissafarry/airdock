import Foundation

/// Menjalankan siklus request/respons HTTP/1.1 (keep-alive) di satu koneksi.
final class HTTPConnection: @unchecked Sendable {
    let transport: ByteTransport
    let stream: ByteStream
    let handler: HTTPHandler
    let remoteAddress: String

    init(transport: ByteTransport, handler: HTTPHandler, remoteAddress: String) {
        self.transport = transport
        self.stream = ByteStream(transport: transport)
        self.handler = handler
        self.remoteAddress = remoteAddress
    }

    func run() async {
        defer { transport.close() }
        do {
            while !Task.isCancelled {
                guard let head = try await stream.readHead() else { return }
                let request: HTTPRequest
                let kind: HTTPBodyReader.Kind
                do {
                    request = try HTTPParser.parseHead(head, remoteAddress: remoteAddress)
                    kind = try HTTPParser.bodyKind(for: request)
                } catch {
                    try await write(.text(400, "Bad Request"), isHead: false, close: true)
                    return
                }
                let body = HTTPBodyReader(stream: stream, kind: kind)
                if body.hasBody,
                   request.headers["Expect"]?.lowercased() == "100-continue" {
                    let transport = self.transport
                    body.onFirstRead = {
                        try await transport.send(Data("HTTP/1.1 100 Continue\r\n\r\n".utf8))
                    }
                }

                let response = await handler.handle(request, body: body)

                // Body yang belum terbaca: buang kalau kecil, kalau besar tutup koneksi.
                var close = response.closeConnection || request.wantsClose
                if !body.isComplete && !close {
                    if body.onFirstRead != nil {
                        // Klien masih menunggu 100-continue, belum mengirim body.
                        close = true
                    } else if try await !body.drain(limit: 256 * 1024) {
                        close = true
                    }
                }
                try await write(response, isHead: request.method == "HEAD", close: close)
                if close { return }
            }
        } catch {
            return
        }
    }

    private func write(_ response: HTTPResponse, isHead: Bool, close: Bool) async throws {
        var response = response
        response.closeConnection = close
        if response.headers["Date"] == nil {
            response.headers.set("Date", HTTPDate.rfc1123(Date()))
        }
        response.headers.set("Server", "AirDock")
        let noBody = response.status == 204 || response.status == 304 || (100..<200).contains(response.status)
        let head = HTTPParser.serializeHead(response, contentLength: noBody ? nil : response.body.length)
        if isHead || noBody {
            try await transport.send(head)
            return
        }
        switch response.body {
        case .empty:
            try await transport.send(head)
        case .data(let data):
            if data.count <= 64 * 1024 {
                try await transport.send(head + data)
            } else {
                try await transport.send(head)
                try await transport.send(data)
            }
        case .file(let url, let offset, let length):
            try await transport.send(head)
            let handle = try FileHandle(forReadingFrom: url)
            defer { try? handle.close() }
            try handle.seek(toOffset: offset)
            var left = length
            while left > 0 {
                let n = Int(min(left, 1 << 20))
                guard let chunk = try handle.read(upToCount: n), !chunk.isEmpty else {
                    throw HTTPError.connectionClosed
                }
                try await transport.send(chunk)
                left -= UInt64(chunk.count)
            }
        }
    }
}

public enum HTTPDate {
    private static let lock = NSLock()
    private static let rfc1123Formatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "GMT")
        f.dateFormat = "EEE, dd MMM yyyy HH:mm:ss 'GMT'"
        return f
    }()
    private static let isoFormatter: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()

    public static func rfc1123(_ date: Date) -> String {
        lock.lock(); defer { lock.unlock() }
        return rfc1123Formatter.string(from: date)
    }

    public static func iso8601(_ date: Date) -> String {
        lock.lock(); defer { lock.unlock() }
        return isoFormatter.string(from: date)
    }
}
