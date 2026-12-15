import Foundation
import CryptoKit

/// Kredensial server. Password tidak disimpan; yang disimpan HA1 = MD5(username:realm:password),
/// cukup untuk memverifikasi Digest maupun Basic.
public struct Credentials: Sendable, Equatable, Codable {
    public static let realm = "AirDock"

    public let username: String
    public let ha1: String

    public init(username: String, ha1: String) {
        self.username = username
        self.ha1 = ha1
    }

    public init(username: String, password: String) {
        self.username = username
        self.ha1 = Digest.md5Hex("\(username):\(Self.realm):\(password)")
    }

    public var isValid: Bool { !username.isEmpty && ha1.count == 32 }
}

enum Digest {
    static func md5Hex(_ s: String) -> String {
        Insecure.MD5.hash(data: Data(s.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    static func constantTimeEquals(_ a: String, _ b: String) -> Bool {
        let x = Array(a.utf8), y = Array(b.utf8)
        guard x.count == y.count else { return false }
        var diff: UInt8 = 0
        for i in 0..<x.count { diff |= x[i] ^ y[i] }
        return diff == 0
    }
}

/// Autentikasi HTTP Digest (RFC 7616, MD5, qop=auth) dan Basic. Tanpa kredensial valid,
/// setiap request ditolak; tidak ada mode tanpa login.
public final class Authenticator: @unchecked Sendable {
    public enum Result: Equatable {
        case authorized
        /// Tidak ada / salah kredensial. `stale` = nonce kedaluwarsa, klien cukup mengulang.
        case unauthorized(stale: Bool, attempted: Bool)
    }

    private let credentials: Credentials
    private let key = SymmetricKey(size: .bits256)
    private let opaque: String
    private let nonceLifetime: TimeInterval

    public init(credentials: Credentials, nonceLifetime: TimeInterval = 6 * 3600) {
        self.credentials = credentials
        self.nonceLifetime = nonceLifetime
        self.opaque = UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
    }

    public func check(_ request: HTTPRequest, now: Date = Date()) -> Result {
        guard credentials.isValid else { return .unauthorized(stale: false, attempted: false) }
        guard let header = request.headers["Authorization"] else {
            return .unauthorized(stale: false, attempted: false)
        }
        let lower = header.lowercased()
        if lower.hasPrefix("basic ") {
            return checkBasic(String(header.dropFirst(6)))
        }
        if lower.hasPrefix("digest ") {
            return checkDigest(String(header.dropFirst(7)), method: request.method, now: now)
        }
        return .unauthorized(stale: false, attempted: true)
    }

    /// Header `WWW-Authenticate` untuk respons 401: Digest dulu, lalu Basic.
    public func challenges(stale: Bool = false, now: Date = Date()) -> [String] {
        let nonce = makeNonce(now: now)
        var digest = "Digest realm=\"\(Credentials.realm)\", qop=\"auth\", algorithm=MD5, nonce=\"\(nonce)\", opaque=\"\(opaque)\""
        if stale { digest += ", stale=true" }
        return [digest, "Basic realm=\"\(Credentials.realm)\", charset=\"UTF-8\""]
    }

    private func checkBasic(_ token: String) -> Result {
        guard let data = Data(base64Encoded: token.trimmingCharacters(in: .whitespaces)),
              let decoded = String(data: data, encoding: .utf8),
              let colon = decoded.firstIndex(of: ":") else {
            return .unauthorized(stale: false, attempted: true)
        }
        let user = String(decoded[..<colon])
        let pass = String(decoded[decoded.index(after: colon)...])
        let ha1 = Digest.md5Hex("\(user):\(Credentials.realm):\(pass)")
        if user == credentials.username && Digest.constantTimeEquals(ha1, credentials.ha1) {
            return .authorized
        }
        return .unauthorized(stale: false, attempted: true)
    }

    private func checkDigest(_ params: String, method: String, now: Date) -> Result {
        let p = Self.parseParams(params)
        guard let user = p["username"], let nonce = p["nonce"], let uri = p["uri"],
              let response = p["response"], p["realm"] == Credentials.realm else {
            return .unauthorized(stale: false, attempted: true)
        }
        guard user == credentials.username else { return .unauthorized(stale: false, attempted: true) }
        if let algo = p["algorithm"], algo.uppercased() != "MD5" {
            return .unauthorized(stale: false, attempted: true)
        }

        let ha2 = Digest.md5Hex("\(method):\(uri)")
        let expected: String
        if let qop = p["qop"] {
            guard qop == "auth", let nc = p["nc"], let cnonce = p["cnonce"] else {
                return .unauthorized(stale: false, attempted: true)
            }
            expected = Digest.md5Hex("\(credentials.ha1):\(nonce):\(nc):\(cnonce):\(qop):\(ha2)")
        } else {
            expected = Digest.md5Hex("\(credentials.ha1):\(nonce):\(ha2)")
        }
        guard Digest.constantTimeEquals(expected, response.lowercased()) else {
            return .unauthorized(stale: false, attempted: true)
        }
        // Password benar; cek apakah nonce buatan server ini dan belum kedaluwarsa.
        switch validateNonce(nonce, now: now) {
        case .valid: return .authorized
        case .expired: return .unauthorized(stale: true, attempted: false)
        case .invalid: return .unauthorized(stale: true, attempted: false)
        }
    }

    // MARK: Nonce tanpa state: "<timestamp>.<hmac>"

    private enum NonceState { case valid, expired, invalid }

    private func makeNonce(now: Date) -> String {
        let ts = String(Int(now.timeIntervalSince1970))
        return ts + "." + mac(ts)
    }

    private func mac(_ s: String) -> String {
        let m = HMAC<SHA256>.authenticationCode(for: Data(s.utf8), using: key)
        return Data(m).prefix(16).map { String(format: "%02x", $0) }.joined()
    }

    private func validateNonce(_ nonce: String, now: Date) -> NonceState {
        let parts = nonce.split(separator: ".", maxSplits: 1).map(String.init)
        guard parts.count == 2, let ts = TimeInterval(parts[0]),
              Digest.constantTimeEquals(mac(parts[0]), parts[1]) else { return .invalid }
        if now.timeIntervalSince1970 - ts > nonceLifetime { return .expired }
        return .valid
    }

    /// Parse `a="b", c=d` (nilai berkutip boleh mengandung koma).
    static func parseParams(_ s: String) -> [String: String] {
        var result: [String: String] = [:]
        var i = s.startIndex
        func skipSpaces() {
            while i < s.endIndex, s[i] == " " || s[i] == "," || s[i] == "\t" { i = s.index(after: i) }
        }
        while true {
            skipSpaces()
            guard i < s.endIndex else { break }
            let keyStart = i
            while i < s.endIndex, s[i] != "=" { i = s.index(after: i) }
            guard i < s.endIndex else { break }
            let key = s[keyStart..<i].trimmingCharacters(in: .whitespaces).lowercased()
            i = s.index(after: i)
            var value = ""
            if i < s.endIndex, s[i] == "\"" {
                i = s.index(after: i)
                while i < s.endIndex, s[i] != "\"" {
                    if s[i] == "\\", s.index(after: i) < s.endIndex { i = s.index(after: i) }
                    value.append(s[i])
                    i = s.index(after: i)
                }
                if i < s.endIndex { i = s.index(after: i) }
            } else {
                let vStart = i
                while i < s.endIndex, s[i] != "," { i = s.index(after: i) }
                value = s[vStart..<i].trimmingCharacters(in: .whitespaces)
            }
            result[key] = value
        }
        return result
    }
}
