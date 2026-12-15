# AirDock

Aplikasi iPad yang menjadikan SSD eksternal yang dicolok di iPad sebagai **file server WebDAV** di jaringan lokal.

- **Mac:** mount SSD di Finder (Go → Connect to Server) lalu pakai seperti drive biasa: salin, seret, buat folder, rename, hapus.
- **iPhone:** kirim foto, video dan file lewat halaman upload di Safari, atau lewat Shortcut "Kirim ke SSD" di share sheet.
- File langsung ditulis ke SSD dan tidak mampir di penyimpanan iPad.

Latar belakang, keputusan dan rencana lengkap ada di [docs/requirements.md](docs/requirements.md).

## Fitur

- **Server WebDAV yang kompatibel dengan Finder:** baca, tulis, buat folder, rename/move, hapus, dan file besar (video > 4 GB).
- **Login wajib** (Digest/Basic). Server tidak pernah berjalan tanpa autentikasi.
- **Hanya jaringan lokal dan Tailscale.** Permintaan dari alamat lain ditolak. Layar status menampilkan alamat lokal dan alamat Tailscale (kalau ada).
- **Penjaga SSD:** kalau SSD dicabut atau akses folder hilang, server berhenti menulis dan tidak pernah menulis ke penyimpanan iPad sebagai gantinya.
- **Halaman upload web** di alamat yang sama: pilih banyak file sekaligus, progress per file, nama yang sudah ada tidak ditimpa (disimpan sebagai `nama (2).ext`), seret file atau folder dari komputer dengan tanggal file asli tetap terbawa.
- **Filter file sampah macOS:** `._*` (AppleDouble) dan `.DS_Store` dari Finder tidak disimpan ke SSD (bisa dimatikan).
- **Tanggal file dari metadata:** Finder dan Image Capture tidak mengirim tanggal file, jadi AirDock mengisi tanggal dibuat dan diubah dari EXIF foto atau metadata QuickTime video (bisa dimatikan).
- **Rapikan foto iPhone** (tombol per folder di halaman web): menyimpan versi asli 4:3, menghapus duplikat `IMG_E*` dan semua `.AAE`. Live Photo ikut dirapikan hanya kalau dicentang. Ada pratinjau sebelum dijalankan.
- **Mode background (opsional, default mati):** memutar audio senyap supaya server tetap jalan saat pindah aplikasi atau layar terkunci.
- **Shortcut "Kirim ke SSD"** untuk iPhone, memakai `PUT …?rename=1` sehingga nama yang sama tidak ditimpa. Panduan: [docs/shortcut-kirim-ke-ssd.md](docs/shortcut-kirim-ke-ssd.md).
- **Info masa berlaku aplikasi:** tanggal kedaluwarsa dan sisa hari, dengan peringatan kalau tinggal sedikit, plus panduan refresh otomatis lewat SideStore.

## Struktur repo

```
AirDock/              Aplikasi iPad (SwiftUI)
  AirDockApp.swift, AppModel.swift
  Views/              Layar status, pengaturan, pemilih folder, panduan refresh
  Services/           Bookmark folder, Keychain, info provisioning, mode background
AirDockCore/          Inti server (Swift package, bisa dites di Mac)
  Sources/AirDockCore/
    HTTP/             Server HTTP/1.1 di atas Network.framework
    WebDAV/           Handler WebDAV kelas 2 (PROPFIND, PUT, MOVE, LOCK, ...)
    Auth/             Login Digest/Basic
    Net/              Daftar alamat jaringan, filter alamat lokal/Tailscale
    Storage/          Root folder yang dijaga (deteksi SSD dicabut)
    Web/              Halaman upload web
    Photos/           Tanggal dari metadata, rapikan foto iPhone
  Sources/airdock-dev-server/   Server yang sama untuk dijalankan di Mac
  Tests/              Unit test dan integration test
AirDock.xcodeproj     Proyek Xcode aplikasi
Config/               Info.plist tambahan (mode background audio)
docs/                 Requirements dan panduan Shortcut
```

## Kebutuhan

- Mac dengan **Xcode 26** atau lebih baru.
- iPad dengan **iPadOS 18** atau lebih baru.
- Apple ID: gratis (Personal Team, aplikasi berlaku **7 hari** lalu perlu dipasang ulang/refresh) atau Apple Developer berbayar (berlaku **1 tahun**).
- SSD dengan partisi yang bisa ditulis iPad (APFS disarankan).

## Instalasi ke iPad

### Lewat Xcode

