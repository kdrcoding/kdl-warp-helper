@echo off
rem Double-click me to open MEGA Easy Downloader.
rem conhost --headless: no extra black window, only the app window.
start "" conhost.exe --headless powershell.exe -NoProfile -STA -ExecutionPolicy Bypass -File "%~dp0MegaEasyDownloader.ps1"
