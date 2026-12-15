import Foundation

/// Header HTTP dengan nama yang tidak peka huruf besar/kecil. Urutan dipertahankan.
public struct HTTPHeaders: Sendable, Sequence {
    public private(set) var fields: [(name: String, value: String)] = []

    public init(_ fields: [(String, String)] = []) {
        self.fields = fields.map { (name: $0.0, value: $0.1) }
    }

    /// Nilai pertama untuk nama header tersebut.
    public subscript(name: String) -> String? {
        fields.first { $0.name.caseInsensitiveCompare(name) == .orderedSame }?.value
    }

    public func values(_ name: String) -> [String] {
        fields.filter { $0.name.caseInsensitiveCompare(name) == .orderedSame }.map(\.value)
    }

    public mutating func add(_ name: String, _ value: String) {
        fields.append((name: name, value: value))
    }

    /// Ganti semua header bernama `name` dengan satu nilai.
    public mutating func set(_ name: String, _ value: String) {
        remove(name)
        add(name, value)
    }

    public mutating func remove(_ name: String) {
        fields.removeAll { $0.name.caseInsensitiveCompare(name) == .orderedSame }
    }

    public func makeIterator() -> IndexingIterator<[(name: String, value: String)]> {
        fields.makeIterator()
    }
}

public struct HTTPRequest: Sendable {
    public var method: String
    /// Request-target mentah, misalnya `/Foto%20Liburan/a.jpg?format=json`.
    public var target: String
    public var version: String
    public var headers: HTTPHeaders
    public var remoteAddress: String

    public init(method: String, target: String, version: String = "HTTP/1.1",
                headers: HTTPHeaders = HTTPHeaders(), remoteAddress: String = "") {
        self.method = method
        self.target = target
        self.version = version
        self.headers = headers
        self.remoteAddress = remoteAddress
    }

    /// Path mentah (masih percent-encoded), tanpa query. Target absolut (`http://host/x`) diubah jadi path.
    public var rawPath: String {
        var t = target
        if let schemeEnd = t.range(of: "://") {
            let afterScheme = t[schemeEnd.upperBound...]
            if let slash = afterScheme.firstIndex(of: "/") {
                t = String(afterScheme[slash...])
            } else {
                t = "/"
            }
        }
        if let q = t.firstIndex(of: "?") { t = String(t[..<q]) }
        return t.isEmpty ? "/" : t
    }

    public var query: String? {
        guard let q = target.firstIndex(of: "?") else { return nil }
        return String(target[target.index(after: q)...])
    }

    public func queryValue(_ key: String) -> String? {
        guard let query else { return nil }
        for pair in query.split(separator: "&") {
            let parts = pair.split(separator: "=", maxSplits: 1)
            if parts.first.map(String.init) == key {
                return parts.count > 1 ? String(parts[1]).removingPercentEncoding : ""
            }
        }
        return nil
    }

    /// Klien minta koneksi ditutup setelah respons ini.
    public var wantsClose: Bool {
        let conn = headers["Connection"]?.lowercased() ?? ""
        if conn.contains("close") { return true }
        if version == "HTTP/1.0" && !conn.contains("keep-alive") { return true }
        return false
    }
}

public enum HTTPResponseBody: Sendable {
    case empty
    case data(Data)
    /// Kirim sebagian file: mulai dari `offset`, sepanjang `length` byte.
    case file(URL, offset: UInt64, length: UInt64)

    var length: UInt64 {
        switch self {
        case .empty: return 0
        case .data(let d): return UInt64(d.count)
        case .file(_, _, let length): return length
        }
    }
}

public struct HTTPResponse: Sendable {
    public var status: Int
    public var headers: HTTPHeaders
    public var body: HTTPResponseBody
    /// Paksa tutup koneksi setelah respons (misalnya body request belum terbaca).
    public var closeConnection: Bool

    public init(status: Int, headers: HTTPHeaders = HTTPHeaders(), body: HTTPResponseBody = .empty,
                closeConnection: Bool = false) {
        self.status = status
        self.headers = headers
        self.body = body
        self.closeConnection = closeConnection
    }

    public static func text(_ status: Int, _ text: String, headers: HTTPHeaders = HTTPHeaders()) -> HTTPResponse {
        var h = headers
        h.set("Content-Type", "text/plain; charset=utf-8")
        return HTTPResponse(status: status, headers: h, body: .data(Data(text.utf8)))
    }

    public static func xml(_ status: Int, _ xml: String, headers: HTTPHeaders = HTTPHeaders()) -> HTTPResponse {
        var h = headers
        h.set("Content-Type", "application/xml; charset=\"utf-8\"")
        return HTTPResponse(status: status, headers: h, body: .data(Data(xml.utf8)))
    }

    public static func status(_ status: Int) -> HTTPResponse {
        HTTPResponse(status: status)
    }
}

public enum HTTPStatus {
    public static func reason(_ code: Int) -> String {
        switch code {
        case 100: return "Continue"
        case 200: return "OK"
        case 201: return "Created"
        case 204: return "No Content"
        case 206: return "Partial Content"
        case 207: return "Multi-Status"
        case 301: return "Moved Permanently"
        case 302: return "Found"
        case 304: return "Not Modified"
        case 400: return "Bad Request"
        case 401: return "Unauthorized"
        case 403: return "Forbidden"
        case 404: return "Not Found"
        case 405: return "Method Not Allowed"
        case 409: return "Conflict"
        case 411: return "Length Required"
        case 412: return "Precondition Failed"
        case 413: return "Payload Too Large"
        case 415: return "Unsupported Media Type"
        case 416: return "Range Not Satisfiable"
        case 423: return "Locked"
        case 424: return "Failed Dependency"
        case 500: return "Internal Server Error"
        case 501: return "Not Implemented"
        case 502: return "Bad Gateway"
        case 503: return "Service Unavailable"
        case 507: return "Insufficient Storage"
        default: return "Status \(code)"
        }
    }
}

/// Penanganan request. `body` dibaca sesuai kebutuhan (streaming).
public protocol HTTPHandler: AnyObject, Sendable {
    func handle(_ request: HTTPRequest, body: HTTPBodyReader) async -> HTTPResponse
}