1. Buka `AirDock.xcodeproj` di Xcode.
2. Pilih target **AirDock** → **Signing & Capabilities** → **Team**: pilih Apple ID kamu (Personal Team untuk akun gratis).
3. Kalau bundle ID ditolak (sudah dipakai orang lain), ganti **Bundle Identifier** dengan yang unik, misalnya `com.namamu.airdock`.
4. Colok iPad ke Mac, pilih iPad sebagai tujuan, lalu **Run** (⌘R).
5. Di iPad, aktifkan **Developer Mode** kalau diminta (Settings → Privacy & Security → Developer Mode, lalu restart).
6. Di iPad: Settings → General → VPN & Device Management → pilih profil developer → **Trust**.

Dengan Apple ID gratis, ulangi Run dari Xcode sebelum 7 hari habis (data dan pengaturan tetap), atau pakai SideStore.

### Lewat SideStore (`.ipa`)

SideStore bisa memasang dan me-refresh aplikasi langsung dari iPad, jadi Mac tidak dibutuhkan tiap 7 hari. Build `.ipa` tanpa tanda tangan (SideStore yang menandatanganinya):

```bash
xcodebuild -project AirDock.xcodeproj -scheme AirDock -configuration Release \
  -sdk iphoneos -derivedDataPath build CODE_SIGNING_ALLOWED=NO
mkdir -p build/Payload
cp -R build/Build/Products/Release-iphoneos/AirDock.app build/Payload/
(cd build && zip -qr AirDock.ipa Payload)
```

Kirim `build/AirDock.ipa` ke iPad (misalnya lewat AirDrop), lalu buka di SideStore → **My Apps** → **+**. Folder `build/` sudah ada di `.gitignore`.

Setup SideStore dan refresh otomatis lewat Shortcuts dijelaskan di [docs/requirements.md](docs/requirements.md) (bagian Keputusan) dan di layar "Refresh otomatis" di aplikasi.

### Nilai pribadi (Team ID dan bundle ID)

Team ID Apple dan bundle ID tidak disimpan di repo. Salin `Config/Local.xcconfig.example` menjadi
`Config/Local.xcconfig` (sudah di `.gitignore`), lalu isi:

```
DEVELOPMENT_TEAM = <Team ID kamu>
PRODUCT_BUNDLE_IDENTIFIER = com.namamu.airdock
```

Tanpa file ini, bundle ID memakai `com.example.airdock` dan Team harus dipilih manual di Xcode.

## Pemakaian

1. Buka AirDock → ⚙︎ **Pengaturan** → isi username dan password (minimal 8 karakter). Port default 8080.
2. Pilih folder tujuan di SSD (di partisi APFS).
3. Tekan **Start**. Biarkan AirDock terbuka di layar (atau aktifkan mode background) dan iPad sebaiknya dicolok ke charger.
4. **Mac:** Finder → Go → Connect to Server (⌘K) → `http://<alamat-ipad>:8080/`, lalu login.
5. **iPhone:** buka alamat yang sama di Safari untuk upload.

Alamat iPad tampil di layar status AirDock (alamat lokal, dan alamat Tailscale kalau Tailscale aktif).

Tips:

- **Pindah jaringan:** alamat iPad ikut berubah. Eject dulu mount lama di Finder sebelum connect ke alamat baru, supaya Finder tidak menggantung.
- **Hotspot iPhone:** transfer antara iPhone, iPad dan Mac lewat hotspot tetap lokal dan **tidak memakai kuota** data seluler.
- **Beda jaringan:** pasang Tailscale di iPad dan perangkat pengirim, lalu pakai alamat Tailscale iPad. Login tetap wajib.

## Pengembangan

Inti server bisa dites dan dijalankan di Mac tanpa iPad:

```bash
cd AirDockCore
swift test                                                   # unit + integrasi
swift run airdock-dev-server <folder> --port 8099 [--verbose] # server yang sama, di Mac
```

Opsi lain dev server: `--user`, `--password` (default `airdock`/`airdock`), `--keep-junk` (jangan saring file sampah macOS).

## Batasan yang diketahui

- **Harus di foreground** secara bawaan. iPadOS menghentikan server beberapa detik setelah AirDock masuk background, dan drive di Finder terputus. Split View/Stage Manager tetap dihitung foreground. Mode background membantu, tapi bukan izin resmi: iPadOS tetap bisa menutup AirDock kalau memori penuh, dan baterai lebih boros.
- **Aplikasi Files di iPhone/iPad tidak mendukung WebDAV**, jadi dari iPhone pakai Safari atau Shortcut.
- **Finder tidak mengirim tanggal dokumen** lewat WebDAV. Foto dan video mendapat tanggal dari metadata. File lain bertanggal hari ini, kecuali diunggah lewat halaman web.
- **Wi-Fi yang lambat** (latensi tinggi) membuat Finder terasa lambat, terutama untuk banyak file kecil. Hotspot iPhone atau jaringan yang lebih dekat biasanya lebih cepat. WebDAV memang lebih lambat dari SMB.
- Dengan Apple ID gratis, aplikasi kedaluwarsa tiap 7 hari dan harus di-refresh (Xcode atau SideStore).
