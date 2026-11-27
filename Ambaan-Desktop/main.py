import sys, os, platform, subprocess, re, json, time, socket, csv
from pathlib import Path
from datetime import datetime
from concurrent.futures import ThreadPoolExecutor

import psutil
from PySide6.QtCore import Qt, QTimer, QUrl, QStandardPaths
from PySide6.QtGui import QMovie, QAction, QIcon, QPixmap, QPainter, QColor
from PySide6.QtMultimedia import QMediaPlayer, QAudioOutput
from PySide6.QtWidgets import (
    QApplication, QMainWindow, QWidget, QVBoxLayout, QHBoxLayout,
    QLabel, QPushButton, QTableWidget, QTableWidgetItem, QTabWidget,
    QFormLayout, QComboBox, QCheckBox, QSpinBox, QTextEdit, QDialog,
    QFileDialog, QInputDialog, QMessageBox, QHeaderView, QAbstractItemView,
    QSystemTrayIcon, QMenu
)

OS = platform.system()
ROOT = Path(__file__).resolve().parent
ASSETS = ROOT / 'assets'
DATA = Path(QStandardPaths.writableLocation(QStandardPaths.AppDataLocation)) / 'Ambaan'
DATA.mkdir(parents=True, exist_ok=True)

def run(args):
    try:
        return subprocess.run(args, capture_output=True, text=True, timeout=8).stdout
    except (OSError, subprocess.TimeoutExpired):
        return ''

def neighbors():
    """Detect LAN devices using arp -a or ip neigh across Windows, macOS, and Linux."""
    if OS == 'Linux':
        raw = run(['ip', 'neigh'])
        if not raw:
            raw = run(['arp', '-a'])
    else:
        raw = run(['arp', '-a'])
    out = {}
    for line in raw.splitlines():
        ip = re.search(r'\b(?:\d{1,3}\.){3}\d{1,3}\b', line)
        mac = re.search(r'\b(?:[0-9a-fA-F]{2}[:-]){5}[0-9a-fA-F]{2}\b', line)
        if ip and mac and 'FAILED' not in line:
            m = mac.group().lower().replace('-', ':')
            # Filter out broadcast/multicast
            if m not in ('ff:ff:ff:ff:ff:ff', '00:00:00:00:00:00') and not m.startswith('01:00:5e'):
                out[m] = ip.group()
    return out

def get_wifi_signal():
    """Detect Wi-Fi SSID and Signal on Windows, macOS, and Linux."""
    ssid, signal = 'Unknown', 'Unavailable'
    try:
        if OS == 'Windows':
            raw = run(['netsh', 'wlan', 'show', 'interfaces'])
            m_ssid = re.search(r'^\s*SSID\s*:\s*(.+)$', raw, re.MULTILINE)
            m_sig  = re.search(r'^\s*Signal\s*:\s*(\d+%)', raw, re.MULTILINE)
            if m_ssid: ssid = m_ssid.group(1).strip()
            if m_sig:  signal = m_sig.group(1).strip()

        elif OS == 'Darwin':  # macOS
            # 1. Try airport utility
            airport_bin = '/System/Library/PrivateFrameworks/Apple80211.framework/Versions/Current/Resources/airport'
            if os.path.exists(airport_bin):
                raw = run([airport_bin, '-I'])
                m_ssid = re.search(r'^\s*SSID:\s*(.+)$', raw, re.MULTILINE)
                m_rssi = re.search(r'agrCtlRSSI:\s*(-?\d+)', raw)
                if m_ssid: ssid = m_ssid.group(1).strip()
                if m_rssi:
                    rssi = int(m_rssi.group(1))
                    pct = max(0, min(100, int(2 * (rssi + 100))))
                    signal = f"{pct}%"

            # 2. Fallback: networksetup
            if ssid == 'Unknown':
                for iface in ['en0', 'en1']:
                    raw = run(['networksetup', '-getairportnetwork', iface])
                    m = re.search(r'Current Wi-Fi Network:\s*(.+)', raw)
                    if m:
                        ssid = m.group(1).strip()
                        if signal == 'Unavailable':
                            signal = 'Connected'
                        break

        elif OS == 'Linux':
            raw = run(['nmcli', '-t', '-f', 'IN-USE,SSID,SIGNAL', 'dev', 'wifi'])
            for line in raw.splitlines():
                if line.startswith('*:'):
                    parts = line.split(':')
                    if len(parts) >= 3:
                        ssid = parts[1] or 'Connected'
                        signal = f"{parts[2]}%"
                    break
            if signal == 'Unavailable':
                # Fallback: /proc/net/wireless
                try:
                    wdata = Path('/proc/net/wireless').read_text()
                    lines = [l for l in wdata.splitlines() if ':' in l and not l.strip().startswith('Inter')]
                    if lines:
                        parts = lines[0].split()
                        if len(parts) >= 4:
                            quality = float(parts[2].replace('.', ''))
                            pct = min(100, int((quality / 70.0) * 100))
                            signal = f"{pct}%"
                except Exception:
                    pass
    except Exception:
        pass

    return ssid, signal

