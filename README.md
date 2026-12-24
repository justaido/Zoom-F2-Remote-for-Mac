# F2 Remote for Mac

A free, source-available macOS app for the **Zoom F2-BT** field recorder. It replaces Zoom's two companion
apps with one Mac app: **F2 Control** (iPhone/Android remote) and **F2 Editor** (macOS settings).
On top of that, it writes **exact start timecode** into the F2's files, so your audio lines up with
phone or camera video by timecode, with no extra hardware.

![F2 Remote main window](docs/images/main.png)

> Not affiliated with or endorsed by Zoom Corporation. "Zoom" and "F2" are trademarks of their owner.
> Reverse-engineered from the official apps' Bluetooth and USB traffic. Use at your own risk.

## Features

**Remote over Bluetooth**
- REC / STOP / MARK from the window, the menu bar, or the keyboard (⇧Space while the window is in front; ⌥⌘R, ⌥⌘M and ⌥⌘T to sync the clock work from any app).
- Live level meter in two styles, pulse bar or scope trail (click the meter to switch), with a sticky peak (click PK to reset).
- Big elapsed-time counter, time of day as timecode at 24/25/50/60/120 fps, current file name.
- Telemetry: battery, microSD card, remaining record time, rec format, lo cut and Bluetooth signal strength, colour-coded green / orange / red.
- Remembers your F2 and reconnects straight away, without waiting for a scan.
- Menu-bar icon: orange dot = not connected, green = connected, red = recording (with elapsed time).

**Timecode fix on import**
- The F2 stamps each file's start time **rounded down to the whole second** (up to ~1 s early).
- F2 Remote sets the F2's clock from the Mac's network time and logs the exact moment of every REC.
  Measured on hardware: the first audio sample lands within **±11 ms** of the logged time.
- When you insert the SD card in a card reader, the Import window copies the takes and writes the
  exact start into each copy's Broadcast WAV `bext` TimeReference. The audio is copied bit for bit;
  **importing never modifies the card**. Takes leave it only if you press DELETE and confirm, or format it.
- Takes are grouped into **sessions**, each copied into its own folder. A new session starts when you
  click NEW SESSION, and automatically when the card was formatted (file numbering restarted).
- MARK points recorded on the F2 stay inside the files (BWF cue markers).

**Card browser over Bluetooth**
- With no card in the reader, **FILES** lists what's on the F2's card over Bluetooth, and shows which
  takes are already in your library. (Names only: Bluetooth is far too slow to copy audio.)

**Settings, replacing F2 Editor**
- Lo cut, output volume, rec format, file naming, battery type, auto power off, Mac time → F2,
  firmware versions, SD card format.
