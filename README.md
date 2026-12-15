# AirDock

AirDock turns an iPad into a **WebDAV file server** for an external SSD plugged into it.

- **Mac:** mount the SSD in Finder (Go → Connect to Server) and use it like a regular drive: copy, drag, create folders, rename, delete.
- **iPhone:** send photos, videos and files from Safari's upload page, or from a "Send to SSD" shortcut in the share sheet.
- Files are written straight to the SSD. Nothing is staged on the iPad's own storage.

Background, decisions and the full plan are in [docs/requirements.md](docs/requirements.md).

## Features

- **Finder-compatible WebDAV server:** read, write, create folders, rename/move, delete, and large files (tested with a 4.5 GB video).
- **Login is always required** (Digest or Basic auth). The server never runs without credentials.
- **Local network and Tailscale only.** Requests from public addresses are rejected. The status screen shows both the local and Tailscale address.
- **SSD guard:** if the SSD is unplugged or folder access is lost, writes are refused. AirDock never falls back to writing on the iPad.
- **Web upload page** at the same address: multiple files with per-file progress, existing names are never overwritten (saved as `name (2).ext`), and you can drag files or whole folders from your computer with their original dates.
- **macOS junk filter:** `._*` (AppleDouble) and `.DS_Store` files from Finder are not written to the SSD (can be turned off).
- **Original dates for photos and videos:** Finder and Image Capture don't send file dates over WebDAV, so AirDock sets them from the EXIF / QuickTime metadata inside the file (can be turned off).
- **Tidy iPhone photos** (button on each folder of the web page): for regular photos, keeps the original full-frame photo and removes the `IMG_E*` duplicate. For cropped or edited Live Photos, you choose: keep the `IMG_E*` photo + video pair (default; it's the only pair that turns back into a Live Photo when imported into Photos) or keep the 4:3 original (the Live part is lost). A pair is always kept or removed together. All `.AAE` sidecars are removed. Shows a preview before anything is deleted.
- **Delete Live Photo videos** (button on each folder of the web page): removes every `.MOV` that has a photo with the same name (`.jpg`, `.jpeg`, `.heic`), so the photo stays as a regular still. Videos without a matching photo are left alone. Shows a preview first.
- **Background mode** (optional, off by default): plays silent audio so the server keeps running when you switch apps or lock the screen.
- **"Send to SSD" shortcut** for iPhone, using `PUT …?rename=1` so existing names are kept. Guide: [docs/send-to-ssd-shortcut.md](docs/send-to-ssd-shortcut.md).
- **Expiry info:** shows when the app stops working (whichever comes first: provisioning profile or signing certificate) and warns you 2 days ahead.

## Repository layout

```
AirDock/              iPad app (SwiftUI)
  AirDockApp.swift, AppModel.swift
  Views/              Status screen, settings, folder picker, refresh guide
  Services/           Folder bookmark, Keychain, provisioning info, background mode
AirDockCore/          Server core (Swift package, testable on a Mac)
  Sources/AirDockCore/
    HTTP/             HTTP/1.1 server on Network.framework
    WebDAV/           WebDAV class 2 handler (PROPFIND, PUT, MOVE, LOCK, ...)
    Auth/             Digest/Basic login
    Net/              Network addresses, local/Tailscale address filter
    Storage/          Guarded root folder (detects an unplugged SSD)
    Web/              Web upload page
    Photos/           Dates from metadata, iPhone photo tidying
  Sources/airdock-dev-server/   The same server, runnable on a Mac
  Tests/              Unit and integration tests
AirDock.xcodeproj     Xcode project
Config/               Base.xcconfig, Local.xcconfig.example (your Team ID & bundle ID),
                      extra Info.plist (background audio mode)
docs/                 Requirements and the shortcut guide
```

## Requirements

- A Mac with **Xcode 26** or later.
- An iPad running **iPadOS 18** or later.
- An Apple ID. With a **paid** Apple Developer account the app runs for up to a year; with a **free** account it expires after **7 days** and has to be reinstalled or refreshed.
- An SSD partition the iPad can write to (APFS recommended).

## Installing on the iPad

### Your Team ID and bundle ID

These aren't stored in the repo. Copy `Config/Local.xcconfig.example` to `Config/Local.xcconfig` (it's in `.gitignore`) and fill it in:

```
DEVELOPMENT_TEAM = <your Team ID>
PRODUCT_BUNDLE_IDENTIFIER = com.yourname.airdock
```

