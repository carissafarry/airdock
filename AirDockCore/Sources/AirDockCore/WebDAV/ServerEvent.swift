import Foundation

/// Catatan aktivitas server untuk log di layar status.
public struct ServerEvent: Sendable, Identifiable, Equatable {
    public enum Kind: String, Sendable {
        case upload = "Upload"
        case download = "Unduh"
        case createFolder = "Folder baru"
        case delete = "Hapus"
        case move = "Pindah"
        case copy = "Salin"
        case authFailed = "Login gagal"
        case rejected = "Ditolak"
        case error = "Error"
        case info = "Info"
    }

    public let id = UUID()
    public let date: Date
    public let kind: Kind
    public let path: String
    public let detail: String?
    public let bytes: UInt64?
    public let duration: TimeInterval?
    public let remote: String
    public let success: Bool

    public init(date: Date = Date(), kind: Kind, path: String, detail: String? = nil, bytes: UInt64? = nil,
                duration: TimeInterval? = nil, remote: String, success: Bool) {
        self.date = date
        self.kind = kind
        self.path = path
        self.detail = detail
        self.bytes = bytes
        self.duration = duration
        self.remote = remote
        self.success = success
    }
}