- Works over **Bluetooth** (through the F2's own remote menu, takes 2–3 s per change) or over the
  **USB cable** (instant). Factory reset and the Bluetooth mode (F2 Control / UltraSync timecode)
  need USB.
- Destructive actions need a slide plus a confirmation.

![Settings](docs/images/settings.png)

## Install

### Download (easiest)

1. Download `F2-Remote-for-Mac-x.y.z.zip` from [Releases](../../releases) and unzip it.
2. Move **F2 Remote.app** to Applications.
3. The app is not notarized by Apple (that needs a paid developer account), so the first launch is
   blocked. Open it once, then go to **System Settings → Privacy & Security** and click
   **Open Anyway**. Or in Terminal:
   ```sh
   xattr -dr com.apple.quarantine "/Applications/F2 Remote.app"
   ```
4. Allow Bluetooth when macOS asks.

Runs on macOS 14 Sonoma or later, Apple silicon and Intel.

### Build from source

Building it yourself avoids the Gatekeeper warning. You need the Swift toolchain: Xcode, or just
the Command Line Tools (`xcode-select --install`).

```sh
git clone https://github.com/justaido/Zoom-F2-Remote-for-Mac.git
cd Zoom-F2-Remote-for-Mac
./scripts/build-app.sh            # → build/F2 Remote.app (universal)
open "build/F2 Remote.app"
```

## How to use it

1. **Pair:** switch the F2 on and make sure F2 Control on your phone is closed (the F2 talks to one
   app at a time). F2 Remote finds it within a few seconds and sets its clock.
2. **Shoot:** start the camera, then press REC in F2 Remote (or ⇧Space / ⌥⌘R). The order and the gap
   don't matter: every take carries the time it really started.
3. **Import:** take the SD card out of the F2 and put it in your Mac's card reader. Open **Import**,
   select takes (click, shift-click, drag, or the header checkbox), and press **COPY + FIX**.
   Copies go to `<import folder>/Session yyyy-MM-dd HH.mm/` (choose the folder in Settings).
4. **Edit:** in DaVinci Resolve or Final Cut Pro, sync clips by timecode.

Use the card reader rather than the USB cable to import: the F2 serves its card over USB at about
**1.9 MB/s**, while a Mac SD slot read the same file at about **85 MB/s** (a 3-hour take: ~18 min vs ~25 s).

## Q&A

**How exact is the sync?**
The audio side is exact (±11 ms). The limit is the camera app: the iPhone apps we tested also stamp
their clips to the whole second only. In our tests, Blackmagic Camera's clip timecode was off from
the true start by up to about ±0.5 s, so expect to nudge some clips by a few frames. Without the
fix, the error is random and up to about 1 s. Final Cut Camera writes no time-of-day timecode at all.

**Does it need any extra hardware, like a timecode box?**
No. Just the F2-BT and a Mac with Bluetooth.

**Can I use the F2's own REC button?**
Not while an app is connected: the F2 ignores its own REC button during a Bluetooth remote session.
That is the F2's behaviour; Zoom's F2 Control app is the same.

**What if I record without the app?**
Those takes import normally with the F2's own whole-second stamp ("NO LOG" in the import list).

**I quit the app, or imported days later. Is the fix lost?**
No. Every REC is saved immediately to a log on the Mac
(`~/Library/Application Support/F2 Remote/rec-log.jsonl`), so you can import any time.

**Can I download files over Bluetooth?**
No. The F2's Bluetooth link carries control messages only, and even if it could carry files, one
minute of audio would take 10–40 minutes. Use a card reader.

**Will it overwrite files?**
No. If a file with the same name is already in the import folder, the new copy gets a number
(`261216_004 (2).WAV`) and the old one stays as it is.
Each session also has its own folder, and a formatted card starts a new session automatically, so this
is rare.

**Do the MARK points show up in my editor?**
They stay inside the WAV as standard cue markers. Many audio editors show them; DaVinci Resolve
currently doesn't read WAV markers.

**Can it record UltraSync / timecode over Bluetooth?**
The F2-BT can take timecode from an UltraSync BLUE in its "Timecode" Bluetooth mode, but then no
remote app can connect. F2 Remote uses the "F2 Control" mode.

**Is there an iPhone or Windows version?**
Not at the moment. The protocol is documented in `docs/`, if you'd like to build one.

**Is it safe for my recorder?**
It only sends the same Bluetooth and USB messages as Zoom's own apps. It does not touch the firmware.

## For developers

- `Sources/F2Kit`: protocols, timecode, REC log, BWF patching, card import (no UI)
- `Sources/F2Remote`: SwiftUI app and menu bar
- `docs/PROTOCOL-BLE.md`: the F2 Control Bluetooth LE protocol (transport, status, remote menu, card list)
- `docs/PROTOCOL-USB-MIDI.md`: the F2 Editor USB MIDI (SysEx) protocol
- `./scripts/package.sh` builds the release zip.

Tests (Swift Testing). With only the Command Line Tools installed, point to the framework:

```sh
FW=/Library/Developer/CommandLineTools/Library/Developer/Frameworks
swift test -Xswiftc -F$FW -Xlinker -F$FW -Xlinker -rpath -Xlinker $FW \
  -Xlinker -rpath -Xlinker /Library/Developer/CommandLineTools/Library/Developer/usr/lib
```

Verified on an F2-BT with firmware 1.20. Bug reports and protocol findings are welcome in Issues.

## License

MIT with the [Commons Clause](https://commonsclause.com/), see [LICENSE](LICENSE). You can use, modify and
share it for free, including in paid work, but you can't sell the app or a product that is substantially
the app. Copies released before 23 December 2026 (v0.1.0, v0.2.0 and the original v0.2.1) were under plain MIT.
The bundled Obel Mono font is under the SIL Open Font License (`Resources/Fonts/OFL.txt`).
