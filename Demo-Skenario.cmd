@echo off
setlocal
cd /d "%~dp0"
if not exist ".venv\Scripts\python.exe" (
    echo Lingkungan .venv belum tersedia. Jalankan Mulai-Privat.cmd sekali terlebih dahulu.
    pause
    exit /b 1
)
".venv\Scripts\python.exe" "tools\demo_skenario.py" %*
set "RC=%ERRORLEVEL%"
if not "%RC%"=="0" (
    echo.
    echo Demo berhenti dengan kode %RC%.
    pause
)
exit /b %RC%
