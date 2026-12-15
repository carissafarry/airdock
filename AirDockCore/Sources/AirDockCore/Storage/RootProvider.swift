import Foundation

public enum RootError: Error, Equatable, LocalizedError {
    /// Belum ada folder dipilih.
    case notSelected
    /// Folder tidak bisa dijangkau (SSD dicabut, bookmark kedaluwarsa).
    case unreachable
    /// Folder ada, tapi bukan di volume yang dipilih semula (misalnya sekarang menunjuk ke storage iPad).
    case wrongVolume

    public var errorDescription: String? {
        switch self {
        case .notSelected: return "Belum ada folder SSD yang dipilih"
        case .unreachable: return "SSD tidak tersambung"
        case .wrongVolume: return "Folder bukan berada di SSD yang dipilih"
        }
    }
}

/// Memberi folder root server. Dipanggil di setiap request, jadi harus cepat.
public protocol RootProvider: AnyObject, Sendable {
    func currentRoot() throws -> URL
}

/// Identitas volume tempat sebuah URL berada.
public struct VolumeFingerprint: Codable, Equatable, Sendable {
    public var uuid: String?
    public var name: String?
    public var totalCapacity: Int?

    public static func of(_ url: URL) -> VolumeFingerprint? {
        let keys: Set<URLResourceKey> = [.volumeUUIDStringKey, .volumeNameKey, .volumeTotalCapacityKey]
        var fresh = url
        fresh.removeAllCachedResourceValues()
        guard let v = try? fresh.resourceValues(forKeys: keys) else { return nil }
        let fp = VolumeFingerprint(uuid: v.volumeUUIDString, name: v.volumeName, totalCapacity: v.volumeTotalCapacity)
        if fp.uuid == nil && fp.name == nil && fp.totalCapacity == nil { return nil }
        return fp
    }

    /// Sama kalau UUID sama; kalau UUID tidak tersedia, bandingkan nama + kapasitas.
    public func matches(_ other: VolumeFingerprint) -> Bool {
        if let a = uuid, let b = other.uuid { return a == b }
        return name == other.name && totalCapacity == other.totalCapacity
    }
}

/// Root yang dijaga: hanya dipakai kalau folder masih ada, masih di volume yang sama dengan saat
/// dipilih, dan bukan di volume penyimpanan internal. Hasil pengecekan di-cache sebentar.
public final class GuardedRoot: RootProvider, @unchecked Sendable {
    public let url: URL
    public let expectedVolume: VolumeFingerprint?
    public let forbiddenVolume: VolumeFingerprint?
    private let cacheDuration: TimeInterval
    private let lock = NSLock()
    private var lastCheck: Date = .distantPast
    private var lastResult: Result<URL, RootError> = .failure(.unreachable)

    /// - Parameters:
    ///   - expectedVolume: volume saat folder dipilih; `nil` = tidak dicek.
    ///   - forbiddenVolume: volume yang tidak boleh ditulisi (storage internal iPad); `nil` = tidak dicek.
    public init(url: URL, expectedVolume: VolumeFingerprint?, forbiddenVolume: VolumeFingerprint?,
                cacheDuration: TimeInterval = 1.0) {
        self.url = url
        self.expectedVolume = expectedVolume
        self.forbiddenVolume = forbiddenVolume
        self.cacheDuration = cacheDuration
    }

    public func currentRoot() throws -> URL {
        lock.lock()
        defer { lock.unlock() }
        let now = Date()
        if now.timeIntervalSince(lastCheck) < cacheDuration {
            return try lastResult.get()
        }
        lastResult = check()
        lastCheck = now
        return try lastResult.get()
    }

    /// Paksa pengecekan ulang di request berikutnya.
    public func invalidate() {
        lock.withLock { lastCheck = .distantPast }
    }

    private func check() -> Result<URL, RootError> {
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue else {
            return .failure(.unreachable)
        }
        if expectedVolume != nil || forbiddenVolume != nil {
            guard let fp = VolumeFingerprint.of(url) else { return .failure(.unreachable) }
            if let expectedVolume, !fp.matches(expectedVolume) { return .failure(.wrongVolume) }
            if let forbiddenVolume, fp.matches(forbiddenVolume) { return .failure(.wrongVolume) }
        }
        return .success(url)
    }
}

/// Root yang bisa diganti saat server berjalan (misalnya setelah SSD dicolok ulang dan bookmark
/// di-resolve lagi). Tanpa root, semua request mendapat 503.
public final class SwitchableRoot: RootProvider, @unchecked Sendable {
    private let lock = NSLock()
    private var current: RootProvider?

    public init(_ root: RootProvider? = nil) {
        current = root
    }

    public func set(_ root: RootProvider?) {
        lock.withLock { current = root }
    }

    public func currentRoot() throws -> URL {
        guard let root = lock.withLock({ current }) else { throw RootError.unreachable }
        return try root.currentRoot()
    }
}
