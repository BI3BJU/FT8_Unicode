![](logo.png)
![](main.jpg)

# FT8 Unicode

[![Version](https://img.shields.io/badge/VERSION-2.2.159.261222-blue?style=for-the-badge)](https://github.com/BI3BJU/FT8_Unicode)
[![Platform](https://img.shields.io/badge/PLATFORM-WINDOWS-0078D6?style=for-the-badge)](https://github.com/BI3BJU/FT8_Unicode)
[![License](https://img.shields.io/badge/LICENSE-GPLv3-blue?style=for-the-badge)](https://github.com/BI3BJU/FT8_Unicode/blob/main/COPYING)
[![Release](https://img.shields.io/badge/RELEASE-2.2.159.261222-blue?style=for-the-badge)](https://github.com/BI3BJU/FT8_Unicode/releases)
[![Download](https://img.shields.io/badge/DOWNLOAD-WINDOWS-success?style=for-the-badge)](https://github.com/BI3BJU/FT8_Unicode/releases)

## Weak-Signal Communication Software with Unicode Long Text

FT8 Unicode is Windows open-source software based on JTDX 2.2.159 (a derivative of WSJT-X). It keeps JTDX's weak-signal modes (FT8/FT4/JT65/JT9/T10/WSPR and others) and adds the **FT8 Unicode extension (i3=6)** on top of the standard FT8 physical layer: UTF-8 text is split into frames and sent over consecutive FT8 slots. A single message is limited to **143 bytes** (full UTF-8, including 4-byte characters such as emoji; about 47 CJK characters) and **16 frames** (about 4 minutes).

BI3BJU implemented the FT8 Unicode extension: UTF-8 validation, message framing, CRC-8 verification and cross-frame character reassembly. Standard FT8 clients treat i3=6 as an unknown type and ignore it, so normal operation is unaffected.

Current version: **2.2.159.261222**

Open source project: <https://github.com/BI3BJU>

## FT8 Unicode

*FT8 Unicode* adds Unicode text to standard FT8 (available in FT8 mode only):

- UTF-8 messages of up to 143 bytes (1–4-byte characters, including emoji), carried in 1–16 FT8 frames;
- continuation frames (f2=1) carry 9 data bytes; the tail frame (f2=0) carries 8 data bytes + 1 CRC-8 byte;
- leading and trailing spaces are trimmed; empty text and invalid UTF-8 are rejected;
- the receiver reassembles multi-frame messages with a 10 Hz frequency tolerance and a 4-slot gap window;
- a missing frame is shown as a `�` (U+FFFD) placeholder; damaged/incomplete messages are shown too, with their state;
- the Unicode panel is embedded in the main window and shown in FT8 mode only; switching to another mode hides it and aborts transmission;
- the Unicode panel shows message headers (UTC time, dial frequency, audio offset, state), received/transmitted message text and history.

## FT8 Unicode extension frame format

The FT8 Unicode extension uses the standard FT8 physical layer and channel coding (15-second slots, 8-GFSK, 79 symbols). Only the meaning of the 77-bit payload changes:

```text
[d72: 72 bit][f2: 2 bit][i3: 3 bit = 110]
```

- Packing: `P = (d72 << 5) | (f2 << 3) | 6` (bit 76 is transmitted first)
- Unpacking: `f2 = (P >> 3) & 3`, `d72 = P >> 5`, `i3 = P & 7`

| f2 | Meaning | d72 |
|---|---|---|
| 0 | Tail frame | 8 data bytes + 1 CRC-8 byte |
| 1 | Non-tail frame | 9 data bytes |
| 2/3 | Reserved (ARQ) | Ignored |

### Encoding

1. Strip leading and trailing spaces; an empty message is rejected (`EMPTY_TEXT`).
2. UTF-8 encode (1–4-byte characters; the surrogate range and U+0000 are rejected).
3. `L ≤ 143` bytes; frame count `N = max(1, ceil((L + 1) / 9)) ≤ 16`.
4. Pad on the right with `0x00` to `9N − 1` bytes.
5. `CRC8 = CRC-8/ATM` (polynomial `0x07`, initial value `0x00`, no reflection, xorout `0x00`) over all `9N − 1` bytes.
6. Framing: the first `N − 1` frames have `f2 = 1` (9 bytes per frame); frame `N` has `f2 = 0` (8 data bytes + CRC-8).

### Capacity

| Frames N | Data bytes | Duration |
|---:|---:|---|
| 1 | 8 | 15 s |
| 2 | 17 | 30 s |
| 4 | 35 | 1 min |
| 8 | 71 | 2 min |
| 16 | 143 | 4 min |

A CJK character is about 3 bytes, an emoji or other supplementary-plane character 4 bytes; ASCII is 1 byte per character.

### Test vectors

CRC check value: `CRC8("123456789") = 0xF4`.

| Text | Frames | f2 | P (hex) |
|---|---|---|---|
| `A` | 1/1 | 0 | `0x82000000000000019E6` |
| `Hi` | 1/1 | 0 | `0x90D20000000000012A6` |
| `1234567890123` | 1/2 | 1 | `0x626466686A6C6E7072E` |
| `1234567890123` | 2/2 | 0 | `0x60626466000000010A6` |

> Padding is `0x00`; for `1234567890123` the CRC covers 17 bytes (13 text bytes + 4 padding bytes) and has the value `0x85`.

### Decoding

- Only `i3 = 6` is processed; `f2 = 2/3` are reserved and ignored.
- Frames of the same session must be within 10 Hz (inclusive) of the audio frequency of the first frame; more than 10 Hz starts another session.
- `f2 = 1`: append 9 bytes; more than 143 bytes → `INCOMPLETE_OVERFLOW`.
- `f2 = 0`: append 8 bytes and verify the CRC-8.
- Timeout: 3 slots with no new frame after the last received frame (4-frame window = 60 s) → `INCOMPLETE_TIMEOUT`.
- Text is decoded incrementally as UTF-8; invalid sequences are replaced with U+FFFD; trailing `0x00` padding is removed.
- A missing intermediate frame inserts one `U+FFFD` (`�`) placeholder per missing frame to preserve byte alignment.
- States: `COMPLETE` / `INCOMPLETE_CRC` / `INCOMPLETE_TIMEOUT` / `INCOMPLETE_OVERFLOW`; **incomplete messages are displayed as well**.
- Half-duplex: echoes and duplicate decodes inside our own transmit slots are discarded; duplicate 72-bit data frames are deduplicated.

### Limitations

- No frame sequence number or session ID: interleaved transmissions can contaminate each other; duplicate frames rely on implementation-level deduplication.
- No retransmission or acknowledgement; a lost intermediate frame causes misalignment, which the CRC can flag as incomplete.
- Maximum message length is 143 bytes; longer text must be split by the application.
- Text must not contain U+0000 (it conflicts with the `0x00` padding byte).
- FT8 clients without this extension treat i3=6 as an unknown type and continue to work normally.

## Interoperability with the Android version

FT8 Unicode for Windows and [FT8 Unicode for Android](https://github.com/BI3BJU/FT8_Unicode_Android) use the same over-the-air protocol and decode each other directly:

- **Standard FT8 messages** are fully compatible and work in both directions;
- **Unicode extension frames** (i3=6, 9 bytes per frame, CRC-8, up to 16 frames / 143 bytes) work in both directions;
- no gateway, bridge or text conversion is needed: both programs transmit and receive the same FT8 waveform at the same audio offset;
- verified with **Windows 2.2.159.261222** and **Android 1.1.0.261222**;
- Unicode text requires both ends to run a build that supports i3=6.

## Programs and modes

*FT8 Unicode* is built from the JTDX codebase and retains the modes and weak-signal workflow of JTDX 2.2.159:

- Modes: **FT8, FT4, JT65, JT9+JT65, JT9, T10, WSPR-2**; FT8 Unicode is available in **FT8** mode only;
- Band Activity / Rx Frequency dual decode windows, message filtering and colouring, automatic callsign/grid information;
- AutoSeq automatic sequencing, DXpedition Hound mode, CQ/reply/73 and message macros;
- callsign databases (CALL3 / ALLCALL7), WSPR and frequency lists;
- Hamlib rig control (CAT/serial/network), audio device and PTT settings, Split operation, TX watchdog;
- UDP logging interface, PSK Reporter, eQSL, DXSummit spotting, ALL.TXT logging;
- multilingual UI: English plus 18 UI translations (Catalan, Danish, Spanish, Estonian, French, Croatian, Hungarian, Italian, Japanese, Latvian, Dutch, Polish, Portuguese (Brazil), Portuguese (Portugal), Russian, Swedish, Simplified Chinese, Traditional Chinese (Hong Kong)).

## Bands and custom frequencies

- The band/frequency dropdown lists the JTDX default frequency table (FT8/FT4/JT65/JT9/T10/WSPR, with IARU regions);
- aligned with Android, the following FT8 dials were added:
  - `3.531 MHz` (80m)
  - `7.041 MHz` (40m)
  - `27.265 MHz` (11m, marked with `*`)
  - `144.460 MHz` (2m)
- an **11m** band definition (26.480–27.405 MHz) was added to `Bands.cpp`;
- a custom frequency can be typed directly into the band dropdown as `xx.xxx` (MHz, 3 decimals, no `MHz` suffix) and applied with Enter; for example, `14.090` switches to 14.090 MHz (the band name is derived from the ADIF table, or `OOB` if out of band);
- custom input applies to the current session only and is not added to the frequency list or saved; invalid input restores the previous band display;
- the frequency table can be edited in Settings → Frequencies (frequency, mode, region, default `*`); `Reset` restores the defaults; the Working Frequencies list is maintained by right-click.

## Saved files

### `FT8_Unicode.txt` (Unicode history)

Located in `%LOCALAPPDATA%\FT8 Unicode\FT8_Unicode.txt`, one plain-text record per line:

```text
2026-12-15 08:31:00  27.265MHz  1250Hz  transmit_complete 一二三四五
```

- Two spaces separate the UTC time, frequency, audio offset and state; one space separates the state from the message body;
- frequency is the actual dial/base frequency (`xx.xxxMHz`), offset is audio Hz;
- state is a fixed English code (it does not change with the UI language): `transmit_complete`, `transmit_abort`, `received_complete`, `received_error`, `received_incomplete`;
- the UI header shows localized state text (e.g. `transmit_complete` → "Transmit complete");
- old JSON Lines records are ignored and not migrated;
- the event-log file (formerly `FT8_Unicode.log`) has been removed and is no longer generated.

### Message header

```text
2026-12-15 03:25:45 14.074MHz 1250Hz Transmit complete
```

Time, dial frequency (MHz), audio offset (Hz) and the localized state are shown.

## Install

Download the Windows green package (zip) from Releases, extract it and run:

```text
FT8_Unicode\bin\FT8_Unicode.exe
```

- Configuration and data directory: `%LOCALAPPDATA%\FT8 Unicode\`;
- configuration file: `FT8 Unicode.ini` (UI language set by `Language=`, default `en_US`);
- no installer is required; the folder can be placed anywhere and run.

## Building from source

**JTSDK64** (Qt 5.15.2 / MinGW / CMake / Hamlib, etc.) is recommended for building on Windows; see:

- `INSTALL` (Building from Source on MS Windows)
- `doc/user_guide/en/compiling.adoc`

Main custom sources of this project:

- `lib/ft8u.f90`, `lib/ft8u_test.f90`: FT8 Unicode extension codec (Fortran);
- `ft8uwindow.cpp` / `ft8uwindow.h`: Unicode panel;
- `mainwindow.cpp` / `mainwindow.h`: FT8U transmit/receive, history file, mode/frequency integration;
- `translations/*.ts`: UI translations (Qt `lupdate`/`lrelease`).

## Support and contributing

Source code, bug reports and pull requests are hosted at [github.com/BI3BJU](https://github.com/BI3BJU). Please use the GitHub issue tracker for questions, bug reports and contributions.

## Acknowledgements

- **JTDX**: © 2001–2026 by Joe Taylor, K1JT; Igor Chernikov, UA3DJY; Arvo Järve, ES1JA;
- **WSJT-X development team and contributors**: Joe Taylor K1JT, Bill Somerville G4WJS, Steve Franke K9AN, Nico Palermo IV3NWV, Uwe Risse DG2YCB, Brian Moran N9ADG, Roger Rehr W3SZ, John Nelson G4KLA, Charlie Suckling DL3WDG, Terrell Deppe KJ5HST, David Christle KD0BTO, and others;
- **FT8 Unicode extension** (i3=6 framing, CRC-8, cross-frame reassembly) and Windows/Android maintenance: **BI3BJU**.

## License

FT8 Unicode is free software based on the JTDX/WSJT-X codebase and is released under the **GNU General Public License v3**. See [COPYING](COPYING) for the full license.

## About

Built by:

- **BI3BJU** — FT8 Unicode extension, Windows and Android maintenance
- Based on work by **JTDX** (Arvo Järve ES1JA, Igor Chernikov UA3DJY) and the **WSJT-X** team

Project: <https://github.com/BI3BJU/FT8_Unicode>

73.