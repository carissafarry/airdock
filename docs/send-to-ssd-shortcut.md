# "Send to SSD" shortcut (iPhone)

Send photos, videos or files from the iPhone share sheet straight to the SSD through AirDock, a bit like AirDrop.
Nothing is stored on the iPad first. Existing names are never overwritten: the server saves the new file as `name (2).ext`.

Status: the server side is done and covered by tests (`PUT …?rename=1`). The Shortcuts steps below **haven't been tested on an iPhone yet**,
and action names may differ slightly depending on the iOS language.

## Before you start

1. Start AirDock on the iPad.
2. Create the destination folder once, for example **From iPhone**: open AirDock's address in Safari on the iPhone → **Folder baru** (new folder).
3. Note AirDock's addresses (shown on its status screen):
   - Home Wi-Fi: `http://<ipad-wifi-address>:8080/`
   - Tailscale (Tailscale on both iPhone and iPad): `http://<ipad-tailscale-address>:8080/`
   - iPhone hotspot: the `172.20.10.x` address shown in AirDock.

## Building the shortcut

Open **Shortcuts** → **+** → name it **Send to SSD**.

1. Tap ⓘ (shortcut details) → turn on **Show in Share Sheet**. Under "Receive", choose **Images, Media, Files**.
2. Add a **Text** action containing your AirDock `username:password`.
3. Add **Base64 Encode** (input: the text above), then **Set Variable** → `Login`.
4. Add **Choose from Menu** with:
   - **Home Wi-Fi** → **Text**: `http://<ipad-wifi-address>:8080/From%20iPhone/`
   - **Tailscale** → **Text**: `http://<ipad-tailscale-address>:8080/From%20iPhone/`

   After **End Menu**, add **Set Variable** → `Server` (input: Menu Result).
5. Add **Repeat with Each** (input: **Shortcut Input**). Inside the repeat:
   1. **Get Details of Files** → **Name** of *Repeat Item* → **URL Encode** → **Set Variable** `Name`.
   2. **Get Details of Files** → **File Extension** of *Repeat Item* → **Set Variable** `Ext`.
   3. **Text**: `Server` `Name` `.` `Ext` `?rename=1` (insert the variables, no spaces), for example:
      `http://<ipad-wifi-address>:8080/From%20iPhone/IMG_1234.HEIC?rename=1`
   4. **Get Contents of URL** (URL: the text above), tap **Show More**:
      - Method: **PUT**
      - Headers: `Authorization` = `Basic ` followed by the `Login` variable (note the space after `Basic`)
      - Request Body: **File** → *Repeat Item*
6. After **End Repeat**, add **Show Notification**: `Sent to SSD`.

## Using it

Photos / Files → select items → **Share** → **Send to SSD** → pick the network.
The files show up in AirDock's activity log and in the **From iPhone** folder on the SSD.

## Notes

- The password is stored as-is in the shortcut, and plain HTTP can be sniffed on public Wi-Fi.
  It's fine on your home Wi-Fi or your own hotspot; elsewhere, use the Tailscale address (encrypted).
- If the destination folder doesn't exist, the server returns `409` and nothing is saved.
- If the name or extension comes out empty (some inputs from Photos), try replacing steps 5.1–5.2 with **Get Name** on *Repeat Item*.
