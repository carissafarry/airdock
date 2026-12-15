# AirDock: requirements

Status: draft, belum ada kode. Ditulis 2026-12-15.

## Masalah

- Storage iPhone penuh. File (foto, video, dokumen) mau dipindah ke SSD eksternal.
- SSD hanya stabil kalau dicolok ke **iPad**. Di Mac koneksinya putus-putus.
- Tidak punya perangkat Windows.
- iPadOS tidak punya fitur file server, jadi Mac dan iPhone tidak bisa menulis langsung ke SSD yang dicolok di iPad.

## Tujuan

AirDock adalah aplikasi iPad yang menjadikan SSD yang dicolok di iPad sebagai **file server di jaringan lokal**:

1. **Dari Mac:** SSD bisa di-mount di Finder (Go → Connect to Server) dan dipakai seperti drive biasa: Cmd+C / Cmd+V, drag & drop, buat folder, rename, hapus.
2. **Dari iPhone:** file dan foto bisa dikirim ke SSD lewat halaman upload di Safari, dan (fase berikutnya) lewat Shortcut di share sheet ("Kirim ke SSD").
3. **File langsung ditulis ke SSD**, tidak mampir di penyimpanan iPad.
4. **Opsional:** bisa diakses dari luar jaringan lewat Tailscale (alamat iPad tetap).

## Pengguna dan perangkat

- Satu pengguna, perangkat milik sendiri: Mac (Apple Silicon, Xcode sudah terpasang, sisa disk ±51 GB), iPad, iPhone.
- Jaringan: sering pakai **hotspot iPhone** (subnet `172.20.10.x`), kadang Wi-Fi rumah.

## Skenario tanpa Mac

Pengguna sering tidak membawa Mac. Alur ini harus jalan tanpa Mac sama sekali:

- iPad + SSD menyala, AirDock dibuka di iPad.
- iPhone menyalakan hotspot, iPad tersambung ke hotspot itu (atau keduanya di Wi-Fi yang sama).
- iPhone membuka alamat AirDock di Safari dan upload file langsung ke SSD.
- Mac hanya diperlukan untuk memasang ulang aplikasi tiap 7 hari (Apple ID gratis). Aplikasi perlu menampilkan **sisa hari sebelum kedaluwarsa** supaya pengguna bisa memasang ulang sebelum bepergian. Opsi untuk memperbarui tanpa Mac (misalnya SideStore) dicatat di pertanyaan terbuka.

## Keputusan (2026-12-15)

- **SideStore dipakai** untuk memasang dan memperbarui AirDock di iPad, supaya tidak perlu Mac tiap 7 hari. Xcode tetap dipakai untuk build dan pemasangan pertama. Setup: `iloader` di Mac (sekali), LocalDevVPN dari App Store, refresh otomatis di SideStore aktif. Disarankan memakai Apple ID cadangan (risiko akun terkunci lewat server Anisette).
  - AirDock + SideStore memakai 2 dari 3 slot aplikasi Apple ID gratis.
  - Kalau SideStore telanjur kedaluwarsa atau pairing file harus diganti, tetap butuh komputer. Peringatan F9 membantu mencegahnya.
  - **Refresh otomatis lewat Shortcuts (riset kode sumber SideStore branch `develop`, 2026-12-15):** SideStore punya App Shortcut **"Refresh All Apps"** (`RefreshAllAppsIntent`, iOS/iPadOS 17+). Rencana: buat **Personal Automation** di aplikasi Shortcuts iPad, misalnya *Time of Day* tiap hari dan/atau *Charger connected*, dengan aksi "Refresh All Apps", setel **Run Immediately**. Refresh gagal (error `noConnection` / `noVPN`) kalau Wi-Fi atau LocalDevVPN mati, jadi LocalDevVPN dibiarkan menyala. **Dicek di tag `0.7.0-alpha` (2026-12-15):** `RefreshAllAppsIntent` ada di versi rilis, jalan di background (tidak membuka SideStore). Batas ±27 detik: kalau refresh belum selesai, SideStore minta dilanjutkan di foreground (`requestToContinueInForeground`), jadi refresh yang lambat masih bisa memunculkan prompt. Belum dites di iPad.
  - **Jangan pakai pemicu "Charger connected":** refresh memasang ulang AirDock, sehingga AirDock yang sedang jalan tertutup dan transfer terputus. Pakai *Time of Day* di jam AirDock tidak dipakai (misalnya 03.00, Daily, Run Immediately).
  - **Di AirDock (sudah dibuat):** layar panduan "Refresh otomatis" (langkah setup + tombol buka Shortcuts), tampilan "Terakhir diperbarui" dari `CreationDate` provisioning profile, dan peringatan kalau automation ditandai aktif tapi refresh terakhir > 36 jam lalu.
  - Ada fitur "cellular refresh" di kode `develop` (April 2026) yang memakai shortcut untuk mematikan/menyalakan data seluler. Belum jelas sudah dirilis; tidak dipakai di rencana.
  - URL scheme SideStore (`sidestore://`) hanya untuk install app dan menambah source, tidak ada perintah refresh.
