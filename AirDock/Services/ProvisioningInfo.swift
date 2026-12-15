import Foundation

/// Membaca provisioning profile aplikasi (F9).
/// Aplikasi berhenti jalan saat profil ATAU sertifikat penanda tangan kedaluwarsa, mana yang lebih dulu.
/// Setiap kali aplikasi dipasang ulang / di-refresh, profil dibuat ulang, jadi `created` = waktu
/// pemasangan terakhir.
struct ProvisioningInfo {
    let created: Date?
    /// Tanggal paling awal antara profil dan sertifikat.
    let expires: Date

    init(created: Date?, expires: Date) {
        self.created = created
        self.expires = expires
    }

    static func read(bundle: Bundle = .main) -> ProvisioningInfo? {
        guard let url = bundle.url(forResource: "embedded", withExtension: "mobileprovision"),
              let data = try? Data(contentsOf: url) else { return nil }
        // File berupa CMS yang membungkus plist XML; ambil bagian plist-nya saja.
        guard let start = data.range(of: Data("<?xml".utf8)),
              let end = data.range(of: Data("</plist>".utf8), in: start.lowerBound..<data.endIndex) else { return nil }
        let plistData = data[start.lowerBound..<end.upperBound]
        guard let plist = try? PropertyListSerialization.propertyList(from: plistData, format: nil) as? [String: Any],
              let profileExpiry = plist["ExpirationDate"] as? Date else {
            return nil
        }
        var expires = profileExpiry
        if let certs = plist["DeveloperCertificates"] as? [Data] {
            // Pakai sertifikat yang paling lama berlaku (aplikasi ditandatangani salah satunya).
            let certExpiry = certs.compactMap(certificateNotAfter).max()
            if let certExpiry, certExpiry < expires { expires = certExpiry }
        }
        return ProvisioningInfo(created: plist["CreationDate"] as? Date, expires: expires)
    }

    /// `notAfter` dari sertifikat X.509 (DER). iOS tidak punya API publik untuk tanggal sertifikat,
    /// jadi cari dua waktu pertama (UTCTime / GeneralizedTime) di sertifikat: notBefore lalu notAfter.
    static func certificateNotAfter(_ der: Data) -> Date? {
        let bytes = [UInt8](der)
        var times: [Date] = []
        var i = 0
        while i + 2 < bytes.count, times.count < 2 {
            let tag = bytes[i], len = Int(bytes[i + 1])
            if (tag == 0x17 && len == 13) || (tag == 0x18 && len == 15), i + 2 + len <= bytes.count,
               let s = String(bytes: bytes[(i + 2)..<(i + 2 + len)], encoding: .ascii),
               let date = parseASN1Time(s, generalized: tag == 0x18) {
                times.append(date)
                i += 2 + len
            } else {
                i += 1
            }
        }
        return times.count == 2 ? times[1] : nil
    }

    private static func parseASN1Time(_ s: String, generalized: Bool) -> Date? {
        guard s.hasSuffix("Z") else { return nil }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = generalized ? "yyyyMMddHHmmss'Z'" : "yyMMddHHmmss'Z'"
        guard var date = f.date(from: s) else { return nil }
        // UTCTime dua digit tahun: 50–99 = 19xx (RFC 5280).
        if !generalized, let yy = Int(s.prefix(2)), yy >= 50,
           let fixed = Calendar(identifier: .gregorian).date(byAdding: .year, value: -100, to: date),
           Calendar(identifier: .gregorian).component(.year, from: date) >= 2050 {
            date = fixed
        }
        return date
    }
}
