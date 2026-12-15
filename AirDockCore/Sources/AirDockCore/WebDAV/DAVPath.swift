import Foundation

/// Path di dalam root server, sudah di-decode dan divalidasi (tanpa `..`).
public struct DAVPath: Equatable, Hashable, Sendable {
    public let components: [String]

    public init(components: [String]) {
        self.components = components
    }

    public static let root = DAVPath(components: [])

    /// Parse path mentah (percent-encoded). `nil` kalau tidak valid atau mencoba keluar dari root.
    public static func parse(_ rawPath: String) -> DAVPath? {
        var comps: [String] = []
        for raw in rawPath.split(separator: "/", omittingEmptySubsequences: true) {
            guard let decoded = String(raw).removingPercentEncoding else { return nil }
            if decoded == "." { continue }
            if decoded == ".." || decoded.contains("/") || decoded.contains("\0") { return nil }
            comps.append(decoded)
        }
        return DAVPath(components: comps)
    }

    public var isRoot: Bool { components.isEmpty }
    public var name: String { components.last ?? "" }

    public var parent: DAVPath? {
        isRoot ? nil : DAVPath(components: Array(components.dropLast()))
    }

    public func appending(_ name: String) -> DAVPath {
        DAVPath(components: components + [name])
    }

    public func url(in root: URL) -> URL {
        var u = root
        for (i, c) in components.enumerated() {
            u.appendPathComponent(c, isDirectory: i == components.count - 1 ? false : true)
        }
        return u
    }

    /// `true` kalau `self` sama dengan atau berada di dalam `other`.
    public func isWithin(_ other: DAVPath) -> Bool {
        components.count >= other.components.count &&
            Array(components.prefix(other.components.count)) == other.components
    }

    /// Href untuk respons (percent-encoded). Koleksi diakhiri `/`.
    public func href(isCollection: Bool) -> String {
        var s = "/" + components.map(Self.encode).joined(separator: "/")
        if isCollection && !isRoot { s += "/" }
        return s
    }

    private static let unreserved: CharacterSet = {
        var set = CharacterSet()
        set.insert(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~")
        return set
    }()

    public static func encode(_ component: String) -> String {
        component.addingPercentEncoding(withAllowedCharacters: unreserved) ?? component
    }
}

/// File sampah buatan macOS yang tidak perlu disimpan ke SSD.
public enum JunkFiles {
    public static func isJunk(_ name: String) -> Bool {
        name.hasPrefix("._") || name == ".DS_Store" || name == ".localized" ||
            name == ".Spotlight-V100" || name == ".Trashes" || name == ".fseventsd" ||
            name == ".TemporaryItems" || name == ".metadata_never_index" ||
            name == ".metadata_never_index_unless_rootfs" || name == ".metadata_direct_scope_only"
    }

    /// File sementara AirDock sendiri selama upload.
    public static let tempPrefix = ".airdock-upload-"

    public static func isInternal(_ name: String) -> Bool {
        name.hasPrefix(tempPrefix)
    }
}
