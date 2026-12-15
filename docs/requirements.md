# AirDock: requirements

Status: version 1 is implemented and installed on the iPad. Items marked "not tested yet" still need checking on real devices.

## Problem

- The iPhone's storage is full. Photos, videos and documents need to move to an external SSD.
- The SSD is only reliable when plugged into the **iPad**; on the Mac it keeps disconnecting.
- iPadOS has no file server, so the Mac and iPhone can't write directly to an SSD plugged into the iPad.

## Goal

AirDock is an iPad app that turns the SSD plugged into the iPad into a **file server on the local network**:

1. **From the Mac:** mount the SSD in Finder (Go → Connect to Server) and use it like a regular drive: copy/paste, drag and drop, create folders, rename, delete.
2. **From the iPhone:** send files and photos to the SSD from an upload page in Safari, or from a "Send to SSD" shortcut in the share sheet.
3. **Files are written straight to the SSD**, never staged on the iPad's own storage.
4. **Optional:** reachable from other networks through Tailscale (stable iPad address).

## Users and devices

- One user with their own Mac (Apple Silicon, Xcode), iPad (iPad Air, M1, USB-C, iPadOS 18) and iPhone.
- Network: often the **iPhone hotspot** (`172.20.10.x`), sometimes home Wi-Fi.

## Without a Mac

The user often doesn't carry the Mac. This flow has to work without it:

- iPad + SSD on, AirDock open on the iPad.
- The iPhone turns on its hotspot and the iPad joins it (or both are on the same Wi-Fi).
- The iPhone opens AirDock's address in Safari and uploads straight to the SSD.
- The Mac is only needed to reinstall the app when it expires. The app shows **how many days are left** so it can be renewed before a trip.

## Decisions

- **Signing and expiry.** The app currently runs on a development certificate from an earlier paid Apple Developer membership, so it works until **20 April 2027** (when the certificate expires) without weekly refreshes. After that, either renew the membership (1 year per install) or use a free Apple ID (7 days per install) with SideStore.
- **SideStore is the fallback for a free Apple ID**, so the app can be refreshed from the iPad without the Mac every week. Xcode is still used for builds and the first install. Setup: `iloader` on the Mac (once), LocalDevVPN from the App Store, auto-refresh on. Using a secondary Apple ID is recommended (account-lock risk through the Anisette server).
  - AirDock + SideStore use 2 of the 3 app slots of a free Apple ID.
  - If SideStore itself expires or the pairing file has to be replaced, a computer is needed again. The expiry warning (F9) helps avoid that.
  - **Auto-refresh through Shortcuts:** SideStore has an App Shortcut **"Refresh All Apps"** (`RefreshAllAppsIntent`, iOS/iPadOS 17+), confirmed in release `0.7.0-alpha`. It runs in the background without opening SideStore, but if the refresh takes longer than ~27 seconds SideStore asks to continue in the foreground. Plan: a daily **Time of Day** automation (e.g. 03:00, Run Immediately). Refresh fails without Wi-Fi or with LocalDevVPN off. Not tested on the iPad yet.
  - **Don't use the "Charger connected" trigger:** a refresh reinstalls AirDock, which closes it and drops any transfer.
  - **In AirDock:** a "Refresh automatically" guide (setup steps + button to open Shortcuts), "Last refreshed" from the provisioning profile's `CreationDate`, and a warning if the automation is marked active but the last refresh is older than 36 hours. The guide only shows when 14 days or fewer are left.
  - SideStore's URL scheme (`sidestore://`) can only install apps and add sources; there's no refresh command.
- **Tailscale** for access from other networks (e.g. iPad + SSD at home, sender elsewhere). AirDock contains no Tailscale code; the Tailscale app runs on each device. AirDock shows the iPad's Tailscale address (`100.x.y.z` and the MagicDNS name) next to the local addresses (F5).
  - The local network / iPhone hotspot stays the main path because it's faster.
  - Login is still required over Tailscale (F8).
  - iOS allows **one active VPN at a time**: Tailscale and LocalDevVPN (SideStore) can't run together.
  - On the same network Tailscale doesn't make things faster; traffic still goes over the same Wi-Fi, plus encryption. Slow Finder on Wi-Fi was traced to Wi-Fi latency (Mac → router ~108 ms on average, opening a connection to the iPad 0.5–1.5 s).