- **Tailscale dipakai** untuk akses dari jaringan lain (misalnya iPad + SSD di rumah, pengirim di luar). AirDock tidak memuat kode Tailscale; Tailscale dipasang sebagai aplikasi di iPad, iPhone dan Mac. AirDock cukup menampilkan alamat Tailscale iPad (IP `100.x.y.z` dan nama MagicDNS) di layar status selain alamat lokal (lihat F5).
  - Jaringan lokal / hotspot iPhone tetap jalur utama karena lebih cepat. Tailscale untuk saat beda jaringan.
  - Server tetap wajib login (F8) walaupun lewat Tailscale.
  - iOS hanya mengizinkan **satu VPN aktif**: Tailscale dan LocalDevVPN (SideStore) tidak bisa menyala bersamaan.
  - Tailscale tidak mempercepat koneksi di jaringan yang sama; paket tetap lewat Wi-Fi yang sama (ditambah enkripsi). Lambatnya Finder di Wi-Fi rumah (2026-12-15) disebabkan latensi Wi-Fi: Mac → router rata-rata 108 ms, buka koneksi Mac → iPad 0,5–1,5 detik.

## Fungsi (versi pertama)

### Aplikasi iPad
- **F1. Pilih folder tujuan:** pemilih folder (document picker) untuk memilih folder di SSD. Akses disimpan (security-scoped bookmark) supaya tidak perlu pilih ulang setiap buka aplikasi.
- **F2. Deteksi akses hilang:** kalau SSD dicabut atau bookmark kedaluwarsa, tampilkan status jelas dan minta pilih ulang. Server tidak boleh menulis ke tempat lain (misalnya storage iPad) sebagai gantinya.
- **F3. Server WebDAV** di port yang bisa diatur (default 8080), root = folder SSD terpilih. Harus kompatibel dengan Finder: baca, tulis, buat folder, rename/move, hapus, file besar (video > 4 GB).
- **F4. Halaman upload web** di alamat yang sama (atau path `/upload`) untuk iPhone dan browser: pilih banyak file, progress per file, daftar isi folder.
- **F5. Layar status:** alamat server (IP lokal + hostname, dan IP Tailscale kalau ada), status SSD, tombol Start/Stop, log aktivitas transfer terakhir, sisa ruang SSD.
- **F6. Tetap hidup selama dipakai:** matikan auto-lock (`isIdleTimerDisabled`) selama server berjalan. Tampilkan peringatan bahwa server berhenti kalau aplikasi ditutup atau pindah ke aplikasi lain.
- **F7. Saring file sampah Finder:** jangan simpan `._*` (AppleDouble) dan `.DS_Store` ke SSD, atau sediakan opsi untuk itu.

### Keamanan
- **F8. Login wajib** (username + password, diatur di aplikasi). Jangan pernah membuka server tanpa autentikasi, karena jaringan bisa berupa Wi-Fi umum.
- Server hanya mendengarkan di jaringan lokal / Tailscale. Tidak ada akses internet publik.

- **F9. Peringatan kedaluwarsa:** tampilkan sisa hari sebelum aplikasi kedaluwarsa (Apple ID gratis = 7 hari) dan peringatan jelas kalau tersisa 2 hari atau kurang.

