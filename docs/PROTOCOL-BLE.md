# Zoom F2-BT — "F2 Control" Bluetooth LE protocol (Channel A)

Source: decompiled Android app jp.co.zoom.f2control v1.4.0.30 (classes G0.n, G0.m, G0.C0028d,
I0.ViewOnTouchListenerC0043j, I0.H), cross-checked against firmware BLE image B. 2026-12-16.

## GATT
| Role | UUID |
|---|---|
| Service (also the scan filter) | `efbb3936-af1b-738e-2e45-da926442beec` |
| Write (app -> F2), **write WITHOUT response** (property 0x04; with-response is rejected) | `52fbb8fd-959b-a6bd-bf4a-95219236d757` |
| Notify (F2 -> app); enable CCCD 0x2902 | `b3ab1410-43f0-b1a5-de48-77dc0dfa293e` |

The app sends one write at a time and waits for the write response before sending the next one.

## Framing
`[cmd][len][payload…]`. The command byte has bit 7 set. Multi-byte numbers are 7-bit little-endian:
`lo = v & 0x7F`, `hi = (v >> 7) & 0x7F`, and the value is `(hi << 7) + lo`.
`0x80 01 00` is a generic ACK. Both sides send it.

## Connect handshake (order used by the app; each step waits ≤ 1 s for its reply)
1. send `B6 00` → expect `80` (ACK)
2. send `BA 00` → expect `BB` + ASCII product name; it must be "ZOOM F2"
3. send `80 01 00` → expect `D0`
4. send `D1 12` + app version ASCII, zero-padded to 20 bytes total → expect `80`
5. send `D2 00` → expect `D3` + string (likely the firmware version)
6. send `80 01 00`
7. initial queries/subscriptions:
   `91 00`→`92` (rec status) · `95 01 00`→`96` (card status) · `97 01 00`→`98` (rec format) ·
   `C5 00`→`A5` · `C8 00`→`C9` · `AE 00`→`BF` (current file name) ·
   `8A 01 01`, `8C 01 01`, `8D 01 01`, `8F 01 01`, `90 01 01` → each `80` (enable periodic reports) ·
   `B4 01 00`→`80` · `CA 00`
8. `A7 00` → `A1` (param) / `82` → reply `80 01 00`

## Transport / key commands (app -> F2)
Key press `A2 01 k`, key release `A3 01 k`. The app sends both on a button tap.
| k | key |
|---|---|
| 0 | REC |
| 1 | PLAY |
| 2 | STOP |
| 3 | NEXT |
| 4 | PREV |
| 5 | MARK |

## Set the date/time (app -> F2)
`A9 06 ss mm HH dd MM yy`, with yy = year % 100. The resolution is whole seconds.

## Other app -> F2
- Headphone volume: `A1 02 35 vol`
- Param request: `A1 01 21` (note text)
- File list: `CB 02 lo hi` (request file name n) · `AD 02 lo hi` · `C4 03 id lo hi` (file info fields 14/16/20/22/4/2…)
- `AA 00`, `BC 00`, `82 00`: menu and finder related
- Cancel: `81 01 00`

## F2 -> app notifications
| cmd | meaning | payload |
|---|---|---|
| 0x80 | ACK | |
| 0x83 | **level meter** | `v[2]` = 0..126 linear; the app uses dBFS = 20*log10(v/126), clipped at -49 dB |
| 0x86 | **elapsed rec time**, sent every second | ss=v[4] mm=v[5] hh=(v[7]<<7)+v[6] |
| 0x88 | power status | v[2], v[3], v[4] (battery etc.) |
| 0x89 | remaining time | `v[2]==0`: ss=v[3] mm=v[4] hh=(v[6]<<7)+v[5]; v[7] optional |
| 0x92 | **recorder status** | v[2]: 0 = stopped, 1 = recording (verified) |
| 0x96 | card status | v[2] (0 = no card?), v[3] bit1 |
| 0x98 | rec format | v[2] sample-rate index (44.1k, 47.952k, 47.952Fk, 48k, 48.048k, 48.048Fk, 88.2k, 96k, 192k); v[3] bit-depth index (…, 2 = 32bit Float) |
| 0x9F | show popup | |
| 0xA1 | parameter | v[2] = param id (7, 0x35 = headphone volume, 0x20/0x21 = note text) |
| 0xB5 | mark | v[2], v[3] |
| 0xBB | product name | ASCII |
| 0xBD | file count | 7-bit pair v[2..3] |
| 0xBE | file-list entry (multi-packet name) | |
| 0xBF/0xC0 | play file name | |
| 0xC1/0xC2 | text fields | |
| 0xC4 | file info reply | v[2] = field id (odd = reply to even request) |
| 0xD0/0xD3 | handshake replies | |
| 0xFA/0xFB | popup show/hide | |