- **Own WebDAV server** on `Network.framework` instead of GCDWebServer, which is unmaintained and stages uploads in the iPad's temp folder (breaks goal 3). Target iPadOS 18.

## Features (version 1)

### iPad app
- **F1. Choose the destination folder** with the document picker. Access is kept as a security-scoped bookmark so it doesn't have to be picked again.
- **F2. Detect lost access:** when the SSD is unplugged or the bookmark expires, show a clear status and ask to pick again. The server must never write anywhere else (e.g. the iPad's storage) instead.
- **F3. WebDAV server** on a configurable port (default 8080) with the chosen SSD folder as root. Must work with Finder: read, write, create folders, rename/move, delete, large files (video > 4 GB).
- **F4. Web upload page** at the same address for iPhone and browsers: multiple files, per-file progress, folder listing.
- **F5. Status screen:** server address (local IP + hostname, Tailscale IP if any), SSD status, Start/Stop, recent transfer log, free space on the SSD.
- **F6. Stay alive while in use:** disable auto-lock (`isIdleTimerDisabled`) while the server runs, and warn that the server stops when the app is closed or sent to the background.
- **F7. Filter Finder junk:** don't store `._*` (AppleDouble) and `.DS_Store` on the SSD (with an option to turn it off).

### Security
- **F8. Login required** (username + password set in the app). Never serve without authentication; the network may be public Wi-Fi.
- The server only accepts clients from the local network / Tailscale. No public internet access.
- **F9. Expiry warning:** show the days left before the app expires and a clear warning at 2 days or fewer.

### Added after version 1
- **Tidy iPhone photos:** a button on each folder of the web page. Photos shot in 16:9 (or edited) are imported twice by Image Capture: the full 4:3 original `IMG_1905.*` and the cropped version `IMG_E1905.*`, plus `.AAE` files. All `.AAE` files are deleted.
  - Regular photos: **keep the 4:3 original**, delete the `E` photo (only when the original exists).
  - Cropped/edited Live Photos (an `E` photo + `E` video): only the `E` pair shares the Live Photo content identifier, so only that pair becomes a Live Photo again when imported into Photos. The original comes out as a `.MOV` with a different identifier and often no matching still. The user picks per run: **keep the Live version** (default: keep the `E` pair, delete the original photo + video) or **keep the 4:3 original** (delete the `E` pair, only when the original photo exists). A pair is never split.
  - Shows a preview and runs only after confirmation. `POST ?tidy=` (`&prefer=original` for the 4:3 choice) requires the header `X-AirDock: 1` so other sites can't trigger it.
- **Delete Live Photo videos:** a second button on the web page deletes every `.MOV` that has a photo with the same name in the folder (`POST ?tidy=…&target=mov`). Videos without a matching photo are kept. Preview first, runs only after confirmation.
- **File dates:** Finder and Image Capture don't send file dates over WebDAV. AirDock sets the created + modified dates from photo/video metadata (EXIF `DateTimeOriginal` + offset, QuickTime `creationdate`). The web page sends `X-OC-Mtime`. Setting in the app, on by default.
- **Folder upload from the web page** (drag a folder, or "choose folder" on the Mac), keeping the original dates.
- **"Send to SSD" shortcut** for the iPhone share sheet. The server supports it (`PUT …?rename=1`: never overwrites, saves as `name (2).ext`); guide in [send-to-ssd-shortcut.md](send-to-ssd-shortcut.md). Not tested on the iPhone yet.
- **Background mode** (see limitations below).

### Later
- **Google Drive inbox, for emergencies only.** The main path stays direct transfer to the SSD (F3/F4). Google Drive is a fallback when the user is away from the iPad or AirDock has expired. iCloud isn't big enough; Google Drive has ~400 GB and is already synced in Finder (Google Drive for desktop).
  - **In an emergency:** put files in an `AirDock Inbox` folder on Google Drive from the iPhone (Google Drive app / share sheet) or the Mac (Finder).
  - **Manual sync:** a **"Sync from Google Drive"** button in AirDock. Nothing moves automatically. When pressed: download each inbox file **straight to the SSD folder**, check the size matches, then remove it from the inbox. Show per-file progress and a summary (succeeded / failed).
  - **Inbox status:** when the app opens (and on pull to refresh), AirDock only **checks** the inbox, without moving anything, and shows the number of files, total size, names + dates, and when it last checked. Rule: **anything in the inbox hasn't reached the SSD yet**. Failed files stay in the inbox with an error message.
  - **Implementation: Google Drive API** with OAuth login in AirDock (free OAuth client in Google Cloud, minimal scope). Download straight to the SSD without staging on the iPad. The API only lists finished uploads. (Going through the Files app's file provider was rejected as unreliable.)
  - Limits: needs internet; uploading from the iPhone over cellular uses data.
  - Optional: background check (BackgroundTasks, scheduled by iPadOS, not guaranteed) for a badge with the number of pending files.
- Bonjour / mDNS so the iPad shows up in Finder automatically.
- HTTPS option.

## Known iPadOS limitations

- By default the app **must be in the foreground**. In the background iPadOS stops the server within seconds and the Finder mount drops.
  - Split View / Stage Manager with another app still counts as foreground, so the server keeps running.
  - **Background mode** (setting, off by default): AirDock plays silent audio (`UIBackgroundModes: audio`, `.mixWithOthers`) so it isn't suspended when switching apps or locking the screen. It's not an official permission for servers: iPadOS can still close AirDock when memory runs low, and calls/FaceTime pause the audio (AirDock resumes it afterwards). Uses more battery. Not tested on the iPad yet.
- The iPad should be charging while the server runs. A USB-C hub with a PD port lets the charger and the SSD share the iPad's single port.
- Access to a folder on an external drive can be lost after the SSD is unplugged and plugged back in. Handled by F2; still to be tested on the device.
- Finder over WebDAV is slower than SMB, especially with many small files.
- The Files app on iOS/iPadOS doesn't support WebDAV ("Connect to Server" is SMB only).

## Technical design

- Swift + SwiftUI, iPadOS 18+.
- `AirDockCore`: a Swift package with no dependencies (HTTP/1.1 + WebDAV class 2 on `Network.framework`, Digest/Basic auth, streaming uploads written straight to the SSD), testable on the Mac.
- All file access goes through `startAccessingSecurityScopedResource()` on the bookmarked URL, and every request checks that the root is still on the SSD volume that was chosen (never on the iPad's internal volume).
- Install on the iPad with Xcode (USB first, then over Wi-Fi).

## SideStore notes

From the SideStore docs (github.com/SideStore/SideStore-Docs, read 2026-12-15; latest release `0.7.0-alpha`, 2026-09-15, still beta):

- A computer is only needed for the first install (through `iloader`) and whenever the **pairing file** has to be replaced. Pairing files can expire after an iPad update/reset, and sometimes randomly.
- Refreshing on the iPad needs the **LocalDevVPN** app on and **Wi-Fi** (cellular doesn't work). Apple ID login goes through an "Anisette" server.
- SideStore itself also expires after 7 days and gets refreshed too. **If SideStore has already expired it can't be opened, so a computer is needed again.** The key is to refresh **before** it expires (automatically in the background, or manually by tapping the day counter in My Apps).
- Free Apple ID limits: 3 active apps (SideStore included) and 10 App IDs per week.
- Not tested yet: refreshing over the iPhone hotspot.

## Done criteria (version 1)

- From Finder on the Mac: connect to the iPad, copy a folder with photos plus a video > 4 GB to the SSD, rename, delete. Everything works and files are intact (same size, opens fine). *Verified on the Mac with the same server core, including a 4.5 GB file; to be repeated with the iPad.*
- From Safari on the iPhone: upload several photos at once; they show up on the SSD.
- Unplug the SSD while the server runs: the app shows "SSD not connected", nothing is written to the iPad's storage, and it works again after plugging the SSD back in.
- Access without a password is rejected.
