import Foundation

/// Satu langkah perapian folder foto iPhone.
public struct TidyAction: Codable, Equatable, Sendable {
    public enum Op: String, Codable, Sendable {
        case delete
        case rename
    }

    public let op: Op
    public let name: String
    public let to: String?

    public init(op: Op, name: String, to: String? = nil) {
        self.op = op
        self.name = name
        self.to = to
    }
}

/// Merapikan hasil import foto iPhone (Image Capture) supaya satu foto = satu set file.
///
/// Foto yang dipotret dengan format 16:9 (atau diedit) diimpor dua kali: versi asli 4:3 penuh
/// `IMG_1905.*` dan versi terpotong/hasil edit `IMG_E1905.*`, plus catatan edit `.AAE`.
/// - Foto biasa: simpan **versi asli** 4:3, hapus foto `E` (hanya kalau versi asli ada) dan semua `.AAE`.
/// - Live Photo (ada foto `E` + video `E`): hanya pasangan `E` yang punya ID Live Photo yang sama, jadi
///   hanya pasangan itu yang bisa jadi Live Photo lagi saat diimpor ke Photos. Pilihan `LivePreference`
///   menentukan mana yang disimpan; pasangan selalu dihapus atau disimpan berdua.
public struct TidyPlan: Sendable {
    public var actions: [TidyAction] = []
    /// Jumlah Live Photo (pasangan foto `E` + video `E`) yang ditemukan.
    public var livePhotos = 0
}

/// Versi yang disimpan untuk Live Photo yang dipotong/diedit.
public enum LivePreference: String, Sendable {
    /// Simpan pasangan `E` (bisa jadi Live Photo lagi), hapus versi asli.
    case live
    /// Simpan versi asli 4:3, hapus pasangan `E` (tidak bisa jadi Live Photo lagi).
    case original
}

public enum PhotoTidy {
    private static let pattern = try! NSRegularExpression(pattern: "^(IMG_)([EO]?)(\\d+)(\\.[A-Za-z0-9]+)$",
                                                          options: [.caseInsensitive])

    private struct Entry {
        let name: String
        let marker: String   // "", "E", atau "O"
        let number: String
        let ext: String      // termasuk titik
        var isAAE: Bool { ext.lowercased() == ".aae" }
    }

    enum Kind: Hashable {
        case image, video, other(String)
    }

    static func kind(ofExtension ext: String) -> Kind {
        switch ext.lowercased() {
        case ".jpg", ".jpeg", ".heic", ".heif", ".png", ".dng", ".tif", ".tiff", ".gif": return .image
        case ".mov", ".mp4", ".m4v", ".hevc": return .video
        default: return .other(ext.lowercased())
        }
    }

    private static func parse(_ name: String) -> Entry? {
        let range = NSRange(name.startIndex..., in: name)
        guard let m = pattern.firstMatch(in: name, range: range), m.numberOfRanges == 5 else { return nil }
        func g(_ i: Int) -> String { Range(m.range(at: i), in: name).map { String(name[$0]) } ?? "" }
        return Entry(name: name, marker: g(2).uppercased(), number: g(3), ext: g(4))
    }

    /// Rencana perapian untuk daftar nama file dalam satu folder.
    public static func plan(names: [String], live: LivePreference = .live) -> TidyPlan {
        var groups: [String: [Entry]] = [:]
        for name in names {
            guard let e = parse(name) else { continue }
            groups[e.number, default: []].append(e)
        }
        var result = TidyPlan()
        for number in groups.keys.sorted(by: { (Int($0) ?? 0, $0) < (Int($1) ?? 0, $1) }) {
            let files = groups[number]!.sorted { $0.name < $1.name }
            let media = files.filter { !$0.isAAE }
            func has(_ marker: String, _ k: Kind) -> Bool {
                media.contains { $0.marker == marker && kind(ofExtension: $0.ext) == k }
            }
            let isLive = has("E", .image) && has("E", .video)
            if isLive { result.livePhotos += 1 }
            var delete: [String] = []
            for f in files {
                let k = kind(ofExtension: f.ext)
                if f.isAAE {
                    delete.append(f.name)
                } else if isLive {
                    switch live {
                    case .live:
                        // Simpan pasangan E, buang foto & video versi asli.
                        if f.marker.isEmpty && (k == .image || k == .video) { delete.append(f.name) }
                    case .original:
                        // Pasangan E dibuang berdua, tapi hanya kalau foto asli ada (kalau tidak, fotonya hilang).
                        if f.marker == "E" && (k == .image || k == .video) && has("", .image) { delete.append(f.name) }
                    }
                } else if f.marker == "E", k == .image, has("", .image) {
                    // Foto biasa: versi asli ada, versi E boleh dibuang.
                    delete.append(f.name)
                }
            }
            result.actions += delete.map { TidyAction(op: .delete, name: $0) }
        }
        return result
    }

    /// Hapus video Live Photo: setiap `.MOV` yang punya foto bernama sama (`.jpg`, `.jpeg`, `.heic`, …)
    /// di folder yang sama. Fotonya tetap ada dan menjadi foto biasa.
    public static func livePhotoVideos(names: [String]) -> [TidyAction] {
        func base(_ n: String) -> String { (n as NSString).deletingPathExtension.lowercased() }
        let photoBases = Set(names.filter { kind(ofExtension: "." + ($0 as NSString).pathExtension) == .image }.map(base))
        return names
            .filter { ($0 as NSString).pathExtension.lowercased() == "mov" && photoBases.contains(base($0)) }
            .sorted()
            .map { TidyAction(op: .delete, name: $0) }
    }

    public struct Result: Codable, Sendable {
        public var deleted = 0
        public var renamed = 0
        public var errors: [String] = []
    }

    /// Jalankan rencana di folder `dir`. Hanya menyentuh file biasa yang memang ada.
    public static func apply(_ actions: [TidyAction], in dir: URL) -> Result {
        let fm = FileManager.default
        var result = Result()
        for a in actions {
            let url = dir.appendingPathComponent(a.name, isDirectory: false)
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: url.path, isDirectory: &isDir), !isDir.boolValue else {
                result.errors.append("\(a.name): tidak ditemukan")
                continue
            }
            do {
                switch a.op {
                case .delete:
                    try fm.removeItem(at: url)
                    result.deleted += 1
                case .rename:
                    guard let to = a.to else { continue }
                    let dest = dir.appendingPathComponent(to, isDirectory: false)
                    // RENAME_EXCL: jangan pernah menimpa file yang ada.
                    if renamex_np(url.path, dest.path, UInt32(RENAME_EXCL)) != 0 {
                        throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
                    }
                    result.renamed += 1
                }
            } catch {
                result.errors.append("\(a.name): \(error.localizedDescription)")
            }
        }
        return result
    }
}
