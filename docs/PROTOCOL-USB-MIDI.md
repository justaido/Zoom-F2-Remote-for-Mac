# Zoom F2 — USB MIDI settings protocol (what "F2 Editor" for macOS uses)

Decoded by disassembling F2 Editor 1.00 (x86_64, CoreMIDI). **Reads and writes verified on hardware 2026-12-16** (F2-BT fw 1.20; lo cut change confirmed on the F2 screen).
Over USB the F2 shows up as a class-compliant MIDI device; every setting is a SysEx message.
While USB is connected the F2's Bluetooth is off, so these settings need the cable.

Bluetooth (F2 Control, see F2_CONTROL_PROTOCOL.md) can only READ battery type / lo cut,
and WRITE clock + headphone volume. The Android app v1.4 has no other setting commands.

## Messages
| Purpose | Bytes |
|---|---|
| Identity request (universal) | `F0 7E 00 06 01 F7` → reply `F0 7E 00 06 02 52 <dev> …` (dev = Zoom model id, used below) |
| Version request | `F0 52 00 <dev> 10 <which> F7` (which: 0 boot?, 1 main) |
| Parameter request | `F0 52 00 <dev> 46 <param> F7` |
| Parameter change | `F0 52 00 <dev> 31 <param> <value & 0x7F> <value >> 7> F7` |
| Date/time change | `F0 52 00 <dev> 31 07 <6 bytes: y m d h m s, order to verify> F7` |
| File name change | `F0 52 00 <dev> 31 06 <chars…> F7` (variable length) |
| Execute function | `F0 52 00 <dev> <fn> F7` |

## Parameter ids and values
| id | parameter | values |
|---|---|---|
| 1 | Lo cut | 0 off, 1 on (80 Hz) |
| 2 | Headphone/output volume | index (step), 0x2D seen in the minus handler |
| 3 | Rec format | 0 44.1 kHz/32f, 1 48 kHz/32f |
| 4 | File name type | 0 date, 1 user defined |
| 5 | File name (auto/date) | read only |
| 6 | User defined name | text |
| 7 | Date/time | see above |
| 8 | Battery type | 0 alkaline, 1 Ni-MH, 2 lithium |
| 9 | Auto power off | 0 off, 1 5 min, 2 10 min, 3 30 min, 4 60 min |
| 10 | Bluetooth function | 0 F2 Control, 1 Timecode (UltraSync BLUE) |
| 11 | Bluetooth device exists | read only |

## Execute functions
| fn | action |
|---|---|
| 0x66 | SD card format (handler also requests params 0x0C, 0x0D first) |
| 0x67 | Factory reset (requests 0x0E first) |
| 0x68 | Forget Bluetooth device (requests 0x0B first) |
| 0x69 | SD card unmount |

## Verified replies (2026-12-16, read-only)
- Identity reply: `F0 7E 00 06 02 52 74 00 01 00 F7` → **dev = 0x74**
- Version reply: `F0 52 00 74 11 <which> <ASCII> F7` → which 0 = boot "1.00", 1 = main "1.20"
- Parameter reply: `F0 52 00 74 45 <param> <value…> F7`
  - 1 lo cut → `00`
  - 2 output volume → `41` (65; F2 Editor showed +15.0 dB → mapping to confirm)
  - 3 rec format → `01` (48 kHz)
  - 4 name type → `00` (date)
  - 5 next auto file name → ASCII `261216_006.WAV`
  - 6 user name → ASCII `002.WAV` padded with 00 to 48 bytes
  - 7 date/time → `00` (not readable this way)
  - 8 battery → `00` alkaline · 9 auto power off → `03` 30 min · 10 BT function → `00` F2 Control
  - 11 BT device exists → no reply
