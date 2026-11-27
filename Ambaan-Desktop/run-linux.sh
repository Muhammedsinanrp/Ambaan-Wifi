#!/bin/bash
# Ambaan Wi-Fi Guard - Linux Launcher
DIR="$( cd "$( dirname "${BASH_SOURCE[0]}" )" && pwd )"
cd "$DIR"

echo "========================================="
echo "   AMBAAN WI-FI GUARD - Linux LAUNCHER   "
echo "========================================="

if ! command -v python3 &> /dev/null; then
    echo "Python 3 is required. Please run: sudo apt install python3 python3-venv python3-pip"
    read -p "Press Enter to exit..."
    exit 1
fi

if [ ! -d ".venv" ]; then
    echo "First-time setup: Creating virtual environment..."
    python3 -m venv .venv
    .venv/bin/pip install --upgrade pip
    .venv/bin/pip install -r requirements.txt
fi

echo "Starting Ambaan Wi-Fi Guard..."
.venv/bin/python main.py "$@"
