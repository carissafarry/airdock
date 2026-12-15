import Foundation
import Network

/// Menentukan alamat klien mana yang boleh tersambung: hanya jaringan lokal dan Tailscale.
public enum AddressFilter {
    public static func host(of endpoint: NWEndpoint) -> String {
        if case .hostPort(let host, _) = endpoint {
            switch host {
            case .ipv4(let a): return "\(a)"
            case .ipv6(let a): return "\(a)"
            case .name(let n, _): return n
            @unknown default: return "\(host)"
            }
        }
        return "\(endpoint)"
    }

    /// `true` untuk loopback, link-local, alamat privat (RFC 1918 / ULA) dan rentang CGNAT Tailscale.
    public static func isAllowed(_ address: String) -> Bool {
        var addr = address
        if let pct = addr.firstIndex(of: "%") { addr = String(addr[..<pct]) }
        if let v4 = IPv4Address(addr) {
            return isAllowedV4([UInt8](v4.rawValue))
        }
        if let v6 = IPv6Address(addr) {
            let b = [UInt8](v6.rawValue)
            // IPv4-mapped (::ffff:a.b.c.d)
            if b[0..<10].allSatisfy({ $0 == 0 }) && b[10] == 0xff && b[11] == 0xff {
                return isAllowedV4(Array(b[12..<16]))
            }
            if b[0..<15].allSatisfy({ $0 == 0 }) && b[15] == 1 { return true } // ::1
            if b[0] == 0xfe && (b[1] & 0xc0) == 0x80 { return true } // fe80::/10
            if (b[0] & 0xfe) == 0xfc { return true } // fc00::/7 (termasuk Tailscale fd7a:115c:a1e0::/48)
            return false
        }
        return false
    }

    static func isAllowedV4(_ b: [UInt8]) -> Bool {
        guard b.count == 4 else { return false }
        switch (b[0], b[1]) {
        case (127, _): return true
        case (10, _): return true
        case (172, 16...31): return true
        case (192, 168): return true
        case (169, 254): return true
        case (100, 64...127): return true // CGNAT, dipakai Tailscale
        default: return false
        }
    }
}
