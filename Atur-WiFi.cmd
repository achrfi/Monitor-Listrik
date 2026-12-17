@echo off
cd /d "%~dp0"
start "" ".venv\Scripts\pythonw.exe" "tools\wifi_esp32.py" --port COM7
