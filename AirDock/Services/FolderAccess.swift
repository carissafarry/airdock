import Foundation
import AirDockCore

/// Folder SSD yang dipilih pengguna, disimpan sebagai security-scoped bookmark (F1).
struct FolderSelection: Codable, Equatable {
    var bookmark: Data
    var displayName: String
    var volume: VolumeFingerprint?
}

enum FolderAccessError: LocalizedError {
    case internalStorage
    case cannotBookmark(String)

    var errorDescription: String? {
        switch self {
        case .internalStorage:
            return "Folder ini ada di penyimpanan iPad, bukan di SSD. Pilih folder di SSD."
        case .cannotBookmark(let msg):
            return "Akses ke folder tidak bisa disimpan: \(msg)"
        }
    }
}

/// Mengelola bookmark dan akses security-scoped ke folder SSD.
final class FolderAccess {
    private static let defaultsKey = "folderSelection"
    private(set) var selection: FolderSelection?
    /// URL yang sedang diakses (startAccessingSecurityScopedResource aktif).
    private(set) var activeURL: URL?

    init() {
        if let data = UserDefaults.standard.data(forKey: Self.defaultsKey),
           let sel = try? JSONDecoder().decode(FolderSelection.self, from: data) {
            selection = sel
        }
    }

    /// Volume penyimpanan internal iPad (tempat aplikasi ini berada). Server tidak boleh menulis ke sini.
    static var internalVolume: VolumeFingerprint? {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        return VolumeFingerprint.of(docs)
    }

    /// Simpan folder hasil document picker.
    func select(_ url: URL) throws {
        let accessing = url.startAccessingSecurityScopedResource()
        defer { if accessing { url.stopAccessingSecurityScopedResource() } }

        let volume = VolumeFingerprint.of(url)
        if let volume, let ipadVolume = Self.internalVolume, volume.matches(ipadVolume) {
            throw FolderAccessError.internalStorage
        }
        let bookmark: Data
        do {
            bookmark = try url.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil)
        } catch {
            throw FolderAccessError.cannotBookmark(error.localizedDescription)
        }
        stopAccess()
        let sel = FolderSelection(bookmark: bookmark, displayName: url.lastPathComponent, volume: volume)
        selection = sel
        save()
    }

    func clear() {
        stopAccess()
        selection = nil
        UserDefaults.standard.removeObject(forKey: Self.defaultsKey)
    }

    /// Resolve bookmark dan mulai akses. `nil` kalau SSD tidak tersambung atau bookmark tidak valid lagi.
    func resolve() -> URL? {
        if let activeURL { return activeURL }
        guard var sel = selection else { return nil }
        var stale = false
        guard let url = try? URL(resolvingBookmarkData: sel.bookmark, options: [], relativeTo: nil,
                                 bookmarkDataIsStale: &stale) else { return nil }
        _ = url.startAccessingSecurityScopedResource()
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue else {
            url.stopAccessingSecurityScopedResource()
            return nil
        }
        if stale, let fresh = try? url.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil) {
            sel.bookmark = fresh
            selection = sel
            save()
        }
        activeURL = url
        return url
    }

    func stopAccess() {
        activeURL?.stopAccessingSecurityScopedResource()
        activeURL = nil
    }

    private func save() {
        if let selection, let data = try? JSONEncoder().encode(selection) {
            UserDefaults.standard.set(data, forKey: Self.defaultsKey)
        }
    }
}