def check_dns_shield():
    """Detect DNS Shield / Malicious domain blocking status."""
    try:
        # Check against Cloudflare Malware blocking resolver
        resolver = socket.gethostbyname('one.one.one.one')
        if resolver in ('1.1.1.2', '1.0.0.2', '9.9.9.9', '149.112.112.112'):
            return "Active (Protected)"
        return "Standard / ISP"
    except Exception:
        return "Unknown"

def probe():
    start = time.monotonic()
    try:
        with socket.create_connection(('1.1.1.1', 443), timeout=3):
            pass
        latency = f"{(time.monotonic() - start) * 1000:.0f} ms"
    except OSError:
        latency = 'Unavailable'
    ssid, signal = get_wifi_signal()
    dns_status = check_dns_shield()
    return neighbors(), latency, ssid, signal, dns_status

def speed():
    import speedtest
    s = speedtest.Speedtest(secure=True)
    s.get_best_server()
    return s.download() / 1e6, s.upload() / 1e6, s.results.ping

def load_json(name, default):
    try:
        return json.loads((DATA / name).read_text(encoding='utf-8'))
    except (OSError, ValueError):
        return default

def save_json(name, obj):
    p = DATA / name
    tmp = p.with_suffix('.tmp')
    tmp.write_text(json.dumps(obj, indent=2), encoding='utf-8')
    tmp.replace(p)

def sync_autostart(enable):
    """Enable or disable startup across Windows, macOS, and Linux."""
    try:
        app_path = sys.executable
        if OS == 'Windows':
            startup_dir = Path(os.environ.get('APPDATA', '')) / r'Microsoft\Windows\Start Menu\Programs\Startup'
            lnk_path = startup_dir / 'Ambaan Wi-Fi Guard.vbs'
            if enable:
                # Create small VBS launcher so it starts hidden without console window
                script_path = str(ROOT / 'main.py').replace('"', '""')
                vbs_content = (
                    f'Set WshShell = CreateObject("WScript.Shell")\r\n'
                    f'WshShell.Run """{app_path}"" ""{script_path}"" --hidden", 0, False\r\n'
                )
                lnk_path.write_text(vbs_content, encoding='utf-8')
            elif lnk_path.exists():
                lnk_path.unlink()

        elif OS == 'Darwin':
            launch_dir = Path.home() / 'Library' / 'LaunchAgents'
            launch_dir.mkdir(parents=True, exist_ok=True)
            plist = launch_dir / 'in.shiftlogiclabs.ambaan.plist'
            if enable:
                content = f"""<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>Label</key>
    <string>in.shiftlogiclabs.ambaan</string>
    <key>ProgramArguments</key>
    <array>
        <string>{app_path}</string>
        <string>{ROOT / 'main.py'}</string>
        <string>--hidden</string>
    </array>
    <key>RunAtLoad</key>
    <true/>
</dict>
</plist>"""
                plist.write_text(content, encoding='utf-8')
            elif plist.exists():
                plist.unlink()

        elif OS == 'Linux':
            autostart_dir = Path.home() / '.config' / 'autostart'
            autostart_dir.mkdir(parents=True, exist_ok=True)
            desktop_file = autostart_dir / 'ambaan.desktop'
            if enable:
                content = f"""[Desktop Entry]
Type=Application
Name=Ambaan Wi-Fi Guard
Exec="{app_path}" "{ROOT / 'main.py'}" --hidden
Hidden=false
NoDisplay=false
X-GNOME-Autostart-enabled=true
"""
                desktop_file.write_text(content, encoding='utf-8')
            elif desktop_file.exists():
                desktop_file.unlink()
    except Exception as e:
        print(f"Sync autostart error: {e}")

