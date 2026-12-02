@echo off
rem Starts Proton Auto Switch as administrator (Windows asks once with a Yes/No box).
powershell -NoProfile -ExecutionPolicy Bypass -Command "Start-Process powershell -Verb RunAs -WindowStyle Hidden -ArgumentList '-NoProfile','-STA','-ExecutionPolicy','Bypass','-File','\"%~dp0ProtonAutoSwitch.ps1\"'"
