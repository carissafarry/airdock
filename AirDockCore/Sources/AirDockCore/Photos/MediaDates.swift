import AVFoundation
import Foundation
import ImageIO

/// Tanggal foto/video diambil, dibaca dari metadata di dalam file (EXIF / QuickTime).
/// Dipakai supaya tanggal file di SSD sama dengan tanggal aslinya, bukan tanggal import
/// (Finder dan Image Capture tidak mengirim tanggal file lewat WebDAV).
public enum MediaDates {
    static let imageExtensions: Set<String> = ["jpg", "jpeg", "heic", "heif", "png", "dng", "tif", "tiff"]
    static let videoExtensions: Set<String> = ["mov", "mp4", "m4v"]

    public static func isMedia(_ name: String) -> Bool {
        let ext = (name as NSString).pathExtension.lowercased()
        return imageExtensions.contains(ext) || videoExtensions.contains(ext)
    }

    public static func captureDate(of url: URL) async -> Date? {
        let ext = url.pathExtension.lowercased()
        if imageExtensions.contains(ext) { return imageDate(url) }
        if videoExtensions.contains(ext) { return await videoDate(url) }
        return nil
    }

    /// EXIF DateTimeOriginal (+ OffsetTimeOriginal kalau ada; tanpa offset dianggap zona waktu lokal).
    static func imageDate(_ url: URL) -> Date? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
              let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [String: Any] else { return nil }
        let exif = props[kCGImagePropertyExifDictionary as String] as? [String: Any]
        let tiff = props[kCGImagePropertyTIFFDictionary as String] as? [String: Any]
        let raw = (exif?[kCGImagePropertyExifDateTimeOriginal as String] as? String)
            ?? (exif?[kCGImagePropertyExifDateTimeDigitized as String] as? String)
            ?? (tiff?[kCGImagePropertyTIFFDateTime as String] as? String)
        guard let raw else { return nil }
        let offset = (exif?["OffsetTimeOriginal"] as? String) ?? (exif?["OffsetTime"] as? String)
        return parseExif(raw, offset: offset)
    }

    static func parseExif(_ raw: String, offset: String?) -> Date? {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        if let offset, let tz = timeZone(fromOffset: offset) {
            f.timeZone = tz
        } else {
            f.timeZone = .current
        }
        f.dateFormat = "yyyy:MM:dd HH:mm:ss"
        return f.date(from: String(raw.prefix(19)))
    }

    /// "+07:00" → GMT+7.
    static func timeZone(fromOffset s: String) -> TimeZone? {
        let t = s.trimmingCharacters(in: .whitespaces)
        guard t.count == 6, let sign = t.first, sign == "+" || sign == "-",
              let h = Int(t.dropFirst().prefix(2)), let m = Int(t.suffix(2)) else { return nil }
        return TimeZone(secondsFromGMT: (sign == "-" ? -1 : 1) * (h * 3600 + m * 60))
    }

    /// `com.apple.quicktime.creationdate` (punya zona waktu), lalu tanggal pembuatan dari wadah video.
    static func videoDate(_ url: URL) async -> Date? {
        let asset = AVURLAsset(url: url)
        if let items = try? await asset.load(.metadata) {
            for item in items where item.identifier?.rawValue == "mdta/com.apple.quicktime.creationdate" {
                if let d = try? await item.load(.dateValue) { return d }
                if let s = try? await item.load(.stringValue), let d = parseISO(s) { return d }
            }
        }
        if let item = try? await asset.load(.creationDate), let d = try? await item.load(.dateValue) {
            return d
        }
        return nil
    }

    static func parseISO(_ s: String) -> Date? {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        for format in ["yyyy-MM-dd'T'HH:mm:ssZ", "yyyy-MM-dd'T'HH:mm:ssXXXXX", "yyyy-MM-dd'T'HH:mm:ss.SSSZ"] {
            f.dateFormat = format
            if let d = f.date(from: s) { return d }
        }
        return nil
    }

    /// Ubah tanggal dibuat + diubah file.
    public static func setDates(_ date: Date, on url: URL) {
        try? FileManager.default.setAttributes([.modificationDate: date, .creationDate: date], ofItemAtPath: url.path)
    }
}
