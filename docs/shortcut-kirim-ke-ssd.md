# Shortcut "Kirim ke SSD" (iPhone)

Kirim foto, video atau file dari share sheet iPhone langsung ke SSD lewat AirDock, mirip AirDrop.
File tidak mampir di iPad. Nama yang sudah ada tidak ditimpa: server menyimpannya sebagai `nama (2).ext`.

Status: server sudah mendukung (`PUT …?rename=1`, dites otomatis). Langkah Shortcuts di bawah **belum dites di iPhone**;
nama aksi bisa sedikit berbeda tergantung bahasa iOS.

## Sebelum mulai

1. AirDock jalan di iPad (Start).
2. Buat folder tujuan sekali, misalnya **Dari iPhone**: buka alamat AirDock di Safari iPhone → **Folder baru**.
3. Catat alamat AirDock:
   - Wi-Fi rumah: `http://<ip-wifi-ipad>:8080/`
   - Tailscale (Tailscale menyala di iPhone dan iPad): `http://<ip-tailscale-ipad>:8080/`
   - Hotspot iPhone: lihat alamat `172.20.10.x` di layar AirDock.

## Membuat shortcut

Aplikasi **Shortcuts** → **+** → beri nama **Kirim ke SSD**.

1. Ketuk ⓘ (detail shortcut) → nyalakan **Show in Share Sheet**. Di "Receive", pilih **Images, Media, Files**.
2. Tambah aksi **Text**, isi `username:password` AirDock (contoh `user:passwordmu`).
3. Tambah aksi **Base64 Encode** (input: Text di atas). Tambah **Set Variable** → nama `Login`.
4. Tambah aksi **Choose from Menu** dengan pilihan:
   - **Wi-Fi rumah** → aksi **Text**: `http://<ip-wifi-ipad>:8080/Dari%20iPhone/`
   - **Tailscale** → aksi **Text**: `http://<ip-tailscale-ipad>:8080/Dari%20iPhone/`

   Setelah **End Menu**, tambah **Set Variable** → nama `Server` (input: Menu Result).
5. Tambah **Repeat with Each** (input: **Shortcut Input**). Di dalam repeat:
   1. **Get Details of Files** → **Name** dari *Repeat Item* → lalu aksi **URL Encode** → **Set Variable** `Nama`.
   2. **Get Details of Files** → **File Extension** dari *Repeat Item* → **Set Variable** `Ext`.
   3. **Text**: `Server` `Nama` `.` `Ext` `?rename=1` (sisipkan variabel, tanpa spasi), contoh hasil:
      `http://<ip-wifi-ipad>:8080/Dari%20iPhone/IMG_1234.HEIC?rename=1`
   4. **Get Contents of URL** (URL: Text di atas), ketuk **Show More**:
      - Method: **PUT**
      - Headers: `Authorization` = `Basic ` + variabel `Login` (ada spasi setelah `Basic`)
      - Request Body: **File** → *Repeat Item*
6. Setelah **End Repeat**, tambah **Show Notification**: `Terkirim ke SSD`.

## Pemakaian

Photos / Files → pilih item → **Share** → **Kirim ke SSD** → pilih jaringan.
Hasilnya muncul di log AirDock dan di folder **Dari iPhone** di SSD.

## Catatan

- Password tersimpan apa adanya di shortcut, dan lewat HTTP biasa password bisa disadap di Wi-Fi umum.
  Di Wi-Fi rumah / hotspot sendiri aman; di jaringan lain pakai alamat Tailscale (terenkripsi).
- Kalau folder tujuan belum ada, server menjawab `409` dan file tidak tersimpan.
- Kalau nama file kosong atau ekstensinya hilang (beberapa jenis input dari Photos), coba ganti langkah 5.1–5.2
  dengan aksi **Get Name** pada *Repeat Item*, atau kabari supaya server diberi opsi menamai otomatis.
