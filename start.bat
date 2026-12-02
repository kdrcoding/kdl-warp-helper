@echo off
rem Double-click me. Starts kdl-warp-helper (it shows up as a shield icon next to the clock).
start "" powershell -NoProfile -STA -WindowStyle Hidden -ExecutionPolicy Bypass -File "%~dp0kdl-warp-helper.ps1"
