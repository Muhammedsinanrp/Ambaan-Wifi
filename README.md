# Ambaan Wi-Fi Guard

A privacy-first, real-time Wi-Fi monitoring, LAN device discovery, DNS Shield, and speed-testing desktop suite inspired by ShiftLogic Labs, featuring **Ambaan** and **Dhamu** animated character & voice alerts.

Includes:
1. **Windows All-In-One Standalone EXE** (`AmbaanWiFiGuard-AllInOne.exe`) — Zero dependencies, native `.NET 4` + WinForms + PowerShell.
2. **All-OS Cross-Platform Python App** (`Ambaan-Desktop/`) — Supports **macOS**, **Linux**, and **Windows**.

---

## Quick Navigation

- [1. Windows Installation (Recommended — Single EXE)](#1-windows-installation-recommended--single-exe)
- [2. macOS Installation](#2-macos-installation)
- [3. Linux Installation (Ubuntu / Debian / Fedora / Arch)](#3-linux-installation-ubuntu--debian--fedora--arch)
- [4. Windows Python Version (Alternative)](#4-windows-python-version-alternative)
- [5. Building From Source](#5-building-from-source)
- [6. Controls, Tray & Auto-Start](#6-controls-tray--auto-start)
- [7. Troubleshooting & Uninstall](#7-troubleshooting--uninstall)

---

## 1. Windows Installation (Recommended — Single EXE)

**Requirements:** Windows 7, 10, or 11 (`.NET Framework 4` & PowerShell 5.1 — built into Windows). **No Python or external runtime required.**

### Option A: Download Directly
1. Clone this repository or click **Code → Download ZIP** on GitHub and extract it.
   ```powershell
   git clone https://github.com/Muhammedsinanrp/Ambaan-Wifi.git
   cd Ambaan-Wifi
   ```
2. Double-click **`AmbaanWiFiGuard-AllInOne.exe`**.
3. If **Windows Defender SmartScreen** appears:
   - Click **More info** → **Run anyway**.
4. On first launch:
   - Ambaan unpacks its assets automatically to `%LOCALAPPDATA%\AmbaanWiFiGuard`.
   - It **starts hidden in the System Tray** (shield icon near the clock) and registers auto-start on Windows login by default.
   - Press **`Ctrl + Alt + W`** or **click the tray icon** to show/hide the floating widget.

### Option B: Run From PowerShell Script (No EXE)
If you prefer running the PowerShell script directly:
```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -STA -WindowStyle Hidden -File ".\WiFi-Floating-Widget.ps1"
```
Or simply double-click **`Start-Floating-Widget.bat`**.

---

## 2. macOS Installation

**Requirements:** macOS 12+ (Apple Silicon M1/M2/M3/M4 or Intel) with Python 3.10+.

1. Install Python 3 if not already installed (via [python.org](https://www.python.org/downloads/) or Homebrew):
   ```bash
   brew install python
   ```
2. Clone the repository:
   ```bash
   git clone https://github.com/Muhammedsinanrp/Ambaan-Wifi.git
   cd Ambaan-Wifi/Ambaan-Desktop
   ```
3. Make the launcher executable and run it:
   ```bash
   chmod +x run-mac.command
   ./run-mac.command
   ```
   *(On subsequent runs, you can simply double-click `run-mac.command` in Finder.)*
4. **First-time setup:** The script automatically creates a `.venv` virtual environment and installs `PySide6`, `psutil`, and `speedtest-cli`.
5. **Gatekeeper note:** If macOS blocks the launcher when double-clicked, right-click `run-mac.command` → **Open**, or run:
   ```bash
   xattr -cr run-mac.command
   ```
6. **Auto-Start on macOS:** Enabled by default via `~/Library/LaunchAgents/in.shiftlogiclabs.ambaan.plist` (toggleable in **Settings**).

---

## 3. Linux Installation (Ubuntu / Debian / Fedora / Arch)

**Requirements:** Graphical desktop session (X11 or Wayland) and Python 3.10+.

### Step 1: Install System Dependencies

- **Ubuntu / Debian / Kali / Pop!_OS:**
  ```bash
  sudo apt update
  sudo apt install -y python3 python3-venv python3-pip libxcb-cursor0 libegl1 libgl1 iproute2 network-manager
  ```
- **Fedora:**
  ```bash
  sudo dnf install -y python3 python3-pip mesa-libEGL mesa-libGL iproute NetworkManager
  ```
- **Arch Linux / Manjaro:**
  ```bash
  sudo pacman -S --needed python python-pip xcb-util-cursor mesa iproute2 networkmanager
  ```

### Step 2: Clone & Launch
```bash
git clone https://github.com/Muhammedsinanrp/Ambaan-Wifi.git
cd Ambaan-Wifi/Ambaan-Desktop
chmod +x run-linux.sh
./run-linux.sh
```
- The launcher creates `.venv`, installs Python dependencies from `requirements.txt`, and launches Ambaan in your system tray.
- **Auto-Start on Linux:** Enabled by default via `~/.config/autostart/ambaan.desktop` (toggleable in **Settings**).

---

## 4. Windows Python Version (Alternative)

If you want to run the cross-platform Python/Qt app on Windows instead of `AmbaanWiFiGuard-AllInOne.exe`:

1. Install Python 3.11 or 3.12 from [python.org](https://www.python.org/downloads/) (check **"Add Python to PATH"**).
2. Double-click **`Ambaan-Desktop\run-windows.bat`** or run manually:
   ```bat
   cd Ambaan-Desktop
   python -m venv .venv
   .venv\Scripts\python -m pip install -r requirements.txt
   .venv\Scripts\python main.py
   ```

---

## 5. Building From Source

### Rebuild Windows All-In-One EXE
Requires Windows `.NET Framework 4` (`csc.exe`, included in Windows):
```bat
build-all-in-one.bat
```
This compiles `src\AmbaanAllInOne.cs` and embeds `WiFi-Floating-Widget.ps1`, `WiFiNetworkAnalyzerPro.ps1`, `NetSafety.ps1`, and all `assets\*` into `AmbaanWiFiGuard-AllInOne.exe`.

### Package Cross-Platform Standalone Binary (PyInstaller)
Run inside `Ambaan-Desktop/` on your target OS (Windows, macOS, or Linux):
```bash
pip install pyinstaller
# macOS / Linux:
pyinstaller --noconfirm --windowed --name Ambaan --add-data "assets:assets" main.py
# Windows:
pyinstaller --noconfirm --windowed --name Ambaan --add-data "assets;assets" main.py
```
The packaged app will be generated in `Ambaan-Desktop/dist/Ambaan`.

---

## 6. Controls, Tray & Auto-Start

| Action | Windows EXE | Cross-Platform (`Ambaan-Desktop`) |
| :--- | :--- | :--- |
| **Show / Hide Widget** | <kbd>Ctrl</kbd>+<kbd>Alt</kbd>+<kbd>W</kbd> or Tray Click | Tray Icon Click / Double-Click |
| **Hide to Tray** | Click **`_`** button in header | Click **`Hide to Tray`** or **`[X]`** |
| **Close Completely** | Click **`X`** or Tray → **Exit Ambaan** | Tray → **Exit Ambaan** |
| **Start Hidden (Tray Only)** | Enabled by default (Settings → `Start hidden`) | Enabled by default (`--hidden` or Settings) |
| **Auto-Run on Boot** | Enabled by default (Startup `.lnk`) | Enabled by default (OS-native autostart) |
| **Speed Test** | Click **`⚡`** button | Click **`⚡ Run Speed Test`** or Tray menu |
| **Settings** | Click **`⚙`** button | Open **Settings** tab |

---

## 7. Troubleshooting & Uninstall

### Common Notes
- **Admin / UAC Prompt:** Normal monitoring runs without admin rights. Windows UAC is only requested if you enable/toggle the **DNS Shield** (`1.1.1.2`) feature.
- **Privacy:** All logs, speed history, and device names are stored locally (`MonitorData\` on Windows or Qt's AppData folder). Nothing is uploaded externally.
- **Speed Tests:** Manual by default (`AutoSpeed = false`) so it does not consume background data unless enabled.

### Uninstall
- **Windows EXE:**
  1. Right-click the tray icon → **Exit Ambaan**.
  2. Delete the Startup shortcut: `%APPDATA%\Microsoft\Windows\Start Menu\Programs\Startup\Ambaan Wi-Fi Guard.lnk`.
  3. Delete `%LOCALAPPDATA%\AmbaanWiFiGuard` and the downloaded folder.
- **macOS:** Remove `~/Library/LaunchAgents/in.shiftlogiclabs.ambaan.plist` and delete the `Ambaan-Wifi` folder.
- **Linux:** Remove `~/.config/autostart/ambaan.desktop` and delete the `Ambaan-Wifi` folder.