## Verified on hardware (2026-12-16, F2-BT fw 1.20, macOS CoreBluetooth)
- The handshake works as listed. The F2 replies BB "ZOOM F2" and D3 "1.20".
- `A9` set-clock is accepted silently. The next file's BWF start = Mac time, to the second.
- The F2 writes the BWF TimeReference **truncated to whole seconds** (for example, true start 20.35 s is written as 20.000).
- Calibration with a scheduled beep (3 trials): first audio sample = REC key-down write **+0 ms ±11 ms**
  (-11, +8, +7 ms). Status `92 01 01` arrives ~100–120 ms after REC.
- The file name is sent in `BF`/`C0` packets: 3 bytes per character (char, 00, 00), split across packets.

## Remote menu (how F2 Control changes settings) — decoded from Android 1.4.0.30, VERIFIED on hardware 2026-12-16

F2 Control has no settings of its own: it mirrors the F2's on-screen menu.

| App sends | Meaning |
|---|---|
| `EB 01 7F` | Open / refresh the current menu screen (used when the menu page opens) |
| `EB 01 7E` | Back (one level up / leave) |
| `EB 01 7D` | Confirm text entry |
| `EB 01 n` | Select row `n` of the current screen (0-based) |

The F2 answers with a burst of frames, ending with `EC`:
- `EE 01 style` first (menu style: 0,1,2,5,6,7 = list; 3/4 = leave menu; 8 = info; 9 = "Set Date/Time?" prompt, answered with `A9 …` (set clock) or `81 01 00` (cancel); 14/15 special)
- `EF 01 n` row count; `F1 01 x` selected row; `ED 01 x`; `FD 01 x`
- `F2`/`F3` title text (two encodings), `F8`/`F9` second text line
- `F4`/`F5` row label, `F6`/`F7` row value: `[cmd][len][row][?][text…]`
- `F0` date/time field values; `E5` extra text
- Text helpers: m0.a.r / t / q / s (to be decoded: 1-byte ASCII vs 3-byte triples like the file-name frames)

Other: `CD 01 01`/`CD 01 00` enter/exit the file browser; `C6 00` abort file list; `C4 …` file operations; `CB 02 lo hi` select file.

The recorder's own REC button does not work while F2 Control is connected either (confirmed by user) — not our bug.

### Verified menu tree (F2-BT fw 1.20)
Text frames: `[F3|F5|F7][len][row][chunk][char,0,0 …]`, chunks of up to 5 characters, concatenated by chunk index.
`ED 01 n` = current choice in a style-1 list. Selecting a choice replies style 11 (applied). Back out of the root replies style 15 (menu closed).

- Menu (style 0): Finder · Lo Cut · Rec Settings · System
  - Lo Cut: On/Off = On → choices Off, On
  - Rec Settings: Rec Format = 48k/32bit Float · Rec File Name = Date (261216_001.WAV) · Rec File Note
  - System: Date/Time · Battery Type = Alkaline · Auto Power Off = 30min (choices Off, 5min, 10min, 30min, 60min) · SD Card Format · Versions

### Finder (card file list) — VERIFIED on hardware 2026-12-16
1. `CD 01 01` enter Finder → F2 sends `AC` (current folder, e.g. "SD CARD/"), `BF` (selected file), `80`.
2. `AA 00` → `80`.
3. Set list path with `C3` frames, 43 ms apart: first `C3 [n+3] 00 [len lo7] [len hi7] data…`, then `C3 [n+1] idx data…`;
   data = path as (char,0,0) triples + one 0 byte, 15 bytes per frame, len = 3 × characters. Path "SD CARD/" lists the card. → `80`.
4. `BC 00` → `BD 02 lo hi` = number of entries.
5. `AD 02 lo hi` per entry → `BE` frames: first `BE len 00 type nameLen_lo nameLen_hi text…` (type 0 file, 4 folder; nameLen = 3 × (chars + 1)), then `BE len idx text…`.
6. `82 00` → `80`, then `CD 01 00` exit → `BF`, `80`.
Without a path the list is the device root (one folder, "SD CARD"). No sizes or durations are sent.
`CB 02 lo hi` selects entry n (→ `80`); `A1 01 21` asks for the selected file's note (`A1 … 20 …`). PLAY/STOP keys then act on it (no status confirmation seen).
