# Ambaan Wi-Fi Guard

A privacy-first, real-time Wi-Fi monitoring, LAN device discovery, DNS Shield, and speed-testing desktop suite inspired by ShiftLogic Labs, featuring **Ambaan** and **Dhamu** animated character & voice alerts.

Includes both a **Zero-Dependency Windows All-In-One EXE** and an **All-OS Cross-Platform Python App (macOS, Linux, Windows)**.

---

## 1. Windows All-In-One Standalone (`AmbaanWiFiGuard-AllInOne.exe`)

- **Zero dependencies:** Single `~2.1 MB` native `.NET 4` + WinForms + PowerShell executable with all scripts, GIFs, and MP3s embedded.
- **Starts hidden in System Tray** by default (`StartHidden = true`).
- **Auto-starts on Windows login** by default (`StartWithWin = true`, Startup shortcut).
- **Controls:**
  - <kbd>Ctrl</kbd> + <kbd>Alt</kbd> + <kbd>W</kbd> — Global hotkey to Show / Hide the floating widget.
  - **Tray Icon** — Left-click or double-click to toggle; right-click for menu.
  - **`_`** — Hide widget to system tray.
  - **`X`** — Close application.
  - **`⚙`** — Settings (Character, Voice alerts, Speed thresholds, Start hidden, Start with Windows).
  - **`⚡`** — Instant Cloudflare speed test.
  - **`▼`** — Expand live 2-minute traffic graph, LAN devices, router ping, and DNS Shield.

### Build from source (Windows)
```bat
build-all-in-one.bat
```

---

## 2. All-OS Cross-Platform Model (`Ambaan-Desktop/`)

Supports **macOS**, **Linux**, and **Windows** with native Wi-Fi signal probing, passive ARP neighbor discovery, system tray toggle, start-hidden mode, and OS boot autostart (`LaunchAgents` on macOS, `~/.config/autostart` on Linux, Startup folder on Windows).

### Quick Start
- **macOS:** Double-click `Ambaan-Desktop/run-mac.command` (or `bash Ambaan-Desktop/run-mac.command`)
- **Linux:** `chmod +x Ambaan-Desktop/run-linux.sh && ./Ambaan-Desktop/run-linux.sh`
- **Windows (Python):** Double-click `Ambaan-Desktop/run-windows.bat`

See [Ambaan-Desktop/README.md](Ambaan-Desktop/README.md) for full details.