class App(QMainWindow):
    def __init__(self, start_hidden=False):
        super().__init__()
        self.setWindowTitle('AMBAAN | Wi-Fi Guard (Cross-Platform)')
        self.resize(850, 640)

        # Settings
        default_cfg = {
            'character': 'Ambaan',
            'voice': True,
            'slow': 10,
            'good': 50,
            'interval': 30,
            'automatic': False,
            'good_mode': 'Daily',
            'start_hidden': False,
            'start_with_os': True,
            'minimize_to_tray': True,
            'hide_animation': False
        }
        self.cfg = load_json('settings.json', default_cfg)
        for k, v in default_cfg.items():
            if k not in self.cfg:
                self.cfg[k] = v

        self.known = load_json('devices.json', {})
        self.seen = set(self.known)
        self.baseline = False
        self.history = load_json('history.json', [])
        self.pool = ThreadPoolExecutor(2)
        self.job = None
        self.test = None
        self.last_good = ''
        self.last_speed = time.monotonic()
        self.prev = psutil.net_io_counters()
        self.prev_time = time.monotonic()

        # Audio Player
        self.player = QMediaPlayer(self)
        self.audio = QAudioOutput(self)
        self.player.setAudioOutput(self.audio)

        # Setup UI
        self.init_ui()

        # Setup System Tray
        self.init_tray()

        # Sync autostart on first launch
        sync_autostart(self.cfg.get('start_with_os', True))

        # Timer
        self.timer = QTimer(self)
        self.timer.timeout.connect(self.tick)
        self.timer.start(1000)
        self.next_probe = 0
        self.popup = None

        # Start hidden if requested via command-line or explicit setting
        if start_hidden or self.cfg.get('start_hidden', False):
            self.hide()
            if self.tray.isVisible():
                self.tray.showMessage(
                    "Ambaan Wi-Fi Guard",
                    "Running in system tray. Click icon to show dashboard.",
                    QSystemTrayIcon.Information,
                    4000
                )
        else:
            self.show()

    def init_ui(self):
        root = QWidget()
        self.setCentralWidget(root)
        layout = QVBoxLayout(root)
        layout.setContentsMargins(16, 16, 16, 16)
        layout.setSpacing(12)

        # Title bar row
        title_row = QHBoxLayout()
        title = QLabel('AMBAAN  |  WI-FI GUARD')
        title.setStyleSheet('font-size:24px; font-weight:800; color:#2dd4bf; letter-spacing:1px;')
        title_row.addWidget(title)
        title_row.addStretch()

        self.btn_hide = QPushButton('Hide to Tray')
        self.btn_hide.setStyleSheet('background:#1f2937; color:#9ca3af; border:1px solid #374151; padding:6px 12px; border-radius:6px;')
        self.btn_hide.clicked.connect(self.hide)
        title_row.addWidget(self.btn_hide)
        layout.addLayout(title_row)

        # Status Chips
        chips_row = QHBoxLayout()
        self.metrics = QLabel('Connecting network telemetry...')
        self.metrics.setStyleSheet('font-weight:600; color:#e5e7eb;')
        chips_row.addWidget(self.metrics)

        self.traffic = QLabel('Down: 0.00 Mbps  |  Up: 0.00 Mbps')
        self.traffic.setStyleSheet('color:#38bdf8; font-weight:700;')
        chips_row.addStretch()
        chips_row.addWidget(self.traffic)
        layout.addLayout(chips_row)

        # Tab Widget
        self.tabs = QTabWidget()
        layout.addWidget(self.tabs)

        # Tab 1: Devices
        tab_dev = QWidget()
        d_layout = QVBoxLayout(tab_dev)
        d_lbl = QLabel('Observed LAN devices (Passive ARP neighbor discovery)')
        d_lbl.setStyleSheet('color:#9ca3af; font-size:12px;')
        d_layout.addWidget(d_lbl)

        self.table = QTableWidget(0, 3)
        self.table.setHorizontalHeaderLabels(['IP Address', 'MAC Address', 'Device Name / Label'])
        self.table.horizontalHeader().setSectionResizeMode(QHeaderView.Stretch)
        self.table.setEditTriggers(QAbstractItemView.NoEditTriggers)
        self.table.setSelectionBehavior(QAbstractItemView.SelectRows)
        d_layout.addWidget(self.table)

        btn_name = QPushButton('Name Selected Device')
        btn_name.clicked.connect(self.rename)
        d_layout.addWidget(btn_name)
        self.tabs.addTab(tab_dev, 'Devices')

        # Tab 2: Speed & History
        tab_spd = QWidget()
        p_layout = QVBoxLayout(tab_spd)
        self.result = QLabel('Run a speed test (Cloudflare / Speedtest API).')
        self.result.setStyleSheet('font-size:15px; font-weight:600; color:#2dd4bf;')
        p_layout.addWidget(self.result)

        self.speedbtn = QPushButton('⚡ Run Speed Test')
        self.speedbtn.setStyleSheet('background:#0f766e; color:#fff; font-weight:700; padding:10px;')
        self.speedbtn.clicked.connect(self.start_speed)
        p_layout.addWidget(self.speedbtn)

        self.hist = QTableWidget(0, 4)
        self.hist.setHorizontalHeaderLabels(['Date / Time', 'Download Mbps', 'Upload Mbps', 'Ping ms'])
        self.hist.horizontalHeader().setSectionResizeMode(QHeaderView.Stretch)
        p_layout.addWidget(self.hist)

        btn_exp = QPushButton('Export History to CSV')
        btn_exp.clicked.connect(self.export)
        p_layout.addWidget(btn_exp)
        self.tabs.addTab(tab_spd, 'Speed & History')
        self.refresh_history()

        # Tab 3: Settings
        tab_set = QWidget()
        f_layout = QFormLayout(tab_set)
        f_layout.setContentsMargins(10, 10, 10, 10)
        f_layout.setSpacing(14)

        self.char = QComboBox()
        self.char.addItems(['Ambaan', 'Dhamu'])
        self.char.setCurrentText(self.cfg.get('character', 'Ambaan'))
        f_layout.addRow('Assistant Character:', self.char)

        self.voice = QCheckBox('Enable Tamil/English Voice Alerts')
        self.voice.setChecked(self.cfg.get('voice', True))
        f_layout.addRow('Voice Audio:', self.voice)

        self.slow = QSpinBox()
        self.slow.setRange(1, 10000)
        self.slow.setValue(self.cfg.get('slow', 10))
        f_layout.addRow('Slow Speed Alert Threshold (Mbps):', self.slow)

        self.good = QSpinBox()
        self.good.setRange(1, 10000)
        self.good.setValue(self.cfg.get('good', 50))
        f_layout.addRow('Good Speed Alert Threshold (Mbps):', self.good)

        self.interval = QComboBox()
        self.interval.addItems(['15', '30', '60', '120'])
        self.interval.setCurrentText(str(self.cfg.get('interval', 30)))
        f_layout.addRow('Auto-Speed Test Interval (min):', self.interval)

        self.auto = QCheckBox('Run Background Speed Tests Automatically')
        self.auto.setChecked(self.cfg.get('automatic', False))
        f_layout.addRow('Auto Testing:', self.auto)

        self.mode = QComboBox()
        self.mode.addItems(['Daily', 'Every test', 'Off'])
        self.mode.setCurrentText(self.cfg.get('good_mode', 'Daily'))
        f_layout.addRow('Good Speed Alert Frequency:', self.mode)

        self.chk_hide = QCheckBox('Start Hidden (Run in Tray Only by Default)')
        self.chk_hide.setChecked(self.cfg.get('start_hidden', False))
        f_layout.addRow('Startup Mode:', self.chk_hide)

        self.chk_os = QCheckBox('Start Automatically with OS Boot / Login (Default: ON)')
        self.chk_os.setChecked(self.cfg.get('start_with_os', True))
        f_layout.addRow('System Integration:', self.chk_os)

        self.chk_min = QCheckBox('Minimize to Tray when [X] Close button is clicked')
        self.chk_min.setChecked(self.cfg.get('minimize_to_tray', True))
        f_layout.addRow('Close Action:', self.chk_min)

        self.chk_hide_anim = QCheckBox('Hide Ambaan/Dhamu Character Animation')
        self.chk_hide_anim.setChecked(self.cfg.get('hide_animation', False))
        f_layout.addRow('Animation:', self.chk_hide_anim)

        btn_save = QPushButton('💾 Save Settings')
        btn_save.setStyleSheet('background:#0d9488; color:#fff; font-weight:700; padding:10px;')
        btn_save.clicked.connect(self.save_settings)
        f_layout.addRow(btn_save)

        btn_prev = QPushButton('Preview Character Animation & Voice')
        btn_prev.clicked.connect(lambda: self.alert('new-device', 'Character preview alert', True))
        f_layout.addRow(btn_prev)

        self.tabs.addTab(tab_set, 'Settings')

        # Tab 4: Alerts
        self.alerts = QTextEdit()
        self.alerts.setReadOnly(True)
        self.tabs.addTab(self.alerts, 'Alerts')
        self.alerts.setPlainText('\n'.join(load_json('alerts.json', [])))

        # Bottom Controls
        bottom_row = QHBoxLayout()
        self.float_chk = QCheckBox('Always on Top')
        self.float_chk.toggled.connect(self.set_always_on_top)
        bottom_row.addWidget(self.float_chk)
        bottom_row.addStretch()
        layout.addLayout(bottom_row)

        # Dark Teal Style
        self.setStyleSheet("""
            QWidget { background:#111827; color:#f3f4f6; font-family:'Segoe UI', -apple-system, sans-serif; font-size:13px; }
            QTabWidget::pane { border: 1px solid #1f2937; border-radius:6px; background:#111827; }
            QTabBar::tab { background:#1f2937; color:#9ca3af; padding:8px 16px; margin-right:4px; border-top-left-radius:6px; border-top-right-radius:6px; }
            QTabBar::tab:selected { background:#0f766e; color:#ffffff; font-weight:bold; }
            QPushButton { background:#1f2937; border:1px solid #374151; padding:8px 14px; border-radius:6px; color:#f3f4f6; }
            QPushButton:hover { background:#374151; }
            QHeaderView::section { background:#1f2937; color:#2dd4bf; padding:6px; border:1px solid #111827; font-weight:600; }
            QTableWidget { gridline-color:#1f2937; background:#111827; selection-background-color:#1e3a8a; }
            QLineEdit, QSpinBox, QComboBox { background:#1f2937; border:1px solid #374151; padding:6px; border-radius:4px; color:#f3f4f6; }
            QTextEdit { background:#030712; border:1px solid #1f2937; color:#34d399; font-family:monospace; }
        """)

    def init_tray(self):
        self.tray = QSystemTrayIcon(self)
        
        # Create shield icon programmatically if asset icon isn't present
        icon_path = ASSETS / 'new-device.gif'
        if icon_path.exists():
            self.tray.setIcon(QIcon(str(icon_path)))
        else:
            pixmap = QPixmap(32, 32)
            pixmap.fill(QColor(13, 148, 136))
            self.tray.setIcon(QIcon(pixmap))

        menu = QMenu()
        act_toggle = menu.addAction('Show / Hide Window')
        act_toggle.triggered.connect(self.toggle_window)

        act_speed = menu.addAction('Run Speed Test')
        act_speed.triggered.connect(self.start_speed)

        self.act_hide_anim = menu.addAction('Hide Ambaan Animation')
        self.act_hide_anim.setCheckable(True)
        self.act_hide_anim.setChecked(self.cfg.get('hide_animation', False))
        self.act_hide_anim.triggered.connect(self.toggle_hide_anim_tray)

        menu.addSeparator()
        act_quit = menu.addAction('Exit Ambaan')
        act_quit.triggered.connect(self.quit_app)

        self.tray.setContextMenu(menu)
        self.tray.activated.connect(self.on_tray_activated)
        self.tray.show()

    def on_tray_activated(self, reason):
        if reason in (QSystemTrayIcon.Trigger, QSystemTrayIcon.DoubleClick):
            self.toggle_window()

    def toggle_window(self):
        if self.isVisible():
            self.hide()
        else:
            self.showNormal()
            self.activateWindow()

    def toggle_hide_anim_tray(self, checked):
        self.cfg['hide_animation'] = checked
        self.chk_hide_anim.setChecked(checked)
        save_json('settings.json', self.cfg)

    def set_always_on_top(self, on):
        self.setWindowFlag(Qt.WindowStaysOnTopHint, on)
        self.show()

    def save_settings(self):
        if self.good.value() <= self.slow.value():
            QMessageBox.warning(self, 'Settings', 'Good threshold must exceed slow threshold.')
            return
        self.cfg = {
            'character': self.char.currentText(),
            'voice': self.voice.isChecked(),
            'slow': self.slow.value(),
            'good': self.good.value(),
            'interval': int(self.interval.currentText()),
            'automatic': self.auto.isChecked(),
            'good_mode': self.mode.currentText(),
            'start_hidden': self.chk_hide.isChecked(),
            'start_with_os': self.chk_os.isChecked(),
            'minimize_to_tray': self.chk_min.isChecked(),
            'hide_animation': self.chk_hide_anim.isChecked()
        }
        if hasattr(self, 'act_hide_anim'):
            self.act_hide_anim.setChecked(self.cfg['hide_animation'])
        save_json('settings.json', self.cfg)
        sync_autostart(self.cfg['start_with_os'])
        QMessageBox.information(self, 'Settings Saved', 'Ambaan settings and auto-start have been saved!')

    def tick(self):
        now = time.monotonic()
        c = psutil.net_io_counters()
        dt = max(0.1, now - self.prev_time)
        down_mbps = max(0, c.bytes_recv - self.prev.bytes_recv) * 8 / dt / 1e6
        up_mbps   = max(0, c.bytes_sent - self.prev.bytes_sent) * 8 / dt / 1e6
        self.traffic.setText(f"Down: {down_mbps:.2f} Mbps  |  Up: {up_mbps:.2f} Mbps")
        self.prev = c
        self.prev_time = now

        if self.job and self.job.done():
            try:
                dev, lat, ssid, sig, dns_status = self.job.result()
                self.metrics.setText(f"Wi-Fi: {ssid} ({sig})  |  Ping: {lat}  |  DNS: {dns_status}  |  Devices: {len(dev)}")
                self.table.setRowCount(len(dev))
                for i, (mac, ip) in enumerate(sorted(dev.items())):
                    for j, v in enumerate([ip, mac, self.known.get(mac, 'Unknown')]):
                        self.table.setItem(i, j, QTableWidgetItem(v))
                    if self.baseline and mac not in self.seen:
                        self.alert('new-device', f"New device on network: {ip} ({mac})")
                self.seen.update(dev)
                self.baseline = True
            except Exception as e:
                self.metrics.setText(str(e))
            self.job = None

        if not self.job and now >= self.next_probe:
            self.job = self.pool.submit(probe)
            self.next_probe = now + 15

        if self.test and self.test.done():
            try:
                down, up, ping = self.test.result()
                self.result.setText(f"Download: {down:.2f} Mbps  |  Upload: {up:.2f} Mbps  |  Ping: {ping:.0f} ms")
                self.history.append([
                    datetime.now().isoformat(timespec='seconds'),
                    round(down, 2),
                    round(up, 2),
                    round(ping, 2)
                ])
                save_json('history.json', self.history)
                self.refresh_history()

                if down < self.cfg['slow']:
                    self.alert('slow-wifi', f"Slow internet detected: {down:.1f} Mbps")
                elif down >= self.cfg['good'] and self.cfg['good_mode'] != 'Off':
                    today = str(datetime.now().date())
                    if self.cfg['good_mode'] == 'Every test' or self.last_good != today:
                        self.alert('fast-wifi', f"Fast internet connection: {down:.1f} Mbps")
                        self.last_good = today
            except Exception as e:
                self.result.setText(f"Speed test error: {e}")
            self.test = None
            self.speedbtn.setEnabled(True)
            self.last_speed = now

        if self.cfg.get('automatic') and not self.test and (now - self.last_speed >= self.cfg.get('interval', 30) * 60):
            self.start_speed()

    def start_speed(self):
        if self.test:
            return
        self.speedbtn.setEnabled(False)
        self.result.setText('Testing speed via Cloudflare CDN...')
        self.test = self.pool.submit(speed)

    def rename(self):
        r = self.table.currentRow()
        if r < 0:
            return
        mac = self.table.item(r, 1).text()
        name, ok = QInputDialog.getText(self, 'Name Device', f'Assign a name to {mac}:')
        if ok and name.strip():
            self.known[mac] = name.strip()
            save_json('devices.json', self.known)
            self.table.item(r, 2).setText(name.strip())

    def refresh_history(self):
        rows = self.history[-200:][::-1]
        self.hist.setRowCount(len(rows))
        for i, row in enumerate(rows):
            for j, v in enumerate(row):
                self.hist.setItem(i, j, QTableWidgetItem(str(v)))

    def export(self):
        path, _ = QFileDialog.getSaveFileName(self, 'Export History', 'ambaan-history.csv', 'CSV (*.csv)')
        if path:
            with open(path, 'w', newline='', encoding='utf-8') as f:
                w = csv.writer(f)
                w.writerow(['date', 'download_mbps', 'upload_mbps', 'ping_ms'])
                w.writerows(self.history)

    def alert(self, kind, message, preview=False):
        if not preview:
            log_line = f"{datetime.now().isoformat(timespec='seconds')} {message}"
            self.alerts.append(log_line)
            save_json('alerts.json', self.alerts.toPlainText().splitlines()[-500:])

        char = self.char.currentText() if preview else self.cfg.get('character', 'Ambaan')
        prefix = 'dhamu-' if char == 'Dhamu' else ''
        gif = ASSETS / f"{prefix}{kind}.gif"
        audio = ASSETS / f"{prefix}{kind}.mp3"
        if not gif.exists():
            gif = ASSETS / ('dhamu.gif' if char == 'Dhamu' else 'new-device.gif')

        if self.popup:
            self.popup.close()

        self.popup = QDialog(self)
        self.popup.setWindowTitle('AMBAAN Wi-Fi Guard')
        self.popup.setWindowFlag(Qt.WindowStaysOnTopHint)
        self.popup.setStyleSheet('background:#111827; color:#f3f4f6; border:1px solid #0d9488;')
        v = QVBoxLayout(self.popup)

        hide_anim = self.chk_hide_anim.isChecked() if preview else self.cfg.get('hide_animation', False)
        if not hide_anim:
            lbl_img = QLabel()
            self.movie = QMovie(str(gif))
            lbl_img.setMovie(self.movie)
            from PySide6.QtCore import QSize
            self.movie.setScaledSize(QSize(220, 220))
            v.addWidget(lbl_img)
            self.movie.start()

        msg_lbl = QLabel(message)
        msg_lbl.setStyleSheet('font-weight:700; color:#2dd4bf; font-size:14px;')
        v.addWidget(msg_lbl)

        self.popup.show()
        QTimer.singleShot(7000, self.popup.close)

        # Audio playback
        if (self.voice.isChecked() if preview else self.cfg.get('voice', True)) and audio.exists():
            self.player.setSource(QUrl.fromLocalFile(str(audio)))
            self.player.play()

    def closeEvent(self, event):
        if self.cfg.get('minimize_to_tray', True):
            event.ignore()
            self.hide()
            if self.tray.isVisible():
                self.tray.showMessage(
                    "Ambaan Wi-Fi Guard",
                    "Still running in system tray. Right-click or double-click to restore.",
                    QSystemTrayIcon.Information,
                    2000
                )
        else:
            self.quit_app()

    def quit_app(self):
        self.timer.stop()
        self.player.stop()
        self.pool.shutdown(wait=False, cancel_futures=True)
        if hasattr(self, 'tray'):
            self.tray.hide()
        QApplication.quit()

if __name__ == '__main__':
    start_hidden = '--hidden' in sys.argv
    app = QApplication(sys.argv)
    app.setApplicationName('Ambaan')
    app.setQuitOnLastWindowClosed(False)
    window = App(start_hidden=start_hidden)
    sys.exit(app.exec())
