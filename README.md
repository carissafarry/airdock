# AirDock

Jadikan SSD yang dicolok di iPad sebagai drive jaringan: mount di Finder (WebDAV) dari Mac, upload dari iPhone lewat browser.

Requirement: [docs/requirements.md](docs/requirements.md).

## Struktur

- `AirDock/`: aplikasi iPad (SwiftUI, iPadOS 18+): pilih folder SSD, Start/Stop, alamat, status SSD, log, pengaturan login.
- `AirDockCore/`: inti server (Swift package, bisa dites di Mac): HTTP/1.1 + WebDAV kelas 2, login Digest/Basic, halaman upload web, filter alamat (hanya jaringan lokal/Tailscale), penjaga root SSD.
- `AirDock.xcodeproj`: proyek Xcode untuk aplikasi.

## Memasang ke iPad (pertama kali)

1. Buka `AirDock.xcodeproj` di Xcode.
2. Target AirDock → Signing & Capabilities → Team: pilih Personal Team (Apple ID gratis). Kalau bundle ID `com.example.airdock` ditolak, ganti dengan yang unik.
3. Colok iPad, pilih iPad sebagai tujuan, Run. Di iPad: Settings → General → VPN & Device Management → percayai developer. Aktifkan Developer Mode kalau diminta.
4. Setelah itu refresh 7 hari lewat SideStore (lihat requirements, bagian Keputusan).

## Pemakaian

1. Di AirDock: ⚙︎ → atur username + password (minimal 8 karakter).
2. Pilih folder di partisi APFS SSD.
3. Start. Biarkan aplikasi tetap terbuka di layar, iPad dicolok ke charger.
4. Mac: Finder → Go → Connect to Server → `http://<alamat-ipad>:8080/`.
5. iPhone: buka alamat yang sama di Safari untuk upload.

## Pengembangan

```bash
cd AirDockCore
swift test                                          # unit + integrasi
swift run airdock-dev-server /tmp/tes --port 8099   # server yang sama, di Mac
```
