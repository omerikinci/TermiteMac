# TermiteMac

A lightweight, fast, native macOS serial port terminal & log analyzer inspired by **Termite** (the classic Windows RS232 terminal).

Built in **100% native Swift 6** (SwiftUI + AppKit `NSTextView` + IOKit + POSIX `termios`) — zero Electron, ~2 MB `.dmg`, instant startup, and smooth scrolling even under heavy microcontroller log bursts.

![TermiteMac Screenshot](docs/screenshot-main.png)

---

## Features

### Classic Termite Simplicity
- **Single-row uncluttered toolbar** — Connected device selector, quick baud dropdown, direct **Connect / Disconnect** button, Display mode (`Text` / `Hex` / `Hex+ASCII`), Timestamps (`⌘T`), Filter (`⌘F`), Pause (`⌘P`), Log menu, Clear (`⌘K`), and Settings (`⌘,`).
- **Color-coded TX / RX / System stream** — Classic Termite light theme (crisp white background, flush-left blue TX, dark green RX), Dark theme, or automatic macOS System theme.
- **Classic bottom command bar** — `Return` to send, `↑` / `↓` persistent command history (preserving unsent drafts), **inline command & word autocomplete** (learns sent commands and suggests completions as you type; press `Tab` or `→` to accept, `Return` always sends only what you typed), line ending selector (`CR+LF`, `LF`, `CR`, `None`), raw **HEX send mode** (`AA 55 01 0D 0A`, `0xAA`, `\xAA`), and optional one-click **Quick Macros** strip (`⌘M`).
- **Smart auto-scroll** — Follows live output automatically, pauses auto-scroll when you scroll up to inspect older logs, and provides a one-click jump back to bottom.

### Embedded Serial Hardware Support
- **Live USB / Serial discovery & hot-plug** via IOKit (`CP2102`, `FT232R`, `CH340`, `CDC-ACM`, `ST-Link`, `J-Link`, etc.) with friendly USB product names.
- **Arbitrary custom baud rates** via macOS `IOSSIOSPEED` (`300` up to `2000000`, including `74880`, `250000`, `460800`, `921600`, or any custom rate).
- **Full framing & flow control** — 5/6/7/8 data bits, None/Odd/Even parity, 1/2 stop bits, None / RTS-CTS / XON-XOFF flow control.
- **Manual DTR / RTS toggles & live CTS / DSR status** directly in the status bar (handy for ESP32 / STM32 / Arduino resets).
- **Auto-reconnect** — Automatically reconnects when your board reboots or a USB-UART dongle is replugged.
- **Optional Developer Simulator** — Hidden out of the way under `Port → Developer → Virtual Demo Simulator` (or `--demo` CLI flag) so the port dropdown stays focused exclusively on your real connected hardware.

### Log Analyzer & File Tools
- **Collapsible Log Analyzer bar (`⌘F`)** — Live substring or **Regex (`.*`)** search, Case Sensitive (`Aa`), **Highlight / Only Matching / Exclude Matching** filter modes, direction filters (`RX`, `TX`, `SYS`), and Prev/Next match navigation (`⌘G` / `⇧⌘G`).
- **Customizable Highlight Rules** — Color-coded rules for `ERROR`, `WARN`, `OK`, `INFO`, or your own regex patterns, with live error/warning count badges in the status bar.
- **Live Log Recording (`⌘R`)** — Stream incoming/outgoing traffic straight to a `.log` file on disk with periodic flushing.
- **Export & Offline Log Analysis** — Export all or filtered logs to `.log`, `.csv` (RFC-4180), or `.jsonl`; drag-and-drop or `File → Open Log File…` (`⌘O`) to analyze saved serial dumps offline.

---

## Installation

### Download Release (macOS 14+ Apple Silicon)
1. Download the latest **`TermiteMac-v1.2.1-macOS-arm64.dmg`** (or `.zip`) from the [**Releases**](https://github.com/omerikinci/TermiteMac/releases) page.
2. Open the `.dmg` and drag **TermiteMac.app** into **Applications**.
3. Because this open-source build is ad-hoc signed (not notarized with a paid Apple Developer ID), if macOS Gatekeeper warns on first launch, run once in Terminal:
   ```bash
   xattr -cr /Applications/TermiteMac.app
   ```
   Or right-click `TermiteMac.app` → **Open**.

### Build from Source
Requires macOS 14+ and Swift 6 (Xcode Command Line Tools are sufficient — full Xcode is not required):

```bash
git clone https://github.com/omerikinci/TermiteMac.git
cd TermiteMac
swift test
bash scripts/package.sh 1.2.1
open dist/TermiteMac.app
```

You can also launch directly into the virtual MCU simulator:
```bash
./dist/TermiteMac.app/Contents/MacOS/TermiteMac --demo
```

---

## Keyboard Shortcuts

| Shortcut | Action |
| :--- | :--- |
| `⌘D` | Connect / Disconnect |
| `⌘K` | Clear Terminal |
| `⌘F` | Toggle Log Analyzer / Filter Bar |
| `⌘G` / `⇧⌘G` | Next / Previous Search Match |
| `⌘T` | Toggle Timestamps |
| `⌘P` | Pause / Resume Output |
| `⌘M` | Toggle Quick Macros Bar |
| `⌘R` | Start / Stop Live `.log` Recording |
| `⌘O` | Open `.log` / `.txt` File Offline |
| `⌘E` | Export Visible Logs |
| `⌘+` / `⌘-` / `⌘0` | Increase / Decrease / Reset Font Size |
| `⌘,` | Serial & App Settings |
| `↑` / `↓` (in input bar) | Previous / Next Command History |

---

## Architecture

- `Sources/TermiteMacCore/` — Pure Swift 6 engine (`POSIXSerialPort`, `SerialPortDiscovery`, `DemoSerialSimulator`, `LineAssembler`, `HexFormatter`, `LogAnalyzer`, `LogFileManager`, `CommandHistory`).
- `Sources/TermiteMac/` — Native SwiftUI + AppKit (`NSTextView`) macOS app.
- `Tests/TermiteMacTests/` — 31 automated Swift Testing tests including real POSIX PTY (`openpty`) loopback, 256-byte raw binary framing, 1,000-line burst integrity, and 10,000-line filter benchmarks.

---

## License

Released under the [MIT License](LICENSE).
