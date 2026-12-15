import Foundation
#if canImport(Darwin)
import Darwin
#endif

public struct InterfaceAddress: Hashable, Sendable, Identifiable {
    public enum Kind: String, Sendable {
        case wifi = "Wi-Fi / hotspot"
        case tailscale = "Tailscale"
        case other = "Lainnya"
    }

    public let interface: String
    public let address: String
    public let isIPv6: Bool
    public let kind: Kind

    public var id: String { interface + "|" + address }

    /// Alamat siap pakai di URL (IPv6 dalam kurung siku).
    public var urlHost: String { isIPv6 ? "[\(address)]" : address }
}

public enum NetworkInterfaces {
    /// Alamat IP yang bisa dipakai klien untuk tersambung (tanpa loopback dan link-local).
    public static func current() -> [InterfaceAddress] {
        var result: [InterfaceAddress] = []
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let first = ifaddr else { return [] }
        defer { freeifaddrs(ifaddr) }

        var ptr: UnsafeMutablePointer<ifaddrs>? = first
        while let p = ptr {
            defer { ptr = p.pointee.ifa_next }
            let flags = Int32(p.pointee.ifa_flags)
            guard (flags & IFF_UP) != 0, (flags & IFF_LOOPBACK) == 0,
                  let sa = p.pointee.ifa_addr else { continue }
            let family = Int32(sa.pointee.sa_family)
            guard family == AF_INET || family == AF_INET6 else { continue }

            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            let len = socklen_t(family == AF_INET ? MemoryLayout<sockaddr_in>.size : MemoryLayout<sockaddr_in6>.size)
            guard getnameinfo(sa, len, &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 else { continue }
            var address = String(cString: host)
            if let pct = address.firstIndex(of: "%") { address = String(address[..<pct]) }
            let name = String(cString: p.pointee.ifa_name)

            let isV6 = family == AF_INET6
            if isV6 && address.lowercased().hasPrefix("fe80") { continue }
            if !isV6 && address.hasPrefix("169.254.") { continue }

            let kind: InterfaceAddress.Kind
            if isTailscale(address) {
                kind = .tailscale
            } else if name.hasPrefix("en") || name.hasPrefix("bridge") {
                kind = .wifi
            } else if name.hasPrefix("utun") || name.hasPrefix("pdp_ip") || name.hasPrefix("ipsec") || name.hasPrefix("awdl") || name.hasPrefix("llw") || name.hasPrefix("anpi") {
                continue // VPN lain, seluler, AirDrop: tidak dipakai untuk akses
            } else {
                kind = .other
            }
            // Hanya alamat yang memang diterima AddressFilter.
            guard AddressFilter.isAllowed(address) else { continue }
            result.append(InterfaceAddress(interface: name, address: address, isIPv6: isV6, kind: kind))
        }
        // IPv4 dulu, lalu Tailscale, supaya alamat utama tampil paling atas.
        return result.sorted { a, b in
            if a.kind != b.kind { return a.kind == .wifi }
            if a.isIPv6 != b.isIPv6 { return !a.isIPv6 }
            return a.address < b.address
        }
    }

    public static func isTailscale(_ address: String) -> Bool {
        if address.lowercased().hasPrefix("fd7a:115c:a1e0:") { return true }
        let parts = address.split(separator: ".").compactMap { Int($0) }
        return parts.count == 4 && parts[0] == 100 && (64...127).contains(parts[1])
    }

    /// Nama DNS untuk alamat (misalnya nama MagicDNS Tailscale). Memblokir; panggil di background.
    public static func reverseLookup(_ address: String) -> String? {
        var hints = addrinfo()
        hints.ai_flags = AI_NUMERICHOST
        var info: UnsafeMutablePointer<addrinfo>?
        guard getaddrinfo(address, nil, &hints, &info) == 0, let ai = info else { return nil }
        defer { freeaddrinfo(info) }
        var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
        guard getnameinfo(ai.pointee.ai_addr, ai.pointee.ai_addrlen, &host, socklen_t(host.count), nil, 0, NI_NAMEREQD) == 0 else {
            return nil
        }
        var name = String(cString: host)
        if name.hasSuffix(".") { name.removeLast() }
        return name == address ? nil : name
    }
}