### Tambahan (2026-12-15)
- **Rapikan foto iPhone:** tombol di halaman web per folder. Foto yang dipotret dalam format 16:9 (atau diedit) diimpor Image Capture dua kali: asli 4:3 penuh `IMG_1905.*` dan versi terpotong `IMG_E1905.*`, plus `.AAE`. Perapian **menyimpan versi asli 4:3** dan menghapus versi `E` (hanya kalau versi asli dengan jenis yang sama ada) serta semua `.AAE`. Live Photo (ada `.MOV`) hanya ikut dirapikan kalau kotak "Rapikan juga Live Photo" dicentang. Pratinjau dulu, jalan setelah disetujui. Aksi `POST ?tidy=` butuh header `X-AirDock: 1` supaya tidak bisa dipicu situs lain.
- **Tanggal file:** Finder / Image Capture tidak mengirim tanggal file lewat WebDAV. AirDock mengisi tanggal dibuat + diubah dari metadata foto/video (EXIF `DateTimeOriginal` + offset, QuickTime `creationdate`); upload dari halaman web mengirim `X-OC-Mtime`. Opsi di Pengaturan, default aktif.

### Fase berikutnya (bukan versi pertama)
- **Inbox Google Drive, khusus kasus darurat.** Jalur utama tetap transfer langsung ke SSD (F3/F4). Google Drive hanya cadangan kalau pengguna jauh dari iPad atau AirDock sedang kedaluwarsa. iCloud pengguna tidak cukup; Google Drive punya ±400 GB dan sudah tersinkron di Finder Mac (Google Drive for desktop).
  - **Saat darurat:** pengguna menaruh file ke folder `AirDock Inbox` di Google Drive dari iPhone (aplikasi Google Drive / share sheet) atau dari Mac (Finder).
  - **Sinkronisasi manual:** di AirDock ada tombol **"Sinkronkan dari Google Drive"**. Tidak ada pemindahan otomatis. Saat ditekan: unduh tiap file di inbox **langsung ke folder SSD**, cek ukuran sama, lalu hapus dari inbox. Tampilkan progress per file dan ringkasan (berhasil / gagal).
  - **Status inbox:** saat aplikasi dibuka (dan saat ditarik untuk refresh), AirDock hanya **mengecek** isi inbox tanpa memindahkan apa pun, lalu menampilkan jumlah file, total ukuran, daftar nama + tanggal, dan kapan terakhir dicek. Aturan: **isi inbox = belum terkirim ke SSD**. File yang gagal tetap di inbox dengan pesan error.
  - **Implementasi: Google Drive API** (dulu "Opsi B") dengan login OAuth di AirDock (OAuth client gratis di Google Cloud, scope seminimal mungkin). Unduh langsung ke SSD tanpa mampir di storage iPad. API hanya menampilkan upload yang sudah selesai. (Opsi lewat file provider di aplikasi Files tidak dipakai karena kurang andal.)
  - Batasan: butuh internet; upload dari iPhone lewat seluler memakai kuota.
  - Opsional: cek di background (BackgroundTasks, jadwal ditentukan iPadOS, tidak dijamin) untuk badge jumlah file tertunda di ikon aplikasi.
- Shortcut iOS "Kirim ke SSD" di share sheet iPhone. **Server sudah mendukung** (`PUT …?rename=1`: tidak menimpa, simpan sebagai `nama (2).ext`); panduan membuat shortcut di [shortcut-kirim-ke-ssd.md](shortcut-kirim-ke-ssd.md). Belum dites di iPhone.
- Bonjour / mDNS supaya iPad muncul otomatis di Finder.
- Opsi HTTPS.

## Batasan iPadOS yang sudah diketahui

