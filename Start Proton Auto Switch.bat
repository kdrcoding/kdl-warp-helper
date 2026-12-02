@echo off
rem Starts Proton Auto Switch as administrator (Windows asks once with a Yes/No box).
rem conhost --headless keeps it fully hidden (Windows 11 Terminal would show a window otherwise).
powershell -NoProfile -ExecutionPolicy Bypass -Command "Start-Process conhost.exe -Verb RunAs -ArgumentList '--headless','powershell.exe','-NoProfile','-STA','-ExecutionPolicy','Bypass','-File','\"%~dp0ProtonAutoSwitch.ps1\"'"
