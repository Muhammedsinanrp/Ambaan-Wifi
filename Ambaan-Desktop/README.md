# AMBAAN WI-FI GUARD (Cross-Platform Model)
Supports **macOS**, **Linux**, and **Windows**.

Based on ShiftLogic Labs Ambaan Wi-Fi Guard spec:
- Assistant Characters: **Ambaan** and **Dhamu** (GIF animation + Tamil/English voice notifications)
- Passive LAN Device Discovery (via ARP cache / ip neigh)
- Real-time Wi-Fi Signal & SSID Detection:
  - **macOS**: `airport -I` / `networksetup` RSSI & dBm signal calculation
  - **Linux**: `nmcli` / `/proc/net/wireless`
  - **Windows**: `netsh wlan show interfaces`
- Real-time Bandwidth Monitor (Download & Upload Mbps)
- Speed Test & Ping Latency (Speedtest / Cloudflare CDN API)
- History Logging with CSV export
- System Tray Integration with Show / Hide Toggle
- **Start Hidden (Tray Only)** option
- **Default Auto-Run on Boot / Login** for all OSes:
  - macOS: `~/Library/LaunchAgents/in.shiftlogiclabs.ambaan.plist`
  - Linux: `~/.config/autostart/ambaan.desktop`
  - Windows: Startup folder integration

---

## Quick Start by OS

### 🍎 macOS
1. Double-click `run-mac.command` (or in Terminal: `bash run-mac.command`)
2. It automatically sets up the Python virtual environment and launches Ambaan in your menu bar / system tray.

### 🐧 Linux (Ubuntu, Debian, Fedora, Arch)
1. Open a terminal in this directory.
2. Run:
   ```bash
   chmod +x run-linux.sh
   ./run-linux.sh
   ```

### 🪟 Windows (Cross-Platform Python Version)
1. Double-click `run-windows.bat`
2. *(Note: For Windows users who do NOT have Python installed, use the all-in-one native binary `..\AmbaanWiFiGuard-AllInOne.exe` instead!)*

---

## Packaging as Standalone App (Optional)
To build a standalone executable or `.app` bundle using PyInstaller:
```bash
pip install pyinstaller
pyinstaller --noconfirm --windowed --name Ambaan --add-data "assets:assets" main.py
```
Output will be in the `dist/Ambaan` directory.
