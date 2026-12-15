# AirDock

Aplikasi iPad yang menjadikan SSD eksternal yang dicolok di iPad sebagai file server WebDAV, supaya Mac bisa me-mount-nya di Finder dan iPhone bisa upload lewat browser.

**Baca `docs/requirements.md` sebelum mengerjakan apa pun.** Di sana ada tujuan, fungsi versi pertama, batasan iPadOS, rencana teknis dan pertanyaan yang masih terbuka.

## Status

- Versi pertama sudah ditulis (2026-12-15): target iPadOS 18, server WebDAV ditulis sendiri di `AirDockCore` (Swift package, tanpa dependensi). Belum dites di iPad + SSD asli.
- Tes inti: `cd AirDockCore && swift test`. Server uji di Mac: `swift run airdock-dev-server <folder> --port 8099`.
- Dipasang dengan **Apple ID gratis (Personal Team)**, hanya di iPad pengguna. Jangan pakai capability yang butuh akun berbayar.
- Diputuskan: **SideStore** untuk refresh tanpa Mac, **Tailscale** untuk akses beda jaringan, **Google Drive API** untuk inbox darurat dengan sinkronisasi manual. Detail di bagian "Keputusan" dan "Fase berikutnya" di requirements.

## Aturan

- Percakapan: Bahasa Indonesia yang santai dan wajar (hindari istilah kaku hasil terjemahan). README, semua dokumen di `docs/` (termasuk `requirements.md`), komentar konfigurasi, dan deskripsi repo: Bahasa Inggris. Jangan tulis detail pribadi yang tidak relevan di dokumen publik.
- **Jangan pernah memformat, menulis ke, atau mengubah partisi NTFS berisi data di SSD** tanpa izin eksplisit pengguna untuk tindakan itu. AirDock hanya menulis ke partisi APFS.
- Server tidak boleh berjalan tanpa autentikasi.
- Jangan menambahkan Claude sebagai co-author di commit atau PR.

## Lingkungan

- Mac Apple Silicon dengan Xcode di `/Applications/Xcode.app`. Sisa disk terbatas (±51 GB per 2026-12-15).
- Sering memakai hotspot iPhone (`172.20.10.x`).
- Alat NTFS lama di Mac (macFUSE + ntfs-3g) dan script `../mount-ssd.sh`, `../mount-toshiba.sh` tidak dipakai oleh AirDock.
