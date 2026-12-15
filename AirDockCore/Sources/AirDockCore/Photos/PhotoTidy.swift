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

/// Merapikan hasil import foto iPhone (Image Capture) supaya satu foto = satu nama:
///
/// - Foto/video yang pernah diedit punya versi asli `IMG_1905.*` dan hasil edit `IMG_E1905.*`.
///   Hasil edit disimpan dan dinamai ulang jadi `IMG_1905.*`; versi asli dengan jenis yang sama
///   (gambar / video) dihapus.
/// - Semua catatan edit `.AAE` (`IMG_1905.AAE`, `IMG_O1905.AAE`) dihapus.
///
/// Live Photo tetap utuh setelah ganti nama: pasangan foto + video dikenali dari ID di dalam file.
public enum PhotoTidy {
    private static let pattern = try! NSRegularExpression(pattern: "^(IMG_)([EO]?)(\\d+)(\\.[A-Za-z0-9]+)$",
                                                          options: [.caseInsensitive])

    private struct Entry {
        let name: String
        let prefix: String   // "IMG_" sesuai huruf aslinya
        let marker: String   // "", "E", atau "O"
        let number: String
        let ext: String      // termasuk titik
        var lowerExt: String { ext.lowercased() }
        var isAAE: Bool { lowerExt == ".aae" }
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
        return Entry(name: name, prefix: g(1), marker: g(2).uppercased(), number: g(3), ext: g(4))
    }

    /// Rencana perapian untuk daftar nama file dalam satu folder. Hapus dulu, lalu ganti nama.
    public static func plan(names: [String]) -> [TidyAction] {
        var groups: [String: [Entry]] = [:]
        for name in names {
            guard let e = parse(name) else { continue }
            groups[e.number, default: []].append(e)
        }
        let existing = Set(names.map { $0.lowercased() })
        var deletes: [TidyAction] = []
        var renames: [TidyAction] = []

        for number in groups.keys.sorted(by: { (Int($0) ?? 0, $0) < (Int($1) ?? 0, $1) }) {
            let files = groups[number]!.sorted { $0.name < $1.name }
            let edited = files.filter { $0.marker == "E" && !$0.isAAE }
            let originals = files.filter { $0.marker.isEmpty && !$0.isAAE }
            let editedKinds = Set(edited.map { kind(ofExtension: $0.ext) })

            var deletedHere = Set<String>()
            for f in files where f.isAAE {
                deletes.append(TidyAction(op: .delete, name: f.name))
                deletedHere.insert(f.name.lowercased())
            }
            for o in originals where editedKinds.contains(kind(ofExtension: o.ext)) {
                deletes.append(TidyAction(op: .delete, name: o.name))
                deletedHere.insert(o.name.lowercased())
            }
            for e in edited {
                let target = e.prefix + e.number + e.ext
                // Jangan menimpa file lain yang tidak ikut dihapus.
                if existing.contains(target.lowercased()) && !deletedHere.contains(target.lowercased()) { continue }
                renames.append(TidyAction(op: .rename, name: e.name, to: target))
            }
        }
        return deletes + renames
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
