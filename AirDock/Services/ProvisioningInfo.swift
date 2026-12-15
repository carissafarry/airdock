import Foundation

/// Membaca provisioning profile aplikasi (F9).
/// Apple ID gratis: profil berlaku 7 hari. Setiap kali SideStore me-refresh AirDock, profil dibuat
/// ulang, jadi `created` = waktu refresh terakhir.
struct ProvisioningInfo {
    let created: Date?
    let expires: Date

    static func read(bundle: Bundle = .main) -> ProvisioningInfo? {
        guard let url = bundle.url(forResource: "embedded", withExtension: "mobileprovision"),
              let data = try? Data(contentsOf: url) else { return nil }
        // File berupa CMS yang membungkus plist XML; ambil bagian plist-nya saja.
        guard let start = data.range(of: Data("<?xml".utf8)),
              let end = data.range(of: Data("</plist>".utf8), in: start.lowerBound..<data.endIndex) else { return nil }
        let plistData = data[start.lowerBound..<end.upperBound]
        guard let plist = try? PropertyListSerialization.propertyList(from: plistData, format: nil) as? [String: Any],
              let expires = plist["ExpirationDate"] as? Date else {
            return nil
        }
        return ProvisioningInfo(created: plist["CreationDate"] as? Date, expires: expires)
    }
}