Your Team ID is in Xcode → Settings → Accounts. The bundle ID must be unique; if Apple rejects it, pick another one. Don't set these in Xcode's Signing tab instead: that writes them into `project.pbxproj`, which is committed.

Without `Local.xcconfig`, the bundle ID falls back to `com.example.airdock` and you have to pick a team in Xcode.

### With Xcode

1. Create `Config/Local.xcconfig` as described above.
2. Open `AirDock.xcodeproj`.
3. Connect the iPad, select it as the run destination and press **Run** (⌘R).
4. If asked, turn on **Developer Mode** on the iPad (Settings → Privacy & Security → Developer Mode, then restart).
5. If asked, trust the developer on the iPad (Settings → General → VPN & Device Management).

After the first install over USB, Xcode can install over Wi-Fi (Window → Devices and Simulators → **Connect via network**), so the SSD can stay plugged into the iPad.

### Free Apple ID: SideStore (optional)

With a free Apple ID the app expires every 7 days. [SideStore](https://sidestore.io) can re-sign and refresh it from the iPad itself, so you don't need the Mac every week. You don't need it with a paid account.

Build an unsigned `.ipa` (SideStore signs it):

```bash
xcodebuild -project AirDock.xcodeproj -scheme AirDock -configuration Release \
  -sdk iphoneos -derivedDataPath build CODE_SIGNING_ALLOWED=NO
mkdir -p build/Payload
cp -R build/Build/Products/Release-iphoneos/AirDock.app build/Payload/
(cd build && zip -qr AirDock.ipa Payload)
```

AirDrop `build/AirDock.ipa` to the iPad, then open SideStore → **My Apps** → **+**. To refresh automatically, add a daily Shortcuts automation that runs SideStore's **Refresh All Apps** at a time you're not using AirDock (a refresh reinstalls AirDock and closes it). AirDock shows a step-by-step guide when the expiry date gets close.

Note: SideStore needs its LocalDevVPN, and iOS only allows one VPN at a time, so it can't run alongside Tailscale.

## Usage

1. Open AirDock → ⚙︎ **Settings** → set a username and password (at least 8 characters). The default port is 8080.
2. Choose the destination folder on the SSD (on the APFS partition).
3. Tap **Start**. Keep AirDock on screen (or turn on background mode), ideally with the iPad charging.
4. **Mac:** Finder → Go → Connect to Server (⌘K) → `http://<ipad-address>:8080/`, then log in.
5. **iPhone:** open the same address in Safari to upload.

The iPad's addresses are shown on AirDock's status screen (local, plus Tailscale when it's on).

Tips:

- **Switching networks** changes the iPad's address. Eject the old mount in Finder before connecting to the new one, or Finder may hang.
- **iPhone hotspot:** traffic between the iPhone, iPad and Mac stays local and **doesn't use mobile data**.
- **Very large files** (tens of GB): upload them from the web page in Safari on the Mac. It's faster than Finder and doesn't need free space on the Mac, because Finder first writes each file to the Mac's disk before sending it.
- **iPhone photos via the Mac:** connect the iPhone, open **Image Capture** and choose a folder on the AirDock drive as the import destination. Set the iPhone to Settings → Photos → Transfer to Mac or PC → **Keep Originals** so photos aren't converted. Afterwards, use **Tidy iPhone photos** on the web page.
- **Different networks:** install Tailscale on the iPad and the sending device, and use the iPad's Tailscale address. Login is still required.

## Development

The server core can be tested and run on a Mac without an iPad:

```bash
cd AirDockCore
swift test                                                    # unit + integration tests
swift run airdock-dev-server <folder> --port 8099 [--verbose] # the same server, on the Mac
```

Other dev server options: `--user`, `--password` (default `airdock`/`airdock`), `--keep-junk` (don't filter macOS junk files).

## Known limitations

- **Foreground by default.** iPadOS suspends the server a few seconds after AirDock goes to the background, and the Finder mount drops. Split View and Stage Manager count as foreground. Background mode helps but isn't an official permission: iPadOS can still close AirDock when memory runs low, and it uses more battery.
- **The Files app on iPhone/iPad doesn't support WebDAV**, so use Safari or the shortcut from the iPhone.
- **Finder doesn't send document dates** over WebDAV. Photos and videos get their date from metadata; other files copied through Finder get today's date unless uploaded from the web page.
- **Slow Wi-Fi** (high latency) makes Finder feel sluggish, especially with many small files. An iPhone hotspot is often faster. WebDAV is also slower than SMB in general.