- Secara bawaan aplikasi **harus di foreground**. Di background, iPadOS menghentikan server dalam hitungan detik. Drive di Finder akan terputus.
  - Split View / Stage Manager dengan aplikasi lain tetap dihitung foreground, jadi server jalan terus.
  - **Mode background (opsi di Pengaturan, default mati, dibuat 2026-12-15):** AirDock memutar audio senyap (`UIBackgroundModes: audio`, `.mixWithOthers`) supaya tidak dibekukan saat pindah aplikasi atau layar terkunci. Bukan izin resmi untuk server; iPadOS tetap bisa menutup AirDock kalau memori penuh, dan telepon/FaceTime menjeda audio (AirDock melanjutkannya setelah selesai). Baterai lebih boros. Belum dites di iPad.
- iPad sebaiknya dicolok ke charger saat server berjalan. Kalau SSD butuh daya lebih, pakai hub USB-C dengan port PD.
- Akses ke folder di drive eksternal bisa hilang setelah SSD dicabut-colok. Ini harus dites dan ditangani (F2).
- Finder lewat WebDAV lebih lambat dari SMB, terutama untuk banyak file kecil.

## Rencana teknis (usulan, belum diputuskan)

- Swift + SwiftUI, target iPadOS (versi minimum mengikuti iPad pengguna).
- Server WebDAV: pakai library yang terbukti kompatibel dengan Finder (kandidat: GCDWebServer `GCDWebDAVServer` + `GCDWebUploader`; library ini sudah tidak aktif dikembangkan, jadi bandingkan dulu dengan alternatif yang masih dirawat) atau implementasi sendiri di atas `Network.framework`.
- Semua penulisan file lewat `startAccessingSecurityScopedResource()` pada URL bookmark.
- Pemasangan ke iPad lewat Xcode dengan iPad dicolok ke Mac.

## Pertanyaan terbuka

1. ~~Apple ID gratis atau berbayar?~~ **Diputuskan: Apple ID gratis (Personal Team), hanya untuk iPad pengguna sendiri.** Konsekuensi: aplikasi kedaluwarsa tiap 7 hari dan dipasang ulang dari Xcode (data dan pengaturan tetap). Jangan pakai fitur yang butuh akun berbayar (push notification, iCloud, App Groups lintas aplikasi, distribusi TestFlight/App Store).
2. Versi iPadOS di iPad (Settings → General → About)? Menentukan target minimum.
4. Model iPad dan iPhone (USB-C atau Lightning).
5. ~~Perlu memperbarui aplikasi tanpa Mac?~~ **Diputuskan: pakai SideStore** (lihat Keputusan). Alternatif kalau SideStore bermasalah: Apple Developer berbayar (berlaku setahun).

   Temuan dari dokumentasi SideStore (github.com/SideStore/SideStore-Docs, dibaca 2026-12-15; rilis terakhir `0.7.0-alpha`, 2026-09-15, masih beta):
   - Komputer hanya untuk instalasi awal (lewat `iloader`), plus setiap kali **pairing file** harus diganti. Pairing file bisa kedaluwarsa setelah update/reset iPad, dan kadang secara acak.
   - Refresh di iPad butuh aplikasi **LocalDevVPN** menyala dan **Wi-Fi** (jaringan seluler tidak bisa). Login Apple ID lewat server "Anisette".
   - SideStore sendiri juga punya masa berlaku 7 hari dan ikut di-refresh. **Kalau SideStore sudah telanjur kedaluwarsa, ia tidak bisa dibuka, jadi perlu komputer lagi.** Kuncinya: refresh **sebelum** kedaluwarsa (bisa otomatis di background, atau manual dengan mengetuk penghitung hari di My Apps).
   - Batas Apple ID gratis: 3 aplikasi aktif (SideStore termasuk) dan 10 App ID per minggu.
   - Belum dites: refresh lewat hotspot iPhone.

## Kriteria selesai (versi pertama)

- Dari Finder di Mac: connect ke iPad, salin folder berisi foto + satu video > 4 GB ke SSD, rename, hapus. Semua berhasil, file utuh (ukuran sama, bisa dibuka).
- Dari Safari di iPhone: upload beberapa foto sekaligus, file muncul di SSD.
- Cabut SSD saat server jalan: aplikasi menampilkan status "SSD tidak tersambung", tidak ada file tertulis ke storage iPad, dan setelah dicolok ulang bisa dipakai lagi.
- Akses tanpa password ditolak.
